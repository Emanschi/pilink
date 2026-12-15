# Troubleshooting and lessons learned

Every problem below actually happened while building and testing PiLink. Each one
lists the symptom, the cause, and what PiLink does about it now.

## Server side

### Funnel published the wrong service (webcam)
- **Symptom:** the public Funnel URL showed a camera stream instead of the tunnel.
- **Cause:** on OctoPi port 8080 belongs to the webcam (mjpg-streamer). wstunnel couldn't bind to it and crashed, but Funnel still forwarded the port, now to the webcam.
- **Now:**
  - wstunnel uses port **8765**.
  - The setup **aborts** if that port is already taken.
  - Funnel is only started after checking that wstunnel is actually running.
- **Lesson:** never publish a port without checking what is listening on it (`sudo ss -tlnp`).

### Cloud server: website unreachable, or clients have no internet
- **Symptom:** ports 80/443 time out, or the tunnel comes up but nothing loads.
- **Cause:** there are two separate firewalls.
  1. Oracle's **Security List** in the console.
  2. Oracle's Ubuntu image ships **its own iptables rules**. These reject everything except SSH (`INPUT … REJECT`) and block all forwarding (`FORWARD … REJECT`).
- **Now:**
  - `setup-server.sh` detects these rules and inserts accept rules for 80/443 and the tunnel in front of them, then saves them (`netfilter-persistent save`).
  - You still open 80/443 in the Security List yourself.

### Decoy page returns 403
- **Cause:** the setup script uses `umask 077` (so keys are private), and that also made `index.html` unreadable for Caddy.
- **Now:** the script explicitly runs `chmod 644` on the page.

### Setup fails with "Could not get lock /var/lib/dpkg/lock-frontend"
- **Cause:** on a fresh cloud VM, Ubuntu's `unattended-upgrades` installs updates in the background right after boot and holds the package lock.
- **Now:** the script waits up to 10 minutes for the lock (`DPkg::Lock::Timeout`).

### Firewall rules added twice on every setup run
- **Cause:** `iptables -C` (check) doesn't accept a rule position, so the check always failed and the rule was inserted again.
- **Now:** the position is stripped for the check. Running the setup again changes nothing.

### Decoy page gives itself away
- **Cause:** an HTML comment and a JavaScript comment in the page source mentioned PiLink and "decoy".
- **Now:**
  - The page contains no such text.
  - The "managed by PiLink" marker lives in `/etc/pilink/decoy-managed`, outside the web root, so it is never served.

### No certificate / Caddy can't get one
- The DNS A record must already point at the server, and port 80 must be reachable from the internet. Check:
  ```bash
  dig +short vpn.example.org
  journalctl -u caddy -f
  ```
- After fixing DNS, run `sudo systemctl reload caddy`. Caddy retries on its own as well.
- Free subdomain providers: prefer ones on the Public Suffix List (deSEC, DuckDNS, dynv6). Others share one Let's Encrypt limit with all their users, so certificates can fail with "too many certificates". See [free-domain.md](free-domain.md).
- A "Subdomains" feature at a web host is **not** the same as a DNS record. It points the name at the host's web server. Create a plain **A record** instead.

### Can't use Cloudflare Tunnel with a domain hosted elsewhere
- A CNAME at your current DNS provider pointing to `…cfargotunnel.com` does **not** work. Cloudflare only routes hostnames in zones it manages, unless you're on an expensive plan.
- Either move the domain's nameservers to Cloudflare, or use a cloud server with a plain A record ([oracle-cloud.md](oracle-cloud.md)).

## Laptop side

### Lost internet right after installing / connecting via the network menu
This happened twice, for two different reasons.

1. **Routes and DNS were applied before wstunnel ran.**
   - NetworkManager sets the tunnel's routes and DNS *before* the `pre-up` dispatcher event, so wstunnel's own DNS lookup and connection went into the not-yet-working tunnel.
   - **Now:** wstunnel marks all its packets (`--socket-so-mark 51820`) and uses its own DNS-over-HTTPS resolver. The WireGuard connection uses `fwmark 0xca6c`, so marked packets always bypass the tunnel. No extra routes are needed.
2. **The connection was auto-activated under the wrong name.**
   - `nmcli connection import` activates the new connection immediately, still called `pilink`. The dispatcher only reacts to `PiLink`, so wstunnel never started.
   - **Now:** the installer disconnects it right after renaming.

**If it happens anyway:** disconnect *PiLink* in the menu, which restores normal routing. Then read the log:

```bash
journalctl -t pilink -u pilink-transport -e
```

### `wireguard.fwmark 51820` doesn't work
- `nmcli` reads this value as **hexadecimal**, so `51820` silently becomes `0x51820`. wstunnel's packets are then routed into its own tunnel.
- Always use `0xca6c`, which is 51820 in hex. The installer does.

### IPv6 leaks past the VPN
- **Symptom:** `curl -6 ifconfig.me` shows your real IPv6 address while PiLink is connected (common on phone hotspots).
- **Cause:** the imported connection had IPv6 disabled, so NetworkManager never routed `::/0` into the tunnel.
- **Now:** the connection gets the address `fd77::2/128`. IPv6 then goes into the tunnel, the server drops it, and apps fall back to IPv4.

### Tailscale on the laptop breaks Funnel mode
- While Tailscale is running, `*.ts.net` names resolve to `100.x.y.z` tailnet addresses, not the public Funnel address.
- **Now:**
  - The network-menu mode pauses Tailscale only for Funnel servers.
  - The terminal script refuses to connect and tells you to run `sudo tailscale down`.

### Stale connection after switching Wi-Fi (terminal mode)
- **Symptom:** after moving from one network to another, nothing works until you reconnect.
- **Cause:** old routes still pointed at the previous gateway, and an orphaned wstunnel still held the port.
- **Now:**
  - `stealth-connect.sh up` always tears down an old connection first.
  - The network-menu mode restarts the transport automatically on network changes.

### Arch Linux: `resolvconf: signature mismatch: /etc/resolv.conf`
- `wg-quick` needs `resolvconf`. On Arch without systemd-resolved, install `openresolv`.
- NetworkManager rewrites `/etc/resolv.conf`, which confuses openresolv. Fix:
  ```bash
  sudo pacman -S openresolv && sudo resolvconf -u
  ```
- The scripts now run `resolvconf -u` automatically.

### wstunnel: unknown option `--dns-prefer-ipv4`
- In wstunnel v10/v11 the flag is called `--dns-resolver-prefer-ipv4`.

### `./client/stealth-connect.sh: command not found`
- Relative paths only work from inside the repo folder. Use the full path, e.g. `sudo ~/pilink/client/stealth-connect.sh up ~/pilink-laptop.conf`.

### First ping takes 1–2 seconds
- That's normal: the connection is being set up. After that it's ~20–100 ms depending on the server's distance.

## Speed

| Setup | Measured |
|---|---|
| Pi at home via Tailscale Funnel | ~3 Mbit/s (Funnel throttling; the Pi was mostly idle) |
| Pi at home, any method | at most your home **upload** (in our case ~20 Mbit/s) |
| Oracle E2.1.Micro over a phone hotspot | ~20 Mbit/s (the hotspot was the limit) |

To measure:

```bash
curl -4 -o /dev/null -w '%{speed_download} bytes/s\n' 'https://speed.cloudflare.com/__down?bytes=50000000'
```
