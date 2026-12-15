# Changelog

## 9.4.0 — 2026-12-15

### Faster
- **dnstt fills each DNS reply to the space really left.** dnstt sized every reply for the worst
  case, a 255-byte query name, which left only ~215 bytes of data in a 512-byte reply
  ("effective MTU 215"). Polls and ACKs from the phone are much shorter, so their replies can carry
  roughly twice as much. Replies never go above `-mtu` (512), and the wire format is unchanged, so
  every dnstt client (DarkTunnel, HTTP Custom, HTTP Injector) reads them as before.
- Existing servers: `slowdns --step dnstt` then `systemctl restart dnstt` (`slowdns --check` shows
  the rebuild is needed).

## 9.3.8 — 2026-12-15

### Improved
- **Xray blocks QUIC (UDP 443).** YouTube, Chrome and Google apps try QUIC first; through a
  512-byte DNS tunnel QUIC stalls and keeps retrying. With it blocked they fall back to normal
  TCP at once, which loads much better over SlowDNS. Other UDP (DNS, calls, games) still works.

### Tested
- V2Ray (VLESS + WS) over DNSTT works with **DarkTunnel**: Tunnel Type VLess, transport plain
  Websocket (not SSL/TLS), Inject Config Mode Dnstt, empty payload.

## 9.3.7 — 2026-12-15

### Fixed
- **Back to `127.0.0.1:443` in the VLESS link and card** (9.3.5 used `172.0.0.1`). Xray 26, which new
  HTTP Custom versions include, refuses VLESS without TLS to a non-private address:
  "vless without TLS or other encryption is prohibited unless the server address is a private IP or
  domain". `172.0.0.1` is not private, so V2Ray could not even start. Tested with Xray 26.11.9:
  `127.0.0.1`, `10.0.0.1`, `172.16.0.1`, `192.168.0.1` and `localhost` load; `172.0.0.1` is refused.

### Added
- `slowdns --selftest` in V2Ray mode now also runs a real Xray VLESS client built from the same
  settings as the share link (UUID, WS path, host, no TLS) and loads a page through the whole chain:
  resolver → dnstt → Xray. It reports "VLESS link settings work" or shows why not.

## 9.3.6 — 2026-12-15

### Fixed
- Xray now allows 60 s (was 8 s) for a client to finish the WebSocket + VLESS handshake.
  Over a DNS tunnel each round trip can take a few seconds, so 8 s could drop slow connections.

## 9.3.5 — 2026-12-15

### Fixed
- **HTTP Custom V2Ray: "Connection attempt timed out after 10 seconds"**. The VLESS link and card used
  `127.0.0.1:443` as the server address. Android never routes `127.0.0.1` through the VPN, so the
  app's SlowDNS never received V2Ray's traffic. The address is now `172.0.0.1:443`, a dummy address the
  app catches and sends through the tunnel. Re-import the link (menu 2) or change the address by hand.

### Docs
- HTTP Custom guide: set SlowDNS **Type to TXT** (not Automatic), use `172.0.0.1`, and a note that
  the public key changes when a reinstall does not keep the keys.

## 9.3.4 — 2026-12-14

### Fixed
- dnstt is now built from **v1.20220208.0**, the release SlowDNS apps such as HTTP Custom are made for.
  The newest release (v1.20260501.0) changed the handshake, and HTTP Custom kept failing with
  "SlowDNS: Failed to start (code: -1)" even though the server answered.
  Use `DNSTT_VERSION=latest slowdns --step dnstt` to build the newest release instead.
- `slowdns --check` and "Rebuild dnstt?" now notice a dnstt built from a different release.
  Existing servers: run `slowdns --step dnstt`, then `systemctl restart dnstt`.

## 9.3.3 — 2026-12-14

### Added
- `slowdns --selftest [DNS]`: tests the whole tunnel from the server itself, through a public resolver
  (default 8.8.8.8), the same path a phone uses: resolver → NS record → dnstt → Xray or SSH.
  Prints "Tunnel works end to end" or shows the client and server logs.

## 9.3.2 — 2026-12-14

### Fixed
- **HTTP Custom could not connect ("SlowDNS: Failed to start (code: -1)")** with dnstt v1.20260501.0 and newer.
  That dnstt release rejects any client whose handshake carries a payload (server log:
  `acceptStreams: unexpected client payload`), and HTTP Custom's SlowDNS client sends one.
  The build now turns that check off, as in older dnstt releases.
- Existing servers: run `slowdns --step dnstt` (or answer **Y** to "Rebuild dnstt") to rebuild with the fix.
  Keys and users are kept.

## 9.3.1 — 2026-12-14

### Fixed
- **"Xray rejected the new config"** on new Xray versions (26.x): the config was tested from a temp file
  without a `.json` ending, which Xray refuses ("Failed to get format"). The config itself was valid.
  V2Ray users were saved but not loaded into Xray. Run **9 › Restart services** after updating to load them.
- When Xray rejects a config, its real error is now shown and written to the manager log
- The installer now always downloads the newest script (GitHub's download cache could serve an old copy for a few minutes after an update)

## 9.3.0 — 2026-12-14

### Changed
- **New look**, designed for phone terminals first (fits ~40 columns) and tidy on wide screens:
  compact gradient logo on every screen size, boxed status panel, menus grouped in boxes
  (Setup · Monitor · System), cleaner prompts and colours
- **User config screen** redesigned: short settings in a card, and every value you paste into
  HTTP Custom (DNS, public key, UUID, VLESS link / SSH account) listed under it, one per line,
  with nothing around it so it copies cleanly
- Server info, install summary, users list and `slowdns --check` reworked to fit narrow screens
- Status panel shows **"Parts installed — choose 1 to configure"** after a step-by-step install
  (and "Partly installed" with the next step), instead of "Not installed"
- Install step lines no longer wrap on phones

## 9.2.0 — 2026-12-14

### Added
- **Step-by-step install**: `slowdns --step NAME` installs one part at a time (`packages`, `go`, `dnstt`, `xray`, `tuning`, `ssh`); each step checks that the steps it needs are done first
- `slowdns --check` shows which parts are installed and the next command to run
- `slowdns --help`
- `install.sh --no-menu` installs the script without opening the menu; other options are passed on to the script
- New guide **docs/STEP-BY-STEP.md**: what each part is (dnstt, Go, Xray/V2Ray, VLESS, OpenSSH, tuning), the exact commands each step runs, how to check it, and what to do if it fails
- README explains what gets installed and shows both install options

### Changed
- Install / Reinstall offers to keep an existing dnstt build instead of always compiling again

## 9.1.0 — 2026-12-14

### Added
- New look: gradient logo, live status bar, grouped menus, spinner progress for each install step, settings cards
- Compact layout for narrow (phone) terminals
- Client DNS resolver setting (default `169.255.187.58`) shown in every user config
- Installer asks all questions first, then runs unattended; full output in `/var/log/dnstt/install.log`

### Fixed
- Uninstall now removes the UDP 53 firewall accept rule (SSH rule kept on purpose)
- Stricter IP validation for the client DNS setting

## 9.0.0 — 2026-12-14

### Added
- **V2Ray mode**: dnstt → Xray VLESS + WebSocket on localhost (no double encryption, UDP support)
- **Adjustable KCP window**: dnstt patched at build time, tunable from the menu without rebuilding; falls back to stock dnstt if the patch doesn't match
- dnstt answers UDP 53 directly with conntrack disabled for DNS packets (falls back to 5300 + redirect if port 53 is busy)
- V2Ray users (UUID) next to SSH users; renew, show config, `vless://` links
- Automatic hourly removal of expired users
- UDP packet-drop counters on the status screen
- Option to keep tunnel keys on reinstall
- Go module mirror as a fallback source for dnstt

### Changed
- One sysctl profile for 512-byte DNS traffic (4 MB default UDP buffers, BBR + fq)
- SSH settings in a drop-in file (`/etc/ssh/sshd_config.d/00-slowdns.conf`); password login enabled for tunnel users
- Tunnel users get no shell and no home directory
- Status screens show real values only

### Fixed
- Two sysctl profiles overrode each other and the wrong one won after reboot
- SSH settings block was appended again on every reinstall
- `/etc/resolv.conf` stayed locked after uninstall
- dnstt backup download URL no longer existed
- User/password file was readable by other users

## 8.0.0

- SSH-only edition (original project by Samwelmushi)
