//! Backups onto the second volume (e.g. an external HDD).
//!
//! Layout under the backup directory:
//! * `db/openote-YYYYMMDD-HHMMSS.db` — a consistent SQLite snapshot
//!   (`VACUUM INTO`), the newest `keep` are kept;
//! * `blobs/<user>/<xx>/<hash>` — file bytes. Blobs never change, so each run
//!   copies only the ones that are new.

use rusqlite::Connection;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use crate::db::DB_FILE;

pub struct BackupReport {
    pub file: PathBuf,
    pub new_blobs: usize,
    pub removed_snapshots: usize,
}

pub fn run(db: &Connection, data_dir: &Path, backup_dir: &Path, keep: usize) -> io::Result<BackupReport> {
    let file = snapshot(db, backup_dir)?;
    let (new_blobs, removed_snapshots) = finish(data_dir, backup_dir, keep)?;
    Ok(BackupReport { file, new_blobs, removed_snapshots })
}

/// The part that needs the database: a consistent copy of it.
pub fn snapshot(db: &Connection, backup_dir: &Path) -> io::Result<PathBuf> {
    let snapshots = backup_dir.join("db");
    fs::create_dir_all(&snapshots)?;
    let stamp = chrono::Local::now().format("%Y%m%d-%H%M%S").to_string();
    let file = snapshots.join(format!("openote-{stamp}.db"));
    let partial = snapshots.join(format!(".openote-{stamp}.db.partial"));
    let _ = fs::remove_file(&partial);
    db.execute("VACUUM INTO ?", [partial.to_string_lossy()])
        .map_err(|e| io::Error::other(e.to_string()))?;
    fs::rename(&partial, &file)?;
    Ok(file)
}

/// The slow part, without the database: copy new files, drop old snapshots.
pub fn finish(data_dir: &Path, backup_dir: &Path, keep: usize) -> io::Result<(usize, usize)> {
    let new_blobs = copy_missing(&data_dir.join("blobs"), &backup_dir.join("blobs"))?;
    let mut all = list(backup_dir)?;
    let mut removed = 0;
    while all.len() > keep.max(1) {
        fs::remove_file(all.remove(0))?;
        removed += 1;
    }
    Ok((new_blobs, removed))
}

/// Snapshot files, oldest first.
pub fn list(backup_dir: &Path) -> io::Result<Vec<PathBuf>> {
    let dir = backup_dir.join("db");
    if !dir.exists() {
        return Ok(vec![]);
    }
    let mut files: Vec<PathBuf> = fs::read_dir(dir)?
        .filter_map(|e| e.ok().map(|e| e.path()))
        .filter(|p| {
            p.file_name()
                .and_then(|n| n.to_str())
                .is_some_and(|n| n.starts_with("openote-") && n.ends_with(".db"))
        })
        .collect();
    files.sort();
    Ok(files)
}

/// Copies every file under `from` that `to` does not have yet. Writes to a
/// temporary name first so an interrupted copy never looks complete.
fn copy_missing(from: &Path, to: &Path) -> io::Result<usize> {
    if !from.exists() {
        return Ok(0);
    }
    let mut copied = 0;
    let mut stack = vec![from.to_path_buf()];
    while let Some(dir) = stack.pop() {
        for entry in fs::read_dir(&dir)? {
            let entry = entry?;
            let path = entry.path();
            if entry.file_type()?.is_dir() {
                stack.push(path);
                continue;
            }
            let rel = path.strip_prefix(from).map_err(io::Error::other)?;
            let target = to.join(rel);
            if target.exists() || rel.to_string_lossy().ends_with(".partial") {
                continue;
            }
            fs::create_dir_all(target.parent().unwrap())?;
            let tmp = target.with_extension("partial");
            fs::copy(&path, &tmp)?;
            fs::rename(&tmp, &target)?;
            copied += 1;
        }
    }
    Ok(copied)
}

/// Puts a snapshot back as the live database and restores missing blobs.
/// The server must not be running. The replaced database is kept beside it.
pub fn restore(data_dir: &Path, backup_dir: &Path, which: &str) -> io::Result<PathBuf> {
    let all = list(backup_dir)?;
    let source = if which == "latest" {
        all.last().cloned()
    } else {
        all.iter().find(|p| p.file_name().is_some_and(|n| n.to_string_lossy() == which)).cloned()
    }
    .ok_or_else(|| io::Error::new(io::ErrorKind::NotFound, format!("No backup named {which}.")))?;

    // Verify the snapshot opens before touching the live data.
    Connection::open(&source)
        .and_then(|c| c.query_row("PRAGMA integrity_check", [], |r| r.get::<_, String>(0)))
        .map_err(|e| io::Error::other(e.to_string()))
        .and_then(|ok| if ok == "ok" { Ok(()) } else { Err(io::Error::other(ok)) })?;

    fs::create_dir_all(data_dir)?;
    let live = data_dir.join(DB_FILE);
    if live.exists() {
        let stamp = chrono::Local::now().format("%Y%m%d-%H%M%S");
        fs::rename(&live, data_dir.join(format!("{DB_FILE}.before-restore-{stamp}")))?;
    }
    for suffix in ["-wal", "-shm"] {
        let _ = fs::remove_file(data_dir.join(format!("{DB_FILE}{suffix}")));
    }
    fs::copy(&source, &live)?;
    copy_missing(&backup_dir.join("blobs"), &data_dir.join("blobs"))?;
    Ok(source)
}

/// Milliseconds until the next local `HH:MM`.
pub fn ms_until(time: (u32, u32)) -> u64 {
    use chrono::{Duration, Local, NaiveTime};
    let now = Local::now();
    let at = NaiveTime::from_hms_opt(time.0, time.1, 0).unwrap_or_default();
    let mut next = now.date_naive().and_time(at);
    if next <= now.naive_local() {
        next += Duration::days(1);
    }
    (next - now.naive_local()).num_milliseconds().max(1000) as u64
}

pub fn parse_time(s: &str) -> Option<(u32, u32)> {
    let (h, m) = s.trim().split_once(':')?;
    let (h, m) = (h.parse().ok()?, m.parse().ok()?);
    (h < 24 && m < 60).then_some((h, m))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("onote-server-test-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn backup_keeps_newest_and_copies_blobs_once_then_restores() {
        let data = temp("data");
        let backups = temp("backups");
        let db = crate::db::open(&data).unwrap();
        crate::auth::create_user(&db, "anna", "correct horse battery", true).unwrap();
        let blob = data.join("blobs/1/ab/abcd");
        fs::create_dir_all(blob.parent().unwrap()).unwrap();
        fs::write(&blob, b"bytes").unwrap();

        let first = run(&db, &data, &backups, 2).unwrap();
        assert_eq!(first.new_blobs, 1);
        std::thread::sleep(std::time::Duration::from_millis(1100));
        assert_eq!(run(&db, &data, &backups, 2).unwrap().new_blobs, 0);
        std::thread::sleep(std::time::Duration::from_millis(1100));
        let third = run(&db, &data, &backups, 2).unwrap();
        assert_eq!(third.removed_snapshots, 1);
        assert_eq!(list(&backups).unwrap().len(), 2);
        drop(db);

        // Lose the whole data volume, then restore.
        fs::remove_dir_all(&data).unwrap();
        restore(&data, &backups, "latest").unwrap();
        let db = crate::db::open(&data).unwrap();
        assert_eq!(crate::auth::list_users(&db).unwrap()[0].name, "anna");
        assert_eq!(fs::read(data.join("blobs/1/ab/abcd")).unwrap(), b"bytes");
    }

    #[test]
    fn parses_backup_time() {
        assert_eq!(parse_time("03:30"), Some((3, 30)));
        assert_eq!(parse_time("24:00"), None);
    }
}
