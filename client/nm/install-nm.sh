#!/usr/bin/env bash
# PiLink – install as a NetworkManager connection called "PiLink"
# Afterwards you connect/disconnect from the normal network menu, no terminal needed.
# Usage: sudo ./install-nm.sh ~/pilink-laptop.conf
set -euo pipefail

CONF="${1:?Missing path to the PiLink .conf file}"
HERE="$(cd "$(dirname "$0")" && pwd)"
ID="PiLink"
IFNAME="pilink"

[[ $EUID -eq 0 ]] || { echo "Please run with sudo." >&2; exit 1; }
[[ -r "$CONF" ]] || { echo "Cannot read $CONF" >&2; exit 1; }
command -v nmcli >/dev/null || { echo "NetworkManager (nmcli) is missing" >&2; exit 1; }
command -v wstunnel >/dev/null || { echo "wstunnel is missing – run client/stealth-connect.sh up … once, or install it" >&2; exit 1; }

SERVER=$(grep -o 'wss://[^: ]*' "$CONF" | head -1 | sed 's#wss://##')
SPATH=$(grep -o -- '--http-upgrade-path-prefix [^ ]*' "$CONF" | head -1 | awk '{print $2}')
[[ -n "$SERVER" && -n "$SPATH" ]] || { echo "Server/path not found in $CONF" >&2; exit 1; }

echo "==> Disconnecting an old terminal connection (wg-quick), if any"
"$HERE/../stealth-connect.sh" down "$CONF" >/dev/null 2>&1 || true

echo "==> Installing the transport service"
install -d -m 700 /etc/pilink
umask 077
printf 'SERVER=%s\nSPATH=%s\n' "$SERVER" "$SPATH" > /etc/pilink/client.env
umask 022
install -D -m 755 "$HERE/pilink-transport.sh" /usr/local/lib/pilink/pilink-transport.sh
install -m 644 "$HERE/pilink-transport.service" /etc/systemd/system/pilink-transport.service
systemctl daemon-reload

echo "==> Installing the NetworkManager dispatcher"
install -m 755 "$HERE/50-pilink-dispatcher" /etc/NetworkManager/dispatcher.d/50-pilink
install -d -m 755 /etc/NetworkManager/dispatcher.d/pre-up.d
ln -sf /etc/NetworkManager/dispatcher.d/50-pilink /etc/NetworkManager/dispatcher.d/pre-up.d/50-pilink
systemctl enable --now NetworkManager-dispatcher.service

echo "==> Creating the \"$ID\" connection"
nmcli -t -f NAME connection show | grep -qx "$ID" && nmcli connection delete "$ID" >/dev/null
nmcli -t -f NAME connection show | grep -qx "$IFNAME" && nmcli connection delete "$IFNAME" >/dev/null
TMP=$(mktemp -d)
chmod 700 "$TMP"
grep -v '^#' "$CONF" > "$TMP/$IFNAME.conf"
nmcli connection import type wireguard file "$TMP/$IFNAME.conf"
rm -rf "$TMP"
# fwmark: nmcli reads this value as HEX. 0xca6c = 51820, the mark wstunnel puts on its packets.
#         Writing "51820" here would silently become 0x51820 and route wstunnel into its own tunnel.
nmcli connection modify "$IFNAME" \
  connection.id "$ID" \
  connection.autoconnect no \
  wireguard.fwmark 0xca6c \
  ipv4.dns-priority -50 \
  ipv4.dns-search "~." \
  ipv6.method manual \
  ipv6.addresses fd77::2/128 \
  ipv6.dns-priority -50
# IPv6: the server does not route IPv6. Without an IPv6 address on the tunnel, NetworkManager
# would not route ::/0 into it and IPv6 traffic would bypass the VPN (leak). This way it enters
# the tunnel and is dropped there, and apps fall back to IPv4.

# NetworkManager activates an imported connection immediately – still under its old name, so the
# dispatcher ignores it and wstunnel never starts. Result: tunnel to nowhere, no internet.
nmcli connection down "$ID" >/dev/null 2>&1 || true

echo
echo "Done. \"$ID\" now shows up in your network menu – just click connect/disconnect."
echo "Logs if something goes wrong: journalctl -t pilink -u pilink-transport -e"
