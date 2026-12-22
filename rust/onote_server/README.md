# Openote sync server

An optional, self-hosted server for Openote. It keeps your notebooks in step
across computers and backs them up every night onto a second disk. Openote works
fully without it.

- **Page by page.** Only pages that changed are sent, and files (PDFs, images)
  are sent once, identified by their SHA-256 hash.
- **No lost writing.** When two computers change the same page, the app merges
  it block by block. If one device deletes a block and the other leaves it
  alone, the block stays deleted. If one device deletes a block and the other
  edits it, the edit wins.
- **Accounts.** The admin account comes from `.env`, and the admin adds
  everyone else. Passwords need at least 12 characters and are stored as
  Argon2 hashes. Five wrong attempts lock the name for 15 minutes.
  Two-factor sign-in (TOTP) is optional.
- **Backups on a second disk.** Every night (03:00 by default) the server
  writes a consistent copy of its database and copies new files to the backup
  folder. Point that folder at an external HDD: the server itself keeps
  running on the fast disk.
- **Read in the browser.** The server also serves Openote itself: open
  `https://your-domain` on any phone or computer, sign in, and read your
  notebooks. Notebook pages are read-only there; flashcards can be studied and
  edited.
  Pictures and PDFs load when a page shows them. On a phone, "Add to home
  screen" installs it like an app.
- **Light.** One small binary with SQLite. Between requests it does nothing.

## Setup

1. Copy `compose.yaml` and `.env.example` into a folder on the server and
   rename `.env.example` to `.env`.
2. In `.env`, set the admin name and a long password. Point
   `OPENOTE_BACKUP_DIR` at your external disk, e.g. `/mnt/hdd/openote-backups`.
3. Start the server: `docker compose up -d`
4. Put it behind your reverse proxy (e.g. Nginx Proxy Manager) with HTTPS on
   your own domain. Do not expose plain HTTP to the internet. If large PDFs
   fail to upload with error 413, raise the proxy's upload limit, e.g. in
   Nginx Proxy Manager add `client_max_body_size 2g;` under "Advanced".
5. In Openote, open **Settings → Sync server**, enter `https://your-domain`
   and sign in. The first sync uploads every notebook, which can take a while.

**Try it first:** before you sign in with your real notes, test the server
with a throwaway workspace (a second Windows user, or a copy of the folder).

**The image** is published with every Openote release, as `:latest` and as
`:X.Y.Z` (the same version as the apps), and when the "Sync server" workflow
is started by hand with "Publish" ticked. To update: `docker compose pull`,
then `docker compose up -d`. To stay on one version, set
`OPENOTE_IMAGE=ghcr.io/kingdaniel4747/openote-server:0.8.130` (for example)
in `.env`. Or build it yourself:
`docker build -t openote-server rust/onote_server` and set
`OPENOTE_IMAGE=openote-server` in `.env`.

**Switching from Nextcloud (or another file-sync folder):** sign in on one
computer and wait until the cloud icon shows "Everything synced". Then sign in
on the other computers. A notebook that already exists on both is merged, not
duplicated. Only after that, remove the Openote folder from the Nextcloud
client, so the two never sync the same files.

## Two disks

| Folder in the container | `.env` | Holds | Put it on |
|---|---|---|---|
| `/data` | `OPENOTE_DATA_DIR` | database and files | fast disk (SSD) |
| `/backups` | `OPENOTE_BACKUP_DIR` | `db/openote-<date>.db` snapshots, `blobs/` | second disk (HDD) |

The newest `ONOTE_BACKUP_KEEP` snapshots (default 14) are kept. Files never
change once written, so each backup only copies the new ones.

Make a backup now:

```sh
docker compose exec -u 10001 openote-server onote-server backup
```

Admins can also trigger one with `POST /api/v1/admin/backup`.

## Restore after a broken SSD

```sh
docker compose stop openote-server
docker compose run --rm openote-server onote-server restore          # newest
docker compose run --rm openote-server onote-server restore openote-20270101-030000.db
docker compose start openote-server
```

The restore checks the snapshot before using it and keeps the database it
replaces as `openote.db.before-restore-<date>`.

## Users

The admin manages users in the browser view: open `https://your-domain`, sign
in as admin, then **Settings → Sync server**. The apps only point there. Or
from the command line:

```sh
docker compose exec -u 10001 openote-server onote-server user list
docker compose exec -it -u 10001 openote-server onote-server user add anna
docker compose exec -it -u 10001 openote-server onote-server user passwd anna
docker compose exec -u 10001 openote-server onote-server user reset-2fa anna
docker compose exec -u 10001 openote-server onote-server user delete anna
```

Run these as user `10001` (as shown) so new files belong to the server.

## What is synced

Notebooks (name, recycle bin), sections, pages and everything on them,
including handwriting, images, PDFs and attachments. Flashcards sync too: decks,
study rounds and flows.

The app only signs in over `https://` (plain `http://` is allowed for
`localhost` only), so passwords never cross the network unencrypted.

Backed-up files are never deleted from the backup disk, also not after a user
is deleted. Remove `backups/blobs/<user id>` by hand if you need the space.

Not synced yet: videos (they stay files next to their notebook), reminders and
app settings. A notebook deleted on one computer goes to the recycle bin on
the others and is never erased there.

## Settings (`.env`)

| Variable | Default | |
|---|---|---|
| `ONOTE_ADMIN_USER`, `ONOTE_ADMIN_PASSWORD` | – | Admin account, created on the first start only |
| `ONOTE_BACKUP_TIME` | `03:00` | Daily backup (local time), `off` to disable |
| `ONOTE_BACKUP_KEEP` | `14` | Snapshots to keep |
| `ONOTE_MAX_UPLOAD_MB` | `2048` | Largest single file |
| `OPENOTE_TIMEZONE` | `Europe/Berlin` | For the backup time |
| `ONOTE_WEB_DIR` | `/app/web` | Browser view; the API alone if the folder has no `index.html` |

## Development

```sh
cargo test
ONOTE_DATA_DIR=./data ONOTE_BACKUP_DIR=./backups PORT=8080 \
ONOTE_ADMIN_USER=admin ONOTE_ADMIN_PASSWORD='a long password' cargo run
```

`app/test/sync_server_e2e_test.dart` runs the app's sync client against a
`cargo build` of this server.
