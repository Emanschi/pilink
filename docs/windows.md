# PiLink on Windows

Stealth mode on Windows 10 and 11, with a semi-automatic installer. You pick your config
file, answer two yes/no questions, and afterwards you connect with the normal
**WireGuard app**.

> **Status:** written for Windows 10 (1803 or newer) and Windows 11. It has not been tested
> on many machines yet. If something goes wrong, the [Troubleshooting](#troubleshooting)
> section and the log usually show why.

## What you need

| What | Where it comes from |
|---|---|
| A PiLink server | The person running it, or [oracle-cloud.md](oracle-cloud.md) / [raspberry-pi.md](raspberry-pi.md) |
| Your own config `pilink-<name>.conf` | The server owner runs `sudo ./server/add-client.sh <name>` (one config **per device**) |
| Administrator rights on the PC | Needed for the VPN driver and the background task |

The config is a **secret**: it contains your private key and the server's secret path.
Have it sent to you over a private channel (e.g. a password manager or Signal, not e-mail
or a group chat). Don't share it, and don't use one config on two devices at the same time.

## Install

1. Download this repository: on GitHub, **Code → Download ZIP**. Unzip it.
2. Open the folder `client\windows` and double-click **`Install-PiLink.cmd`**.
   - If Windows shows **"Windows protected your PC"**, click **More info → Run anyway**.
     This appears for every script downloaded from the internet.
   - Confirm the administrator prompt (UAC).
3. A file picker opens: select your `pilink-<name>.conf`.
4. Answer the questions:
   - **Install the WireGuard app?** Only asked if it is missing. It comes from winget or from
     wireguard.com.
   - **Test the connection now?** The installer connects for a few seconds, checks that the
     server answers, shows your public IP and disconnects again.
5. When it says **Done**, you can delete the downloaded `.conf`. A copy is kept in
   `C:\Program Files\PiLink`, and only administrators can read it.

The installer only asks for the server name and the secret path if the config doesn't
contain them. That is the case with `direct.conf`, which you shouldn't need.

### Without double-clicking (PowerShell)

```powershell
cd <unzipped folder>\client\windows
powershell -ExecutionPolicy Bypass -File .\install-pilink.ps1 -Config "$HOME\Downloads\pilink-laptop.conf"
```

Options: `-Name <tunnel name>` (default `PiLink`), `-NoTest`, `-Uninstall`.

## Daily use

Open the **WireGuard** app, select **PiLink** and click **Activate**. Click **Deactivate** to
turn it off. That's all: the background part starts on its own with Windows.

Check that it works: while connected, https://ifconfig.me should show the server's IP.

## What the installer does

| Step | Details |
|---|---|
| WireGuard app | Installs it if missing (winget, otherwise the official installer) |
| wstunnel | Newest 11.x release from GitHub for your CPU, into `C:\Program Files\PiLink` |
| Background task | Scheduled task **"PiLink wstunnel"**, runs as SYSTEM at boot. It keeps `wstunnel` listening on `127.0.0.1:51820`. It only connects to the server while the tunnel is active. Without traffic there is no connection. |
| Tunnel config | Rewrites your config for Windows (see below) and imports it into the WireGuard app |
| Permissions | `C:\Program Files\PiLink` and `C:\ProgramData\PiLink` (log) can only be read by administrators |

### Why the config is rewritten

The tunnel carries **all** traffic. On Linux, PiLink tags wstunnel's own connection
(fwmark) so it doesn't loop back into the tunnel. Windows has nothing like that, so the
installer changes the config:

- **`AllowedIPs`**: "everything except the server's IP and one DNS-over-HTTPS server". This
  means about 60 address ranges instead of `0.0.0.0/0`. As a result, wstunnel's connection
  to the server goes out directly, and everything else goes through the tunnel.
- **DNS-over-HTTPS for wstunnel** (`9.9.9.9`, or `1.1.1.1` if your tunnel DNS is already
  9.9.9.9): this lets wstunnel find the server even when the tunnel is down. Your normal
  DNS (the `DNS =` line) still goes through the tunnel.
- **IPv6**: the tunnel gets an internal IPv6 address and the IPv6 routes. IPv6 traffic
  therefore ends up in the tunnel and is dropped there, instead of bypassing the VPN.
  Websites fall back to IPv4.
- **`Endpoint = 127.0.0.1:51820`**, **`MTU = 1280`**.

Two consequences:

- **The WireGuard app shows no "Block untunneled traffic" (kill switch) checkbox.** That
  option only exists for `0.0.0.0/0`, which would block wstunnel. If the tunnel drops,
  traffic goes out unprotected until you reconnect.
- **If the server's IP changes, run the installer again** with the same config. Otherwise
  wstunnel's connection gets routed into the tunnel, and nothing works while connected. With
  a fixed IP (like the Oracle setup) this doesn't happen.

## Uninstall

Double-click **`Uninstall-PiLink.cmd`**. This removes the tunnel, the background task,
wstunnel and both PiLink folders. The WireGuard app stays; remove it in **Settings → Apps**
if you don't need it anymore.

## Troubleshooting

**Log:** `C:\ProgramData\PiLink\wstunnel.log`. Open it from an administrator PowerShell:
`Get-Content C:\ProgramData\PiLink\wstunnel.log -Tail 30`.

| Symptom | Cause / fix |
|---|---|
| "Windows protected your PC" | Normal for downloaded scripts: **More info → Run anyway**. Or right-click the ZIP → Properties → **Unblock** before unzipping. |
| Script window closes immediately | Start it from PowerShell (see above) to see the error. |
| "wstunnel did not start" | Look at the log. `certificate` errors mean the server name in the config is wrong, or the server has no valid certificate yet. |
| Tunnel active, but no internet; log shows connection errors | The server's IP changed → run the installer again. Or check the server: does `https://<server>/` in a browser show the login page? |
| Tunnel active, handshake never happens | Usually a wrong or deleted client on the server. Ask the server owner to run `sudo wg show` and check your peer. |
| Automatic import didn't work | WireGuard app → **Import tunnel(s) from file** → `C:\Program Files\PiLink\PiLink.conf`. |
| Tailscale is running on the PC | Works with Caddy-mode servers. For a Funnel server (`*.ts.net`), quit Tailscale before connecting. |
| Slow | Depends on the server. Tailscale Funnel servers are capped at a few Mbit/s; see [troubleshooting.md](troubleshooting.md#speed). |

Check the background task: `Get-ScheduledTask "PiLink wstunnel"` (State should be
**Running**). Restart it with `Stop-ScheduledTask "PiLink wstunnel"; Start-ScheduledTask "PiLink wstunnel"`, or simply reboot.
