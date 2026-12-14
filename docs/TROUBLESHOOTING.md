# Troubleshooting

[← Back to README](../README.md)

Start with **6 › Status & packet drops** and **8 › Logs** in the menu.

## The app doesn't connect

1. **DNS records** — from any computer:
   ```bash
   dig +short A ns.yourdomain.com     # your server IP
   dig +short NS t.yourdomain.com     # ns.yourdomain.com.
   ```
   On Cloudflare the A record must be **DNS only** (grey cloud).
2. **Provider firewall** — UDP 53 must be allowed in your VPS provider's firewall / security group.
3. **Tunnel domain and key** — the NS field and public key in the app must match **5 › Server info** exactly.
4. **Mode** — a V2Ray user only works in V2Ray mode, an SSH user only in SSH mode (menu **3**).
5. **User expired** — check **2 › Users › List users**, renew if needed.
6. **Reinstalled with new keys** — if you answered *No* to "Keep existing keys?", every client needs the new public key.

## Test the tunnel from the server side

```bash
dig @127.0.0.1 -p 53 test.t.yourdomain.com TXT
```
Any answer (even an empty one) means dnstt is listening.

## "Port 53 was busy — using 5300"

Another program holds port 53 (often `systemd-resolved`, `bind9` or `dnsmasq`). The script still works using a redirect, but connection tracking is then needed. To use port 53 directly, stop the other program and reinstall:

```bash
ss -lunp 'sport = :53'          # shows what holds port 53
```

## "Stock dnstt build — KCP window setting is not active"

The dnstt source changed so the KCP patch didn't apply. The tunnel works normally, but the window can't be changed. Run **1 › Install / Reinstall** later, or open an issue.

## Installation step failed

The last lines of the log are shown under the failed step. The full log:

```bash
less /var/log/dnstt/install.log
```

Most common causes: no internet on the VPS, or the server couldn't reach `go.dev`, `github.com` or `bamsoftware.com`.

Check which parts are installed and redo only the one that failed:

```bash
slowdns --check            # ✔ / ✖ for every part, and the next command to run
slowdns --step go          # example: redo just the Go step
```

| Failed step | Usual cause | Fix |
|---|---|---|
| System packages | No internet / another `apt` running | `apt-get update` by hand to see the error, wait and retry |
| Go toolchain | `go.dev` unreachable | `apt-get install -y golang-go` (any Go 1.21+), then `slowdns --check` |
| Build dnstt | `bamsoftware.com` and `proxy.golang.org` unreachable, or out of memory | Check internet; add swap on 512 MB servers |
| Xray core | `github.com` unreachable | Use SSH mode, or retry `slowdns --step xray` later |
| SSH server | Your own `sshd_config` has an error | `sshd -t` shows the line; fix it and retry |

Each step is explained in **[Step-by-step installation](STEP-BY-STEP.md)**.

## Slow speed

See **[Speed tuning](SPEED-TUNING.md)**.

## Clean start

**10 › Uninstall**, then install again.

## Still stuck?

[Open an issue](https://github.com/Samwelmushi23/slowdns-manager/issues) with your OS version, what the menu shows, and the last 30 lines of `/var/log/dnstt/install.log` or `/var/log/dnstt/dnstt-server.log`. **Remove your public IP, domain and keys before posting.**
