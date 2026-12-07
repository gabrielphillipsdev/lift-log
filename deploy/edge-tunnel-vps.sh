#!/usr/bin/env bash
# Run on prd-pve03 (holds the inf-edge01 SSH key), between "dkr keygen" and "dkr up".
# Adds prd-dkr01 as WireGuard peer 10.99.0.5 on the VPS and publishes liftlog.gabrielphillips.dev via Caddy.
#   bash edge-tunnel-vps.sh setup   |   bash edge-tunnel-vps.sh test
set -e
EDGE=149.28.114.248; IP=10.99.0.5
E() { ssh -i /root/.ssh/inf-edge01 -o BatchMode=yes gabe@$EDGE "$@"; }
case "$1" in
setup)
  DKRPUB=$(cat /etc/pve/liftlog-dkr.pub)
  E 'sudo wg show wg0 public-key' > /etc/pve/liftlog-edge.pub
  E "sudo cp -n /etc/wireguard/wg0.conf /etc/wireguard/wg0.conf.bak-liftlog; sudo cp -n /etc/caddy/Caddyfile /etc/caddy/Caddyfile.bak-liftlog"
  if ! E "sudo grep -q '$IP/32' /etc/wireguard/wg0.conf"; then
    printf '\n# prd-dkr01 (CT 120), Lift Log API only\n[Peer]\nPublicKey = %s\nAllowedIPs = %s/32\n' "$DKRPUB" "$IP" | E 'sudo tee -a /etc/wireguard/wg0.conf >/dev/null'
  fi
  E "sudo wg set wg0 peer $DKRPUB allowed-ips $IP/32"
  if ! E "grep -q liftlog.gabrielphillips.dev /etc/caddy/Caddyfile"; then
    printf '\nliftlog.gabrielphillips.dev {\n\timport common\n\treverse_proxy %s:8090\n}\n' "$IP" | E 'sudo tee -a /etc/caddy/Caddyfile >/dev/null'
  fi
  E 'sudo caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile 2>&1 | tail -1 && sudo systemctl reload caddy && echo caddy reloaded';;
test)
  E "ping -c2 -W2 $IP | tail -1; curl -s -m5 http://$IP:8090/healthz; echo; for p in 22 3000 3002 8888; do timeout 3 bash -c \"echo >/dev/tcp/$IP/\$p\" 2>/dev/null && echo port \$p OPEN || echo port \$p closed; done";;
*) echo "usage: $0 setup|test";;
esac
