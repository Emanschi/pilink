# Instructions for AI coding agents (Claude Code, Codex, Cursor, …)

This file tells an agent how to install PiLink for a human. The human-readable
overview is [README.md](README.md). The detailed guides are in [docs/](docs/).

## What PiLink is

A WireGuard VPN to the user's own server. In stealth mode, WireGuard is carried
inside a WebSocket over TLS on port 443 (wstunnel behind Caddy or Tailscale
Funnel), so it works on networks that block VPNs. There is no custom
cryptography, only shell scripts that set up existing tools.

| Where | Script | Runs as |
|---|---|---|
| server | `server/setup-server.sh` | root |
| server | `server/add-client.sh <name>` | root |
| Linux client, terminal | `client/stealth-connect.sh up/down <conf>` | root |
| Linux client, NetworkManager menu | `client/nm/install-nm.sh <conf>` | root |
| Windows client | `client/windows/Install-PiLink.cmd` (wraps `install-pilink.ps1`) | Administrator (self-elevates) |

## Rules for the agent

1. **The human types sudo passwords.** Give them the command, or start it in a terminal where they type the password. Never ask for a password in chat.
2. **Client configs are secrets.** A `*.conf` holds the WireGuard private key, the PSK and the secret stealth path. Never commit it (`.gitignore` blocks it), and never paste it into chat, logs or issues. Move it with `scp`, then `chmod 600`. Don't print `/etc/pilink/stealth-path`.
3. **Before publishing anything, check what listens on that port** (`sudo ss -tlnp`). `setup-server.sh` aborts if its internal port (8765) is taken. Don't work around that check, or some other service (e.g. a webcam) ends up public.
4. **Account actions belong to the human.** That covers cloud sign-up, card verification, DNS changes and paid upgrades. Tell them exactly where to click and wait for them.
5. **Test risky network changes with a rollback.** On the laptop, connect, check, and disconnect again if the check fails. A broken tunnel takes the user's internet, and with it your own connection.
6. None of the example values (`vpn.example.org`, IPs) are real. Every user has their own.

## Step 1: choose the setup (ask the human)

- **Want speed, or can't forward ports at home** (Starlink, LTE and many fibre lines use CGNAT)? → **Cloud server**, see [docs/oracle-cloud.md](docs/oracle-cloud.md):
  ```bash
  setup-server.sh --endpoint <domain> --stealth
  ```
  The human must also open TCP 80/443 in the provider's firewall (Oracle: Security List) and create a DNS A record.
  If they have no domain, suggest a free subdomain (deSEC `*.dedyn.io` or DuckDNS), see [docs/free-domain.md](docs/free-domain.md). Mention that strict networks sometimes block dynamic-DNS domains.
- **Wants their home IP or LAN access, and can forward ports?** → Pi with `--endpoint <domain> --stealth`. Forward TCP 443 and 80 (optionally UDP 51820).
- **Home server, no port forwarding?** → Pi with `--funnel`. Tailscale must be logged in on the Pi, and Funnel must be allowed in the tailnet. Warn the human that Funnel is throttled (~3–5 Mbit/s measured).

## Step 2: set up the server

Copy the repo over, e.g.:

```bash
git archive --format=tar HEAD | ssh <user>@<server> 'mkdir -p ~/pilink && tar -xf - -C ~/pilink'
```

Then on the server:

```bash
sudo ./server/setup-server.sh --endpoint vpn.example.org --stealth --auto-reboot --auto-update   # or: --funnel …
sudo ./server/add-client.sh laptop
```

Verify:

```bash
systemctl is-active wg-quick@wg0 pilink-stealth   # both "active" (plus caddy in Caddy mode)
sudo wg show
```

From **outside** (not from inside the tailnet):

- `https://<endpoint>/` returns the decoy page with a valid certificate. A **403** means an old script version; fix it with `chmod 644 /var/www/pilink/index.html`.
- `https://<endpoint>/wrong/events` returns an error (400/404), never another service.

In stealth mode the client config is copied to `~/pilink-<name>.conf` of the sudo user. Fetch it, then delete it on the server.

Pass `--auto-reboot/--no-auto-reboot` and `--auto-update/--no-auto-update` explicitly; otherwise the script prompts. Without a TTY it defaults to yes. Ask the human, and recommend yes to both.

## Step 3: set up the Linux client

```bash
scp <user>@<server>:pilink-laptop.conf ~/ && chmod 600 ~/pilink-laptop.conf
sudo ./client/stealth-connect.sh up ~/pilink-laptop.conf     # installs wstunnel, quick test
sudo ./client/stealth-connect.sh down ~/pilink-laptop.conf
sudo ./client/nm/install-nm.sh ~/pilink-laptop.conf          # optional: network-menu entry "PiLink"
```

Verify while connected:

```bash
ping -c3 10.77.0.1                          # server through the tunnel
curl -4 https://ifconfig.me                 # must be the server's public IP
curl -6 -m5 https://ifconfig.me || true     # must fail – otherwise IPv6 leaks
```

## Windows client

The human double-clicks `client\windows\Install-PiLink.cmd` and picks the config, or runs
`powershell -ExecutionPolicy Bypass -File client\windows\install-pilink.ps1 -Config <conf>`.
Details are in [docs/windows.md](docs/windows.md). Facts that matter when debugging:

- Windows has no fwmark. The installer sets `AllowedIPs` to all of IPv4 *except* the server's IPs and the DoH server wstunnel uses (`9.9.9.9`), plus `::/1, 8000::/1`. **If the server IP changes, re-run the installer.** There is no kill switch.
- wstunnel runs permanently as the SYSTEM scheduled task "PiLink wstunnel" (`run-wstunnel.cmd`). The UDP flow times out after 120 s, so it only talks to the server while the tunnel is up.
- Files: `C:\Program Files\PiLink` (wstunnel, generated conf, admins only); log `C:\ProgramData\PiLink\wstunnel.log`.
- The script needs CRLF line endings (`.gitattributes`). Keep it ASCII-only and compatible with Windows PowerShell 5.1.

## Known pitfalls

Full details are in [docs/troubleshooting.md](docs/troubleshooting.md). The short version:

- **Oracle's Ubuntu image** has iptables `REJECT` rules for INPUT and FORWARD. `setup-server.sh` adds accept rules and saves them. The Security List still has to be opened by the human.
- **Oracle console:** A1 is often "Out of capacity". Try another AD, `VM.Standard.E2.1.Micro`, or a Pay-As-You-Go upgrade. The public IPv4 toggle can stay greyed out when the VCN and subnet are created in the same form; assign an ephemeral public IP on the VNIC afterwards. The cost estimate ignores the free tier.
- **DNS:** create a plain A record, not a web host's "subdomain" (that points at the web host). A Cloudflare Tunnel needs the zone on Cloudflare.
- **`nmcli` reads `wireguard.fwmark` as hex:** always `0xca6c`, never `51820`.
- **NetworkManager auto-activates imported connections** before the rename, so the dispatcher misses them and the internet breaks. The installer disconnects right after the import.
- **IPv6 leak** if the tunnel has no IPv6 address. The installer sets `fd77::2/128`.
- **Tailscale on the client** breaks `*.ts.net` (Funnel) endpoints. The dispatcher pauses it for Funnel servers only.
- **Arch without systemd-resolved:** install `openresolv`, then run `resolvconf -u`.
- **The wstunnel flag is `--dns-resolver-prefer-ipv4`** (v11), not `--dns-prefer-ipv4`.
- **apt lock on fresh cloud VMs** (unattended-upgrades runs right after boot): the setup waits up to 10 minutes.
- **OctoPi:** port 8080 belongs to the webcam. wstunnel uses 8765.
- **Logs:**
  - server: `journalctl -u pilink-stealth -u caddy -e`
  - client: `journalctl -t pilink -u pilink-transport -e`
