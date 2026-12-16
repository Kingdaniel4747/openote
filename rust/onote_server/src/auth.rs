//! Accounts, sessions, login throttling and TOTP two-factor codes.

use argon2::password_hash::{rand_core::OsRng, PasswordHash, PasswordHasher, PasswordVerifier, SaltString};
use argon2::Argon2;
use hmac::{Hmac, Mac};
use rand::RngCore;
use rusqlite::{params, Connection, OptionalExtension};
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::sync::Mutex;

use crate::db::now_ms;

pub const MIN_PASSWORD: usize = 12;
const MAX_FAILURES: u32 = 5;
const LOCK_MS: i64 = 15 * 60 * 1000;
const SESSION_IDLE_MS: i64 = 90 * 24 * 60 * 60 * 1000;

#[derive(Debug, Clone)]
pub struct User {
    pub id: i64,
    pub name: String,
    pub admin: bool,
    pub totp: bool,
}

pub fn hash_password(password: &str) -> String {
    let salt = SaltString::generate(&mut OsRng);
    Argon2::default()
        .hash_password(password.as_bytes(), &salt)
        .expect("argon2 hashes")
        .to_string()
}

fn verify_password(password: &str, stored: &str) -> bool {
    PasswordHash::new(stored)
        .map(|h| Argon2::default().verify_password(password.as_bytes(), &h).is_ok())
        .unwrap_or(false)
}

pub fn check_password_rules(password: &str) -> Result<(), String> {
    if password.chars().count() < MIN_PASSWORD {
        return Err(format!("Password must have at least {MIN_PASSWORD} characters."));
    }
    Ok(())
}

pub fn valid_name(name: &str) -> bool {
    (1..=40).contains(&name.len())
        && name.chars().all(|c| c.is_ascii_alphanumeric() || "._-".contains(c))
}

pub fn create_user(db: &Connection, name: &str, password: &str, admin: bool) -> Result<(), String> {
    if !valid_name(name) {
        return Err("User names use 1-40 letters, digits, dots, dashes or underscores.".into());
    }
    check_password_rules(password)?;
    db.execute(
        "INSERT INTO users(name,password,admin,created) VALUES(?,?,?,?)",
        params![name, hash_password(password), admin as i64, now_ms()],
    )
    .map_err(|e| match e {
        rusqlite::Error::SqliteFailure(f, _) if f.code == rusqlite::ErrorCode::ConstraintViolation => {
            "This user already exists.".to_string()
        }
        other => other.to_string(),
    })?;
    Ok(())
}

pub fn set_password(db: &Connection, name: &str, password: &str) -> Result<(), String> {
    check_password_rules(password)?;
    let changed = db
        .execute("UPDATE users SET password=? WHERE name=?", params![hash_password(password), name])
        .map_err(|e| e.to_string())?;
    if changed == 0 {
        return Err("No such user.".into());
    }
    // A new password signs out every device.
    db.execute(
        "DELETE FROM sessions WHERE user_id=(SELECT id FROM users WHERE name=?)",
        params![name],
    )
    .map_err(|e| e.to_string())?;
    Ok(())
}

pub fn reset_totp(db: &Connection, name: &str) -> Result<(), String> {
    let changed = db
        .execute("UPDATE users SET totp=NULL, totp_pending=NULL WHERE name=?", params![name])
        .map_err(|e| e.to_string())?;
    if changed == 0 {
        return Err("No such user.".into());
    }
    Ok(())
}

pub fn delete_user(db: &Connection, name: &str) -> Result<i64, String> {
    let id: Option<i64> = db
        .query_row("SELECT id FROM users WHERE name=?", params![name], |r| r.get(0))
        .optional()
        .map_err(|e| e.to_string())?;
    let id = id.ok_or("No such user.")?;
    db.execute("DELETE FROM users WHERE id=?", params![id]).map_err(|e| e.to_string())?;
    Ok(id)
}

pub fn list_users(db: &Connection) -> rusqlite::Result<Vec<User>> {
    let mut st = db.prepare("SELECT id,name,admin,totp IS NOT NULL FROM users ORDER BY name")?;
    let rows = st.query_map([], |r| {
        Ok(User { id: r.get(0)?, name: r.get(1)?, admin: r.get::<_, i64>(2)? != 0, totp: r.get(3)? })
    })?;
    rows.collect()
}

pub fn sha256_hex(bytes: &[u8]) -> String {
    data_encoding::HEXLOWER.encode(&Sha256::digest(bytes))
}

/// In-memory brute-force guard. Keyed by user name AND client address, so a
/// stranger guessing passwords cannot lock the real owner out from elsewhere.
/// The key is used whether or not the user exists, so the answer never
/// reveals which names are real.
#[derive(Default)]
pub struct Throttle(Mutex<HashMap<String, (u32, i64)>>);

impl Throttle {
    pub fn locked_for(&self, key: &str) -> Option<i64> {
        let map = self.0.lock().unwrap();
        let (_, until) = map.get(key)?;
        let left = until - now_ms();
        (left > 0).then_some(left)
    }
    fn fail(&self, key: &str) {
        let mut map = self.0.lock().unwrap();
        let now = now_ms();
        // Keep the map small: forget finished locks and stray counters.
        if map.len() > 10_000 {
            map.retain(|_, (_, until)| *until > now);
        }
        let entry = map.entry(key.to_string()).or_insert((0, 0));
        if entry.1 != 0 && entry.1 <= now {
            *entry = (0, 0);
        }
        entry.0 += 1;
        if entry.0 >= MAX_FAILURES {
            entry.1 = now + LOCK_MS;
        }
    }
    fn clear(&self, key: &str) {
        self.0.lock().unwrap().remove(key);
    }
}

pub fn throttle_key(name: &str, client: &str) -> String {
    format!("{}|{client}", name.to_lowercase())
}

pub enum LoginError {
    Bad,
    CodeRequired,
    Locked(i64),
}

/// Checks the password (and the TOTP code when two-factor is on) and opens a
/// session. Returns the raw token; only its hash is stored. The slow password
/// hash runs without holding the database, so sync requests keep flowing.
pub fn login(
    db: &Mutex<Connection>,
    throttle: &Throttle,
    name: &str,
    client: &str,
    password: &str,
    code: Option<&str>,
) -> Result<(String, User), LoginError> {
    let key = throttle_key(name, client);
    if let Some(left) = throttle.locked_for(&key) {
        return Err(LoginError::Locked(left));
    }
    let row: Option<(i64, String, String, bool, Option<String>, i64)> = db
        .lock()
        .unwrap()
        .query_row(
            "SELECT id,name,password,admin,totp,totp_step FROM users WHERE name=?",
            params![name],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get::<_, i64>(3)? != 0, r.get(4)?, r.get(5)?)),
        )
        .optional()
        .ok()
        .flatten();
    // Hash even for unknown users so timing does not reveal them.
    let ok = match &row {
        Some((_, _, stored, _, _, _)) => verify_password(password, stored),
        None => {
            static DUMMY: std::sync::OnceLock<String> = std::sync::OnceLock::new();
            let _ = verify_password(password, DUMMY.get_or_init(|| hash_password("not a real password")));
            false
        }
    };
    let Some((id, real_name, _, admin, totp, last_step)) = row.filter(|_| ok) else {
        throttle.fail(&key);
        return Err(LoginError::Bad);
    };
    let db = db.lock().unwrap();
    if let Some(secret) = &totp {
        let step = match code {
            None | Some("") => return Err(LoginError::CodeRequired),
            Some(c) => totp_step(secret, c, now_ms() / 1000),
        };
        // A code works once: no replay within its 90-second window.
        let Some(step) = step.filter(|s| *s as i64 > last_step) else {
            throttle.fail(&key);
            return Err(LoginError::Bad);
        };
        db.execute("UPDATE users SET totp_step=? WHERE id=?", params![step as i64, id])
            .map_err(|_| LoginError::Bad)?;
    }
    throttle.clear(&key);
    let token = random_token();
    let now = now_ms();
    db.execute(
        "INSERT INTO sessions(token,user_id,created,seen) VALUES(?,?,?,?)",
        params![sha256_hex(token.as_bytes()), id, now, now],
    )
    .map_err(|_| LoginError::Bad)?;
    Ok((token, User { id, name: real_name, admin, totp: totp.is_some() }))
}

pub fn user_for_token(db: &Connection, token: &str) -> Option<User> {
    let hashed = sha256_hex(token.as_bytes());
    let now = now_ms();
    let user = db
        .query_row(
            "SELECT u.id,u.name,u.admin,u.totp IS NOT NULL,s.seen FROM sessions s
             JOIN users u ON u.id=s.user_id WHERE s.token=?",
            params![hashed],
            |r| {
                Ok((
                    User { id: r.get(0)?, name: r.get(1)?, admin: r.get::<_, i64>(2)? != 0, totp: r.get(3)? },
                    r.get::<_, i64>(4)?,
                ))
            },
        )
        .optional()
        .ok()
        .flatten();
    let (user, seen) = user?;
    if now - seen > SESSION_IDLE_MS {
        let _ = db.execute("DELETE FROM sessions WHERE token=?", params![hashed]);
        return None;
    }
    // Only touch the row about once an hour; sync calls are frequent.
    if now - seen > 60 * 60 * 1000 {
        let _ = db.execute("UPDATE sessions SET seen=? WHERE token=?", params![now, hashed]);
    }
    Some(user)
}

pub fn logout(db: &Connection, token: &str) {
    let _ = db.execute("DELETE FROM sessions WHERE token=?", params![sha256_hex(token.as_bytes())]);
}

pub fn change_own_password(db: &Connection, user: &User, old: &str, new: &str) -> Result<(), String> {
    let stored: String = db
        .query_row("SELECT password FROM users WHERE id=?", params![user.id], |r| r.get(0))
        .map_err(|e| e.to_string())?;
    if !verify_password(old, &stored) {
        return Err("The current password is wrong.".into());
    }
    set_password(db, &user.name, new)
}

fn random_token() -> String {
    let mut bytes = [0u8; 32];
    rand::thread_rng().fill_bytes(&mut bytes);
    data_encoding::BASE64URL_NOPAD.encode(&bytes)
}

// ── TOTP (RFC 6238: HMAC-SHA1, 30 s steps, 6 digits) ─────────────────────

pub fn new_totp_secret() -> String {
    let mut bytes = [0u8; 20];
    rand::thread_rng().fill_bytes(&mut bytes);
    data_encoding::BASE32_NOPAD.encode(&bytes)
}

pub fn totp_code(secret: &str, step: u64) -> Option<String> {
    let key = data_encoding::BASE32_NOPAD.decode(secret.as_bytes()).ok()?;
    let mut mac = Hmac::<sha1::Sha1>::new_from_slice(&key).ok()?;
    mac.update(&step.to_be_bytes());
    let digest = mac.finalize().into_bytes();
    let offset = (digest[19] & 0x0f) as usize;
    let value = u32::from_be_bytes([digest[offset] & 0x7f, digest[offset + 1], digest[offset + 2], digest[offset + 3]]);
    Some(format!("{:06}", value % 1_000_000))
}

/// The matching 30-second step: the current one or one on either side for
/// clock drift.
pub fn totp_step(secret: &str, code: &str, unix_seconds: i64) -> Option<u64> {
    let code = code.trim().replace(' ', "");
    let step = (unix_seconds / 30) as u64;
    [step.saturating_sub(1), step, step + 1]
        .into_iter()
        .find(|s| totp_code(secret, *s).is_some_and(|c| c == code))
}

pub fn totp_matches(secret: &str, code: &str, unix_seconds: i64) -> bool {
    totp_step(secret, code, unix_seconds).is_some()
}

pub fn begin_totp(db: &Connection, user: &User) -> rusqlite::Result<String> {
    let secret = new_totp_secret();
    db.execute("UPDATE users SET totp_pending=? WHERE id=?", params![secret, user.id])?;
    Ok(secret)
}

pub fn confirm_totp(db: &Connection, user: &User, code: &str) -> Result<(), String> {
    let pending: Option<String> = db
        .query_row("SELECT totp_pending FROM users WHERE id=?", params![user.id], |r| r.get(0))
        .map_err(|e| e.to_string())?;
    let secret = pending.ok_or("Start the two-factor setup first.")?;
    if !totp_matches(&secret, code, now_ms() / 1000) {
        return Err("The code is wrong. Check the time on your phone and try again.".into());
    }
    db.execute("UPDATE users SET totp=?, totp_pending=NULL, totp_step=0 WHERE id=?", params![secret, user.id])
        .map_err(|e| e.to_string())?;
    Ok(())
}

pub fn disable_totp(db: &Connection, user: &User, password: &str) -> Result<(), String> {
    let stored: String = db
        .query_row("SELECT password FROM users WHERE id=?", params![user.id], |r| r.get(0))
        .map_err(|e| e.to_string())?;
    if !verify_password(password, &stored) {
        return Err("The password is wrong.".into());
    }
    reset_totp(db, &user.name)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn totp_matches_rfc_6238_vector() {
        // RFC 6238 appendix B, SHA1 secret "12345678901234567890", T=59 → 94287082 (8 digits).
        let secret = data_encoding::BASE32_NOPAD.encode(b"12345678901234567890");
        assert_eq!(totp_code(&secret, 59 / 30).unwrap(), "287082");
        assert!(totp_matches(&secret, "287 082", 59));
        assert!(!totp_matches(&secret, "287083", 59));
    }

    #[test]
    fn lockout_after_five_failures() {
        let db = Mutex::new(crate::db::open_memory());
        create_user(&db.lock().unwrap(), "anna", "correct horse battery", false).unwrap();
        let t = Throttle::default();
        for _ in 0..5 {
            assert!(matches!(login(&db, &t, "anna", "1.2.3.4", "wrong password!", None), Err(LoginError::Bad)));
        }
        assert!(matches!(login(&db, &t, "anna", "1.2.3.4", "correct horse battery", None), Err(LoginError::Locked(_))));
        // The owner on another connection is not locked out.
        assert!(login(&db, &t, "anna", "5.6.7.8", "correct horse battery", None).is_ok());
    }

    #[test]
    fn login_requires_code_once_totp_is_on() {
        let db = Mutex::new(crate::db::open_memory());
        create_user(&db.lock().unwrap(), "ben", "correct horse battery", false).unwrap();
        let t = Throttle::default();
        let (token, user) = login(&db, &t, "ben", "ip", "correct horse battery", None).ok().unwrap();
        assert!(user_for_token(&db.lock().unwrap(), &token).is_some());
        let secret = begin_totp(&db.lock().unwrap(), &user).unwrap();
        let code = totp_code(&secret, (now_ms() / 1000 / 30) as u64).unwrap();
        confirm_totp(&db.lock().unwrap(), &user, &code).unwrap();
        assert!(matches!(login(&db, &t, "ben", "ip", "correct horse battery", None), Err(LoginError::CodeRequired)));
        assert!(login(&db, &t, "ben", "ip", "correct horse battery", Some(&code)).is_ok());
        // The same code a second time is refused.
        assert!(matches!(login(&db, &t, "ben", "ip", "correct horse battery", Some(&code)), Err(LoginError::Bad)));
    }

    #[test]
    fn short_passwords_are_refused() {
        let db = crate::db::open_memory();
        assert!(create_user(&db, "cara", "short", false).is_err());
    }
}
