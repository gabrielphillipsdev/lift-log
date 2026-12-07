#!/usr/bin/env bash
# Run once on prd-pve03 (it holds the inf-edge01 SSH key): gives prd-dkr01 its own WireGuard peer (10.99.0.5)
# and publishes liftlog.gabrielphillips.dev through the VPS. Same pattern as the CT 131 / sec-siem01 / prd-mc01 peers.
set -e
EDGE=149.28.114.248; EK=/root/.ssh/inf-edge01; IP=10.99.0.5
dkr() { ssh -o BatchMode=yes root@192.168.20.12 "pct exec 120 -- bash -s"; }  # runs stdin as a script inside prd-dkr01
E="ssh -i $EK -o BatchMode=yes gabe@$EDGE"
# 1) WireGuard on prd-dkr01: own key, never leaves the box
echo 'apt-get -qq update >/dev/null && DEBIAN_FRONTEND=noninteractive apt-get -qq install -y wireguard-tools iptables >/dev/null; umask 077; [ -f /etc/wireguard/edge.key ] || wg genkey > /etc/wireguard/edge.key' | dkr
DKRPUB=$(echo 'wg pubkey < /etc/wireguard/edge.key' | dkr)
EDGEPUB=$($E 'sudo wg show wg0 public-key')
echo "dkr01 pub=$DKRPUB  edge pub=$EDGEPUB"
# 2) tunnel config on prd-dkr01: only the VPS (10.99.0.1) may reach the Lift Log container port, nothing else
{ echo 'umask 077; cat > /etc/wireguard/wg0.conf <<"WGEOF"'; cat <<EOF
[Interface]
Address = $IP/32
PostUp = wg set %i private-key /etc/wireguard/edge.key
PostUp = iptables -I INPUT -i %i -j DROP; iptables -I INPUT -i %i -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
PostUp = iptables -I DOCKER-USER -i %i -j DROP; iptables -I DOCKER-USER -i %i -s 10.99.0.1 -p tcp --dport 8080 -j RETURN; iptables -I DOCKER-USER -i %i -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
PostDown = iptables -D INPUT -i %i -j DROP; iptables -D INPUT -i %i -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
PostDown = iptables -D DOCKER-USER -i %i -j DROP; iptables -D DOCKER-USER -i %i -s 10.99.0.1 -p tcp --dport 8080 -j RETURN; iptables -D DOCKER-USER -i %i -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN

# inf-edge01 (Vultr) - only the VPS's tunnel address is routed here
[Peer]
PublicKey = $EDGEPUB
Endpoint = $EDGE:51820
AllowedIPs = 10.99.0.1/32
PersistentKeepalive = 25
EOF
echo WGEOF; } | dkr
dkr <<'X'
chmod 600 /etc/wireguard/wg0.conf
mkdir -p /etc/systemd/system/wg-quick@wg0.service.d
printf "[Unit]\nAfter=docker.service\nRequires=docker.service\n" > /etc/systemd/system/wg-quick@wg0.service.d/after-docker.conf
systemctl daemon-reload && systemctl enable --now wg-quick@wg0 && wg show wg0 | head -3
X
# 3) peer + Caddy site on the VPS
$E "sudo cp /etc/wireguard/wg0.conf /etc/wireguard/wg0.conf.bak-liftlog; sudo cp /etc/caddy/Caddyfile /etc/caddy/Caddyfile.bak-liftlog"
printf '\n# prd-dkr01 (CT 120), Lift Log API only\n[Peer]\nPublicKey = %s\nAllowedIPs = %s/32\n' "$DKRPUB" "$IP" | $E 'sudo tee -a /etc/wireguard/wg0.conf >/dev/null'
$E "sudo wg set wg0 peer $DKRPUB allowed-ips $IP/32"
printf '\nliftlog.gabrielphillips.dev {\n\timport common\n\treverse_proxy %s:8090\n}\n' "$IP" | $E 'sudo tee -a /etc/caddy/Caddyfile >/dev/null'
$E 'sudo caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile 2>&1 | tail -1 && sudo systemctl reload caddy'
sleep 3
echo "--- tests from the VPS"
$E "ping -c2 -W2 $IP | tail -1; curl -s -m5 http://$IP:8090/healthz; echo; for p in 22 3000 3002 8888; do timeout 3 bash -c \"echo >/dev/tcp/$IP/\$p\" 2>/dev/null && echo port \$p OPEN || echo port \$p closed; done"
echo EDGE-DONE
