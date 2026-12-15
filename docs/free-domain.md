# No domain? Use a free subdomain

PiLink needs a name that points at your server, so Let's Encrypt can issue a certificate.
You don't have to buy a domain. A free subdomain like `myname.dedyn.io` works the same
way. Together with Oracle's free tier, the whole setup costs **nothing**.

## Recommended providers

| Provider | Your name looks like | Sign-up | Notes |
|---|---|---|---|
| **[deSEC](https://desec.io)** – recommended | `something.dedyn.io` | e-mail | Non-profit from Berlin, privacy-focused, no expiry, no ads |
| **[DuckDNS](https://www.duckdns.org)** | `something.duckdns.org` | GitHub, Google, Reddit or X account | Very simple, up to 5 names |
| [dynv6](https://dynv6.com) | `something.dynv6.net` | e-mail | Alternative if the others are down |

All three are free, keep working without any monthly confirmation, and are on the
[Public Suffix List](https://publicsuffix.org). That matters: Let's Encrypt then treats your
subdomain as its own domain. Providers that are **not** on that list share one certificate
limit with all their other users, and your certificate can fail with a "too many
certificates" error. Examples are some shared domains on FreeDNS (afraid.org).

Avoid **No-IP** (`ddns.net`): its free names expire unless you confirm them every 30 days.

## Setup

### deSEC

1. Sign up at [desec.io](https://desec.io) and choose **"dynDNS account"** with a name like `photos-anna.dedyn.io`.
2. The sign-up e-mail contains a **token**. Treat it like a password.
3. Point the name at your server:
   - **Oracle Cloud (fixed IP):** run this once from any computer:
     ```bash
     curl --user photos-anna.dedyn.io:TOKEN "https://update.dedyn.io/?myipv4=SERVER_IP&myipv6=preserve"
     ```
   - **Raspberry Pi at home (changing IP):** see [Keep the IP up to date](#keep-the-ip-up-to-date-home-server-only).

### DuckDNS

1. Log in at [duckdns.org](https://www.duckdns.org) and add a name, e.g. `photos-anna`.
2. **Oracle Cloud (fixed IP):** type the server's public IP into the **current ip** field and click **update ip**. That's all.
3. **Raspberry Pi at home:** see below.

Check after a few minutes: `dig +short photos-anna.dedyn.io` (or `.duckdns.org`) prints your server's IP.

Then use the name as the endpoint:

```bash
sudo ./server/setup-server.sh --endpoint photos-anna.dedyn.io --stealth --auto-reboot --auto-update
```

## Keep the IP up to date (home server only)

A cloud server keeps its IP. A home connection usually gets a new one now and then, so the
Pi has to tell the provider. Add one line to root's crontab on the Pi (`sudo crontab -e`).
It runs every 5 minutes and only sends something to the provider:

```bash
# deSEC
*/5 * * * * curl -4 -fsS --user photos-anna.dedyn.io:TOKEN "https://update.dedyn.io/?myipv6=preserve" >/dev/null
# or DuckDNS (the token is shown on duckdns.org after login)
*/5 * * * * curl -4 -fsS "https://www.duckdns.org/update?domains=photos-anna&token=TOKEN&ip=" >/dev/null
```

Many routers (e.g. FritzBox) can also do this themselves. Look for "Dynamic DNS" in the
router's settings.

## Downside: less camouflage

A free subdomain works just as well technically. But the network you connect from sees the
name, e.g. `photos-anna.duckdns.org`:

- **Some company and school firewalls block "Dynamic DNS" domains as a category**, or
  flag them. On such a network, PiLink then doesn't connect at all, even though the
  traffic itself looks like normal HTTPS.
- A home-grown name on `duckdns.org` looks more like "someone's private server" than a
  normal website does.

For home, travelling, hotels and most public Wi-Fi this doesn't matter. If you mainly
want to get through **strict** networks, a cheap own domain (a few euros a year) is
worth it. You can switch later: create a new name, run `setup-server.sh` again with the
new `--endpoint`, and create new client configs.

Either way: **choose an unremarkable name.** Something like `photos-anna` or `cloud-sync`
fits the decoy page. Avoid `vpn` or your full name.
