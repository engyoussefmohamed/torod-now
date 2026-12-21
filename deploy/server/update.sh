#!/usr/bin/env bash
# Puts a new version in place, after a backup. Run as root from the folder torod.tar.gz was unpacked in.
# If the new version doesn't answer, the one before it comes back.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "run as root"; exit 1; }
here=$(cd "$(dirname "$0")/.." && pwd)
new=/opt/torod/$(date -u +%Y%m%d-%H%M%S)
old=$(readlink /opt/torod/current || true)

install -d "$new"
cp -r "$here/api" "$here/admin" "$here/files" "$new/"
chmod 755 "$new/api/Torod.Api"

answers() {
    for _ in {1..60}; do
        curl -fsS -m 3 http://127.0.0.1:3000/health >/dev/null 2>&1 && return 0
        sleep 1
    done
    return 1
}

if [[ -n $old ]]; then bash "$new/files/backup.sh"; fi
ln -sfn "$new" /opt/torod/current
systemctl restart torod
if ! answers; then
    echo "The new version does not answer. The reason:"
    journalctl -u torod -n 30 --no-pager
    if [[ -n $old ]]; then
        # Table changes only add, so the earlier version still works on them.
        ln -sfn "$old" /opt/torod/current
        systemctl restart torod
        echo "Went back to $old"
    fi
    exit 1
fi
systemctl reload-or-restart caddy
echo "Running $new"
ls -1dt /opt/torod/2* | tail -n +6 | xargs -r rm -rf
