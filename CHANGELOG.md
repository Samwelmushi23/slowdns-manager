# Changelog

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
