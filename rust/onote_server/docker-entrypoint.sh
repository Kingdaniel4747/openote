#!/bin/sh
# Bind-mounted folders are often created by Docker as root. Hand the two
# top-level folders to the service user, then drop root for good.
set -e
if [ "$(id -u)" = "0" ]; then
  for dir in "$ONOTE_DATA_DIR" "$ONOTE_BACKUP_DIR"; do
    mkdir -p "$dir"
    [ "$(stat -c %u "$dir")" = "10001" ] || chown 10001:10001 "$dir"
  done
  exec setpriv --reuid=10001 --regid=10001 --clear-groups "$@"
fi
exec "$@"
