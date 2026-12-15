#!/usr/bin/env bash
# Nightly full system upgrade for Debian / Ubuntu / Raspberry Pi OS (not PiLink-specific)
#
# Every night between 03:00 and 03:30 (local time) it runs
#   apt-get update && apt-get full-upgrade && autoremove
# and reboots if an update needs it (kernel, firmware, libc, systemd …).
#
# OctoPrint: if an API key is configured in /etc/default/nightly-upgrade, nothing is
# upgraded or rebooted while a print is running or paused – it simply waits for the next night.
#
# Usage:   sudo ./install.sh            install / update
#          sudo ./install.sh --remove   uninstall
# Logs:    journalctl -t nightly-upgrade
set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "Please run with sudo." >&2; exit 1; }

if [[ "${1:-}" == "--remove" ]]; then
  systemctl disable --now nightly-upgrade.timer 2>/dev/null || true
  rm -f /etc/systemd/system/nightly-upgrade.{service,timer} /usr/local/sbin/nightly-upgrade
  systemctl daemon-reload
  echo "Nightly upgrade removed (/etc/default/nightly-upgrade kept)."
  exit 0
fi

cat > /usr/local/sbin/nightly-upgrade <<'SCRIPT'
#!/usr/bin/env bash
set -uo pipefail
export DEBIAN_FRONTEND=noninteractive
APT=(apt-get -o DPkg::Lock::Timeout=1800 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)
OCTOPRINT_URL="http://127.0.0.1"
OCTOPRINT_API_KEY=""
# shellcheck source=/dev/null
[[ -r /etc/default/nightly-upgrade ]] && . /etc/default/nightly-upgrade

log() { logger -t nightly-upgrade "$*"; echo "$*"; }

# true while OctoPrint is printing, pausing or paused (only checked if an API key is set)
printer_busy() {
  [[ -n "$OCTOPRINT_API_KEY" ]] || return 1
  local state
  state=$(curl -fsS -m 10 -H "X-Api-Key: $OCTOPRINT_API_KEY" "$OCTOPRINT_URL/api/job" 2>/dev/null \
          | grep -o '"state": *"[^"]*"' | head -1)
  [[ "$state" =~ Printing|Paus|Cancelling|Starting ]]
}

if printer_busy; then log "printer is busy – skipping tonight"; exit 0; fi

log "starting: apt update"
"${APT[@]}" update || { log "apt update failed"; exit 1; }
UPGRADES=$("${APT[@]}" -s full-upgrade | awk '/^Inst /{print $2}')
if [[ -z "$UPGRADES" ]]; then
  log "nothing to upgrade"
else
  log "upgrading $(wc -l <<<"$UPGRADES") package(s): $(tr '\n' ' ' <<<"$UPGRADES")"
  "${APT[@]}" -y full-upgrade || log "full-upgrade reported an error"
  "${APT[@]}" -y autoremove --purge || true
  "${APT[@]}" clean || true
fi

NEED_REBOOT=0
[[ -f /var/run/reboot-required ]] && NEED_REBOOT=1
# Raspberry Pi OS does not always create reboot-required, so also look at what was upgraded
grep -qE '^(linux-image|linux-headers|raspberrypi-kernel|raspi-firmware|raspberrypi-bootloader|rpi-eeprom|libc6|systemd|dbus|openssl|libssl)' <<<"$UPGRADES" && NEED_REBOOT=1

if [[ $NEED_REBOOT -eq 1 ]]; then
  if printer_busy; then log "reboot needed, but the printer is busy – next night"; exit 0; fi
  log "rebooting to finish updates"
  systemctl reboot
else
  log "done, no reboot needed"
fi
SCRIPT
chmod 755 /usr/local/sbin/nightly-upgrade

if [[ ! -f /etc/default/nightly-upgrade ]]; then
  cat > /etc/default/nightly-upgrade <<'EOF'
# Settings for /usr/local/sbin/nightly-upgrade
# OctoPrint: set an API key (OctoPrint → Settings → Application Keys) so that
# nothing is upgraded or rebooted while a print is running.
OCTOPRINT_URL="http://127.0.0.1"
OCTOPRINT_API_KEY=""
EOF
  chmod 600 /etc/default/nightly-upgrade
fi

cat > /etc/systemd/system/nightly-upgrade.service <<'EOF'
[Unit]
Description=Nightly full system upgrade (reboots if needed)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/nightly-upgrade
TimeoutStartSec=2h
EOF

cat > /etc/systemd/system/nightly-upgrade.timer <<'EOF'
[Unit]
Description=Nightly full system upgrade between 03:00 and 03:30

[Timer]
OnCalendar=*-*-* 03:00:00
RandomizedDelaySec=30min
# Don't catch up during the day if the machine was off at night
Persistent=false

[Install]
WantedBy=timers.target
EOF
chmod 644 /etc/systemd/system/nightly-upgrade.{service,timer}

# The distribution's own unattended upgrades would otherwise run (and maybe reboot) at other times
systemctl disable --now apt-daily-upgrade.timer 2>/dev/null || true

systemctl daemon-reload
systemctl enable --now nightly-upgrade.timer
echo "Nightly upgrade installed. Time zone: $(timedatectl show -p Timezone --value 2>/dev/null || date +%Z)"
systemctl list-timers nightly-upgrade.timer --no-pager | head -2 || true
