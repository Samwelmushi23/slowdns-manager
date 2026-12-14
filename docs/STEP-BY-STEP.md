# Step-by-step installation

[← Back to README](../README.md)

The [one-command install](INSTALL.md) does everything in one go. This guide installs the **same things one part at a time**, so you can:

- see what every part is and why it is needed,
- check that each part worked before going on,
- redo only the part that failed (instead of starting the whole install again).

At the end the result is exactly the same as the one-command install.

---

## What gets installed

| Part | What it is | Why SlowDNS needs it |
|---|---|---|
| **System packages** | Basic Linux tools: `curl`, `wget`, `git`, `jq`, `dnsutils` (dig), `iptables`, `openssh-server`, `cron`, … | Downloading, building, firewall, user expiry, SSH mode |
| **Go** | The Go programming language compiler | dnstt is written in Go and is **built from source** on your server |
| **dnstt** | The DNS tunnel by David Fifield. `dnstt-server` listens on **UDP 53** and hides your traffic inside DNS queries and answers | This *is* the SlowDNS tunnel |
| **KCP patch** | A small change the script makes to dnstt before building it | Lets you change the KCP window (the biggest speed setting) from the menu |
| **Xray** | The engine that speaks the **V2Ray** protocols (VLESS, VMess, …). "V2Ray" in apps like HTTP Custom means this | Runs **VLESS + WebSocket** on `127.0.0.1`, behind dnstt — used in **V2Ray mode** |
| **VLESS + WebSocket** | A light V2Ray protocol: each user is a **UUID**, traffic rides on a WebSocket path | No double encryption inside the tunnel, so it is faster than SSH |
| **OpenSSH** | The normal SSH server | Used by **SSH mode** (classic SlowDNS SSH accounts) |
| **Network tuning** | Kernel settings: big UDP buffers, **BBR** + `fq` | Stops packet drops on bursts of small 512-byte DNS packets |

> **V2Ray or SSH mode?** You only need **one**. V2Ray mode (Xray) is faster and recommended. SSH mode only needs OpenSSH, so you can skip the Xray step if you will only use SSH.

How the parts fit together:

```
 Phone (HTTP Custom)
   │  traffic hidden in DNS queries (≤512 bytes)
   ▼
 Carrier DNS resolver
   │
   ▼
 Your VPS ── UDP 53 ──► dnstt-server ──► Xray VLESS+WS on 127.0.0.1   (V2Ray mode) ──► Internet
                                     └─► OpenSSH on port 22           (SSH mode)
```

---

## Before you start

You need:

- A **fresh Debian 11+ / Ubuntu 20.04+ KVM VPS** with a public IPv4 and **UDP 53 allowed** in the provider's firewall.
- Your **DNS records** made (A record `ns.yourdomain.com` → server IP, NS record `t.yourdomain.com` → `ns.yourdomain.com`). See [Installation guide, step 2](INSTALL.md#2-create-the-dns-records).
- To be logged in as **root** (`sudo -i` if you logged in as another user).

Every step prints ✔ when it worked or ✖ with the last log lines when it failed. The full output of every step is saved in `/var/log/dnstt/install.log`.

---

## Step 1 — Download the manager (without opening the menu)

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/Samwelmushi23/slowdns-manager/main/install.sh) --no-menu
```

No `curl` yet? Use:

```bash
wget -qO install.sh https://raw.githubusercontent.com/Samwelmushi23/slowdns-manager/main/install.sh && bash install.sh --no-menu
```

This only puts the script in `/usr/local/bin` and creates the `slowdns` and `menu` commands. Nothing else changes yet.

**Check where you are** — you can run this after every step:

```bash
slowdns --check
```

```
 ✖ 1. System packages            slowdns --step packages
 ✖ 2. Go toolchain               slowdns --step go
 ✖ 3. Build dnstt (KCP patch)    slowdns --step dnstt
 ✖ 4. Xray core (V2Ray)          slowdns --step xray
 ✖ 5. Network tuning             slowdns --step tuning
 ✖ 6. SSH server                 slowdns --step ssh
 ● 7. UDP port 53                free (set up in Install)
 ✖ 8. Tunnel configured          menu → 1 Install / Reinstall
 ➜ Next step:  slowdns --step packages
```

It always tells you the next command to run.

---

## Step 2 — System packages

```bash
slowdns --step packages
```

<details>
<summary>What this runs</summary>

```bash
apt-get update
apt-get install -y curl wget git ca-certificates jq dnsutils iproute2 iptables \
    openssh-server bc cron unzip procps e2fsprogs ncurses-bin
systemctl enable --now cron
systemctl enable --now ssh
```
</details>

**Check:** `git --version && jq --version && dig -v` — each prints a version.

**If it fails:** the server can't reach the Debian/Ubuntu mirrors. Run `apt-get update` by hand to see the error (often no internet, wrong DNS in `/etc/resolv.conf`, or another `apt` still running — wait and retry).

---

## Step 3 — Go toolchain

```bash
slowdns --step go
```

Skipped automatically if Go 1.21 or newer is already installed.

<details>
<summary>What this runs</summary>

```bash
# amd64 servers (use arm64 on ARM servers)
wget -O /tmp/go1.23.4.linux-amd64.tar.gz https://go.dev/dl/go1.23.4.linux-amd64.tar.gz
rm -rf /usr/local/go
tar -C /usr/local -xzf /tmp/go1.23.4.linux-amd64.tar.gz
echo 'export PATH=$PATH:/usr/local/go/bin' > /etc/profile.d/golang.sh
export PATH=$PATH:/usr/local/go/bin
```
</details>

**Check:** `/usr/local/go/bin/go version` → `go version go1.23.4 linux/amd64`

**If it fails:** the server can't download from `go.dev`. Test with `curl -I https://go.dev/dl/`. If `go.dev` is blocked, install Go from your distro instead (`apt-get install -y golang-go`) — any Go **1.21 or newer** works — then run `slowdns --check` again.

---

## Step 4 — Build dnstt (the tunnel)

```bash
slowdns --step dnstt
```

Takes **1–4 minutes** (compiling). It needs steps 2 and 3 first.

<details>
<summary>What this does</summary>

1. Downloads the dnstt source from `https://www.bamsoftware.com/git/dnstt.git`.
   If that site can't be reached, it gets the same source from the Go module mirror (`proxy.golang.org`).
2. Patches it so the **KCP window** can be set with the `DNSTT_KCP_WINDOW` setting (and enlarges packet queues).
3. Builds `/usr/local/bin/dnstt-server` and `/usr/local/bin/dnstt-client`.
4. If the patch doesn't fit a newer dnstt version, it builds the **stock** dnstt instead — the tunnel works, only the KCP window can't be changed.

Plain stock build by hand (no KCP patch), for reference:

```bash
export PATH=$PATH:/usr/local/go/bin
git clone https://www.bamsoftware.com/git/dnstt.git /tmp/dnstt
cd /tmp/dnstt/dnstt-server && go build -o /usr/local/bin/dnstt-server .
```
</details>

**Check:** `slowdns --check` shows `✔ 3. Build dnstt (KCP patch)  KCP patch active`.

**If it fails:** look at the last lines shown, or `tail -50 /var/log/dnstt/install.log`. Usual causes: neither `bamsoftware.com` nor `proxy.golang.org` reachable, or the server ran out of memory while compiling (add swap on 512 MB servers).

---

## Step 5 — Xray core (for V2Ray mode)

> Skip this step if you will only use **SSH mode**.

```bash
slowdns --step xray
```

Skipped automatically if Xray is already installed.

<details>
<summary>What this runs</summary>

The official Xray installer from [XTLS/Xray-install](https://github.com/XTLS/Xray-install):

```bash
bash -c "$(curl -fsSL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install
```

It installs `/usr/local/bin/xray` and an `xray` systemd service. The script writes Xray's config (`/usr/local/etc/xray/config.json`) later, when you add users — **you don't need to edit it by hand.**
</details>

**Check:** `xray version` → `Xray 25.x.x …`

**If it fails:** the server can't reach GitHub. Test with `curl -I https://github.com`. If GitHub is blocked, use SSH mode for now — the installer switches to SSH mode by itself when Xray is missing.

---

## Step 6 — Network tuning

```bash
slowdns --step tuning
```

<details>
<summary>What this does</summary>

Writes `/etc/sysctl.d/99-slowdns.conf` and applies it:

- `net.core.rmem_default / wmem_default = 4 MB` — big UDP buffers so bursts of 512-byte DNS packets aren't dropped
- `net.ipv4.tcp_congestion_control = bbr` and `net.core.default_qdisc = fq` — faster TCP on the internet side (falls back to `cubic` if BBR isn't available)
- more open files (`/etc/security/limits.d/99-slowdns.conf`) and a few TCP keep-alive settings
</details>

**Check:** `sysctl net.ipv4.tcp_congestion_control` → `bbr`

**If it shows `cubic`:** your VPS can't load BBR (common on **OpenVZ/LXC**). The tunnel still works; for full speed use a **KVM** VPS.

---

## Step 7 — SSH server

```bash
slowdns --step ssh
```

<details>
<summary>What this does</summary>

Backs up `/etc/ssh/sshd_config` once, then adds `/etc/ssh/sshd_config.d/00-slowdns.conf` with: password login on, TCP forwarding on, keep-alives, more sessions. It tests the config with `sshd -t` before restarting SSH — if the test fails, the change is removed so you never lose access.
</details>

**Check:** `sshd -t && echo OK` → `OK`

> Your SSH port and root login are **not** changed. Keep your current SSH session open until the next step is done anyway.

---

## Step 8 — Configure and start the tunnel

Every part is now installed. `slowdns --check` should show the first six lines with ✔ (Xray may be ✖ if you skipped it for SSH mode) and say *All required parts installed*.

Open the menu:

```bash
menu
```

Choose **1 › Install / Reinstall** and answer:

| Question | Example |
|---|---|
| Nameserver domain (A record) | `ns.yourdomain.com` |
| Tunnel domain (NS record) | `t.yourdomain.com` |
| Mode | `1` — V2Ray (or `2` — SSH) |
| Rebuild dnstt anyway? | **N** — you already built it in step 4 |

The installer sees that everything is already there and only does the last part:

| Part | What happens |
|---|---|
| **Tunnel keys** | Creates `/etc/dnstt/server.key` (private) and `server.pub` — the **public key** goes in the app |
| **Free port 53** | Stops `systemd-resolved` (which holds port 53) and sets the server's own DNS to `1.1.1.1` / `8.8.8.8` |
| **Firewall** | Opens UDP 53 and your SSH port in `iptables`, turns off connection tracking for DNS packets, and keeps the rules after reboot |
| **dnstt service** | Creates and starts the `dnstt` systemd service with your domain, MTU 512 and KCP window 512 |
| **Xray config** | (V2Ray mode) writes the VLESS + WebSocket config and starts `xray` |
| **Expiry job** | Removes expired users every hour (`/etc/cron.d/slowdns-expire`) |

At the end it shows your **server IP, DNS records and public key**.

**Check:**

```bash
slowdns --check                          # last line: Everything is installed and running.
systemctl status dnstt --no-pager        # active (running)
ss -lunp 'sport = :53'                   # dnstt-server is listening on port 53
```

---

## Step 9 — First user and the phone

Answer **Y** to *Create the first user now?* (or later: **2 › Users › Add V2Ray user** / **Add SSH user**).

The script prints a settings card and, for V2Ray users, a `vless://` link. Set up the phone with **[HTTP Custom setup](HTTP-CUSTOM.md)**.

---

## Quick reference

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/Samwelmushi23/slowdns-manager/main/install.sh) --no-menu
slowdns --step packages
slowdns --step go
slowdns --step dnstt
slowdns --step xray        # V2Ray mode only
slowdns --step tuning
slowdns --step ssh
menu                       # then 1 › Install / Reinstall
```

You can also give several steps at once — they run in order and stop at the first failure:

```bash
slowdns --step packages go dnstt
```

`slowdns --help` lists all commands. When something goes wrong, see **[Troubleshooting](TROUBLESHOOTING.md)**.
