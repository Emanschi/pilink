#!/usr/bin/env bash
# PiLink – remove the server side again
# Usage: sudo ./uninstall-server.sh
#
# Removes everything setup-server.sh added: WireGuard interface and keys, wstunnel and its
# service and update timer, the Funnel (only if it points at PiLink), the Caddy site and decoy
# page, the cloud-firewall rules and the auto-reboot setting. Packages (wireguard-tools, caddy,
# tailscale) and daily security updates are left installed.
set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "Please run with sudo." >&2; exit 1; }

CONF_DIR=/etc/pilink
WG_IF=wg0
WS_PORT=8765
FUNNEL=0
# shellcheck source=/dev/null
[[ -r "$CONF_DIR/env" ]] && . "$CONF_DIR/env"

echo "==> Stopping PiLink services"
systemctl disable --now pilink-wstunnel-update.timer 2>/dev/null || true
systemctl disable --now pilink-stealth.service 2>/dev/null || true
if [[ -f "/etc/wireguard/$WG_IF.conf" ]] && grep -q 'PiLink' "/etc/wireguard/$WG_IF.conf"; then
  systemctl disable --now "wg-quick@$WG_IF" 2>/dev/null || true
  rm -f "/etc/wireguard/$WG_IF.conf"
fi
nft delete table inet pilink 2>/dev/null || true

if [[ $FUNNEL -eq 1 ]] && command -v tailscale >/dev/null; then
  if tailscale funnel status 2>/dev/null | grep -q "127.0.0.1:$WS_PORT"; then
    echo "==> Turning off the Tailscale Funnel that pointed at PiLink"
    tailscale funnel reset
  fi
fi

if [[ -f /etc/caddy/Caddyfile ]] && grep -q 'PiLink' /etc/caddy/Caddyfile; then
  echo "==> Removing the Caddy site"
  if [[ -f /etc/caddy/Caddyfile.orig ]]; then
    mv /etc/caddy/Caddyfile.orig /etc/caddy/Caddyfile
    systemctl reload caddy 2>/dev/null || systemctl restart caddy 2>/dev/null || true
  else
    systemctl disable --now caddy 2>/dev/null || true
  fi
fi
rm -rf /var/www/pilink

if command -v iptables >/dev/null; then
  removed=0
  while iptables -D INPUT -p tcp -m multiport --dports 80,443 -j ACCEPT 2>/dev/null; do removed=1; done
  while iptables -D FORWARD -i "$WG_IF" -j ACCEPT 2>/dev/null; do removed=1; done
  while iptables -D FORWARD -o "$WG_IF" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT 2>/dev/null; do removed=1; done
  if [[ $removed -eq 1 ]]; then
    echo "==> Removed PiLink firewall rules"
    command -v netfilter-persistent >/dev/null && netfilter-persistent save
  fi
fi

echo "==> Removing files"
rm -f /etc/systemd/system/pilink-stealth.service \
      /etc/systemd/system/pilink-wstunnel-update.service \
      /etc/systemd/system/pilink-wstunnel-update.timer \
      /usr/local/bin/wstunnel /usr/local/bin/wstunnel.previous \
      /usr/local/sbin/pilink-update-wstunnel \
      /etc/apt/apt.conf.d/52pilink-auto-reboot
rm -rf "$CONF_DIR"
id -u wstunnel >/dev/null 2>&1 && userdel wstunnel
systemctl daemon-reload

# IP forwarding: keep it if Tailscale still routes for others (exit node / subnet router)
if command -v tailscale >/dev/null && tailscale debug prefs 2>/dev/null | grep -qE '"AdvertiseRoutes": *\[ *"'; then
  echo "    Keeping IP forwarding on – Tailscale advertises routes (exit node / subnet router)."
else
  rm -f /etc/sysctl.d/99-pilink.conf
  sysctl -w net.ipv4.ip_forward=0 net.ipv6.conf.all.forwarding=0 >/dev/null
  sysctl --system >/dev/null
fi

echo
echo "PiLink removed. Clients for this server no longer work – delete their .conf files"
echo "and, on NetworkManager laptops, the \"PiLink\" connection if it pointed here."
