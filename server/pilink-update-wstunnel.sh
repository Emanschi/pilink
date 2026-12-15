#!/usr/bin/env bash
# PiLink – install or update wstunnel on the server
#
# - Nothing installed yet: installs the latest release.
# - Already installed: updates only within the SAME major version (e.g. 11.x -> 11.y).
#   Major versions have renamed command-line flags before (v10 -> v11), which would break
#   the service and older clients, so those stay a manual step.
# - After an update the stealth service is restarted. If it does not come back up,
#   the previous binary is restored.
#
# Installed by setup-server.sh as /usr/local/sbin/pilink-update-wstunnel and, if chosen,
# run monthly by pilink-wstunnel-update.timer.
set -euo pipefail

BIN=/usr/local/bin/wstunnel
SERVICE=pilink-stealth.service
API=https://api.github.com/repos/erebe/wstunnel/releases

log() { echo "pilink-update-wstunnel: $*"; }

case "$(uname -m)" in
  aarch64) ARCH=arm64 ;;
  armv7l)  ARCH=armv7 ;;
  x86_64)  ARCH=amd64 ;;
  *) log "architecture $(uname -m) is not supported" >&2; exit 1 ;;
esac

CURRENT=""
[[ -x "$BIN" ]] && CURRENT=$("$BIN" --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)

# Release tags, newest first (pre-releases are skipped by requiring a plain vX.Y.Z tag)
TAGS=$(curl -fsSL "$API?per_page=40" | grep -oE '"tag_name": *"v[0-9]+\.[0-9]+\.[0-9]+"' | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' || true)
[[ -n "$TAGS" ]] || { log "could not read the release list" >&2; exit 1; }

if [[ -z "$CURRENT" ]]; then
  TARGET=$(sort -V <<<"$TAGS" | tail -1)
else
  MAJOR=${CURRENT%%.*}
  TARGET=$(grep -E "^$MAJOR\." <<<"$TAGS" | sort -V | tail -1 || true)
  [[ -n "$TARGET" ]] || { log "no release found for major version $MAJOR" >&2; exit 1; }
  if [[ "$(printf '%s\n%s\n' "$CURRENT" "$TARGET" | sort -V | tail -1)" == "$CURRENT" ]]; then
    log "up to date ($CURRENT)"
    NEWEST=$(sort -V <<<"$TAGS" | tail -1)
    [[ "${NEWEST%%.*}" != "$MAJOR" ]] && log "note: major version $NEWEST exists – update manually after checking its changelog"
    exit 0
  fi
fi

URL=$(curl -fsSL "$API/tags/v$TARGET" | grep -o "https://[^\"]*linux_${ARCH}\.tar\.gz" | head -n1 || true)
[[ -n "$URL" ]] || { log "no linux_$ARCH download for v$TARGET" >&2; exit 1; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
curl -fsSL "$URL" -o "$TMP/wstunnel.tar.gz"
tar -xzf "$TMP/wstunnel.tar.gz" -C "$TMP"
"$TMP/wstunnel" --version >/dev/null || { log "downloaded binary does not run" >&2; exit 1; }

[[ -x "$BIN" ]] && cp -p "$BIN" "$BIN.previous"
install -m 755 "$TMP/wstunnel" "$BIN"
log "installed wstunnel $TARGET${CURRENT:+ (was $CURRENT)}"

if systemctl is-enabled --quiet "$SERVICE" 2>/dev/null; then
  systemctl restart "$SERVICE"
  sleep 3
  if ! systemctl is-active --quiet "$SERVICE"; then
    log "$SERVICE failed with $TARGET – rolling back to ${CURRENT:-previous}" >&2
    [[ -f "$BIN.previous" ]] && install -m 755 "$BIN.previous" "$BIN"
    systemctl restart "$SERVICE"
    exit 1
  fi
fi
