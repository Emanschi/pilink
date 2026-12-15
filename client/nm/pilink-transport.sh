#!/usr/bin/env bash
# PiLink – helper for pilink-transport.service
# wait: block until wstunnel listens locally on UDP 51820
set -euo pipefail

case "${1:-}" in
  wait)
    for _ in $(seq 1 25); do
      ss -Hlun 'sport = :51820' | grep -q 127.0.0.1 && exit 0
      sleep 0.2
    done
    echo "wstunnel is not listening on 127.0.0.1:51820" >&2; exit 1
    ;;
  *) echo "usage: $0 wait" >&2; exit 1 ;;
esac
