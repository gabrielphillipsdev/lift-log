#!/usr/bin/env bash
# Run on prd-pve02 (host of CT 120 prd-dkr01). Public keys are swapped through /etc/pve (cluster-shared).
#   bash edge-tunnel-dkr.sh keygen   -> make prd-dkr01's WireGuard key, publish its PUBLIC key
#   bash edge-tunnel-dkr.sh up       -> write wg0.conf with the VPS's public key and bring the tunnel up
set -e
IP=10.99.0.5; EDGE=149.28.114.248
in_ct() { pct exec 120 -- bash -s; }
case "$1" in
keygen)
  echo 'apt-get -qq update >/dev/null && DEBIAN_FRONTEND=noninteractive apt-get -qq install -y wireguard-tools iptables >/dev/null; umask 077; [ -f /etc/wireguard/edge.key ] || wg genkey > /etc/wireguard/edge.key; wg pubkey < /etc/wireguard/edge.key' | in_ct > /etc/pve/liftlog-dkr.pub
  echo "prd-dkr01 public key: $(cat /etc/pve/liftlog-dkr.pub)";;
up)
  EDGEPUB=$(cat /etc/pve/liftlog-edge.pub)
  # Only the VPS (10.99.0.1) may reach host port 8090 (matched on the original port: other containers also listen on 8080 inside) over the tunnel; everything else on wg0 is dropped.
  { echo 'umask 077; cat > /etc/wireguard/wg0.conf <<"WGEOF"'; cat <<EOF
[Interface]
Address = $IP/32
PostUp = wg set %i private-key /etc/wireguard/edge.key
PostUp = iptables -I INPUT -i %i -j DROP; iptables -I INPUT -i %i -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
PostUp = iptables -I DOCKER-USER -i %i -j DROP; iptables -I DOCKER-USER -i %i -s 10.99.0.1 -p tcp -m conntrack --ctorigdstport 8090 -j RETURN; iptables -I DOCKER-USER -i %i -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
PostDown = iptables -D INPUT -i %i -j DROP; iptables -D INPUT -i %i -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
PostDown = iptables -D DOCKER-USER -i %i -j DROP; iptables -D DOCKER-USER -i %i -s 10.99.0.1 -p tcp -m conntrack --ctorigdstport 8090 -j RETURN; iptables -D DOCKER-USER -i %i -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN

# inf-edge01 (Vultr) - only the VPS's tunnel address is routed here
[Peer]
PublicKey = $EDGEPUB
Endpoint = $EDGE:51820
AllowedIPs = 10.99.0.1/32
PersistentKeepalive = 25
EOF
  echo WGEOF; } | in_ct
  in_ct <<'X'
chmod 600 /etc/wireguard/wg0.conf
mkdir -p /etc/systemd/system/wg-quick@wg0.service.d
printf "[Unit]\nAfter=docker.service\nRequires=docker.service\n" > /etc/systemd/system/wg-quick@wg0.service.d/after-docker.conf
systemctl daemon-reload && systemctl enable --now wg-quick@wg0 && sleep 2 && wg show wg0 | grep -E "endpoint|handshake"
X
  rm -f /etc/pve/liftlog-dkr.pub /etc/pve/liftlog-edge.pub;;
*) echo "usage: $0 keygen|up";;
esac
