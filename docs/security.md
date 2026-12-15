# What an attacker sees – threat model

This page walks through what different people can see or try against a PiLink
server, and what actually happens. It was checked against a live server.

## The layers

| Layer | Protects against | Secret it relies on |
|---|---|---|
| TLS (Caddy, Let's Encrypt) | Anyone reading or tampering with traffic on the network | – (public CA certificate, verified by the client) |
| Decoy web app | Someone opening the address and recognising a VPN | – (it's only camouflage) |
| Secret path (~30 random chars) | Probes reaching wstunnel at all | `/etc/pilink/stealth-path` |
| WireGuard + pre-shared key | Everything else – this is the real security | each client's private key and PSK |

The path is camouflage, not the lock. Even someone who knows it gets nowhere without a client key.

## 1. A network admin watching traffic

**What they can see:**
- Your device opens an HTTPS connection to your domain (the name is visible in the TLS handshake).
- When the connection is open and how much data flows.

**What they cannot see:**
- Which websites you visit.
- Any content.
- That WireGuard runs inside the connection.

**If they open the address in a browser**, they see the login page of a private photo library:
- Every login attempt fails with "Incorrect email or password".
- Every other path (`/admin`, `/settings`, …) shows the same login page, the way a single-page web app behaves.
- Nothing in the page source mentions PiLink.

**What can still raise suspicion:**
- **Volume and duration.** A "photo site" that moves gigabytes for hours is unusual. This can't be hidden, only kept plausible.
- **The domain itself.** If it contains your name, or leads to your website, it points to you. A neutral domain or subdomain helps.

## 2. Internet scanners and bots

New certificates are published in public **Certificate Transparency logs**. Bots
watch them and probe new hostnames within minutes. Assume your subdomain **will** be found.

What they get (tested):

| Request | Answer |
|---|---|
| `/`, `/admin`, `/wp-login.php`, `/.env`, any random path | `200`, the login page |
| `/api/server/ping` | `200 {"res":"pong"}` |
| `POST /api/auth/login` | `401 Incorrect email or password` |
| any other `/api/…` | `401 Authentication required` |

- There is **no account system** behind the login.
- Brute-forcing passwords cannot succeed, because no password is correct.
- The page never sends the typed password anywhere.

## 3. Brute-forcing the secret path

- The path is about 30 random letters and digits, roughly **10⁵³ possibilities**. At a billion guesses per second that's still billions of times the age of the universe. It's not a practical attack.
- **And if someone has the path anyway** (e.g. a leaked config file), it only lets them reach the WireGuard port:
  - wstunnel is locked to `127.0.0.1:51820` (`--restrict-to`). It can't reach the internet or any other service on the server.
  - WireGuard silently drops every packet that isn't authenticated with a valid client key **and** PSK. It doesn't even answer.

## 4. Things that really matter

| Risk | Impact | What to do |
|---|---|---|
| A client `.conf` leaks | Someone can use your VPN | Remove that peer (`wg set wg0 peer <key> remove`, delete its block in `wg0.conf`) and create a new client |
| The server is compromised (SSH key stolen, unpatched software) | Attacker sees where your traffic goes, like any VPN provider would | SSH with keys only, keep Ubuntu updated, don't run other services on it |
| Lots of requests (DoS) | A small free VM may slow down | Nothing is exposed. Add rate limiting/fail2ban if it ever becomes a problem |
| Your cloud provider | Knows who you are (payment card) and sees connection metadata | PiLink hides you from the **local network**. It doesn't make you anonymous on the internet |

## Things to avoid

- Don't put the stealth path, private keys or `.conf` files in git, chats, screenshots or issues.
- Don't run other web services on the same hostname: they would show up next to the decoy and give it away.
- Don't change the decoy into something that collects credentials. It is meant to reject everyone.
