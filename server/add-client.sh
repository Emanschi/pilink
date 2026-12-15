#!/usr/bin/env bash
# PiLink – create a new client (one per device)
# Usage: sudo ./add-client.sh <name> [dns]     (dns defaults to 1.1.1.1)
set -euo pipefail

NAME="${1:?Missing client name}"
DNS="${2:-1.1.1.1}"
CONF_DIR="/etc/pilink"
# shellcheck source=/dev/null
source "$CONF_DIR/env"

[[ "$NAME" =~ ^[A-Za-z0-9_-]+$ ]] || { echo "Name may only contain letters, digits, - and _" >&2; exit 1; }
CDIR="$CONF_DIR/clients/$NAME"
[[ ! -e "$CDIR" ]] || { echo "Client $NAME already exists" >&2; exit 1; }

# Find the next free address in the tunnel network (.2 – .254)
USED=$(grep -h '^Address' "$CONF_DIR"/clients/*/*.conf 2>/dev/null | grep -o "$WG_NET\.[0-9]*" || true)
IP=""
for i in $(seq 2 254); do
  grep -qx "$WG_NET.$i" <<<"$USED" || { IP="$WG_NET.$i"; break; }
done
[[ -n "$IP" ]] || { echo "No free address left" >&2; exit 1; }

umask 077
mkdir -p "$CDIR"
wg genkey > "$CDIR/client.key"
wg pubkey < "$CDIR/client.key" > "$CDIR/client.pub"
wg genpsk > "$CDIR/psk"

PRIV=$(cat "$CDIR/client.key")
PUB=$(cat "$CDIR/client.pub")
PSK=$(cat "$CDIR/psk")
SPUB=$(cat "$CONF_DIR/server.pub")

# Register the peer on the server (live and persistent)
wg set "$WG_IF" peer "$PUB" preshared-key "$CDIR/psk" allowed-ips "$IP/32"
cat >> "/etc/wireguard/$WG_IF.conf" <<EOF

[Peer]
# $NAME
PublicKey = $PUB
PresharedKey = $PSK
AllowedIPs = $IP/32
EOF

# Direct mode – plain WireGuard over UDP
cat > "$CDIR/direct.conf" <<EOF
# PiLink direct mode – $NAME
[Interface]
PrivateKey = $PRIV
Address = $IP/32
DNS = $DNS

[Peer]
PublicKey = $SPUB
PresharedKey = $PSK
Endpoint = $ENDPOINT:$WG_PORT
AllowedIPs = 0.0.0.0/0, ::/0
PersistentKeepalive = 25
EOF

# Stealth mode – WireGuard through a local wstunnel client
# The client scripts read server and secret path from the "wstunnel client" comment line below.
if [[ "${STEALTH:-0}" -eq 1 ]]; then
  SPATH=$(cat "$CONF_DIR/stealth-path")
  cat > "$CDIR/stealth.conf" <<EOF
# PiLink stealth mode – $NAME
# Start the wstunnel client first:
#   wstunnel client --tls-verify-certificate --dns-resolver-prefer-ipv4 --http-upgrade-path-prefix $SPATH -L 'udp://51820:127.0.0.1:$WG_PORT?timeout_sec=0' wss://$ENDPOINT:443
# On Linux just use client/stealth-connect.sh or client/nm/install-nm.sh instead; on Windows client/windows/Install-PiLink.cmd.
[Interface]
PrivateKey = $PRIV
Address = $IP/32
DNS = $DNS
MTU = 1280

[Peer]
PublicKey = $SPUB
PresharedKey = $PSK
Endpoint = 127.0.0.1:51820
AllowedIPs = 0.0.0.0/0, ::/0
PersistentKeepalive = 25
EOF
fi

echo "Client $NAME created ($IP). Files: $CDIR"
echo
if [[ "${STEALTH:-0}" -eq 1 ]]; then
  # Copy to the calling user's home so it can be fetched with scp (the original is root-only)
  OWNER="${SUDO_USER:-root}"
  OHOME=$(getent passwd "$OWNER" | cut -d: -f6)
  install -m 600 -o "$OWNER" "$CDIR/stealth.conf" "$OHOME/pilink-$NAME.conf"
  echo "Copy for your laptop: $OHOME/pilink-$NAME.conf"
  echo "Fetch it with:  scp $OWNER@<server>:pilink-$NAME.conf ~/  – then delete it on the server."
  echo
fi
if [[ "${FUNNEL:-0}" -eq 0 ]]; then
  echo "QR code for the WireGuard app (direct mode, needs UDP $WG_PORT reachable):"
  qrencode -t ansiutf8 < "$CDIR/direct.conf"
fi
