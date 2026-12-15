<p align="center">
  <img src="assets/banner.svg" alt="SlowDNS Manager — DNSTT + V2Ray" width="100%">
</p>

<p align="center">
  <img src="https://img.shields.io/badge/version-9.4.0-38bdf8?style=for-the-badge" alt="Version 9.4.0">
  <img src="https://img.shields.io/badge/Debian%20%7C%20Ubuntu-supported-a78bfa?style=for-the-badge&logo=linux&logoColor=white" alt="Debian | Ubuntu">
  <a href="https://github.com/Samwelmushi23/slowdns-manager/actions/workflows/shellcheck.yml"><img src="https://img.shields.io/github/actions/workflow/status/Samwelmushi23/slowdns-manager/shellcheck.yml?branch=main&label=ShellCheck&style=for-the-badge" alt="ShellCheck"></a>
  <img src="https://img.shields.io/badge/license-MIT-22c55e?style=for-the-badge" alt="MIT License">
</p>

<p align="center">
  <b>One script to run a SlowDNS (dnstt) server with V2Ray (VLESS) or SSH — tuned for 512-byte DNS networks.</b><br>
  Install in one command · manage users from a menu · built-in speed tools
</p>

<p align="center">
  <a href="#-quick-install">Quick install</a> •
  <a href="docs/STEP-BY-STEP.md">Step-by-step install</a> •
  <a href="#-features">Features</a> •
  <a href="#-screenshots">Screenshots</a> •
  <a href="docs/HTTP-CUSTOM.md">HTTP Custom setup</a> •
  <a href="docs/SPEED-TUNING.md">Speed tuning</a> •
  <a href="docs/TROUBLESHOOTING.md">Troubleshooting</a>
</p>

---

## ⚡ Quick install

There are two ways to install. Both give the same result.

### Option A — one command (easiest)

On a **fresh Debian / Ubuntu VPS**, as root:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/Samwelmushi23/slowdns-manager/main/install.sh)
```

<details>
<summary>No curl? Use wget</summary>

```bash
wget -qO install.sh https://raw.githubusercontent.com/Samwelmushi23/slowdns-manager/main/install.sh && bash install.sh
```
</details>

Then open the menu any time with **`menu`** or **`slowdns`**.

> [!WARNING]
> Use a **separate server** for this. The script takes over UDP port 53, changes firewall rules and SSH settings — don't run it on a server that hosts a website or other services.

Full guide: **[docs/INSTALL.md](docs/INSTALL.md)**

### Option B — step by step (recommended if Option A fails, or to learn what gets installed)

Install each part on its own, check it, and redo only the part that fails:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/Samwelmushi23/slowdns-manager/main/install.sh) --no-menu
slowdns --step packages    # 1. system packages (curl, git, jq, iptables, openssh…)
slowdns --step go          # 2. Go — needed to build dnstt
slowdns --step dnstt       # 3. build the dnstt tunnel with the KCP patch
slowdns --step xray        # 4. Xray for V2Ray mode (skip if you only use SSH)
slowdns --step tuning      # 5. UDP buffers, BBR
slowdns --step ssh         # 6. SSH server settings
menu                       # 7. choose 1 › Install / Reinstall to set your domains and start
```

`slowdns --check` shows what is installed and the next command to run at any time.
Every step explained, with the exact commands it runs: **[docs/STEP-BY-STEP.md](docs/STEP-BY-STEP.md)**

---

## ✨ Features

| | |
|---|---|
| 🔀 **Two tunnel modes** | **V2Ray** (VLESS + WebSocket) or **SSH**, over the same SlowDNS tunnel — switch any time |
| ⚡ **Adjustable KCP window** | dnstt is patched at build time so the in-flight window can be tuned from the menu (biggest speed lever on slow DNS paths) |
| 🚫 **Conntrack-free port 53** | dnstt answers UDP 53 directly; DNS packets skip Linux connection tracking — no NAT redirect, no table to fill up |
| 📦 **Tuned for 512-byte packets** | 4 MB default UDP buffers, BBR + fq on the internet side, one clean sysctl profile |
| 👥 **User management** | V2Ray users (UUID) and SSH users (password), expiry dates, renew, delete — expired users removed automatically every hour |
| 📱 **Ready-made client settings** | Every user gets a settings card for HTTP Custom plus a `vless://` link |
| 📊 **Real monitoring** | Live speed test, UDP packet-drop counters, service status, logs |
| 🛡️ **Safe by design** | Keeps your tunnel keys on reinstall, validates every Xray config before applying it, clean uninstall that gives port 53 back |

### What gets installed

| Part | What it does |
|---|---|
| **dnstt** | The DNS tunnel — `dnstt-server` listens on UDP 53 and carries your traffic inside DNS packets. Built from source with **Go** |
| **Xray** | The engine behind **V2Ray** — runs **VLESS + WebSocket** on `127.0.0.1` behind dnstt (V2Ray mode) |
| **OpenSSH** | Normal SSH server, used by SSH mode |
| **Network tuning** | Big UDP buffers + BBR so 512-byte DNS bursts aren't dropped |

More detail: [What gets installed](docs/STEP-BY-STEP.md#what-gets-installed).

### How it works

```
 Phone (HTTP Custom)
   │  V2Ray / SSH traffic, wrapped in DNS queries (≤512 bytes)
   ▼
 Carrier DNS resolver  (e.g. 169.255.187.58)
   │
   ▼
 Your VPS ── UDP 53 ──► dnstt-server ──► Xray VLESS+WS (127.0.0.1)  ──► Internet
                                     └─► OpenSSH         (SSH mode)
```

---

## 📸 Screenshots

<table>
  <tr>
    <td width="50%" valign="top"><img src="assets/screenshots/main-menu.png" alt="Main menu"><p align="center"><sub>Main menu with live status</sub></p></td>
    <td width="50%" valign="top"><img src="assets/screenshots/install.png" alt="Installation"><p align="center"><sub>One-pass installation</sub></p></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="assets/screenshots/user-config.png" alt="User config"><p align="center"><sub>Ready-made HTTP Custom settings</sub></p></td>
    <td width="50%" valign="top"><img src="assets/screenshots/status.png" alt="Status"><p align="center"><sub>Status and UDP packet drops</sub></p></td>
  </tr>
</table>

---

## 🌐 DNS records

Add these at your domain provider (replace with your domain and server IP):

| Type | Name | Value |
|---|---|---|
| **A** | `ns.yourdomain.com` | your server IP |
| **NS** | `t.yourdomain.com` | `ns.yourdomain.com` |

`t.yourdomain.com` is your **tunnel domain** — it goes in the **NS** field of the app.

---

## 🧭 Menu overview

| # | Option | What it does |
|---|---|---|
| 1 | Install / Reinstall | Builds dnstt, installs Xray, tunes the system, starts everything (skips parts already installed step by step) |
| 2 | Users | Add V2Ray / SSH users, list, show config, renew, delete |
| 3 | Tunnel mode | Switch V2Ray ⇄ SSH |
| 4 | Speed & settings | KCP window, MTU, client DNS resolver, re-apply tuning |
| 5 | Server info | Domains, public key, DNS records |
| 6 | Status & packet drops | Services, tuning, UDP drops measured live |
| 7 | Live speed test | Per-second speed while a phone downloads |
| 8 | Logs | dnstt, Xray, install and manager logs |
| 9 | Restart services | Restart dnstt, Xray and SSH |
| 10 | Uninstall | Removes everything and restores system DNS |

---

## 📱 Client setup (HTTP Custom)

Short version — full guide in **[docs/HTTP-CUSTOM.md](docs/HTTP-CUSTOM.md)**:

1. **V2Ray** → import the `vless://` link from the user card (or fill in UUID, `ws`, path, host = tunnel domain, TLS off)
2. **SlowDNS** → DNS `udp://169.255.187.58:53` · NS = tunnel domain · public key
3. **KCP window** → same as the server (default 512), if your app version has it
4. Connect

---

## 🚀 Speed

DNS tunnels are slow by nature: every byte travels inside small DNS packets through your carrier's resolver. Realistic results through a 512-byte-only carrier are **hundreds of kbps to a few Mbps**, depending on the resolver.

The biggest lever is the **KCP window** — test 256 / 512 / 1024 with the live speed test and keep the best. See **[docs/SPEED-TUNING.md](docs/SPEED-TUNING.md)**.

---

## 📋 Requirements

- Debian 11+ or Ubuntu 20.04+ (Ubuntu 22.04 / 24.04 or Debian 12 recommended), **KVM** VPS
- 1 vCPU, 1 GB RAM, public IPv4
- **UDP port 53 open** in the provider's firewall / security group
- A domain where you can create A and NS records

---

## 📚 Documentation

| Guide | |
|---|---|
| [Installation](docs/INSTALL.md) | Server, DNS records, install, first user |
| [Step-by-step install](docs/STEP-BY-STEP.md) | Install each part on its own, what each part is, how to check it |
| [HTTP Custom setup](docs/HTTP-CUSTOM.md) | Phone configuration step by step |
| [Speed tuning](docs/SPEED-TUNING.md) | KCP window, MTU, reading the drop counters |
| [Troubleshooting](docs/TROUBLESHOOTING.md) | Fixes for common problems |
| [Changelog](CHANGELOG.md) | What changed in each version |

---

## 🙏 Credits

- [dnstt](https://www.bamsoftware.com/software/dnstt/) by David Fifield — the DNS tunnel
- [Xray-core](https://github.com/XTLS/Xray-core) — VLESS / WebSocket
- Original project: [Samwelmushi/slowdns-manager](https://github.com/Samwelmushi/slowdns-manager)

## 📄 License

[MIT](LICENSE) © Samwelmushi — **Created By THE KING 👑 💯**
