# PiLink on a Raspberry Pi at home

Use this setup if you want to **appear with your home IP** or **reach devices in
your home network** (printer, NAS, a 3D printer's web UI …).

**Speed limit:** all your traffic goes through your home connection's **upload**.
Downloading 100 MB on the laptop means your home connection uploads 100 MB. If
you need speed more than your home IP, use the [cloud server](oracle-cloud.md).

**Tested on:** Raspberry Pi 3 B+ with Raspberry Pi OS Bookworm (32-bit, armv7).
64-bit Pi OS works the same way.

---

## Before you start

1. Install Raspberry Pi OS and enable SSH.
2. Copy this repo to the Pi:
   ```bash
   git archive --format=tar HEAD | ssh pi@raspberrypi.local 'mkdir -p ~/pilink && tar -xf - -C ~/pilink'
   ```
3. **Check which ports are already in use** on the Pi:
   ```bash
   sudo ss -tlnp
   ```
   - On **OctoPi**, OctoPrint already owns ports 80/443 and the webcam uses 8080. PiLink's wstunnel therefore uses **8765**, and the setup **refuses to start** if that port is taken.
   - If something else already uses 80/443, you can't use variant A (Caddy) on this Pi. Use variant B (Funnel) instead, or move the other service.

Then decide: **can you forward ports on your router?**

- If you're on **Starlink**, mobile internet or a fibre line with **CGNAT**, you usually can't. Use **B**.
- To check, compare the WAN IP your router shows with `curl -4 ifconfig.me`. If they differ, you're behind CGNAT.

---

## A) With port forwarding

You need a domain name that points at your home IP. A free subdomain from deSEC or
DuckDNS is enough. Home IPs change now and then, so the name has to be kept up to date
(one cron line or your router): see [free-domain.md](free-domain.md#keep-the-ip-up-to-date-home-server-only).
Note that some strict firewalls block dynamic-DNS domains ([details](free-domain.md#downside-less-camouflage)).

```bash
cd ~/pilink
sudo ./server/setup-server.sh --endpoint vpn.example.org --stealth --auto-reboot --auto-update
sudo ./server/add-client.sh laptop
```

On your router, forward these ports to the Pi:

| Port | Protocol | Needed for |
|---|---|---|
| 443 | TCP | Stealth mode (HTTPS) |
| 80 | TCP | Let's Encrypt certificate checks |
| 51820 | UDP | Optional: direct mode (phone app, normal networks) |

Check: open `https://vpn.example.org` in a browser. You should see the decoy
page without any certificate warning. Certificate log: `journalctl -u caddy -f`.

Then fetch `~/pilink-laptop.conf` and continue with the client guide:
[Linux](linux.md) or [Windows](windows.md).

---

## B) Without port forwarding: Tailscale Funnel

Tailscale Funnel publishes one local port of your Pi on the internet under
`https://<pi-name>.<your-tailnet>.ts.net`, with a valid certificate, and nothing
needs to be opened on your router. It also works on networks that block the
Tailscale *app* itself, because Funnel is just HTTPS.

**Downside:** Tailscale throttles Funnel. We measured **about 3–5 Mbit/s**, even
though the home line could do 20 Mbit/s upload. That's fine for chat and
browsing, but slow for anything bigger.

1. Install Tailscale on the Pi and log in:
   ```bash
   curl -fsSL https://tailscale.com/install.sh | sh
   sudo tailscale up
   ```
2. Allow Funnel for your tailnet. The first `tailscale funnel` command prints a link to the admin console if this is still off.
3. Run the setup:
   ```bash
   cd ~/pilink
   sudo ./server/setup-server.sh --funnel
   sudo ./server/add-client.sh laptop
   ```
   The script reads the Pi's `*.ts.net` name by itself, starts wstunnel, checks that it really runs, and only then turns Funnel on.

**Important on the laptop:** while Tailscale is running on the laptop,
`*.ts.net` names resolve to the *tailnet* address instead of the public Funnel
address, and the connection fails.

- The **network-menu** variant handles this: it pauses Tailscale while PiLink is connected and turns it back on afterwards.
- In **terminal** mode, run `sudo tailscale down` before connecting.

Check from a device that is **not** in your tailnet (e.g. a phone on mobile data):
`https://<pi-name>.<tailnet>.ts.net/` must **not** show any other service of your
Pi. A request to `/wrong/events` must return an error.

---

## C) Tailscale only (no PiLink transport)

If Tailscale itself isn't blocked where you are, you don't need the stealth
part at all. Make the Pi an exit node:

```bash
sudo ./server/setup-server.sh --endpoint dummy --tailscale
```

Approve the exit node in the Tailscale admin console, then select the Pi as
**Exit Node** in the Tailscale app on your device.
