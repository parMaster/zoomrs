#!/bin/sh
# Back up the zoomrs SQLite database as a gzipped snapshot and keep the latest $KEEP.
#
# Uses sqlite3's online backup, so it is safe while zoomrs is running: a plain
# file copy of a WAL-mode database can miss or tear recent writes.
#
# Settings can be overridden from the environment: DB, BACKUP_DIR, KEEP.
#
# cron job to run this script every day at 9am:
# 0 9 * * * sh $HOME/go/src/zoomrs/deploy/backup_db.sh
#
# Restore (with zoomrs stopped; stale -wal/-shm files must not be left behind):
#   rm -f /data/_db/main.db-wal /data/_db/main.db-shm
#   gunzip -c /data/_backups/zoomrs/main_<date>.db.gz > /data/_db/main.db

set -eu
umask 077

DB=${DB:-/data/_db/main.db}
BACKUP_DIR=${BACKUP_DIR:-/data/_backups/zoomrs}
KEEP=${KEEP:-10}

fail() {
	echo "backup_db: $*" >&2
	exit 1
}

case $KEEP in
'' | *[!0-9]* | 0*) fail "KEEP must be a positive number, got '$KEEP'" ;;
esac
[ -s "$DB" ] || fail "database $DB is missing or empty"

mkdir -p "$BACKUP_DIR"
tmp=$(mktemp -d "$BACKUP_DIR/.tmp.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM

# -init /dev/null: ignore ~/.sqliterc, which can change the output format
sqlite3 -batch -init /dev/null -cmd '.timeout 30000' "$DB" ".backup '$tmp/main.db'"

check=$(sqlite3 -batch -init /dev/null "$tmp/main.db" 'PRAGMA integrity_check;')
[ "$check" = ok ] || fail "integrity check failed: $check"

# Compress in the temp folder, then rename, so a partial file never looks like a backup
gzip "$tmp/main.db"
target="$BACKUP_DIR/main_$(date +%Y-%m-%d_%H-%M-%S).db.gz"
mv "$tmp/main.db.gz" "$target"

# Rotate only after a successful backup. Names sort by date, and only our own files match.
find "$BACKUP_DIR" -maxdepth 1 -type f -name 'main_????-??-??_??-??-??.db.gz' |
	sort -r | tail -n +"$((KEEP + 1))" |
	while IFS= read -r old; do rm -f -- "$old"; done

echo "Backed up $DB to $target"
