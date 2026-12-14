# Speed tuning

[← Back to README](../README.md)

## Why DNS tunnels are slow

Every byte travels inside DNS questions and answers through your carrier's resolver. On networks that only pass **512-byte** DNS answers, speed is limited by:

1. **How many packets can be "in flight"** before the tunnel waits for replies (the **KCP window**)
2. The **round-trip time** through the carrier's resolver
3. How many queries per second the resolver allows

Realistic results: **hundreds of kbps to a few Mbps**. Anything promising "25 Mbps over SlowDNS" is not real.

## 1. KCP window — the biggest lever

Stock dnstt keeps a small window. With slow DNS round trips that caps speed at a few hundred kbps no matter how good the server is. SlowDNS Manager patches dnstt at build time so the window is adjustable.

**Menu 4 › KCP window**

| Window | When |
|---|---|
| 256 | Carrier drops packets at 512 |
| **512** | Default — good starting point |
| 1024 | Fast, stable resolver |
| 2048 | Experimental |

How to test:

1. Start a large download on the phone through the tunnel.
2. On the server: **7 › Live speed test** — note the average.
3. Change the window, reconnect the phone, repeat with the same download.
4. Keep the fastest value. If speed drops or the connection becomes unstable, go back one step.

If the app has a KCP window field, set it to the same value.

## 2. MTU

The server's MTU is the biggest DNS answer it sends. If your carrier only passes 512-byte answers, **keep 512** — bigger values break the tunnel instead of speeding it up. Try bigger values only if you've confirmed the carrier passes them.

## 3. Read the drop counters

**6 › Status & packet drops** measures UDP for 10 seconds. Run it while a phone downloads.

| Result | Meaning |
|---|---|
| Receive drops = 0 | Server keeps up — tuning is fine |
| Receive drops > 0 | Server too slow or buffers too small → bigger VPS, or re-apply tuning (menu 4) |

## 4. Mode

**V2Ray mode** is lighter than SSH mode: dnstt already encrypts the tunnel, and V2Ray (TLS off) doesn't encrypt everything a second time like SSH does.

## 5. Server location

A server closer to your users means a shorter round trip, which directly raises DNS tunnel speed.
