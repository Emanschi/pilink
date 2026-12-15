# PiLink on Oracle Cloud Free Tier

This is the fastest PiLink setup that costs nothing. A small server in a data
centre has a public IP and a fast connection. Your home internet is not involved
at all, so your home upload speed no longer limits you.

**Time needed:** about 30–45 minutes, most of it clicking through Oracle's console.

**You need:**

- A credit or debit card. Oracle only uses it to verify your identity.
- A domain where you can add a DNS record, e.g. `vpn.example.org`. Any registrar works, and you **don't** have to move the domain anywhere.
  **No domain?** Use a free subdomain from deSEC or DuckDNS: see [free-domain.md](free-domain.md). Then PiLink costs nothing at all. Downside: some strict firewalls block such dynamic-DNS domains ([details](free-domain.md#downside-less-camouflage)).
- A Linux laptop with NetworkManager or `wg-quick`.

> Oracle's console changes now and then. Button names below were correct
> in late 2026. If something looks different, look for the same words nearby.

---

## 1. Create the Oracle account

1. Sign up at **cloud.oracle.com**.
2. **Card check:** your bank asks you to approve a small charge of about 1 USD/EUR from "Oracle". It is only a temporary hold and gets released. Approve it in your banking app, but **only if the merchant is Oracle and the amount is that small**.
3. **Home region:** pick one close to you (e.g. Frankfurt, Amsterdam, Zurich). **You cannot change this later.**

## 2. Create the server (Compute → Instances → Create instance)

Go through the form top to bottom:

| Section | What to choose | Why |
|---|---|---|
| **Placement** | Leave the default availability domain (AD) for now | You might need to change it, see "Out of capacity" below |
| **Advanced options → Capacity type** | **On-demand capacity** | *Preemptible* can be shut down at any time. *Capacity reservation*, *Dedicated host* and *Compute cluster* cost money |
| **Image** | **Change image → Ubuntu → Canonical Ubuntu 24.04**, not "Minimal" | The default is often Oracle Linux or an old Ubuntu (20.04). The scripts need Debian/Ubuntu (`apt`) |
| **Shape** | **Ampere → VM.Standard.A1.Flex**, **1 OCPU, 6 GB RAM** | 1 OCPU already gives 1 Gbit/s of network. Check that the **"Always Free-eligible"** label is shown |
| **Shielded instance** | Leave it off | Not needed for a VPN server, and not supported on every free shape |

**"Out of capacity for shape VM.Standard.A1.Flex"**: the free ARM servers are
often sold out in popular regions. Try these in order:

1. **Placement → Edit → choose AD-2 / AD-3** (if your region has them), then *Create* again. Leave *Fault domain* empty.
2. **Use the small AMD server instead:** *Change shape → Specialty and previous generation → VM.Standard.E2.1.Micro* (also "Always Free-eligible"). It has 1/8 CPU and 1 GB RAM, which is enough for one or two people.
   - If it is **greyed out** ("not compatible with the selected image, or not available in the current availability domain"), switch the availability domain and look again. The Micro shape often exists in only one AD.
   - Pick the image **"Canonical Ubuntu 24.04"** again. Oracle picks the x86 build for you.
3. **Upgrade the account to "Pay As You Go"** (*Billing → Upgrade*). Paid accounts get A1 capacity much more easily. **Staying inside the Always Free limits still costs 0.** Set up a budget alert first (step 6).

**Don't** pick shapes without the "Always Free-eligible" label, such as A2.Flex, E3.Flex or E2.1. They cost money.

### Networking (same form)

1. **Primary network:** *Create new virtual cloud network* (name e.g. `pilink-vcn`).
2. **Subnet:** *Create new public subnet* (name e.g. `pilink-subnet`, keep `10.0.0.0/24`). It must say **public**.
3. **Public IPv4 address:** turn on *Automatically assign public IPv4 address*.
   - **Known console bug:** when the network and subnet are created in the same form, this switch often stays greyed out with "You must select a public subnet". Ignore it and create the instance anyway. You add the IP in step 3.
4. **IPv6:** leave it off. PiLink doesn't need it.

### SSH key (same form)

Choose **Paste public keys** and paste **one line** that starts with `ssh-ed25519 …` or `ssh-rsa …`.

- **Have no key yet?** Create one with `ssh-keygen -t ed25519`, then show it with `cat ~/.ssh/id_ed25519.pub`.
- **Using a password manager's SSH agent** (e.g. 1Password)? `ssh-add -L` prints the public key.
- **Only ever paste the `.pub` part.** The private key never leaves your laptop.

### Cost estimate

The summary may show something like **"Boot volume €1.85/month"**. That is the
list price; the estimate doesn't subtract the free tier ("does not reflect any
tier unit pricing"). Always Free includes **200 GB of block storage**, and the
default boot volume (~47 GB) is far below that. Keep the default size and the
"Balanced" performance setting.

Click **Create**. After 1–3 minutes the instance shows **Running**.

## 3. Give it a public IP (if it has none)

Skip this step if the instance page already shows a **Public IPv4 address**.

1. Instance → **Networking** tab (or *Attached VNICs*) → click the VNIC.
2. **IP administration** (or *IPv4 Addresses*) → **⋮** next to the private IP `10.0.0.x` → **Edit**.
3. **Public IP type: Ephemeral public IP** → **Update**.

An ephemeral IP stays the same through reboots. It only changes if you delete the instance or remove the IP.

## 4. Open ports 80 and 443 in Oracle's firewall

Oracle has **two** firewalls. The script handles the one *on* the server. This
one sits in front of it, and you open it yourself:

**Networking → Virtual cloud networks → pilink-vcn → Security Lists → Default Security List → Add Ingress Rules**

| Source CIDR | IP Protocol | Destination Port Range |
|---|---|---|
| `0.0.0.0/0` | TCP | `443` |
| `0.0.0.0/0` | TCP | `80` |

Port 80 is only used by Let's Encrypt to verify your domain. Leave the existing SSH rule (port 22) in place.

## 5. Point your domain at the server

At your domain registrar or DNS provider, add one record.
**Using a free subdomain (deSEC, DuckDNS)?** Set its IP as described in [free-domain.md](free-domain.md#setup) and skip to the check at the end of this step.

| Type | Name | Value |
|---|---|---|
| **A** | e.g. `vpn` (gives `vpn.example.org`) | the server's public IP |

- Add a **plain DNS record**. Many web hosts also have a "Subdomains" section, but that creates a website folder and points the name at their web server, which is the wrong place.
- **Choose an unremarkable name.** The network you connect from can see it, so something like `sync`, `cdn` or `static` is better than `vpn`.
- Check that it works with `dig +short vpn.example.org`. It should print the server's IP, usually within a few minutes.

## 6. (Recommended) Budget alert

**Billing & Cost Management → Budgets → Create budget**: 1 €/$ per month, with an
e-mail alert at 1 %. If anything ever starts costing money, you hear about it immediately.

## 7. Install PiLink on the server

From the PiLink folder on your laptop:

```bash
# copy the repo to the server (login user on Oracle's Ubuntu image is "ubuntu")
git archive --format=tar HEAD | ssh ubuntu@SERVER_IP 'mkdir -p ~/pilink && tar -xf - -C ~/pilink'

# set up the server (sudo needs no password on Oracle's Ubuntu)
ssh ubuntu@SERVER_IP 'cd ~/pilink && sudo ./server/setup-server.sh --endpoint vpn.example.org --stealth --auto-reboot --auto-update'

# create a client for your laptop and fetch its config
ssh ubuntu@SERVER_IP 'cd ~/pilink && sudo ./server/add-client.sh laptop'
scp ubuntu@SERVER_IP:pilink-laptop.conf ~/ && chmod 600 ~/pilink-laptop.conf
ssh ubuntu@SERVER_IP 'rm ~/pilink-laptop.conf'
```

The setup script notices Oracle's built-in iptables firewall. On its own it:

- opens TCP 80/443,
- allows forwarding for the tunnel,
- saves these rules so they survive a reboot.

Without this, the website would be unreachable and connected clients would have no internet.

**Check the server:**

```bash
curl -I https://vpn.example.org/               # 200 – the decoy page, valid certificate
curl -I https://vpn.example.org/wrong/events   # an error (404/400), never anything else
```

If the decoy page returns **403**, its file isn't readable for Caddy. Current
versions of the script fix this. On older installs run
`sudo chmod 644 /var/www/pilink/index.html`.

## 8. Connect your devices

The server is done. Continue with the client guide for each device:

- **Linux:** [linux.md](linux.md)
- **Windows:** [windows.md](windows.md)

Every further device gets its own config: `sudo ./server/add-client.sh <name>`.

## Keeping it running

The setup takes care of maintenance; see [Automatic maintenance](../README.md#automatic-maintenance).
With `--auto-reboot --auto-update`:

- **Ubuntu security updates** are installed daily. If one needs a reboot (e.g. a new kernel), the server reboots at **04:00 server time**. Oracle VMs run on **UTC**, so that is 05:00 or 06:00 in Central Europe. The VPN is gone for about a minute.
- **wstunnel** is updated monthly within its major version. If the service doesn't come back up, the old version is restored.
- **Certificate:** Caddy renews it on its own. Ports 80/443 must stay open for that.
- **Idle instances:** Oracle may reclaim Always Free instances that sit almost unused for a long time. Using the VPN regularly, or upgrading to Pay As You Go, avoids this.
