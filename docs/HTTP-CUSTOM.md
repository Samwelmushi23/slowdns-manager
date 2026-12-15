# HTTP Custom setup

[← Back to README](../README.md)

How to connect a phone with **HTTP Custom** in **V2Ray + SlowDNS** mode.

> [!NOTE]
> Button names move a little between HTTP Custom versions. The field names below are the ones HTTP Custom uses in its V2Ray + SlowDNS configs.

## Before you start

On the server: **2 › Users › Add V2Ray user** (or *Show user config* for an existing one). You get a card like this:

```
┏━ HTTP CUSTOM SETTINGS · john
┃  SlowDNS
┃  DNS             udp://169.255.187.58:53
┃  NS              t.yourdomain.com
┃  Public key
┃    bba4313389781c9e219e24b22987d733f26a897c85441a971e3a2784ed126a23
┃  KCP window      512
┃
┃  V2Ray (VLESS)
┃  UUID            e11437be-19b9-45d2-9e31-0cb2bce4a9a0
┃  Transport       WebSocket   (TLS off)
┃  Path            /9bci5yck/vless
┃  Address:port    127.0.0.1:443
┃  Expires         2027-01-13
┗━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

vless://e11437be-…@127.0.0.1:443?encryption=none&security=none&type=ws&host=t.yourdomain.com&path=%2F9bci5yck%2Fvless#john
```

## Steps

### 1. Install / update the app
Install or update **HTTP Custom** from the Play Store.

### 2. V2Ray part
1. Tick **V2Ray** so the app uses the V2Ray protocol.
2. Open the **V2Ray settings**.
3. Easiest: copy the `vless://` link from the card and **import it from the clipboard**.
   Or fill in by hand:

   | Field | Value |
   |---|---|
   | Protocol | VLESS |
   | Address | `127.0.0.1` |
   | Port | `443` |
   | UUID / ID | the UUID from the card |
   | Encryption | `none` |
   | Network / transport | `ws` (WebSocket) |
   | Path | the path from the card |
   | Host | your tunnel domain |
   | TLS / security | off / none |

   Use `127.0.0.1` (or another private address). Traffic is carried by SlowDNS, not sent to that address.
   Do **not** use `172.0.0.1`, which some old .hc files use: new HTTP Custom versions include Xray 26,
   which refuses VLESS without TLS to a non-private address ("vless without TLS or other encryption
   is prohibited unless the server address is a private IP or domain"). `172.0.0.1` is not private
   (the private range is 172.16.0.0 – 172.31.255.255).

### 3. SlowDNS part
Turn on **SlowDNS** (DNS tunnel method) and fill in:

| Field | Value |
|---|---|
| Type | **TXT** — not "Automatic". The server runs standard dnstt, which uses TXT records. "Automatic" sends other record types first and fails with "SlowDNS: Failed to start (code: -1)" |
| DNS | `udp://169.255.187.58:53` — your carrier's DNS |
| NS / Nameserver | your tunnel domain, e.g. `t.yourdomain.com` |
| Public key | the public key from the card. It changes if you reinstall and answer **No** to "Keep existing keys?" |
| KCP window *(if shown)* | same as the server — default `512` |

### 4. Connect
Tap **Connect** and open the log. A working connection shows the SlowDNS session starting and V2Ray connecting.

## SSH mode instead

If the server is in **SSH mode** (menu **3**), use **Add SSH user**. In HTTP Custom keep **SlowDNS** the same and enter the SSH account from the card, in the form `server-ip:22@username:password`.

## Not connecting?

See **[Troubleshooting](TROUBLESHOOTING.md)**.
