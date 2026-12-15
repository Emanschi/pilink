#!/usr/bin/env bash
# PiLink – server setup for Debian-based systems
# (Raspberry Pi OS Bookworm, Debian 12, Ubuntu 22.04/24.04; amd64, arm64, armv7)
#
# Usage:
#   sudo ./setup-server.sh --endpoint vpn.example.org --stealth   # TLS on 443 with Caddy (cloud server or forwarded ports)
#   sudo ./setup-server.sh --funnel                               # TLS via Tailscale Funnel (no port forwarding, no domain)
#   sudo ./setup-server.sh --endpoint vpn.example.org             # plain WireGuard on UDP 51820 only
# Add --tailscale to also install Tailscale and advertise this machine as an exit node.
#
# Maintenance options (asked interactively if not given; recommended: yes to both):
#   --auto-reboot / --no-auto-reboot     reboot at 04:00 when a security update needs it (e.g. new kernel)
#   --auto-update / --no-auto-update     monthly wstunnel update within its major version, with rollback
set -euo pipefail

ENDPOINT=""
STEALTH=0
FUNNEL=0
TAILSCALE=0
AUTO_REBOOT=""
AUTO_UPDATE=""
WG_IF="wg0"
WG_PORT=51820
WG_NET="10.77.0"          # tunnel network 10.77.0.0/24, server = .1
WS_PORT=8765              # wstunnel listens here, on 127.0.0.1 only (not 8080: on OctoPi that is the webcam)
CONF_DIR="/etc/pilink"
HERE="$(cd "$(dirname "$0")" && pwd)"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --endpoint)  ENDPOINT="$2"; shift 2 ;;
    --stealth)   STEALTH=1; shift ;;
    --tailscale) TAILSCALE=1; shift ;;
    --funnel)    FUNNEL=1; STEALTH=1; shift ;;
    --auto-reboot)    AUTO_REBOOT=1; shift ;;
    --no-auto-reboot) AUTO_REBOOT=0; shift ;;
    --auto-update)    AUTO_UPDATE=1; shift ;;
    --no-auto-update) AUTO_UPDATE=0; shift ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

[[ $EUID -eq 0 ]] || { echo "Please run with sudo." >&2; exit 1; }

# ask VAR "question" – yes/no prompt, default yes. Skipped if VAR was set by a flag.
# Without a terminal (e.g. run over plain ssh) the recommended default (yes) is used.
ask() {
  local var=$1 q=$2 a
  [[ -n "${!var}" ]] && return 0
  if [[ -t 0 ]]; then
    read -r -p "$q [Y/n] " a || a=""
    [[ "$a" =~ ^[Nn] ]] && printf -v "$var" 0 || printf -v "$var" 1
  else
    printf -v "$var" 1
    echo "    $q -> yes (default, no terminal to ask)"
  fi
}
ask AUTO_REBOOT "Reboot automatically at 04:00 when a security update requires it?"
if [[ $STEALTH -eq 1 ]]; then
  ask AUTO_UPDATE "Update wstunnel automatically once a month (same major version, rollback on failure)?"
else
  AUTO_UPDATE=0
fi
if [[ $FUNNEL -eq 1 ]]; then
  command -v tailscale >/dev/null || { echo "--funnel needs Tailscale installed and logged in on this machine." >&2; exit 1; }
  ENDPOINT=$(tailscale status --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["Self"]["DNSName"].rstrip("."))')
  echo "    Funnel address: $ENDPOINT"
fi
[[ -n "$ENDPOINT" ]] || { echo "Missing --endpoint <domain-or-ip>." >&2; exit 1; }
if [[ $STEALTH -eq 1 && $FUNNEL -eq 0 && "$ENDPOINT" =~ ^[0-9.:]+$ ]]; then
  echo "--stealth needs a domain name (e.g. vpn.example.org) for the Let's Encrypt certificate, not an IP." >&2; exit 1
fi

echo "==> Installing packages"
APT="apt-get -o DPkg::Lock::Timeout=600"   # wait if unattended-upgrades holds the dpkg lock (fresh cloud VMs)
$APT update
$APT install -y wireguard wireguard-tools qrencode nftables curl ca-certificates

echo "==> Enabling IP forwarding"
cat > /etc/sysctl.d/99-pilink.conf <<EOF
net.ipv4.ip_forward=1
net.ipv6.conf.all.forwarding=1
EOF
sysctl --system >/dev/null

WAN_IF=$(ip route show default | awk '{print $5; exit}')
echo "    Outgoing interface: $WAN_IF"

echo "==> Generating server keys"
install -d -m 700 "$CONF_DIR" "$CONF_DIR/clients"
umask 077
if [[ ! -f "$CONF_DIR/server.key" ]]; then
  wg genkey > "$CONF_DIR/server.key"
  wg pubkey < "$CONF_DIR/server.key" > "$CONF_DIR/server.pub"
fi

cat > "$CONF_DIR/env" <<EOF
ENDPOINT=$ENDPOINT
WG_IF=$WG_IF
WG_PORT=$WG_PORT
WG_NET=$WG_NET
STEALTH=$STEALTH
FUNNEL=$FUNNEL
EOF

if [[ ! -f "/etc/wireguard/$WG_IF.conf" ]]; then
  cat > "/etc/wireguard/$WG_IF.conf" <<EOF
# PiLink – layer 3 (WireGuard)
[Interface]
Address = $WG_NET.1/24
ListenPort = $WG_PORT
PrivateKey = $(cat "$CONF_DIR/server.key")
PostUp   = nft add table inet pilink; nft add chain inet pilink post '{ type nat hook postrouting priority 100; }'; nft add rule inet pilink post ip saddr $WG_NET.0/24 oifname "$WAN_IF" masquerade
PostDown = nft delete table inet pilink

# Peers are appended by add-client.sh
EOF
fi

systemctl enable --now "wg-quick@$WG_IF"

# Cloud images (e.g. Oracle's Ubuntu) ship their own iptables rules that reject everything
# except SSH (INPUT ... REJECT) and block forwarding (FORWARD REJECT). Insert our rules in
# front of those REJECT rules and save them so they survive a reboot.
if command -v iptables >/dev/null && iptables -S INPUT 2>/dev/null | grep -q -- '-j REJECT'; then
  echo "==> Found an existing iptables firewall (cloud image) – adding PiLink rules"
  # ipt CHAIN POS RULE… – insert at POS only if the rule is not there yet (-C takes no position)
  ipt() { local c=$1 p=$2; shift 2; iptables -C "$c" "$@" 2>/dev/null || iptables -I "$c" "$p" "$@"; }
  ipt FORWARD 1 -i "$WG_IF" -j ACCEPT
  ipt FORWARD 1 -o "$WG_IF" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
  if [[ $STEALTH -eq 1 && $FUNNEL -eq 0 ]]; then
    ipt INPUT 1 -p tcp -m multiport --dports 80,443 -j ACCEPT
  fi
  if command -v netfilter-persistent >/dev/null; then
    netfilter-persistent save
  else
    echo "    Note: netfilter-persistent is missing – these rules only last until the next reboot." >&2
  fi
  CLOUD_FW=1
fi

if [[ $STEALTH -eq 1 ]]; then
  echo "==> Stealth mode: installing wstunnel"
  install -m 755 "$HERE/pilink-update-wstunnel.sh" /usr/local/sbin/pilink-update-wstunnel
  /usr/local/sbin/pilink-update-wstunnel

  [[ -f "$CONF_DIR/stealth-path" ]] || head -c 24 /dev/urandom | base64 | tr -d '/+=' > "$CONF_DIR/stealth-path"
  SPATH=$(cat "$CONF_DIR/stealth-path")

  # The port must be free. Otherwise Funnel/Caddy would publish some other service to the internet.
  if ss -tlnH "sport = :$WS_PORT" | grep -q . && ! systemctl is-active --quiet pilink-stealth; then
    echo "Port $WS_PORT is already in use – change WS_PORT at the top of this script." >&2; exit 1
  fi

  id -u wstunnel >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin wstunnel

  # wstunnel only listens locally and unencrypted – TLS is handled in front of it (Caddy or Funnel)
  cat > /etc/systemd/system/pilink-stealth.service <<EOF
[Unit]
Description=PiLink stealth transport (WireGuard over WebSocket, behind TLS)
After=network-online.target wg-quick@$WG_IF.service
Wants=network-online.target

[Service]
User=wstunnel
ExecStart=/usr/local/bin/wstunnel server --restrict-to 127.0.0.1:$WG_PORT --restrict-http-upgrade-path-prefix $SPATH ws://127.0.0.1:$WS_PORT
Restart=always
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable --now pilink-stealth.service
  systemctl restart pilink-stealth.service

  if [[ $FUNNEL -eq 1 ]]; then
    echo "==> Publishing stealth mode via Tailscale Funnel"
    # Tailscale provides the certificate; wstunnel checks the secret path itself
    sleep 2
    systemctl is-active --quiet pilink-stealth || { echo "wstunnel is not running – NOT starting Funnel. Log: journalctl -u pilink-stealth" >&2; exit 1; }
    tailscale funnel reset
    tailscale funnel --bg "http://127.0.0.1:$WS_PORT"
    tailscale funnel status
  else
    echo "==> Stealth mode: setting up Caddy with a Let's Encrypt certificate"
    $APT install -y caddy

    # Decoy website: anyone without the secret path sees the login page of a private photo app.
    # It behaves like a single-page app (every unknown path shows the login) and answers a few
    # API calls the way a real self-hosted photo server would. No account system exists behind it.
    install -d -m 755 /var/www/pilink
    DECOY="$HERE/decoy/index.html"
    # Only replace the page if PiLink put it there (marker lives outside the web root, so it is never served)
    if [[ ! -f /var/www/pilink/index.html || -f "$CONF_DIR/decoy-managed" ]] || grep -q 'pilink-decoy\|Photo archive\|Fotoarchiv' /var/www/pilink/index.html; then
      touch "$CONF_DIR/decoy-managed"
      if [[ -f "$DECOY" ]]; then
        install -m 644 "$DECOY" /var/www/pilink/index.html
        install -m 644 "$HERE/decoy/logo.svg" /var/www/pilink/logo.svg
      else
        echo '<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Login - Photos</title></head><body><h1>Login</h1></body></html>' > /var/www/pilink/index.html
      fi
    fi
    chmod 644 /var/www/pilink/index.html   # umask 077 above would make it unreadable for Caddy (HTTP 403)

    [[ -f /etc/caddy/Caddyfile && ! -f /etc/caddy/Caddyfile.orig ]] && cp /etc/caddy/Caddyfile /etc/caddy/Caddyfile.orig
    cat > /etc/caddy/Caddyfile <<EOF
# PiLink – TLS layer. Caddy obtains and renews the Let's Encrypt certificate by itself.
$ENDPOINT {
	header -Server

	# The tunnel: only requests under the secret path reach wstunnel
	@pilink path /$SPATH/*
	handle @pilink {
		reverse_proxy 127.0.0.1:$WS_PORT
	}

	# Decoy API, shaped like a self-hosted photo server
	handle /api/server/ping {
		header Content-Type application/json
		respond "{\"res\":\"pong\"}" 200
	}
	handle /api/auth/login {
		header Content-Type application/json
		respond "{\"message\":\"Incorrect email or password\",\"error\":\"Unauthorized\",\"statusCode\":401}" 401
	}
	handle /api/* {
		header Content-Type application/json
		respond "{\"message\":\"Authentication required\",\"error\":\"Unauthorized\",\"statusCode\":401}" 401
	}

	# Decoy web app: every other path shows the login page, like a single-page app
	handle {
		root * /var/www/pilink
		try_files {path} /index.html
		file_server
	}
}
EOF
    caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
    systemctl enable caddy
    systemctl restart caddy
    echo "    Certificate: Caddy requests it on first start. Watch it with: journalctl -u caddy -f"
  fi
  echo "    Secret stealth path stored in $CONF_DIR/stealth-path"
fi

echo "==> Automatic maintenance"
$APT install -y unattended-upgrades
# Security updates themselves: on by default on Ubuntu, often off on Raspberry Pi OS / Debian
cat > /etc/apt/apt.conf.d/20auto-upgrades <<EOF
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF
chmod 644 /etc/apt/apt.conf.d/20auto-upgrades
if [[ $AUTO_REBOOT -eq 1 ]]; then
  cat > /etc/apt/apt.conf.d/52pilink-auto-reboot <<EOF
// PiLink: reboot at 04:00 if an installed update needs it (/var/run/reboot-required)
Unattended-Upgrade::Automatic-Reboot "true";
Unattended-Upgrade::Automatic-Reboot-WithUsers "true";
Unattended-Upgrade::Automatic-Reboot-Time "04:00";
EOF
  chmod 644 /etc/apt/apt.conf.d/52pilink-auto-reboot
  echo "    Security updates: daily. Reboot when needed: 04:00 (server time zone: $(date +%Z))"
else
  rm -f /etc/apt/apt.conf.d/52pilink-auto-reboot
  echo "    Security updates: daily. Automatic reboot: off – reboot yourself after kernel updates"
fi
if [[ $AUTO_UPDATE -eq 1 ]]; then
  cat > /etc/systemd/system/pilink-wstunnel-update.service <<EOF
[Unit]
Description=PiLink: update wstunnel within its major version
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/pilink-update-wstunnel
EOF
  cat > /etc/systemd/system/pilink-wstunnel-update.timer <<EOF
[Unit]
Description=PiLink: monthly wstunnel update

[Timer]
OnCalendar=monthly
RandomizedDelaySec=6h
Persistent=true

[Install]
WantedBy=timers.target
EOF
  chmod 644 /etc/systemd/system/pilink-wstunnel-update.{service,timer}
  systemctl daemon-reload
  systemctl enable --now pilink-wstunnel-update.timer
  echo "    wstunnel updates: monthly (log: journalctl -u pilink-wstunnel-update)"
else
  systemctl disable --now pilink-wstunnel-update.timer 2>/dev/null || true
  rm -f /etc/systemd/system/pilink-wstunnel-update.{service,timer}
  systemctl daemon-reload
  [[ $STEALTH -eq 1 ]] && echo "    wstunnel updates: manual – run: sudo pilink-update-wstunnel"
fi

if [[ $TAILSCALE -eq 1 ]]; then
  echo "==> Installing Tailscale (exit node)"
  curl -fsSL https://tailscale.com/install.sh | sh
  LAN=$(ip -4 route show dev "$WAN_IF" proto kernel | awk '{print $1; exit}')
  tailscale up --advertise-exit-node --advertise-routes="$LAN"
  echo "    Approve the exit node and the route $LAN in the Tailscale admin console."
fi

echo
echo "Done. Server public key: $(cat "$CONF_DIR/server.pub")"
if [[ $FUNNEL -eq 1 ]]; then
  echo "No port forwarding needed – stealth mode is reachable at https://$ENDPOINT"
elif [[ ${CLOUD_FW:-0} -eq 1 ]]; then
  echo "Cloud server: also allow inbound TCP 443 and TCP 80 in your provider's firewall (Oracle: Security List)."
else
  echo "Router port forwarding: UDP $WG_PORT -> this machine$( [[ $STEALTH -eq 1 ]] && echo ", TCP 443 and TCP 80 -> this machine")"
fi
echo "Next step: sudo ./add-client.sh <name>"
