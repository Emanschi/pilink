<div align="center">

# PiLink

**Your own VPN that still works on networks that block VPNs.**

![WireGuard](https://img.shields.io/badge/WireGuard-88171A?logo=wireguard&logoColor=white)
![Shell](https://img.shields.io/badge/Shell-Bash-4EAA25?logo=gnubash&logoColor=white)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-blue)](LICENSE)

</div>

PiLink connects your laptop to a server you control: a free cloud server or a
Raspberry Pi at home. From the outside the connection looks like an ordinary
HTTPS website, so networks that block normal VPN apps usually let it through.
Hotel Wi-Fi, campus networks and company guest networks are typical examples.

PiLink does not invent any cryptography. It glues together well-known
open-source tools with a few shell scripts:

- **WireGuard** does the encryption.
- **wstunnel** wraps WireGuard in a WebSocket.
- **Caddy** puts a real Let's Encrypt HTTPS certificate in front, or **Tailscale Funnel** does it for you.

> Before you use this on a network you don't own, check that network's rules.
> PiLink makes your traffic private. It does not make breaking an acceptable-use
> policy okay.

---

## How it works

```
 Laptop                                              Your server
 ┌──────────────┐    looks like normal HTTPS     ┌──────────────────────┐
 │ apps         │    on port 443                 │ Caddy (TLS, decoy    │
 │   ↓          │  ───────────────────────────▶  │   website)           │
 │ WireGuard    │                                │   ↓ secret path only │
 │   ↓          │                                │ wstunnel             │
 │ wstunnel     │                                │   ↓                  │
 └──────────────┘                                │ WireGuard → internet │
                                                 └──────────────────────┘
```

1. Your laptop's traffic goes into a **WireGuard** tunnel, encrypted end to end.
2. The WireGuard packets are carried inside a **WebSocket** over **HTTPS** on port 443, the same port every website uses.
3. On the server, **Caddy** shows everyone a harmless decoy: the login page of a private photo library that rejects every login. Only requests to a long random **secret path** are passed on to wstunnel.
4. The traffic is unpacked, leaves the server to the internet, and the answers come back the same way.

Someone watching the network sees an HTTPS connection to your domain and nothing else.

## Setup: follow these guides in order

| Step | Guide | Where you do it | Time |
|---|---|---|---|
| **1** | Set up the server: **[Oracle Cloud](docs/oracle-cloud.md)** (recommended) *or* **[Raspberry Pi](docs/raspberry-pi.md)** | browser + server | 30–60 min |
| **2** | [Create one config per device](#step-2-create-a-config-for-each-device) | server | 1 min |
| **3** | Install the client: **[Linux](docs/linux.md)** · **[Windows](docs/windows.md)** · [phones & macOS](#phones-and-macos) | each device | 5 min |
| **4** | [Check that it works](#step-4-check-that-it-works) | each device | 1 min |

### Step 1: set up the server

Pick one. You can also run several and keep one as a backup.

| Server | Speed (measured) | Cost | You need |
|---|---|---|---|
| **[Oracle Cloud Free Tier](docs/oracle-cloud.md)** – recommended | limited mainly by your local network | free | a domain or a [free subdomain](docs/free-domain.md) |
| **[Raspberry Pi + port forwarding](docs/raspberry-pi.md#a-with-port-forwarding)** | limited by your home **upload** | free | router access, a domain or [free subdomain](docs/free-domain.md) |
| **[Raspberry Pi + Tailscale Funnel](docs/raspberry-pi.md#b-without-port-forwarding-tailscale-funnel)** | about **3–5 Mbit/s** (Funnel is throttled) | free | a Tailscale account |

- **Can't forward ports at home?** This applies to Starlink, most mobile/LTE and many fibre connections (CGNAT). Use **Oracle Cloud**.
- **Want maximum speed?** Use **Oracle Cloud**. A home server sends everything through your home *upload*, which is often only 10–50 Mbit/s.
- **Want your home IP, or access to devices at home?** Use the **Raspberry Pi**.

**No domain?** A free subdomain from [deSEC](https://desec.io) or [DuckDNS](https://www.duckdns.org) works too, so the whole setup costs nothing: [docs/free-domain.md](docs/free-domain.md). Downside: some strict company or school firewalls block dynamic-DNS domains, so an own domain camouflages better.

Both guides end with the same command:

```bash
sudo ./server/setup-server.sh --endpoint vpn.example.org --stealth --auto-reboot --auto-update
```

### Step 2: create a config for each device

On the server, once per device (laptop, a friend's PC, …):

```bash
sudo ./server/add-client.sh laptop
```

This creates `~/pilink-laptop.conf`. Copy it to the device, then delete it on the server.
**It contains the private key and the secret path**, so only send it over a private channel
(e.g. `scp`, a password manager or Signal). Never use one config on two devices.

### Step 3: install the client

| Device | Guide | How you connect afterwards |
|---|---|---|
| **Linux** | **[docs/linux.md](docs/linux.md)** | "PiLink" in the network menu, or the terminal |
| **Windows 10/11** | **[docs/windows.md](docs/windows.md)**: double-click `client\windows\Install-PiLink.cmd` | WireGuard app, "Activate" |
| Phones, macOS | [see below](#phones-and-macos) | WireGuard app (no stealth mode) |

### Step 4: check that it works

While connected:

- **https://ifconfig.me** shows your **server's IP**, not your own.
- On Linux: `ping -c3 10.77.0.1` reaches the server through the tunnel.
- Opening `https://vpn.example.org` without the tunnel shows the harmless **decoy login page**.

### Phones and macOS

There is no stealth client for these yet:

- **Phone (WireGuard app):** `add-client.sh` also creates `direct.conf` and shows it as a QR code. That is plain WireGuard over UDP 51820. It only works if the server's UDP port 51820 is reachable and the network doesn't block VPNs.
- **macOS:** start the `wstunnel client …` command from the comment at the top of the config, then activate the config in the WireGuard app.

## What's in this repo

| File | Runs on | What it does |
|---|---|---|
| `server/setup-server.sh` | server | Installs WireGuard, wstunnel, and Caddy *or* Tailscale Funnel; opens cloud firewalls |
| `server/add-client.sh <name>` | server | Creates keys and config files for one device |
| `server/uninstall-server.sh` | server | Removes everything PiLink installed (services, keys, Funnel, Caddy site, firewall rules) |
| `extras/nightly-upgrade/install.sh` | any Debian/Ubuntu/Pi | Optional, not PiLink-specific: full `apt` upgrade every night 03:00–03:30, reboot if needed, pauses while an OctoPrint print runs |
| `server/pilink-update-wstunnel.sh` | server | Installs/updates wstunnel (same major version, rollback on failure) |
| `server/decoy/index.html` | server | The decoy login page Caddy shows to everyone else |
| `client/stealth-connect.sh up/down <conf>` | Linux laptop | Connects from the terminal (wg-quick) |
| `client/nm/install-nm.sh <conf>` | Linux laptop | Adds "PiLink" to the NetworkManager network menu |
| `client/windows/Install-PiLink.cmd` | Windows 10/11 | Double-click installer: WireGuard app, wstunnel background task, imports the tunnel ([guide](docs/windows.md)) |
| `docs/` | – | Guides: [Oracle](docs/oracle-cloud.md), [free domain](docs/free-domain.md), [Raspberry Pi](docs/raspberry-pi.md), [Linux](docs/linux.md), [Windows](docs/windows.md), [security](docs/security.md), [troubleshooting](docs/troubleshooting.md) |
| `AGENTS.md` | – | Instructions for AI coding agents that install PiLink for you |

## Automatic maintenance

The setup asks two yes/no questions. You can also answer them with flags. **Recommended: yes to both.**

| Option | What it does | Why |
|---|---|---|
| `--auto-reboot` / `--no-auto-reboot` | Installs security updates daily (`unattended-upgrades`) and reboots at **04:00 server time** if one needs it, e.g. a new kernel | Ubuntu installs updates by itself, but new kernels only take effect after a reboot, and nobody remembers to do that on a VPN box |
| `--auto-update` / `--no-auto-update` | Checks for a new wstunnel release once a month (systemd timer) and installs it. Only within the **same major version**. If the service fails afterwards, the previous version is restored | wstunnel is downloaded from GitHub, so system updates never touch it. Major versions have renamed flags before (v10 → v11), so those stay manual |

- Daily security updates are switched on in both cases. Raspberry Pi OS doesn't have them by default.
- **Without a terminal** (e.g. `ssh server 'sudo ./setup-server.sh …'`), the script can't ask and uses the recommended **yes**.
- Run it again any time to change your answers.
- Update wstunnel by hand: `sudo pilink-update-wstunnel`. Log of the monthly run: `journalctl -u pilink-wstunnel-update`.

## Managing devices

- **Add a device:** `sudo ./server/add-client.sh phone`. Give every device its own client, never share one.
- **Remove a device:** `sudo wg set wg0 peer <its public key> remove`. Also delete its `[Peer]` block from `/etc/wireguard/wg0.conf` and its folder in `/etc/pilink/clients/`.

## Security

- **Encryption is WireGuard only.** It uses Curve25519, ChaCha20-Poly1305 and BLAKE2s. Every device also gets a **pre-shared key** as an extra layer.
- **A real TLS certificate.** The client verifies it (`--tls-verify-certificate`), so a network that intercepts HTTPS cannot sit in the middle unnoticed.
- **The secret path** (`/etc/pilink/stealth-path`) acts as a second password. Without it Caddy only serves the decoy login page and a fake API.
- **Nothing extra is exposed.** wstunnel only listens on `127.0.0.1`, and WireGuard ignores packets it can't authenticate.
- **What stays secret:** the `.conf` files (private key, PSK, secret path) and everything in `/etc/pilink`. None of it belongs in git, a chat or an issue. `.gitignore` blocks `*.conf` files.
- **What the network can still see:** that you connect to your domain on port 443, and how much data flows. If your domain contains your name, they can see that too.

**What an admin, a scanner or a brute-forcer can actually do is explained in [docs/security.md](docs/security.md).**

## Troubleshooting

Everything that went wrong while building and testing PiLink, and how it is
handled now, is in **[docs/troubleshooting.md](docs/troubleshooting.md)**.

Logs:

```bash
journalctl -t pilink -u pilink-transport -e          # laptop (network-menu mode)
cat /var/log/pilink-wstunnel.log                      # laptop (terminal mode)
# Windows: C:\ProgramData\PiLink\wstunnel.log
journalctl -u pilink-stealth -u caddy -e              # server
```

## License

[GPL-3.0](LICENSE). Notes on the software PiLink uses are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
