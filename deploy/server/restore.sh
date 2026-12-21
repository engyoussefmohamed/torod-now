#!/usr/bin/env bash
# Puts a backup into an EMPTY database and an EMPTY photos folder. It never writes over anything.
#   bash restore.sh /var/backups/torod/20270101-030000 torod_check /tmp/check-uploads     a rehearsal
set -euo pipefail
[[ $# -eq 3 ]] || { echo "usage: bash restore.sh <backup folder> <database> <photos folder>"; exit 1; }
from=$1 db=$2 uploads=$3
cnf=${MYSQL_CNF:-/etc/torod/mysql.cnf}
[[ $db =~ ^[a-z0-9_]+$ ]] || { echo "bad database name"; exit 1; }
sql() { mysql --defaults-extra-file="$cnf" -N "$@"; }

(cd "$from" && sha256sum -c SHA256SUMS)
tables=$(sql -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = '$db'")
[[ $tables -eq 0 ]] || { echo "$db is not empty"; exit 1; }
mkdir -p "$uploads"
[[ -z $(ls -A "$uploads") ]] || { echo "$uploads is not empty"; exit 1; }

sql -e "CREATE DATABASE IF NOT EXISTS $db CHARACTER SET utf8mb4"
gzip -dc "$from/database.sql.gz" | sql "$db"
tar -xzf "$from/uploads.tar.gz" -C "$uploads"

echo "users, shipments, ledger entries:"
sql "$db" -e "SELECT (SELECT COUNT(*) FROM users), (SELECT COUNT(*) FROM shipments), (SELECT COUNT(*) FROM ledger_entries)"
sum=$(sql "$db" -e "SELECT COALESCE(SUM(amount), 0) FROM ledger_entries")
[[ $sum -eq 0 ]] || { echo "the ledger does not add up: $sum"; exit 1; }
missing=0
for id in $(sql "$db" -e "SELECT id FROM files" | tr -d '\r'); do
    [[ -e $uploads/$id ]] || { echo "missing photo $id"; missing=$((missing + 1)); }
done
echo "the ledger adds up, and $missing photos are missing"
[[ $missing -eq 0 ]]
