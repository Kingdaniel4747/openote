//! Change feed and compare-and-swap writes. The server never merges content:
//! a device that loses a race fetches the newer version (and, when it has one,
//! the common ancestor from `versions`), merges locally and pushes again.

use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};

use crate::auth::sha256_hex;
use crate::db::now_ms;

/// How long superseded versions stay available as merge ancestors.
pub const VERSION_KEEP_MS: i64 = 60 * 24 * 60 * 60 * 1000;
pub const MAX_PAGE: usize = 1000;

#[derive(Debug, Serialize, Deserialize, Clone, PartialEq)]
pub struct Item {
    pub notebook: String,
    pub kind: String,
    pub id: String,
    pub rev: i64,
    pub hash: String,
    /// `None` = deleted.
    pub data: Option<String>,
}

#[derive(Debug, Deserialize)]
pub struct PushItem {
    pub notebook: String,
    pub kind: String,
    pub id: String,
    /// Hash the device last saw on the server; `None` for something new.
    pub base: Option<String>,
    /// `None` = delete.
    pub data: Option<String>,
}

#[derive(Debug, Serialize, PartialEq)]
#[serde(tag = "status", rename_all = "lowercase")]
pub enum PushResult {
    Ok { hash: String },
    Conflict { current: Option<Item> },
    Invalid { error: String },
}

pub const DELETED: &str = "deleted";

fn valid_id(s: &str) -> bool {
    (1..=128).contains(&s.len()) && s.chars().all(|c| c.is_ascii_alphanumeric() || "-_.".contains(c))
}

pub fn changes(db: &Connection, user: i64, since: i64, limit: usize) -> rusqlite::Result<(Vec<Item>, i64, bool)> {
    let limit = limit.clamp(1, MAX_PAGE);
    let mut st = db.prepare(
        "SELECT notebook,kind,id,rev,hash,data FROM items WHERE user_id=? AND rev>? ORDER BY rev LIMIT ?",
    )?;
    let items: Vec<Item> = st
        .query_map(params![user, since, limit as i64 + 1], |r| {
            Ok(Item { notebook: r.get(0)?, kind: r.get(1)?, id: r.get(2)?, rev: r.get(3)?, hash: r.get(4)?, data: r.get(5)? })
        })?
        .collect::<Result<_, _>>()?;
    let more = items.len() > limit;
    let items: Vec<Item> = items.into_iter().take(limit).collect();
    let rev = if more {
        items.last().map(|i| i.rev).unwrap_or(since)
    } else {
        db.query_row("SELECT rev FROM users WHERE id=?", params![user], |r| r.get(0))?
    };
    Ok((items, rev, more))
}

fn current(db: &Connection, user: i64, notebook: &str, kind: &str, id: &str) -> rusqlite::Result<Option<Item>> {
    db.query_row(
        "SELECT notebook,kind,id,rev,hash,data FROM items WHERE user_id=? AND notebook=? AND kind=? AND id=?",
        params![user, notebook, kind, id],
        |r| Ok(Item { notebook: r.get(0)?, kind: r.get(1)?, id: r.get(2)?, rev: r.get(3)?, hash: r.get(4)?, data: r.get(5)? }),
    )
    .optional()
}

/// Applies each item only if the device's base still matches the server.
pub fn push(db: &mut Connection, user: i64, items: Vec<PushItem>) -> rusqlite::Result<(Vec<PushResult>, i64)> {
    let tx = db.transaction()?;
    let mut rev: i64 = tx.query_row("SELECT rev FROM users WHERE id=?", params![user], |r| r.get(0))?;
    let mut results = Vec::with_capacity(items.len());
    let now = now_ms();
    for item in items {
        if !valid_id(&item.notebook) || !valid_id(&item.id) || !["notebook", "node", "page", "flashcard"].contains(&item.kind.as_str()) {
            results.push(PushResult::Invalid { error: "Bad notebook, kind or id.".into() });
            continue;
        }
        let existing = current(&tx, user, &item.notebook, &item.kind, &item.id)?;
        let server_hash = existing.as_ref().map(|e| e.hash.clone());
        // Something the server never had, or only has as a deletion, may be
        // written without a base.
        let base_ok = match (&server_hash, &item.base) {
            (None, _) => true,
            (Some(h), _) if h == DELETED && item.base.is_none() => true,
            (Some(h), Some(b)) => h == b,
            (Some(_), None) => false,
        };
        if !base_ok {
            results.push(PushResult::Conflict { current: existing });
            continue;
        }
        let hash = item.data.as_deref().map(|d| sha256_hex(d.as_bytes())).unwrap_or_else(|| DELETED.into());
        if server_hash.as_deref() == Some(hash.as_str()) {
            results.push(PushResult::Ok { hash });
            continue;
        }
        if let Some(old) = &existing {
            if let Some(data) = &old.data {
                tx.execute(
                    "INSERT OR IGNORE INTO versions(user_id,notebook,kind,id,hash,data,created) VALUES(?,?,?,?,?,?,?)",
                    params![user, old.notebook, old.kind, old.id, old.hash, data, now],
                )?;
            }
        }
        rev += 1;
        tx.execute(
            "INSERT INTO items(user_id,notebook,kind,id,rev,hash,data) VALUES(?,?,?,?,?,?,?)
             ON CONFLICT(user_id,notebook,kind,id) DO UPDATE SET rev=excluded.rev, hash=excluded.hash, data=excluded.data",
            params![user, item.notebook, item.kind, item.id, rev, hash, item.data],
        )?;
        results.push(PushResult::Ok { hash });
    }
    tx.execute("UPDATE users SET rev=? WHERE id=?", params![rev, user])?;
    tx.commit()?;
    Ok((results, rev))
}

/// A specific earlier (or the current) version, for three-way merges.
pub fn version(db: &Connection, user: i64, notebook: &str, kind: &str, id: &str, hash: &str) -> rusqlite::Result<Option<String>> {
    if let Some(cur) = current(db, user, notebook, kind, id)? {
        if cur.hash == hash {
            return Ok(cur.data);
        }
    }
    db.query_row(
        "SELECT data FROM versions WHERE user_id=? AND notebook=? AND kind=? AND id=? AND hash=?",
        params![user, notebook, kind, id, hash],
        |r| r.get(0),
    )
    .optional()
}

pub fn prune_versions(db: &Connection) -> rusqlite::Result<usize> {
    db.execute("DELETE FROM versions WHERE created<?", params![now_ms() - VERSION_KEEP_MS])
}

// ── Blobs: content-addressed files, per user ───────────────────────────────

pub fn valid_hash(h: &str) -> bool {
    h.len() == 64 && h.bytes().all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}

pub fn blob_path(data_dir: &Path, user: i64, hash: &str) -> PathBuf {
    data_dir.join("blobs").join(user.to_string()).join(&hash[..2]).join(hash)
}

pub fn missing_blobs(data_dir: &Path, user: i64, hashes: &[String]) -> Vec<String> {
    hashes
        .iter()
        .filter(|h| valid_hash(h) && !blob_path(data_dir, user, h).exists())
        .cloned()
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn setup() -> (Connection, i64) {
        let db = crate::db::open_memory();
        crate::auth::create_user(&db, "anna", "correct horse battery", false).unwrap();
        (db, 1)
    }

    fn put(nb: &str, id: &str, base: Option<&str>, data: Option<&str>) -> PushItem {
        PushItem { notebook: nb.into(), kind: "page".into(), id: id.into(), base: base.map(Into::into), data: data.map(Into::into) }
    }

    #[test]
    fn push_then_feed_returns_change() {
        let (mut db, u) = setup();
        let (res, rev) = push(&mut db, u, vec![put("nb1", "p1", None, Some("{\"a\":1}"))]).unwrap();
        assert!(matches!(res[0], PushResult::Ok { .. }));
        assert_eq!(rev, 1);
        let (items, at, more) = changes(&db, u, 0, 100).unwrap();
        assert_eq!((items.len(), at, more), (1, 1, false));
        assert_eq!(items[0].data.as_deref(), Some("{\"a\":1}"));
        assert!(changes(&db, u, 1, 100).unwrap().0.is_empty());
    }

    #[test]
    fn stale_base_is_a_conflict_and_keeps_ancestor() {
        let (mut db, u) = setup();
        push(&mut db, u, vec![put("nb1", "p1", None, Some("v1"))]).unwrap();
        let h1 = sha256_hex(b"v1");
        push(&mut db, u, vec![put("nb1", "p1", Some(&h1), Some("v2"))]).unwrap();
        // A second device still based on v1 must not overwrite v2.
        let (res, _) = push(&mut db, u, vec![put("nb1", "p1", Some(&h1), Some("v3"))]).unwrap();
        match &res[0] {
            PushResult::Conflict { current: Some(c) } => assert_eq!(c.data.as_deref(), Some("v2")),
            other => panic!("{other:?}"),
        }
        assert_eq!(version(&db, u, "nb1", "page", "p1", &h1).unwrap().as_deref(), Some("v1"));
    }

    #[test]
    fn deletion_is_fed_and_can_be_recreated() {
        let (mut db, u) = setup();
        push(&mut db, u, vec![put("nb1", "p1", None, Some("v1"))]).unwrap();
        let h1 = sha256_hex(b"v1");
        push(&mut db, u, vec![put("nb1", "p1", Some(&h1), None)]).unwrap();
        let (items, _, _) = changes(&db, u, 1, 100).unwrap();
        assert_eq!((items[0].hash.as_str(), items[0].data.is_none()), (DELETED, true));
        let (res, _) = push(&mut db, u, vec![put("nb1", "p1", None, Some("v9"))]).unwrap();
        assert!(matches!(res[0], PushResult::Ok { .. }));
    }

    #[test]
    fn feed_pages_without_skipping() {
        let (mut db, u) = setup();
        let items = (0..5).map(|i| put("nb1", &format!("p{i}"), None, Some("x"))).collect();
        push(&mut db, u, items).unwrap();
        let (a, rev, more) = changes(&db, u, 0, 2).unwrap();
        assert_eq!((a.len(), rev, more), (2, 2, true));
        let (b, rev, more) = changes(&db, u, rev, 10).unwrap();
        assert_eq!((b.len(), rev, more), (3, 5, false));
    }

    #[test]
    fn users_do_not_see_each_other() {
        let (mut db, u) = setup();
        crate::auth::create_user(&db, "ben", "correct horse battery", false).unwrap();
        push(&mut db, u, vec![put("nb1", "p1", None, Some("secret"))]).unwrap();
        assert!(changes(&db, 2, 0, 100).unwrap().0.is_empty());
    }

    #[test]
    fn flashcard_items_sync_like_pages_and_unknown_kinds_are_rejected() {
        let (mut db, u) = setup();
        let card = |kind: &str| PushItem { notebook: "nb1".into(), kind: kind.into(), id: "c1".into(), base: None, data: Some("{}".into()) };
        let (res, _) = push(&mut db, u, vec![card("flashcard"), card("flashcards")]).unwrap();
        assert!(matches!(res[0], PushResult::Ok { .. }));
        assert!(matches!(res[1], PushResult::Invalid { .. }));
        let (items, _, _) = changes(&db, u, 0, 100).unwrap();
        assert_eq!(items[0].kind, "flashcard");
    }

    #[test]
    fn rejects_path_like_ids() {
        let (mut db, u) = setup();
        let (res, _) = push(&mut db, u, vec![put("../x", "p1", None, Some("v"))]).unwrap();
        assert!(matches!(res[0], PushResult::Invalid { .. }));
        assert!(!valid_hash("../../etc/passwd"));
    }
}
