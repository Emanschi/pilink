# Licenses & third-party notices

## PiLink

Copyright © 2026 Emanschi and contributors

This program is free software: you can redistribute it and/or modify it under the terms of the
GNU General Public License, version 3 or (at your option) any later version.
It is provided WITHOUT ANY WARRANTY. Full text: [LICENSE](LICENSE).

## Software used

PiLink is a set of shell scripts. Apart from the files listed under "Included in this
repository", it does **not** ship any third-party code. The scripts install the tools below
from your distribution's package manager or from the project's official releases, under each
project's own license.

| Component | Used for | Copyright | License | How it gets onto your machine |
|---|---|---|---|---|
| [WireGuard](https://www.wireguard.com/) (`wireguard-tools`) | Encryption, the actual VPN tunnel | © Jason A. Donenfeld and contributors | GPL-2.0 | apt / pacman |
| [wstunnel](https://github.com/erebe/wstunnel) | Carries WireGuard inside a WebSocket | © Erèbe – Romain Gérard | BSD-3-Clause | GitHub release, downloaded by the scripts |
| [Caddy](https://github.com/caddyserver/caddy) | TLS with Let's Encrypt, decoy website | © Matthew Holt and the Caddy Authors | Apache-2.0 | apt |
| [Tailscale](https://github.com/tailscale/tailscale) | Optional: Funnel and exit node | © Tailscale Inc & contributors | BSD-3-Clause | official install script |
| [nftables](https://netfilter.org/projects/nftables/) | NAT on the server | © netfilter project | GPL-2.0 | apt |
| [qrencode](https://github.com/fukuchi/libqrencode) | QR codes for phone configs | © Kentaro Fukuchi | LGPL-2.1 | apt |
| [unattended-upgrades](https://salsa.debian.org/debian/unattended-upgrades) | Optional: automatic security updates | © Canonical Ltd and contributors | GPL-2.0 | apt |

## Included in this repository

| File | Origin | Copyright | License |
|---|---|---|---|
| `server/decoy/logo.svg` | Logo from the [Immich](https://github.com/immich-app/immich) project | © Immich contributors | AGPL-3.0 (code); the name and logo are trademarks of their owners |

Names and logos of all projects above belong to their respective owners. PiLink is not
affiliated with or endorsed by any of them.
