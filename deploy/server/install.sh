#!/usr/bin/env bash
# First installation on a new Ubuntu 24.04 server. Run as root, from the folder torod.tar.gz was unpacked in:
#   bash files/install.sh api.example.com admin.example.com
set -euo pipefail
[[ $EUID -eq 0 && $# -eq 2 ]] || { echo "usage, as root: bash files/install.sh <api domain> <admin domain>"; exit 1; }
api=$1 admin=$2
here=$(cd "$(dirname "$0")/.." && pwd)
[[ ! -e /etc/torod/torod.env ]] || { echo "already installed: use update.sh"; exit 1; }

apt-get update
apt-get install -y mysql-server caddy ufw openssl

id torod &>/dev/null || useradd --system --home /var/lib/torod --shell /usr/sbin/nologin torod
install -d -m 750 -o torod -g torod /var/lib/torod /var/lib/torod/uploads
install -d -m 700 /etc/torod /var/backups/torod
install -d /opt/torod

# The ledger's triggers are made by a user who isn't root, which MySQL refuses without this.
cat > /etc/mysql/mysql.conf.d/torod.cnf <<'CNF'
[mysqld]
bind-address = 127.0.0.1
mysqlx-bind-address = 127.0.0.1
log_bin_trust_function_creators = 1
CNF
systemctl restart mysql

password=$(openssl rand -hex 24)
mysql <<SQL
CREATE DATABASE torod CHARACTER SET utf8mb4;
CREATE USER 'torod'@'localhost' IDENTIFIED BY '$password';
GRANT ALL ON torod.* TO 'torod'@'localhost';
SQL
umask 077
cat > /etc/torod/mysql.cnf <<CNF
[client]
user=torod
password=$password
host=localhost
CNF
sed -e "s|@PASSWORD@|$password|" -e "s|@SECRET@|$(openssl rand -hex 32)|" \
    -e "s|@API@|$api|" -e "s|@ADMIN@|$admin|" "$here/files/torod.env" > /etc/torod/torod.env
umask 022

sed -e "s|@API@|$api|" -e "s|@ADMIN@|$admin|" "$here/files/Caddyfile" > /etc/caddy/Caddyfile
install -m 644 "$here"/files/torod.service "$here"/files/torod-backup.service "$here"/files/torod-backup.timer /etc/systemd/system/
ufw allow OpenSSH
ufw allow 80/tcp
ufw allow 443/tcp
ufw --force enable

systemctl daemon-reload
systemctl enable torod torod-backup.timer
systemctl start torod-backup.timer
echo
echo "Installed. Now fill in the keys in /etc/torod/torod.env, then run: bash files/update.sh"
