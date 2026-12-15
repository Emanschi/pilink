#!/usr/bin/env bash
# PiLink stealth mode – Linux client for the terminal (wg-quick based)
# Usage: sudo ./stealth-connect.sh up   <stealth.conf>
#        sudo ./stealth-connect.sh down <stealth.conf>
# Server address and secret path are read from the comment line in the .conf.
set -euo pipefail

ACTION="${1:?up|down}"
CONF="${2:?Missing path to the .conf file}"
PIDFILE="/run/pilink-wstunnel.pid"
STATEFILE="/run/pilink-routes"

[[ $EUID -eq 0 ]] || { echo "Please run with sudo." >&2; exit 1; }
[[ -r "$CONF" ]] || { echo "Cannot read $CONF" >&2; exit 1; }

SERVER=$(grep -o 'wss://[^: ]*' "$CONF" | head -1 | sed 's#wss://##')
SPATH=$(grep -o -- '--http-upgrade-path-prefix [^ ]*' "$CONF" | head -1 | awk '{print $2}')
[[ -n "$SERVER" && -n "$SPATH" ]] || { echo "Server/path not found in $CONF" >&2; exit 1; }

install_wstunnel() {
  case "$(uname -m)" in
    x86_64) ARCH=amd64 ;; aarch64) ARCH=arm64 ;; armv7l) ARCH=armv7 ;;
    *) echo "Please install wstunnel yourself" >&2; exit 1 ;;
  esac
  echo "==> Installing wstunnel"
  URL=$(curl -fsSL https://api.github.com/repos/erebe/wstunnel/releases/latest \
        | grep -o "https://[^\"]*linux_${ARCH}\.tar\.gz" | head -n1)
  TMP=$(mktemp -d)
  curl -fsSL "$URL" -o "$TMP/w.tgz"
  tar -xzf "$TMP/w.tgz" -C "$TMP"
  install -m 755 "$TMP/wstunnel" /usr/local/bin/wstunnel
  rm -rf "$TMP"
}

IFACE=$(basename "$CONF" .conf)

do_down() {
  command -v resolvconf >/dev/null && resolvconf -u 2>/dev/null || true
  ip link show "$IFACE" >/dev/null 2>&1 && wg-quick down "$CONF" || true
  [[ -f "$PIDFILE" ]] && kill "$(cat "$PIDFILE")" 2>/dev/null || true
  # also stop orphaned PiLink wstunnel clients
  pkill -f 'wstunnel client.*udp://127.0.0.1:51820' 2>/dev/null || true
  if [[ -f "$STATEFILE" ]]; then
    while read -r fam addr; do
      if [[ $fam == 4 ]]; then ip route del "$addr/32" 2>/dev/null || true
      else ip -6 route del unreachable "$addr/128" 2>/dev/null || true; fi
    done < "$STATEFILE"
  fi
  rm -f "$PIDFILE" "$STATEFILE"
}

case "$ACTION" in
  up)
    command -v wstunnel >/dev/null || install_wstunnel
    command -v wg-quick >/dev/null || { echo "Please install wireguard-tools (e.g. pacman -S wireguard-tools / apt install wireguard-tools)" >&2; exit 1; }

    # Tear down an old connection first (e.g. after switching Wi-Fi) – its routes point at the old gateway
    if ip link show "$IFACE" >/dev/null 2>&1 || pgrep -f 'wstunnel client.*udp://127.0.0.1:51820' >/dev/null; then
      echo "==> Disconnecting the old PiLink connection first"
      do_down
      sleep 1
    fi

    V4=$(getent ahostsv4 "$SERVER" | awk '{print $1}' | sort -u)
    [[ -n "$V4" ]] || { echo "Cannot resolve $SERVER" >&2; exit 1; }
    if grep -qE '^100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.' <<<"$V4"; then
      echo "$SERVER resolves to a Tailscale IP – run 'sudo tailscale down' first." >&2; exit 1
    fi

    # The TLS connection to the server itself must not be routed into the tunnel
    read -r GW DEV < <(ip -4 route show default | awk '{print $3, $5; exit}')
    : > "$STATEFILE"
    for addr in $V4; do
      ip route replace "$addr/32" via "$GW" dev "$DEV"
      echo "4 $addr" >> "$STATEFILE"
    done
    # Block the server's IPv6 addresses so wstunnel never tries to go through the tunnel itself
    for addr in $(getent ahostsv6 "$SERVER" | awk '{print $1}' | grep : | sort -u); do
      ip -6 route replace unreachable "$addr/128" 2>/dev/null && echo "6 $addr" >> "$STATEFILE" || true
    done

    wstunnel client --tls-verify-certificate --dns-resolver-prefer-ipv4 \
      --http-upgrade-path-prefix "$SPATH" \
      -L 'udp://127.0.0.1:51820:127.0.0.1:51820?timeout_sec=0' \
      "wss://$SERVER:443" >/var/log/pilink-wstunnel.log 2>&1 &
    echo $! > "$PIDFILE"
    sleep 2
    kill -0 "$(cat "$PIDFILE")" 2>/dev/null || { echo "wstunnel crashed, see /var/log/pilink-wstunnel.log" >&2; do_down; exit 1; }
    # NetworkManager rewrites /etc/resolv.conf on every network change – resync openresolv
    command -v resolvconf >/dev/null && resolvconf -u 2>/dev/null || true
    wg-quick up "$CONF" || { echo "wg-quick failed – cleaning up" >&2; do_down; exit 1; }
    if ping -c2 -W3 10.77.0.1 >/dev/null 2>&1; then
      echo "Connected in stealth mode ($SERVER)."
    else
      echo "Tunnel is up, but the server does not answer (yet). Log: /var/log/pilink-wstunnel.log" >&2
    fi
    ;;
  down)
    do_down
    echo "Disconnected."
    ;;
  *) echo "up or down" >&2; exit 1 ;;
esac
