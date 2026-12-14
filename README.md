# SlowDNS Manager v9.1 — DNSTT + V2Ray (VLESS)

**Created By THE KING 👑 💯**

A one-script manager for a SlowDNS (dnstt) server, with two tunnel modes:

| Mode | Path | Notes |
|---|---|---|
| **V2Ray** (recommended) | phone → DNS → dnstt → Xray VLESS + WebSocket | No double encryption, UDP support, users by UUID |
| **SSH** | phone → DNS → dnstt → OpenSSH | Classic SlowDNS SSH accounts |

## Install

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/Samwelmushi23/slowdns-manager/v9/install.sh)
```

Then open the menu any time with `menu` or `slowdns`.

Debian / Ubuntu, run as root.

### DNS records (at your domain provider)

| Type | Name | Value |
|---|---|---|
| A | `ns.yourdomain.com` | your server IP |
| NS | `t.yourdomain.com` | `ns.yourdomain.com` |

`t.yourdomain.com` is the **tunnel domain** (the "NS" field in HTTP Custom).

## What makes v9 faster (MTU stays 512)

1. **Adjustable KCP window.** dnstt is patched at build time so the number of packets "in flight" can be set from the menu (default 512). Stock dnstt keeps only a small window, which caps speed on slow DNS paths. If the patch ever stops matching a new dnstt version, the script builds stock dnstt and tells you.
2. **dnstt answers UDP 53 directly**, and DNS packets skip Linux connection tracking (no NAT redirect, no conntrack table filling up under thousands of small queries).
3. **4 MB default UDP buffers**, so bursts of 512-byte packets are not dropped. *Status* shows real drop counters, so you can see whether this is a problem.
4. **V2Ray mode** avoids encrypting twice (dnstt already encrypts the tunnel).
5. **BBR + fq** on the server's internet side.

Realistic expectations: DNS tunnels are slow by nature. Through a carrier that only passes 512-byte DNS, expect hundreds of kbps to a few Mbps, depending on the carrier's resolver. Use **Speed settings → KCP window** with the **Live speed test** to find the best value for your network.

## Menu

1. Install / Reinstall (keeps your keys if you want, so old configs keep working)
2. Users — add V2Ray or SSH users, list, show config, renew, delete (expired users are removed automatically every hour)
3. Tunnel mode — switch V2Ray ⇄ SSH
4. Speed settings — KCP window, MTU
5. Server info
6. Status + packet drops
7. Live speed test
8. Logs
9. Restart services
10. Uninstall (also gives port 53 / DNS back to the system)

## Server requirements

- A **separate VPS** (never your website server: this script takes over port 53, the firewall and SSH settings)
- Ubuntu 22.04 / 24.04 or Debian 12, **KVM** virtualization, 1 vCPU / 1 GB RAM is enough
- Public IPv4, and **UDP port 53 open** in the provider's firewall / security group
- A domain where you can add an A record and an NS record

## Client setup — HTTP Custom (V2Ray mode)

On the server: **Users → Add V2Ray user**. The card it prints has everything below.

1. **V2Ray part** — enable *V2Ray* in HTTP Custom, open the V2Ray settings and either import the `vless://` link from the clipboard or fill in:
   VLESS · address `127.0.0.1` · port `443` · UUID · encryption `none` · network `ws` · path · host = tunnel domain · TLS off
2. **SlowDNS part** — turn on *SlowDNS* (DNS method) and set:
   DNS `udp://169.255.187.58:53` (your carrier DNS) · NS = tunnel domain (`t.yourdomain.com`) · Public key from the card
3. If your version has a **KCP window** field, use the same value as the server (default 512).
4. Connect and watch the log. Button names differ a little between HTTP Custom versions.

The client DNS shown in configs can be changed in **Speed & settings → Client DNS resolver**.

## Changes from v8

- New: V2Ray (VLESS + WS) mode, UUID users, KCP window patch, conntrack-free port 53, automatic expiry, per-user configs
- Fixed: two sysctl profiles fighting (the wrong one won after reboot)
- Fixed: SSH settings block was appended again on every reinstall; now a clean drop-in file, and password login is enabled for tunnel users
- Fixed: `/etc/resolv.conf` stayed locked after uninstall
- Fixed: broken backup download for dnstt (now falls back to the Go module mirror)
- Fixed: passwords file was readable by other users; tunnel users no longer get a shell
- Status screen shows real values only
