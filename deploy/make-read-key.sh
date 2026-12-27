#!/usr/bin/env bash
# Gabe runs this himself, as root on prd-dkr01. It makes a new random key that can only READ Lift Log,
# gives Lift Log its hash, and puts the key where the TV's gym page reads it. The key is never shown,
# and never an argument, so it stays out of the shell history and of "ps". Run it again for a fresh key.
# To take it away:  docker exec liftlog-api python -m app.admin read-key-off gabe; rm /opt/arc/etc/liftlog.token
set -euo pipefail
set +x
umask 077
WHO=${1:-gabe}
DIR=${ARC_ETC:-/opt/arc/etc}
API=${ARC_LIFTLOG:-http://127.0.0.1:8090}
BOX=${LIFTLOG_BOX:-liftlog-api}
[ "$(id -u)" = 0 ] || { echo "Run this as root." >&2; exit 1; }
[ -d "$DIR" ] || { echo "$DIR is not here. Is this prd-dkr01?" >&2; exit 1; }

key=""; tmp=""; given=""
off() { docker exec "$BOX" python -m app.admin read-key-off "$WHO" >/dev/null 2>&1 || true; }
trap 'key=""; [ -z "$tmp" ] || rm -f "$tmp"; [ -z "$given" ] || off' EXIT

# the file first, so nothing in Lift Log changes when this place cannot be written
tmp=$(mktemp "$DIR/.new.XXXXXX")
head -c 32 /dev/urandom | base64 -w0 | tr '+/' '-_' | tr -d '=' > "$tmp"
key=$(<"$tmp")
[[ $key =~ ^[A-Za-z0-9_-]{43}$ ]] || { echo "No key could be made. Nothing was saved." >&2; exit 1; }
chown 1099:0 "$tmp"                            # 1099: the user the hub runs as in its container
chmod 400 "$tmp"

given=1                                        # from here on, a failure takes the new key away again
printf '%s\n' "$key" | docker exec -i "$BOX" python -m app.admin read-key "$WHO" >&2 || { echo "Lift Log did not take the key." >&2; exit 1; }

# printf is part of bash itself, and curl reads the header from a pipe: no process has the key in its arguments
ask() { printf 'header = "Authorization: Bearer %s"\n' "$key" | curl -sS --max-time 10 -o /dev/null -w '%{http_code}' -K - "$@" || true; }
read_=$(ask "$API/api/program"); write_=$(ask -X PUT "$API/api/settings")
[ "$read_" = 200 ] && [ "$write_" = 403 ] || { echo "The check failed (reading: ${read_:-none}, writing: ${write_:-none}; it should be 200 and 403). The key was taken away again." >&2; exit 1; }

mv -f "$tmp" "$DIR/liftlog.token"; tmp=""; given=""
echo "Done: it can read, and writing is refused. The TV's gym page finds it by itself within ten minutes." >&2
