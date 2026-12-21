//! The server's single SQLite database. Lives on the fast data volume; blob
//! bytes live beside it as files (`blobs/<user>/<hash>`).

use rusqlite::Connection;
use std::path::Path;

pub const DB_FILE: &str = "openote.db";

pub fn open(dir: &Path) -> rusqlite::Result<Connection> {
    init(Connection::open(dir.join(DB_FILE))?)
}

#[cfg(test)]
pub fn open_memory() -> Connection {
    init(Connection::open_in_memory().unwrap()).unwrap()
}

fn init(db: Connection) -> rusqlite::Result<Connection> {
    db.busy_timeout(std::time::Duration::from_secs(10))?;
    db.execute_batch(
        "PRAGMA journal_mode=WAL;
         PRAGMA synchronous=NORMAL;
         PRAGMA foreign_keys=ON;
         CREATE TABLE IF NOT EXISTS users (
           id INTEGER PRIMARY KEY,
           name TEXT NOT NULL UNIQUE COLLATE NOCASE,
           password TEXT NOT NULL,
           admin INTEGER NOT NULL DEFAULT 0,
           totp TEXT,
           totp_pending TEXT,
           totp_step INTEGER NOT NULL DEFAULT 0,
           rev INTEGER NOT NULL DEFAULT 0,
           created INTEGER NOT NULL);
         CREATE TABLE IF NOT EXISTS sessions (
           token TEXT PRIMARY KEY,
           user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
           created INTEGER NOT NULL,
           seen INTEGER NOT NULL);
         -- The current state of every synced thing: one notebook record, one
         -- row per tree node and one per page. `rev` is the owner's change
         -- counter at the moment of the last write; a deleted item keeps its
         -- row (data NULL) so other devices learn about the deletion.
         CREATE TABLE IF NOT EXISTS items (
           user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
           notebook TEXT NOT NULL,
           kind TEXT NOT NULL CHECK (kind IN ('notebook','node','page','flashcard')),
           id TEXT NOT NULL,
           rev INTEGER NOT NULL,
           hash TEXT NOT NULL,
           data TEXT,
           PRIMARY KEY (user_id, notebook, kind, id));
         CREATE INDEX IF NOT EXISTS idx_items_rev ON items(user_id, rev);
         -- Earlier versions, so a device can fetch the common ancestor for a
         -- three-way merge. Pruned by age, never the current one.
         CREATE TABLE IF NOT EXISTS versions (
           user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
           notebook TEXT NOT NULL,
           kind TEXT NOT NULL,
           id TEXT NOT NULL,
           hash TEXT NOT NULL,
           data TEXT NOT NULL,
           created INTEGER NOT NULL,
           PRIMARY KEY (user_id, notebook, kind, id, hash));",
    )?;
    allow_flashcards(&db)?;
    Ok(db)
}

/// Databases made before flashcards synced have a narrower `kind` check on
/// `items`; SQLite cannot alter it, so the table is rebuilt once.
fn allow_flashcards(db: &Connection) -> rusqlite::Result<()> {
    let sql: String = db.query_row("SELECT sql FROM sqlite_master WHERE type='table' AND name='items'", [], |r| r.get(0))?;
    if sql.contains("'flashcard'") {
        return Ok(());
    }
    db.execute_batch(
        "BEGIN;
         DROP INDEX IF EXISTS idx_items_rev;
         ALTER TABLE items RENAME TO items_old;
         CREATE TABLE items (
           user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
           notebook TEXT NOT NULL,
           kind TEXT NOT NULL CHECK (kind IN ('notebook','node','page','flashcard')),
           id TEXT NOT NULL,
           rev INTEGER NOT NULL,
           hash TEXT NOT NULL,
           data TEXT,
           PRIMARY KEY (user_id, notebook, kind, id));
         INSERT INTO items SELECT user_id,notebook,kind,id,rev,hash,data FROM items_old;
         DROP TABLE items_old;
         CREATE INDEX idx_items_rev ON items(user_id, rev);
         COMMIT;",
    )
}

pub fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_old_items_table_is_rebuilt_and_keeps_its_rows() {
        let db = Connection::open_in_memory().unwrap();
        db.execute_batch(
            "PRAGMA foreign_keys=ON; CREATE TABLE users (id INTEGER PRIMARY KEY); INSERT INTO users VALUES (1);
             CREATE TABLE items (
               user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
               notebook TEXT NOT NULL,
               kind TEXT NOT NULL CHECK (kind IN ('notebook','node','page')),
               id TEXT NOT NULL, rev INTEGER NOT NULL, hash TEXT NOT NULL, data TEXT,
               PRIMARY KEY (user_id, notebook, kind, id));
             CREATE INDEX idx_items_rev ON items(user_id, rev);
             INSERT INTO items VALUES (1,'nb','page','p1',1,'h','{}');",
        )
        .unwrap();
        allow_flashcards(&db).unwrap();
        db.execute("INSERT INTO items VALUES (1,'nb','flashcard','c1',2,'h','{}')", []).unwrap();
        let n: i64 = db.query_row("SELECT COUNT(*) FROM items", [], |r| r.get(0)).unwrap();
        assert_eq!(n, 2);
        allow_flashcards(&db).unwrap(); // second run changes nothing
    }
}
