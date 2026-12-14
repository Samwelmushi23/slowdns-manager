# Installation guide

[← Back to README](../README.md)

This guide takes you from an empty VPS to a working SlowDNS + V2Ray server.

> [!TIP]
> Prefer to install one part at a time, or did the one-command install fail at a step? Use the **[step-by-step installation](STEP-BY-STEP.md)** — it installs each part on its own and explains what it is.

## 1. Get a server

> [!WARNING]
> Use a **separate VPS**. The script takes over UDP port 53, the firewall and SSH settings. Never install it on a server that runs a website or other services.

| | Recommended |
|---|---|
| System | Ubuntu 22.04 / 24.04 or Debian 12 |
| Virtualization | **KVM** (OpenVZ/LXC often can't load BBR or the iptables `raw` table) |
| Size | 1 vCPU, 1 GB RAM is enough |
| Network | Public IPv4 |
| Firewall | **UDP 53** and your SSH port allowed in the provider's firewall / security group |
| Location | Close to your users — a shorter round trip means a faster DNS tunnel |

## 2. Create the DNS records

At your domain provider (Cloudflare, Namecheap, …) add:

| Type | Name | Value | Notes |
|---|---|---|---|
| **A** | `ns` → `ns.yourdomain.com` | your server IP | On Cloudflare: **DNS only** (grey cloud) |
| **NS** | `t` → `t.yourdomain.com` | `ns.yourdomain.com` | This is your **tunnel domain** |

DNS changes can take a few minutes to a few hours to spread.

Check them from any computer:

```bash
dig +short A ns.yourdomain.com     # should print your server IP
dig +short NS t.yourdomain.com     # should print ns.yourdomain.com.
```

## 3. Install

Log in to the server as root and run:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/Samwelmushi23/slowdns-manager/main/install.sh)
```

The menu opens. Choose **1 › Install / Reinstall** and answer:

| Question | Example |
|---|---|
| Nameserver domain (A record) | `ns.yourdomain.com` |
| Tunnel domain (NS record) | `t.yourdomain.com` |
| Mode | `1` — V2Ray (recommended) |

The installer then runs everything by itself (about 2–5 minutes, mostly compiling dnstt):

```
✔ System packages
✔ Go toolchain
✔ Build dnstt (KCP patch)
✔ Xray core (V2Ray)
✔ Tunnel keys
✔ Network tuning
✔ SSH server
✔ Free port 53
✔ Firewall (UDP 53, SSH 22)
✔ Tunnel running  (V2Ray · MTU 512 · KCP 512)
```

Full output is saved in `/var/log/dnstt/install.log`.

If one of these steps fails, you don't have to start again: fix the cause, then run just that step — for example `slowdns --step go` — and choose **1 › Install / Reinstall** again. See **[step-by-step installation](STEP-BY-STEP.md)**.

## 4. Create a user

Answer **Y** to *Create the first user now?* — or later: **2 › Users › Add V2Ray user**.

The script prints a settings card with everything the phone needs. Continue with **[HTTP Custom setup](HTTP-CUSTOM.md)**.

**2 › Users › List users** shows everyone with their expiry:

<img src="../assets/screenshots/users.png" alt="Users list" width="620">

## Reinstalling / updating

Run the installer command again, then **1 › Install / Reinstall**. Answer **Y** to *Keep existing keys?* so old client configs keep working. Users are kept.

## Uninstalling

**10 › Uninstall** removes dnstt, Xray, tunnel users, tuning and firewall rules, and gives port 53 back to the system. The SSH firewall rule is kept on purpose so you can't lock yourself out.

## Files

| Path | What |
|---|---|
| `/etc/slowdns/settings.conf` | Settings (mode, domains, MTU, KCP…) |
| `/etc/slowdns/users.db` | Users (private, root only) |
| `/etc/dnstt/server.key`, `server.pub` | Tunnel keys |
| `/usr/local/etc/xray/config.json` | Xray config (generated from users.db) |
| `/var/log/dnstt/` | Logs |
