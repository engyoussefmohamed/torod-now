#!/usr/bin/env bash
# One folder a day with the database and the photos. The last 14 are kept.
# Set BACKUP_REMOTE to an rclone place to copy each one off this server. Photos include
# identity papers, so use an encrypted one ("crypt" in rclone).
set -euo pipefail
umask 077
cnf=${MYSQL_CNF:-/etc/torod/mysql.cnf}
db=${DB_NAME:-torod}
uploads=${UPLOAD_DIR:-/var/lib/torod/uploads}
to=${BACKUP_DIR:-/var/backups/torod}
name=$(date -u +%Y%m%d-%H%M%S)
work=$to/.unfinished-$name
trap 'rm -rf "$work"' EXIT
mkdir -p "$work"

# The database first: a photo added meanwhile is only extra.
mysqldump --defaults-extra-file="$cnf" --single-transaction --no-tablespaces --triggers --set-gtid-purged=OFF "$db" \
    | gzip > "$work/database.sql.gz"
gzip -dc "$work/database.sql.gz" | tail -n 1 | grep -q '^-- Dump completed' || { echo "the database copy is cut short"; exit 1; }
tar -czf "$work/uploads.tar.gz" -C "$uploads" .
(cd "$work" && sha256sum database.sql.gz uploads.tar.gz > SHA256SUMS)
mv "$work" "$to/$name"

if [[ -n ${BACKUP_REMOTE:-} ]]; then rclone copy "$to/$name" "$BACKUP_REMOTE/$name"; fi
ls -1d "$to"/2* | sort -r | tail -n +15 | xargs -r rm -rf
echo "saved $to/$name"
