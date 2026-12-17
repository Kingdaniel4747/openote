//! Openote sync server: accounts, page-level sync, file storage and backups.
//!
//! `onote-server`                 serve (default)
//! `onote-server backup`          make a backup now
//! `onote-server restore [NAME]`  put a backup back (server stopped; default: latest)
//! `onote-server user list|add NAME [--admin]|passwd NAME|delete NAME|reset-2fa NAME`

mod api;
mod auth;
mod backup;
mod db;
mod sync;
mod web;

use std::path::PathBuf;
use std::process::ExitCode;

#[derive(Clone)]
pub struct Config {
    pub data_dir: PathBuf,
    pub backup_dir: PathBuf,
    pub port: u16,
    pub backup_time: Option<(u32, u32)>,
    pub backup_keep: usize,
    pub max_upload_mb: u64,
    /// The browser app (Flutter web build), served at `/`. None: API only.
    pub web_dir: Option<PathBuf>,
}

impl Config {
    fn from_env() -> Result<Self, String> {
        let var = |k: &str, d: &str| std::env::var(k).unwrap_or_else(|_| d.to_string());
        let backup_time = match var("ONOTE_BACKUP_TIME", "03:00").as_str() {
            "off" | "" => None,
            t => Some(backup::parse_time(t).ok_or("ONOTE_BACKUP_TIME must look like 03:00 or be off.")?),
        };
        Ok(Config {
            data_dir: var("ONOTE_DATA_DIR", "/data").into(),
            backup_dir: var("ONOTE_BACKUP_DIR", "/backups").into(),
            port: var("PORT", "8080").parse().map_err(|_| "PORT must be a number.")?,
            backup_time,
            backup_keep: var("ONOTE_BACKUP_KEEP", "14").parse().map_err(|_| "ONOTE_BACKUP_KEEP must be a number.")?,
            max_upload_mb: var("ONOTE_MAX_UPLOAD_MB", "2048").parse().map_err(|_| "ONOTE_MAX_UPLOAD_MB must be a number.")?,
            web_dir: Some(PathBuf::from(var("ONOTE_WEB_DIR", "/app/web"))).filter(|d| d.join("index.html").is_file()),
        })
    }
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let result = Config::from_env().and_then(|cfg| run(cfg, &args));
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("{e}");
            ExitCode::FAILURE
        }
    }
}

fn run(cfg: Config, args: &[String]) -> Result<(), String> {
    let arg = |i: usize| args.get(i).map(String::as_str);
    std::fs::create_dir_all(&cfg.data_dir).map_err(|e| format!("Data directory: {e}"))?;
    match (arg(0), arg(1)) {
        (None | Some("serve"), _) => serve(cfg),
        (Some("backup"), _) => {
            let db = db::open(&cfg.data_dir).map_err(|e| e.to_string())?;
            let r = backup::run(&db, &cfg.data_dir, &cfg.backup_dir, cfg.backup_keep).map_err(|e| e.to_string())?;
            println!("Backup written: {} ({} new files, {} old backups removed)", r.file.display(), r.new_blobs, r.removed_snapshots);
            Ok(())
        }
        (Some("restore"), which) => {
            let src = backup::restore(&cfg.data_dir, &cfg.backup_dir, which.unwrap_or("latest")).map_err(|e| e.to_string())?;
            println!("Restored {}. Start the server again.", src.display());
            Ok(())
        }
        (Some("user"), sub) => user_cli(&cfg, sub, arg(2), args.iter().any(|a| a == "--admin")),
        _ => Err("Unknown command. Use: serve | backup | restore [NAME] | user …".into()),
    }
}

fn read_new_password() -> Result<String, String> {
    let a = rpassword::prompt_password("New password: ").map_err(|e| e.to_string())?;
    let b = rpassword::prompt_password("Repeat: ").map_err(|e| e.to_string())?;
    if a != b {
        return Err("The passwords differ.".into());
    }
    Ok(a)
}

fn user_cli(cfg: &Config, sub: Option<&str>, name: Option<&str>, admin: bool) -> Result<(), String> {
    let db = db::open(&cfg.data_dir).map_err(|e| e.to_string())?;
    let need = || name.ok_or("Give the user name.".to_string());
    match sub {
        Some("list") => {
            for u in auth::list_users(&db).map_err(|e| e.to_string())? {
                println!("{}{}{}", u.name, if u.admin { "  (admin)" } else { "" }, if u.totp { "  2FA" } else { "" });
            }
            Ok(())
        }
        Some("add") => {
            let name = need()?;
            auth::create_user(&db, name, &read_new_password()?, admin)?;
            println!("User {name} created.");
            Ok(())
        }
        Some("passwd") => {
            let name = need()?;
            auth::set_password(&db, name, &read_new_password()?)?;
            println!("Password changed; {name} is signed out everywhere.");
            Ok(())
        }
        Some("delete") => {
            let name = need()?;
            let id = auth::delete_user(&db, name)?;
            let _ = std::fs::remove_dir_all(cfg.data_dir.join("blobs").join(id.to_string()));
            println!("User {name} and their data deleted.");
            Ok(())
        }
        Some("reset-2fa") => {
            let name = need()?;
            auth::reset_totp(&db, name)?;
            println!("Two-factor sign-in turned off for {name}.");
            Ok(())
        }
        _ => Err("Use: user list | add NAME [--admin] | passwd NAME | delete NAME | reset-2fa NAME".into()),
    }
}

/// Creates the admin account from ONOTE_ADMIN_USER / ONOTE_ADMIN_PASSWORD on
/// first start. An existing account is never changed from the environment.
fn bootstrap_admin(db: &rusqlite::Connection) -> Result<(), String> {
    let name = std::env::var("ONOTE_ADMIN_USER").unwrap_or_default();
    let users = auth::list_users(db).map_err(|e| e.to_string())?;
    if name.is_empty() {
        return if users.is_empty() {
            Err("No accounts yet: set ONOTE_ADMIN_USER and ONOTE_ADMIN_PASSWORD in .env.".into())
        } else {
            Ok(())
        };
    }
    if users.iter().any(|u| u.name.eq_ignore_ascii_case(&name)) {
        return Ok(());
    }
    let password = std::env::var("ONOTE_ADMIN_PASSWORD").unwrap_or_default();
    auth::create_user(db, &name, &password, true).map_err(|e| format!("Admin account: {e}"))?;
    println!("Admin account {name} created.");
    Ok(())
}

fn serve(cfg: Config) -> Result<(), String> {
    let db = db::open(&cfg.data_dir).map_err(|e| format!("Database: {e}"))?;
    bootstrap_admin(&db)?;
    let runtime = tokio::runtime::Runtime::new().map_err(|e| e.to_string())?;
    runtime.block_on(api::serve(cfg, db))
}
