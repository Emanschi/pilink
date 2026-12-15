# PiLink on Linux

Connect a Linux laptop in stealth mode. Afterwards you click **PiLink** in the normal
network menu, just like a Wi-Fi network. You can also use the terminal.

Tested on Arch/CachyOS with NetworkManager. It should work on any distribution with
NetworkManager and systemd.

## What you need

| What | Where it comes from |
|---|---|
| A PiLink server | [Oracle Cloud](oracle-cloud.md) or [Raspberry Pi](raspberry-pi.md) |
| Your own config `pilink-<name>.conf` | `sudo ./server/add-client.sh <name>` on the server (one config **per device**) |
| `wireguard-tools` | `sudo pacman -S wireguard-tools` or `sudo apt install wireguard-tools` |
| This repository on the laptop | `git clone` or download the ZIP |

Without systemd-resolved (some Arch setups) you also need `openresolv`; see
[troubleshooting](troubleshooting.md).

## 1. Get the config onto the laptop

The config contains your private key and the server's secret path. Treat it like a password.

```bash
scp user@server:pilink-laptop.conf ~/ && chmod 600 ~/pilink-laptop.conf
ssh user@server 'rm ~/pilink-laptop.conf'     # remove the copy on the server
```

## 2. First connection from the terminal

This installs `wstunnel` and checks that everything works:

```bash
sudo ./client/stealth-connect.sh up ~/pilink-laptop.conf
```

You should see **"Connected in stealth mode"**. Check:

```bash
ping -c3 10.77.0.1                          # the server, through the tunnel
curl -4 https://ifconfig.me                 # must show the server's IP
curl -6 -m5 https://ifconfig.me || echo "no IPv6 – good, nothing leaks"
```

Then disconnect again:

```bash
sudo ./client/stealth-connect.sh down ~/pilink-laptop.conf
```

If you only want the terminal, you're done: `up` and `down` are all you need.

## 3. Add PiLink to the network menu (recommended)

```bash
sudo ./client/nm/install-nm.sh ~/pilink-laptop.conf
```

From now on, **PiLink** shows up under VPN in your network menu (KDE, GNOME, …). Click
it to connect or disconnect. In the background, a dispatcher starts and stops wstunnel
on its own.

What the installer sets up, and why:

- **`wireguard.fwmark 0xca6c`**: wstunnel's own connection to the server bypasses the tunnel. No route juggling is needed, and changing Wi-Fi networks just works.
- **IPv6 address `fd77::2`**: IPv6 goes into the tunnel and is dropped there instead of leaking past the VPN.
- **DNS through the tunnel** (`~.`), so the local network doesn't see your DNS lookups.
- If the server is a Tailscale Funnel server (`*.ts.net`), Tailscale is paused while PiLink is connected.

## Logs

```bash
journalctl -t pilink -u pilink-transport -e     # network-menu mode
cat /var/log/pilink-wstunnel.log                # terminal mode
```

Common problems and fixes are in [troubleshooting.md](troubleshooting.md).

## Remove

```bash
nmcli connection delete PiLink
sudo systemctl disable --now pilink-transport
sudo rm -f /etc/NetworkManager/dispatcher.d/50-pilink /etc/NetworkManager/dispatcher.d/pre-up.d/50-pilink \
           /etc/systemd/system/pilink-transport.service /usr/local/bin/wstunnel
sudo rm -rf /etc/pilink /usr/local/lib/pilink
sudo systemctl daemon-reload
```
