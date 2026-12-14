#!/bin/bash

##############################################################################
# SLOWDNS MANAGER v9.0 - DNSTT + V2RAY (VLESS) EDITION
# Created By THE KING 👑 💯
#
# Two tunnel modes over the same SlowDNS (dnstt) tunnel:
#   * V2RAY mode : dnstt -> Xray VLESS + WebSocket on 127.0.0.1  (recommended)
#   * SSH mode   : dnstt -> OpenSSH
#
# What actually makes it faster (MTU stays 512):
#   1. Bigger KCP window inside dnstt (patched at build time, adjustable
#      from the menu without rebuilding). Stock dnstt keeps only a small
#      number of packets in flight, which caps speed on slow DNS paths.
#   2. Port 53 answered directly by dnstt, with connection tracking turned
#      off for DNS packets (no NAT redirect, no conntrack table to fill up).
#   3. Bigger default UDP socket buffers so bursts of 512-byte DNS packets
#      are not dropped (the status screen shows real drop counters).
#   4. V2Ray mode avoids double encryption (dnstt already encrypts).
#   5. BBR + fq on the server's internet side.
##############################################################################

set -o pipefail 2>/dev/null || true

VERSION="9.0.0"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
WHITE='\033[1;37m'
DIM='\033[2m'
NC='\033[0m'

# Paths
INSTALL_DIR="/etc/dnstt"
DATA_DIR="/etc/slowdns"
SETTINGS="$DATA_DIR/settings.conf"
USER_DB="$DATA_DIR/users.db"
OLD_USER_DB="$DATA_DIR/users.txt"
LOG_DIR="/var/log/dnstt"
DNSTT_SERVER="/usr/local/bin/dnstt-server"
DNSTT_CLIENT="/usr/local/bin/dnstt-client"
KCP_PATCH_FLAG="$INSTALL_DIR/kcp_patch_ok"
XRAY_BIN="/usr/local/bin/xray"
XRAY_CONFIG="/usr/local/etc/xray/config.json"
SYSCTL_FILE="/etc/sysctl.d/99-slowdns.conf"
LIMITS_FILE="/etc/security/limits.d/99-slowdns.conf"
SSHD_DROPIN="/etc/ssh/sshd_config.d/00-slowdns.conf"
CRON_FILE="/etc/cron.d/slowdns-expire"
IPT_RULES="/etc/iptables/rules.v4"
IPT_RESTORE_UNIT="/etc/systemd/system/slowdns-iptables.service"

GO_VERSION_WANTED="1.23.4"
DNSTT_GIT="https://www.bamsoftware.com/git/dnstt.git"
DNSTT_MODULE="www.bamsoftware.com/git/dnstt.git"
XRAY_INSTALLER="https://github.com/XTLS/Xray-install/raw/main/install-release.sh"

# Defaults (overridden by settings.conf)
MODE="vless"
MTU=512
KCP_WINDOW=512
NS_DOMAIN=""
TUNNEL_DOMAIN=""
SSH_PORT=22
XRAY_PORT=10085
WS_PATH="/slowdns"
LISTEN_PORT=53

#============================================
# HELPERS
#============================================

show_banner() {
    clear
    echo -e "${CYAN}"
    cat << "EOF"
╔═══════════════════════════════════════════════════════════════╗
║   ███████╗██╗      ██████╗ ██╗    ██╗██████╗ ███╗   ██╗███████╗║
║   ██╔════╝██║     ██╔═══██╗██║    ██║██╔══██╗████╗  ██║██╔════╝║
║   ███████╗██║     ██║   ██║██║ █╗ ██║██║  ██║██╔██╗ ██║███████╗║
║   ╚════██║██║     ██║   ██║██║███╗██║██║  ██║██║╚██╗██║╚════██║║
║   ███████║███████╗╚██████╔╝╚███╔███╔╝██████╔╝██║ ╚████║███████║║
║   ╚══════╝╚══════╝ ╚═════╝  ╚══╝╚══╝ ╚═════╝ ╚═╝  ╚═══╝╚══════╝║
║                                                               ║
║          SLOWDNS MANAGER v9  •  DNSTT + V2RAY (VLESS)         ║
║                                                               ║
║               ╔═══════════════════════════════╗               ║
║               ║   CREATED BY THE KING 👑 💯   ║               ║
║               ╚═══════════════════════════════╝               ║
╚═══════════════════════════════════════════════════════════════╝
EOF
    echo -e "${NC}"
}

press_enter() { echo ""; read -rp "Press Enter to continue..." _; }

log_message() {
    mkdir -p "$LOG_DIR"
    echo -e "${CYAN}[$(date '+%H:%M:%S')]${NC} $1"
    echo "[$(date '+%F %T')] $1" | sed 's/\x1b\[[0-9;]*m//g' >> "$LOG_DIR/manager.log"
}
log_error()   { echo -e "${RED}[ERROR]${NC} $1";   mkdir -p "$LOG_DIR"; echo "[$(date '+%F %T')] [ERROR] $1" >> "$LOG_DIR/manager.log"; }
log_success() { echo -e "${GREEN}[OK]${NC} $1";    mkdir -p "$LOG_DIR"; echo "[$(date '+%F %T')] [OK] $1" >> "$LOG_DIR/manager.log"; }
title_box() {
    echo -e "${CYAN}╔═══════════════════════════════════════════════════════╗${NC}"
    printf "${CYAN}║${NC} ${WHITE}%-53s${NC} ${CYAN}║${NC}\n" "$1"
    echo -e "${CYAN}╚═══════════════════════════════════════════════════════╝${NC}"
    echo ""
}

check_root() {
    if [[ $EUID -ne 0 ]]; then
        echo -e "${RED}ERROR: run as root:  sudo bash $0${NC}"
        exit 1
    fi
}

check_os() {
    if [[ ! -f /etc/debian_version ]]; then
        echo -e "${RED}ERROR: v9 supports Debian / Ubuntu only${NC}"
        exit 1
    fi
}

init_dirs() {
    mkdir -p "$INSTALL_DIR" "$DATA_DIR" "$LOG_DIR"
    chmod 700 "$DATA_DIR" "$INSTALL_DIR"
    # Migrate v8 user list (user|pass|expiry|created) -> v9 (type|user|secret|expiry|created)
    if [[ -s "$OLD_USER_DB" && ! -s "$USER_DB" ]]; then
        awk -F'|' 'NF>=3 {print "ssh|"$1"|"$2"|"$3"|"$4}' "$OLD_USER_DB" > "$USER_DB"
        mv "$OLD_USER_DB" "$OLD_USER_DB.v8-backup"
    fi
    touch "$USER_DB"
    chmod 600 "$USER_DB"
}

load_settings() {
    if [[ -f "$SETTINGS" ]]; then
        # shellcheck disable=SC1090
        source "$SETTINGS"
    fi
}

save_settings() {
    cat > "$SETTINGS" << EOF
# slowdns-manager v$VERSION settings
MODE="$MODE"
MTU="$MTU"
KCP_WINDOW="$KCP_WINDOW"
NS_DOMAIN="$NS_DOMAIN"
TUNNEL_DOMAIN="$TUNNEL_DOMAIN"
SSH_PORT="$SSH_PORT"
XRAY_PORT="$XRAY_PORT"
WS_PATH="$WS_PATH"
LISTEN_PORT="$LISTEN_PORT"
EOF
    chmod 600 "$SETTINGS"
}

public_ip() {
    curl -4 -s --max-time 6 https://api.ipify.org 2>/dev/null \
        || curl -4 -s --max-time 6 https://ifconfig.me 2>/dev/null \
        || echo "YOUR_SERVER_IP"
}

is_installed() { [[ -x "$DNSTT_SERVER" && -f "$SETTINGS" && -s "$INSTALL_DIR/server.key" ]]; }

mode_label() {
    if [[ "$MODE" == "vless" ]]; then echo "V2Ray (VLESS + WS)"; else echo "SSH"; fi
}

new_uuid() { cat /proc/sys/kernel/random/uuid; }

valid_name() { [[ "$1" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]{1,31}$ ]]; }

#============================================
# DEPENDENCIES
#============================================

install_dependencies() {
    log_message "${YELLOW}📦 Installing packages...${NC}"
    export DEBIAN_FRONTEND=noninteractive
    if ! apt-get update -qq; then
        log_error "apt-get update failed (check internet / sources.list)"
        return 1
    fi
    local pkgs="curl wget git ca-certificates jq dnsutils iproute2 iptables openssh-server bc cron unzip procps e2fsprogs"
    # shellcheck disable=SC2086
    if ! apt-get install -y -qq $pkgs; then
        log_error "Package installation failed"
        return 1
    fi
    systemctl enable --now cron >/dev/null 2>&1 || true
    systemctl enable --now ssh >/dev/null 2>&1 || systemctl enable --now sshd >/dev/null 2>&1 || true
    log_success "Packages installed"
}

install_golang() {
    export PATH="$PATH:/usr/local/go/bin"
    if command -v go >/dev/null 2>&1; then
        local have
        have=$(go version | awk '{print $3}' | sed 's/^go//')
        if [[ "$(printf '%s\n%s\n' "1.21" "$have" | sort -V | head -1)" == "1.21" ]]; then
            log_success "Go $have already installed"
            return 0
        fi
    fi
    log_message "${YELLOW}📦 Installing Go $GO_VERSION_WANTED...${NC}"
    local arch
    case "$(uname -m)" in
        x86_64)  arch="amd64" ;;
        aarch64) arch="arm64" ;;
        armv7l)  arch="armv6l" ;;
        *)       arch="amd64" ;;
    esac
    local tarball="go${GO_VERSION_WANTED}.linux-${arch}.tar.gz"
    if ! wget -q -O "/tmp/$tarball" "https://go.dev/dl/$tarball"; then
        log_error "Could not download Go"
        return 1
    fi
    rm -rf /usr/local/go
    tar -C /usr/local -xzf "/tmp/$tarball" && rm -f "/tmp/$tarball"
    echo 'export PATH=$PATH:/usr/local/go/bin' > /etc/profile.d/golang.sh
    if ! command -v go >/dev/null 2>&1; then
        log_error "Go install failed"
        return 1
    fi
    log_success "$(go version)"
}

#============================================
# DNSTT: FETCH, PATCH (KCP WINDOW), BUILD
#============================================

# Download dnstt source into $1. Primary: bamsoftware git. Fallback: Go module proxy.
fetch_dnstt_source() {
    local dest="$1"
    rm -rf "$dest"
    if git clone -q --depth 1 "$DNSTT_GIT" "$dest" 2>/dev/null; then
        echo "  source: bamsoftware.com (git)"
        return 0
    fi
    local tmp dir
    tmp=$(mktemp -d)
    dir=$(cd "$tmp" && GOPROXY="https://proxy.golang.org,direct" \
          go mod download -json "${DNSTT_MODULE}@latest" 2>/dev/null | jq -r '.Dir // empty')
    rm -rf "$tmp"
    if [[ -n "$dir" && -d "$dir/dnstt-server" ]]; then
        cp -r "$dir" "$dest" && chmod -R u+w "$dest"
        echo "  source: proxy.golang.org (Go module mirror)"
        return 0
    fi
    return 1
}

# Patch dnstt so the KCP window can be set with the DNSTT_KCP_WINDOW
# environment variable, and enlarge the internal packet queues so a bigger
# window is not limited by queue drops. Returns 0 if the window patch applied.
patch_dnstt_source() {
    local src="$1" applied=1 f

    # 1) helper that reads the window from the environment (falls back to stock value)
    cat > "$src/dnstt-server/kcpwindow.go" << 'GOEOF'
package main

// Added by slowdns-manager: lets the KCP window size be tuned with the
// DNSTT_KCP_WINDOW environment variable. Falls back to the stock value.

import (
	"os"
	"strconv"
)

func kcpWindow(stock int) int {
	if v, err := strconv.Atoi(os.Getenv("DNSTT_KCP_WINDOW")); err == nil && v >= 32 && v <= 8192 {
		return v
	}
	return stock
}
GOEOF

    # 2) wrap every SetWindowSize(a, b) call in dnstt-server
    for f in "$src"/dnstt-server/*.go; do
        [[ "$f" == *kcpwindow.go ]] && continue
        if grep -q 'SetWindowSize(' "$f"; then
            sed -i -E 's/\.SetWindowSize\(([^,()]+),[[:space:]]*([^()]+)\)/.SetWindowSize(kcpWindow(\1), kcpWindow(\2))/' "$f"
            grep -q 'SetWindowSize(kcpWindow(' "$f" && applied=0
        fi
    done

    # 3) bigger internal queues (const QueueSize = N) so packets are not dropped
    while IFS= read -r f; do
        sed -i -E 's/(QueueSize[[:space:]]*=[[:space:]]*)[0-9]+/\12048/' "$f"
    done < <(grep -rlE 'QueueSize[[:space:]]*=[[:space:]]*[0-9]+' "$src" --include='*.go' 2>/dev/null)

    if [[ $applied -ne 0 ]]; then
        rm -f "$src/dnstt-server/kcpwindow.go"
    fi
    return $applied
}

go_build() { # $1 = package dir, $2 = output
    (cd "$1" && CGO_ENABLED=0 GOTOOLCHAIN=auto go build -trimpath -ldflags="-s -w" -o "$2" .)
}

build_dnstt() {
    log_message "${YELLOW}🔨 Building dnstt (with KCP window patch)...${NC}"
    export PATH="$PATH:/usr/local/go/bin"
    export GOPATH=/root/go GOCACHE=/root/.cache/go-build GOTOOLCHAIN=auto
    local src=/tmp/dnstt-src

    if ! fetch_dnstt_source "$src"; then
        log_error "Could not download dnstt source (bamsoftware.com and proxy.golang.org both failed)"
        return 1
    fi

    rm -f "$KCP_PATCH_FLAG"
    if patch_dnstt_source "$src"; then
        if go_build "$src/dnstt-server" "$DNSTT_SERVER"; then
            touch "$KCP_PATCH_FLAG"
            log_success "dnstt-server built WITH adjustable KCP window"
        else
            log_error "Patched build failed — building stock dnstt instead"
            fetch_dnstt_source "$src" >/dev/null || return 1
            go_build "$src/dnstt-server" "$DNSTT_SERVER" || { log_error "dnstt-server build failed"; return 1; }
            log_message "${YELLOW}⚠ Using stock dnstt (KCP window setting will have no effect)${NC}"
        fi
    else
        log_message "${YELLOW}⚠ KCP patch did not match this dnstt version — building stock${NC}"
        fetch_dnstt_source "$src" >/dev/null || return 1
        go_build "$src/dnstt-server" "$DNSTT_SERVER" || { log_error "dnstt-server build failed"; return 1; }
    fi
    go_build "$src/dnstt-client" "$DNSTT_CLIENT" >/dev/null 2>&1 || true
    chmod +x "$DNSTT_SERVER" "$DNSTT_CLIENT" 2>/dev/null || true
    rm -rf "$src"
    [[ -x "$DNSTT_SERVER" ]]
}

generate_keys() {
    cd "$INSTALL_DIR" || return 1
    if [[ -s server.key && -s server.pub ]]; then
        echo ""
        echo -e "${YELLOW}Existing tunnel keys found.${NC} Keeping them means old client configs keep working."
        read -rp "Keep existing keys? [Y/n]: " keep
        if [[ ! "$keep" =~ ^[Nn]$ ]]; then
            log_success "Keeping existing keys"
            return 0
        fi
    fi
    rm -f server.key server.pub
    if ! "$DNSTT_SERVER" -gen-key -privkey-file server.key -pubkey-file server.pub; then
        log_error "Key generation failed"
        return 1
    fi
    chmod 600 server.key
    chmod 644 server.pub
    log_success "New keys generated"
}

#============================================
# XRAY (V2RAY VLESS + WEBSOCKET)
#============================================

install_xray() {
    if [[ -x "$XRAY_BIN" ]]; then
        log_success "Xray already installed ($("$XRAY_BIN" version 2>/dev/null | head -1 | awk '{print $2}'))"
        return 0
    fi
    log_message "${YELLOW}📦 Installing Xray (V2Ray core)...${NC}"
    if ! bash -c "$(curl -fsSL "$XRAY_INSTALLER")" @ install >/dev/null 2>&1; then
        log_error "Xray install failed"
        return 1
    fi
    log_success "Xray installed"
}

# Build the clients JSON array from active VLESS users in the user DB.
xray_clients_json() {
    local today
    today=$(date +%F)
    awk -F'|' -v today="$today" '$1=="vless" && $4 > today {print $3"\t"$2}' "$USER_DB" \
        | jq -R -s -c 'split("\n") | map(select(length > 0) | split("\t") | {id: .[0], email: .[1]})'
}

xray_config_json() {
    local clients
    clients=$(xray_clients_json)
    [[ -z "$clients" ]] && clients="[]"
    jq -n --argjson clients "$clients" --argjson port "$XRAY_PORT" --arg path "$WS_PATH" \
          --arg ph "$(new_uuid)" '
    {
      log: {loglevel: "warning", access: "none"},
      dns: {servers: ["1.1.1.1", "8.8.8.8"]},
      inbounds: [{
        tag: "vless-ws",
        listen: "127.0.0.1",
        port: $port,
        protocol: "vless",
        settings: {
          clients: (if ($clients | length) == 0
                    then [{id: $ph, email: "placeholder-no-users"}]
                    else $clients end),
          decryption: "none"
        },
        streamSettings: {network: "ws", wsSettings: {path: $path}},
        sniffing: {enabled: false}
      }],
      outbounds: [
        {tag: "direct", protocol: "freedom", settings: {domainStrategy: "UseIPv4"}},
        {tag: "block", protocol: "blackhole"}
      ],
      policy: {levels: {"0": {handshake: 8, connIdle: 600, uplinkOnly: 5, downlinkOnly: 10, bufferSize: 64}}}
    }'
}

# Write the Xray config from the user DB. Restarts Xray if it changed and mode is vless.
apply_xray_config() {
    [[ -x "$XRAY_BIN" ]] || return 0
    mkdir -p "$(dirname "$XRAY_CONFIG")"
    local tmp
    tmp=$(mktemp)
    xray_config_json > "$tmp" || { rm -f "$tmp"; return 1; }
    # compare ignoring the random placeholder id
    if [[ -f "$XRAY_CONFIG" ]] && diff -q <(jq 'del(.inbounds[0].settings.clients[] | select(.email=="placeholder-no-users"))' "$tmp") \
                                         <(jq 'del(.inbounds[0].settings.clients[] | select(.email=="placeholder-no-users"))' "$XRAY_CONFIG" 2>/dev/null) >/dev/null; then
        rm -f "$tmp"
    else
        mv "$tmp" "$XRAY_CONFIG"
        chmod 644 "$XRAY_CONFIG"
        if [[ "$MODE" == "vless" ]]; then
            "$XRAY_BIN" run -test -config "$XRAY_CONFIG" >/dev/null 2>&1 || { log_error "Xray config test failed"; return 1; }
            systemctl restart xray >/dev/null 2>&1
        fi
    fi
    if [[ "$MODE" == "vless" ]]; then
        systemctl enable xray >/dev/null 2>&1
        systemctl is-active --quiet xray || systemctl restart xray >/dev/null 2>&1
    else
        systemctl disable --now xray >/dev/null 2>&1 || true
    fi
}

#============================================
# SYSTEM TUNING (ONE PROFILE, 512-BYTE DNS PACKETS)
#============================================

apply_system_tuning() {
    log_message "${YELLOW}⚡ Applying network tuning (512B DNS profile)...${NC}"

    # Remove v8 profiles: two files fought each other and the wrong one won after reboot
    rm -f /etc/sysctl.d/99-dnstt-ultra-v2.conf /etc/sysctl.d/99-dnstt-512b-tunnel.conf \
          /etc/security/limits.d/99-dnstt-ultra-v2.conf

    local cc="cubic"
    modprobe tcp_bbr 2>/dev/null || true
    if grep -qw bbr /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null; then
        cc="bbr"
        echo "tcp_bbr" > /etc/modules-load.d/slowdns.conf
    fi

    cat > "$SYSCTL_FILE" << EOF
# slowdns-manager v$VERSION — one tuning profile (THE KING 👑)
# Tunnel side: many small (512B) UDP packets -> big default UDP buffers so bursts are not dropped.
# Internet side: Xray/SSH talking to websites -> BBR + fq.

net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = $cc

# UDP / socket buffers (dnstt's socket uses the *default* size)
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.core.rmem_default = 4194304
net.core.wmem_default = 4194304
net.ipv4.udp_rmem_min = 16384
net.ipv4.udp_wmem_min = 16384
net.core.netdev_max_backlog = 50000
net.core.somaxconn = 65535

# TCP (server <-> internet)
net.ipv4.tcp_rmem = 4096 131072 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_notsent_lowat = 16384
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_keepalive_time = 60
net.ipv4.tcp_keepalive_intvl = 10
net.ipv4.tcp_keepalive_probes = 6
net.ipv4.ip_local_port_range = 10240 65535

fs.file-max = 1048576
EOF
    sysctl -p "$SYSCTL_FILE" >/dev/null 2>&1 || true

    cat > "$LIMITS_FILE" << 'EOF'
* soft nofile 1048576
* hard nofile 1048576
root soft nofile 1048576
root hard nofile 1048576
EOF
    log_success "Tuning applied: $cc + fq, 4MB default UDP buffers"
}

#============================================
# SSH SERVER
#============================================

configure_sshd() {
    log_message "${YELLOW}🔧 Configuring SSH server...${NC}"
    # Remove the v8 block appended to sshd_config (its end marker never matched, so it duplicated)
    if grep -q "DNSTT 512B MTU Edition\|# DNSTT ULTRA" /etc/ssh/sshd_config 2>/dev/null; then
        [[ -f /etc/ssh/sshd_config.backup ]] && cp /etc/ssh/sshd_config.backup /etc/ssh/sshd_config
    fi
    [[ -f /etc/ssh/sshd_config.backup ]] || cp /etc/ssh/sshd_config /etc/ssh/sshd_config.backup

    # Drop-in file: first value wins in sshd, and the Include line is at the top of sshd_config
    mkdir -p /etc/ssh/sshd_config.d
    if ! grep -qE '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' /etc/ssh/sshd_config; then
        sed -i '1i Include /etc/ssh/sshd_config.d/*.conf' /etc/ssh/sshd_config
    fi
    cat > "$SSHD_DROPIN" << 'EOF'
# slowdns-manager v9 (THE KING 👑)
# Tunnel users log in with a password (cloud images often disable this)
PasswordAuthentication yes
KbdInteractiveAuthentication yes
AllowTcpForwarding yes
# No reverse-DNS lookup on login (slow over a DNS tunnel)
UseDNS no
TCPKeepAlive yes
ClientAliveInterval 30
ClientAliveCountMax 4
MaxSessions 100
MaxStartups 100:30:300
PrintMotd no
PrintLastLog no
EOF
    if sshd -t 2>/dev/null; then
        systemctl restart ssh 2>/dev/null || systemctl restart sshd 2>/dev/null
        log_success "SSH configured"
    else
        log_error "sshd config test failed — removing drop-in"
        rm -f "$SSHD_DROPIN"
        systemctl restart ssh 2>/dev/null || systemctl restart sshd 2>/dev/null
    fi
    SSH_PORT=$(sshd -T 2>/dev/null | awk '$1=="port"{print $2; exit}')
    SSH_PORT=${SSH_PORT:-22}
}

#============================================
# PORT 53 + FIREWALL
#============================================

free_port_53() {
    if systemctl is-active --quiet systemd-resolved 2>/dev/null; then
        log_message "Stopping systemd-resolved (it holds port 53)..."
        systemctl disable --now systemd-resolved >/dev/null 2>&1 || true
        chattr -i /etc/resolv.conf 2>/dev/null || true
        rm -f /etc/resolv.conf
        printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > /etc/resolv.conf
        chattr +i /etc/resolv.conf 2>/dev/null || true
    fi
    # Stop the old dnstt so it does not count as "port in use"
    systemctl stop dnstt 2>/dev/null || true
    sleep 1
    if ss -Hlun 'sport = :53' 2>/dev/null | grep -q .; then
        LISTEN_PORT=5300
        log_message "${YELLOW}⚠ Port 53 is used by another program — using 5300 + redirect${NC}"
    else
        LISTEN_PORT=53
    fi
}

ipt_ensure() { # table chain rule...  (add once, at the top)
    local t="$1" c="$2"; shift 2
    iptables -t "$t" -C "$c" "$@" 2>/dev/null || iptables -t "$t" -I "$c" 1 "$@"
}
ipt_remove_all() { # table chain rule...
    local t="$1" c="$2"; shift 2
    while iptables -t "$t" -C "$c" "$@" 2>/dev/null; do iptables -t "$t" -D "$c" "$@"; done
}

configure_firewall() {
    log_message "${YELLOW}🔥 Configuring firewall...${NC}"

    # Clean up v8 rules
    ipt_remove_all nat PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300
    ipt_remove_all raw PREROUTING -p udp --dport 53 -j NOTRACK
    ipt_remove_all raw OUTPUT -p udp --sport 53 -j NOTRACK

    if [[ "$LISTEN_PORT" == "53" ]]; then
        # dnstt answers port 53 itself. Skip connection tracking for DNS packets:
        # thousands of tiny queries/sec otherwise fill the conntrack table and get dropped.
        ipt_ensure raw PREROUTING -p udp --dport 53 -j NOTRACK
        ipt_ensure raw OUTPUT -p udp --sport 53 -j NOTRACK
    else
        ipt_ensure nat PREROUTING -p udp --dport 53 -j REDIRECT --to-ports "$LISTEN_PORT"
        ipt_ensure filter INPUT -p udp --dport "$LISTEN_PORT" -j ACCEPT
    fi
    ipt_ensure filter INPUT -p udp --dport 53 -j ACCEPT
    ipt_ensure filter INPUT -p tcp --dport "$SSH_PORT" -j ACCEPT

    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
        ufw allow 53/udp >/dev/null 2>&1 || true
        ufw allow "$SSH_PORT"/tcp >/dev/null 2>&1 || true
    fi

    mkdir -p /etc/iptables
    iptables-save > "$IPT_RULES" 2>/dev/null || true
    if command -v netfilter-persistent >/dev/null 2>&1; then
        netfilter-persistent save >/dev/null 2>&1 || true
    else
        cat > "$IPT_RESTORE_UNIT" << EOF
[Unit]
Description=Restore slowdns-manager iptables rules
Before=network-pre.target
Wants=network-pre.target
DefaultDependencies=no

[Service]
Type=oneshot
ExecStart=/sbin/iptables-restore $IPT_RULES
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
        systemctl daemon-reload
        systemctl enable slowdns-iptables >/dev/null 2>&1 || true
    fi
    systemctl disable iptables-restore-dnstt >/dev/null 2>&1 || true
    rm -f /etc/systemd/system/iptables-restore-dnstt.service
    log_success "Firewall ready (UDP $LISTEN_PORT$([[ $LISTEN_PORT == 53 ]] && echo ', no conntrack'), SSH $SSH_PORT)"
}

#============================================
# DNSTT SERVICE
#============================================

tunnel_target_port() {
    if [[ "$MODE" == "vless" ]]; then echo "$XRAY_PORT"; else echo "$SSH_PORT"; fi
}

write_dnstt_service() {
    local target
    target=$(tunnel_target_port)
    cat > /etc/systemd/system/dnstt.service << EOF
[Unit]
Description=DNSTT SlowDNS server - $(mode_label) (slowdns-manager v$VERSION, THE KING)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=$INSTALL_DIR
Environment=DNSTT_KCP_WINDOW=$KCP_WINDOW
Environment=GOGC=200
ExecStart=$DNSTT_SERVER -udp :$LISTEN_PORT -privkey-file $INSTALL_DIR/server.key -mtu $MTU $TUNNEL_DOMAIN 127.0.0.1:$target
Nice=-5
LimitNOFILE=1048576
Restart=always
RestartSec=3
StandardOutput=append:$LOG_DIR/dnstt-server.log
StandardError=append:$LOG_DIR/dnstt-server.log

[Install]
WantedBy=multi-user.target
EOF
    cat > /etc/logrotate.d/dnstt << EOF
$LOG_DIR/*.log {
    daily
    rotate 5
    compress
    missingok
    notifempty
    copytruncate
}
EOF
    systemctl daemon-reload
    systemctl enable dnstt >/dev/null 2>&1
}

restart_tunnel() {
    write_dnstt_service
    apply_xray_config
    systemctl restart dnstt
    sleep 2
    if systemctl is-active --quiet dnstt; then
        log_success "dnstt running → $(mode_label) on 127.0.0.1:$(tunnel_target_port)"
        return 0
    fi
    log_error "dnstt failed to start:"
    tail -n 15 "$LOG_DIR/dnstt-server.log" 2>/dev/null
    return 1
}

install_cron() {
    local self
    self=$(readlink -f "$0")
    cat > "$CRON_FILE" << EOF
# slowdns-manager: remove expired users every hour
17 * * * * root /bin/bash $self --cron-expire >/dev/null 2>&1
EOF
    chmod 644 "$CRON_FILE"
}

#============================================
# INSTALL
#============================================

ask_domains() {
    echo ""
    echo -e "${CYAN}━━━━━━━━━━━━━━━━━━ DOMAINS ━━━━━━━━━━━━━━━━━━${NC}"
    echo -e "${WHITE}You need 2 DNS records at your domain provider:${NC}"
    echo -e "  A  record:  ${YELLOW}ns.yourdomain.com${NC} → this server's IP"
    echo -e "  NS record:  ${YELLOW}t.yourdomain.com${NC}  → ns.yourdomain.com"
    echo ""
    local d
    read -rp "Nameserver (A record) [${NS_DOMAIN:-ns.yourdomain.com}]: " d
    NS_DOMAIN=${d:-$NS_DOMAIN}
    read -rp "Tunnel domain (NS record) [${TUNNEL_DOMAIN:-t.<your domain>}]: " d
    TUNNEL_DOMAIN=${d:-$TUNNEL_DOMAIN}
    if [[ -z "$TUNNEL_DOMAIN" && -n "$NS_DOMAIN" ]]; then
        TUNNEL_DOMAIN="t.$(echo "$NS_DOMAIN" | awk -F. '{print $(NF-1)"."$NF}')"
    fi
    TUNNEL_DOMAIN=$(echo "$TUNNEL_DOMAIN" | tr 'A-Z' 'a-z' | sed 's/\.\.*/./g; s/\.$//')
    NS_DOMAIN=$(echo "$NS_DOMAIN" | tr 'A-Z' 'a-z' | sed 's/\.\.*/./g; s/\.$//')
    if [[ -z "$TUNNEL_DOMAIN" || "$TUNNEL_DOMAIN" != *.* ]]; then
        log_error "A tunnel domain is required (example: t.yourdomain.com)"
        return 1
    fi
}

ask_mode() {
    echo ""
    echo -e "${CYAN}━━━━━━━━━━━━━━━━ TUNNEL MODE ━━━━━━━━━━━━━━━━${NC}"
    echo -e "  ${GREEN}1)${NC} V2Ray (VLESS + WebSocket) ${GREEN}⭐ recommended / faster${NC}"
    echo -e "  ${CYAN}2)${NC} SSH"
    local c
    read -rp "Choice [1-2, default=1]: " c
    if [[ "$c" == "2" ]]; then MODE="ssh"; else MODE="vless"; fi
}

setup_all() {
    show_banner
    title_box "INSTALL / REINSTALL  —  v$VERSION"
    load_settings

    install_dependencies || { press_enter; return 1; }
    install_golang       || { press_enter; return 1; }
    build_dnstt          || { press_enter; return 1; }
    install_xray         || log_message "${YELLOW}⚠ Xray missing — only SSH mode will work${NC}"

    ask_domains || { press_enter; return 1; }
    ask_mode
    [[ "$MODE" == "vless" && ! -x "$XRAY_BIN" ]] && { MODE="ssh"; log_message "${YELLOW}Switched to SSH mode (Xray not installed)${NC}"; }

    MTU=${MTU:-512}
    KCP_WINDOW=${KCP_WINDOW:-512}
    if [[ -z "$WS_PATH" || "$WS_PATH" == "/slowdns" ]]; then
        WS_PATH="/$(tr -dc 'a-z0-9' < /dev/urandom | head -c 8)/vless"
    fi

    generate_keys || { press_enter; return 1; }
    apply_system_tuning
    configure_sshd
    free_port_53
    configure_firewall
    save_settings
    install_cron

    echo ""
    if ! restart_tunnel; then press_enter; return 1; fi

    echo ""
    echo -e "${GREEN}╔═══════════════════════════════════════════════════════╗${NC}"
    echo -e "${GREEN}║               ✅ INSTALLATION COMPLETE ✅              ║${NC}"
    echo -e "${GREEN}╚═══════════════════════════════════════════════════════╝${NC}"
    echo ""
    echo -e "Mode: ${CYAN}$(mode_label)${NC}  |  MTU: ${CYAN}$MTU${NC}  |  KCP window: ${CYAN}$KCP_WINDOW${NC}$([[ -f $KCP_PATCH_FLAG ]] || echo " ${YELLOW}(stock build, not active)${NC}")"
    echo ""
    read -rp "Create the first user now? [Y/n]: " c
    if [[ ! "$c" =~ ^[Nn]$ ]]; then
        if [[ "$MODE" == "vless" ]]; then add_vless_user; else add_ssh_user; fi
    else
        show_server_info
    fi
}

#============================================
# USERS
#============================================

ask_days() {
    local c
    echo -e "${YELLOW}Validity:${NC}  1) 1 day  2) 7 days  3) 30 days ⭐  4) 90 days  5) 365 days  6) custom"
    read -rp "Choice [default=3]: " c
    case ${c:-3} in
        1) DAYS=1 ;; 2) DAYS=7 ;; 3) DAYS=30 ;; 4) DAYS=90 ;; 5) DAYS=365 ;;
        6) read -rp "Days: " DAYS; [[ "$DAYS" =~ ^[0-9]+$ && "$DAYS" -ge 1 ]] || DAYS=30 ;;
        *) DAYS=30 ;;
    esac
}

user_exists_db() { awk -F'|' -v n="$1" '$2==n {f=1} END {exit !f}' "$USER_DB"; }

add_ssh_user() {
    show_banner
    title_box "ADD SSH USER"
    local username password exp
    read -rp "Username: " username
    if ! valid_name "$username"; then log_error "Use 2-32 letters, numbers, _ . -"; press_enter; return; fi
    if id "$username" >/dev/null 2>&1 || user_exists_db "$username"; then log_error "User already exists"; press_enter; return; fi
    read -rp "Password: " password
    [[ -z "$password" || "$password" == *"|"* ]] && { log_error "Password required (no | character)"; press_enter; return; }
    ask_days
    exp=$(date -d "+$DAYS days" +%F)
    # Tunnel-only account: no home directory, no shell
    useradd -M -s /bin/false "$username" 2>/dev/null || { log_error "useradd failed"; press_enter; return; }
    echo "$username:$password" | chpasswd
    chage -E "$exp" "$username"
    echo "ssh|$username|$password|$exp|$(date +%F)" >> "$USER_DB"
    log_success "SSH user created"
    print_user_config "$username"
    press_enter
}

add_vless_user() {
    show_banner
    title_box "ADD V2RAY (VLESS) USER"
    [[ -x "$XRAY_BIN" ]] || { log_error "Xray is not installed. Run Install first."; press_enter; return; }
    local name uuid exp
    read -rp "Name (label for this user): " name
    if ! valid_name "$name"; then log_error "Use 2-32 letters, numbers, _ . -"; press_enter; return; fi
    if user_exists_db "$name"; then log_error "Name already used"; press_enter; return; fi
    uuid=$(new_uuid)
    ask_days
    exp=$(date -d "+$DAYS days" +%F)
    echo "vless|$name|$uuid|$exp|$(date +%F)" >> "$USER_DB"
    apply_xray_config
    log_success "V2Ray user created"
    [[ "$MODE" != "vless" ]] && echo -e "${YELLOW}Note: tunnel is in SSH mode. Switch to V2Ray mode for this user to work.${NC}"
    print_user_config "$name"
    press_enter
}

list_users() {
    show_banner
    title_box "USERS"
    if [[ ! -s "$USER_DB" ]]; then echo -e "${YELLOW}No users yet${NC}"; press_enter; return; fi
    local now total=0 active=0
    now=$(date +%s)
    printf "${WHITE}%-6s %-16s %-11s %-6s %s${NC}\n" "TYPE" "NAME" "EXPIRES" "DAYS" "STATUS"
    echo -e "${DIM}──────────────────────────────────────────────────────${NC}"
    while IFS='|' read -r type name _ exp _; do
        [[ -z "$name" ]] && continue
        total=$((total + 1))
        local e left st
        e=$(date -d "$exp" +%s 2>/dev/null || echo 0)
        left=$(( (e - now) / 86400 ))
        if (( e <= now )); then st="${RED}● EXPIRED${NC}"; left=0
        elif (( left <= 3 )); then st="${YELLOW}● ENDING${NC}"; active=$((active + 1))
        else st="${GREEN}● ACTIVE${NC}"; active=$((active + 1)); fi
        printf "%-6s %-16s %-11s %-6s " "$type" "$name" "$exp" "$left"
        echo -e "$st"
    done < "$USER_DB"
    echo ""
    echo -e "Total: ${WHITE}$total${NC}   Active: ${GREEN}$active${NC}   Expired: ${RED}$((total - active))${NC}"
    press_enter
}

renew_user() {
    show_banner
    title_box "RENEW USER"
    local name type exp
    read -rp "Name: " name
    user_exists_db "$name" || { log_error "Not found"; press_enter; return; }
    type=$(awk -F'|' -v n="$name" '$2==n {print $1; exit}' "$USER_DB")
    ask_days
    exp=$(date -d "+$DAYS days" +%F)
    awk -F'|' -v OFS='|' -v n="$name" -v e="$exp" '$2==n {$4=e} {print}' "$USER_DB" > "$USER_DB.tmp" && mv "$USER_DB.tmp" "$USER_DB"
    chmod 600 "$USER_DB"
    if [[ "$type" == "ssh" ]]; then chage -E "$exp" "$name" 2>/dev/null; usermod -U "$name" 2>/dev/null; else apply_xray_config; fi
    log_success "$name renewed until $exp"
    press_enter
}

delete_user() {
    show_banner
    title_box "DELETE USER"
    local name type confirm
    read -rp "Name: " name
    user_exists_db "$name" || { log_error "Not found"; press_enter; return; }
    type=$(awk -F'|' -v n="$name" '$2==n {print $1; exit}' "$USER_DB")
    read -rp "Type 'yes' to delete $type user $name: " confirm
    [[ "$confirm" == "yes" ]] || { echo "Cancelled"; press_enter; return; }
    awk -F'|' -v n="$name" '$2!=n' "$USER_DB" > "$USER_DB.tmp" && mv "$USER_DB.tmp" "$USER_DB"
    chmod 600 "$USER_DB"
    if [[ "$type" == "ssh" ]]; then
        pkill -KILL -u "$name" 2>/dev/null || true
        userdel -r "$name" 2>/dev/null || userdel "$name" 2>/dev/null || true
    else
        apply_xray_config
    fi
    log_success "$name deleted"
    press_enter
}

show_user() {
    show_banner
    title_box "USER CONFIG"
    local name
    read -rp "Name: " name
    user_exists_db "$name" || { log_error "Not found"; press_enter; return; }
    print_user_config "$name"
    press_enter
}

urlencode() { jq -rn --arg s "$1" '$s|@uri'; }

print_user_config() {
    local name="$1" type secret exp ip pub
    IFS='|' read -r type _ secret exp _ < <(awk -F'|' -v n="$name" '$2==n {print; exit}' "$USER_DB")
    ip=$(public_ip)
    pub=$(cat "$INSTALL_DIR/server.pub" 2>/dev/null)
    echo ""
    echo -e "${CYAN}━━━━━━━━━━━━━━━ CLIENT SETTINGS: $name ━━━━━━━━━━━━━━━${NC}"
    echo -e "Expires:          ${YELLOW}$exp${NC}"
    echo -e "SlowDNS NS:       ${GREEN}$TUNNEL_DOMAIN${NC}"
    echo -e "SlowDNS pubkey:   ${GREEN}$pub${NC}"
    echo -e "DNS resolver:     ${GREEN}your carrier's DNS${NC}, or udp://1.1.1.1 / udp://8.8.8.8"
    echo -e "MTU:              ${GREEN}$MTU${NC}     KCP window: ${GREEN}$KCP_WINDOW${NC} (set the same in the app if it asks)"
    if [[ "$type" == "vless" ]]; then
        local link
        link="vless://${secret}@127.0.0.1:443?encryption=none&security=none&type=ws&host=${TUNNEL_DOMAIN}&path=$(urlencode "$WS_PATH")#$(urlencode "$name")"
        echo -e "Protocol:         ${GREEN}V2Ray → VLESS, transport WebSocket, TLS off${NC}"
        echo -e "UUID:             ${GREEN}$secret${NC}"
        echo -e "WS path:          ${GREEN}$WS_PATH${NC}"
        echo -e "Address / port:   ${GREEN}127.0.0.1 : 443${NC} (traffic goes through SlowDNS, not to this address)"
        echo ""
        echo -e "${WHITE}VLESS link (import into HTTP Custom → V2Ray, then enable SlowDNS):${NC}"
        echo -e "${YELLOW}$link${NC}"
    else
        echo -e "Protocol:         ${GREEN}SSH${NC}"
        echo -e "SSH account:      ${GREEN}$ip:$SSH_PORT@$name:$secret${NC}"
    fi
    echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
}

cron_expire() {
    load_settings
    [[ -f "$USER_DB" ]] || exit 0
    local today
    today=$(date +%F)
    while IFS='|' read -r type name _ exp _; do
        if [[ "$type" == "ssh" && -n "$name" && ! "$exp" > "$today" ]]; then
            pkill -KILL -u "$name" 2>/dev/null || true
        fi
    done < "$USER_DB"
    apply_xray_config
}

#============================================
# MODE / SPEED SETTINGS
#============================================

switch_mode() {
    show_banner
    title_box "TUNNEL MODE  (now: $(mode_label))"
    is_installed || { log_error "Install first"; press_enter; return; }
    local old="$MODE"
    ask_mode
    if [[ "$MODE" == "vless" && ! -x "$XRAY_BIN" ]]; then
        install_xray || { MODE="$old"; press_enter; return; }
    fi
    save_settings
    restart_tunnel
    echo -e "${YELLOW}Clients must use matching $(mode_label) settings.${NC}"
    press_enter
}

change_mtu() {
    show_banner
    title_box "MTU  (now: $MTU)"
    echo -e "${WHITE}dnstt-server -mtu = biggest DNS answer the server sends.${NC}"
    echo -e "${WHITE}Your carrier only passes ~512, so stay at 512 unless a test proves bigger works.${NC}"
    echo ""
    echo -e "  1) 256   2) 384   3) 512 ⭐   4) 768   5) 1024   6) 1232   7) custom"
    local c
    read -rp "Choice: " c
    case $c in
        1) MTU=256 ;; 2) MTU=384 ;; 3) MTU=512 ;; 4) MTU=768 ;; 5) MTU=1024 ;; 6) MTU=1232 ;;
        7) read -rp "MTU (128-4096): " c; [[ "$c" =~ ^[0-9]+$ && "$c" -ge 128 && "$c" -le 4096 ]] && MTU=$c || { log_error "Invalid"; press_enter; return; } ;;
        *) return ;;
    esac
    save_settings
    restart_tunnel
    press_enter
}

change_kcp_window() {
    show_banner
    title_box "KCP WINDOW  (now: $KCP_WINDOW)"
    if [[ ! -f "$KCP_PATCH_FLAG" ]]; then
        echo -e "${RED}This dnstt build is the stock version — the window cannot be changed.${NC}"
        echo -e "${YELLOW}Run Install again to rebuild with the patch.${NC}"
        press_enter; return
    fi
    echo -e "${WHITE}How many packets can be 'in flight' before waiting for replies.${NC}"
    echo -e "${WHITE}Bigger = faster on slow DNS paths, until the carrier starts dropping.${NC}"
    echo -e "${WHITE}Test each value with the speed test and keep the best one.${NC}"
    echo ""
    echo -e "  1) 128   2) 256   3) 512 ⭐   4) 1024   5) 2048   6) custom"
    local c
    read -rp "Choice: " c
    case $c in
        1) KCP_WINDOW=128 ;; 2) KCP_WINDOW=256 ;; 3) KCP_WINDOW=512 ;; 4) KCP_WINDOW=1024 ;; 5) KCP_WINDOW=2048 ;;
        6) read -rp "Window (32-8192): " c; [[ "$c" =~ ^[0-9]+$ && "$c" -ge 32 && "$c" -le 8192 ]] && KCP_WINDOW=$c || { log_error "Invalid"; press_enter; return; } ;;
        *) return ;;
    esac
    save_settings
    restart_tunnel
    press_enter
}

#============================================
# INFO / STATUS / TESTS
#============================================

show_server_info() {
    show_banner
    title_box "SERVER INFO"
    is_installed || { log_error "Not installed yet"; press_enter; return; }
    local ip
    ip=$(public_ip)
    echo -e "Server IP:       ${YELLOW}$ip${NC}"
    echo -e "Mode:            ${CYAN}$(mode_label)${NC}"
    echo -e "NS domain:       ${YELLOW}$NS_DOMAIN${NC}"
    echo -e "Tunnel domain:   ${YELLOW}$TUNNEL_DOMAIN${NC}"
    echo -e "Public key:      ${GREEN}$(cat "$INSTALL_DIR/server.pub")${NC}"
    echo -e "Listening:       ${CYAN}UDP $LISTEN_PORT${NC}"
    echo -e "MTU / KCP:       ${CYAN}$MTU / $KCP_WINDOW${NC}$([[ -f $KCP_PATCH_FLAG ]] || echo " ${YELLOW}(stock build)${NC}")"
    [[ "$MODE" == "vless" ]] && echo -e "VLESS WS path:   ${CYAN}$WS_PATH${NC}  (Xray on 127.0.0.1:$XRAY_PORT)"
    echo ""
    echo -e "${YELLOW}DNS records:${NC}"
    echo -e "  A   ${NS_DOMAIN:-ns.yourdomain.com}  →  $ip"
    echo -e "  NS  $TUNNEL_DOMAIN  →  ${NS_DOMAIN:-ns.yourdomain.com}"
    echo ""
    echo -e "${DIM}Per-user settings: Users → Show user config${NC}"
    press_enter
}

udp_counters() { # prints: InDatagrams InErrors RcvbufErrors SndbufErrors
    awk '/^Udp:/ { if (!h) { for (i = 2; i <= NF; i++) k[i] = $i; h = 1 }
                   else    { for (i = 2; i <= NF; i++) v[k[i]] = $i } }
         END { print v["InDatagrams"]+0, v["InErrors"]+0, v["RcvbufErrors"]+0, v["SndbufErrors"]+0 }' /proc/net/snmp
}

view_status() {
    show_banner
    title_box "STATUS"
    local svc
    for svc in dnstt xray; do
        if systemctl is-active --quiet "$svc"; then
            echo -e "  ${GREEN}● $svc running${NC}"
        elif [[ "$svc" == "xray" && "$MODE" != "vless" ]]; then
            echo -e "  ${DIM}○ xray off (SSH mode)${NC}"
        else
            echo -e "  ${RED}● $svc stopped${NC}"
        fi
    done
    echo ""
    echo -e "Mode: ${CYAN}$(mode_label)${NC}   MTU: ${CYAN}$MTU${NC}   KCP window: ${CYAN}$KCP_WINDOW${NC}$([[ -f $KCP_PATCH_FLAG ]] || echo " ${YELLOW}(stock)${NC}")"
    echo -e "Congestion control: ${CYAN}$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)${NC}   UDP default buffer: ${CYAN}$(( $(sysctl -n net.core.rmem_default 2>/dev/null || echo 0) / 1024 )) KB${NC}"
    local pid
    pid=$(systemctl show dnstt -p MainPID --value 2>/dev/null)
    if [[ -n "$pid" && "$pid" != "0" ]]; then
        echo -e "dnstt CPU: ${CYAN}$(ps -o %cpu= -p "$pid" | tr -d ' ')%${NC}   RAM: ${CYAN}$(ps -o rss= -p "$pid" | awk '{printf "%.1f MB", $1/1024}')${NC}"
    fi
    echo ""
    echo -e "${YELLOW}UDP drops in the next 10 seconds (use while a client is downloading):${NC}"
    local a b
    read -r -a a < <(udp_counters)
    sleep 10
    read -r -a b < <(udp_counters)
    echo -e "  Packets in:        ${CYAN}$(( b[0] - a[0] ))${NC}"
    echo -e "  Receive-buffer drops: $( (( b[2] - a[2] > 0 )) && echo "${RED}$(( b[2] - a[2] )) ← buffers too small / CPU too slow${NC}" || echo "${GREEN}0${NC}")"
    echo -e "  Send-buffer drops:    $( (( b[3] - a[3] > 0 )) && echo "${RED}$(( b[3] - a[3] ))${NC}" || echo "${GREEN}0${NC}")"
    echo ""
    echo -e "${DIM}Last dnstt log lines:${NC}"
    tail -n 5 "$LOG_DIR/dnstt-server.log" 2>/dev/null
    press_enter
}

bandwidth_test() {
    show_banner
    title_box "LIVE SPEED (30 seconds)"
    systemctl is-active --quiet dnstt || { log_error "dnstt is not running"; press_enter; return; }
    echo -e "${WHITE}Start a download on your phone through the tunnel, then watch here.${NC}"
    echo ""
    local nic rx tx prx ptx peak=0 total_rx=0 i d u
    nic=$(ip route show default 2>/dev/null | awk '{print $5; exit}')
    [[ -z "$nic" ]] && { log_error "No network interface found"; press_enter; return; }
    prx=$(cat "/sys/class/net/$nic/statistics/rx_bytes")
    ptx=$(cat "/sys/class/net/$nic/statistics/tx_bytes")
    printf "  %-5s %-16s %-16s\n" "SEC" "TO PHONE (kbps)" "FROM PHONE (kbps)"
    for i in $(seq 1 30); do
        sleep 1
        rx=$(cat "/sys/class/net/$nic/statistics/rx_bytes")
        tx=$(cat "/sys/class/net/$nic/statistics/tx_bytes")
        # The server *sends* to the phone (tx) and *receives* from it (rx).
        d=$(( (tx - ptx) * 8 / 1000 ))
        u=$(( (rx - prx) * 8 / 1000 ))
        (( d > peak )) && peak=$d
        total_rx=$(( total_rx + d ))
        printf "  %-5s %-16s %-16s\n" "${i}s" "$d" "$u"
        prx=$rx; ptx=$tx
    done
    echo ""
    echo -e "Average to phone: ${GREEN}$(( total_rx / 30 )) kbps${NC}   Peak: ${GREEN}$peak kbps${NC}"
    echo -e "${DIM}Note: this counts all server traffic, including the website side.${NC}"
    press_enter
}

view_logs() {
    show_banner
    title_box "LOGS"
    echo "  1) dnstt server log   2) Xray log (journal)   3) manager log   4) live dnstt log"
    local c
    read -rp "Choice: " c
    case $c in
        1) less +G "$LOG_DIR/dnstt-server.log" 2>/dev/null ;;
        2) journalctl -u xray -n 100 --no-pager ;;
        3) less +G "$LOG_DIR/manager.log" 2>/dev/null ;;
        4) tail -f "$LOG_DIR/dnstt-server.log" ;;
    esac
}

restart_services() {
    is_installed || { log_error "Not installed"; press_enter; return; }
    restart_tunnel
    systemctl restart ssh 2>/dev/null || systemctl restart sshd 2>/dev/null
    press_enter
}

uninstall_all() {
    show_banner
    title_box "UNINSTALL"
    local c
    read -rp "Type 'yes' to remove dnstt, Xray, settings and tunnel users: " c
    [[ "$c" == "yes" ]] || { echo "Cancelled"; sleep 1; return; }
    systemctl disable --now dnstt slowdns-iptables iptables-restore-dnstt >/dev/null 2>&1 || true
    rm -f /etc/systemd/system/dnstt.service "$IPT_RESTORE_UNIT" /etc/systemd/system/iptables-restore-dnstt.service
    if [[ -x "$XRAY_BIN" ]]; then
        bash -c "$(curl -fsSL "$XRAY_INSTALLER")" @ remove --purge >/dev/null 2>&1 || systemctl disable --now xray >/dev/null 2>&1
    fi
    while IFS='|' read -r type name _; do
        [[ "$type" == "ssh" && -n "$name" ]] && { pkill -KILL -u "$name" 2>/dev/null; userdel -r "$name" 2>/dev/null || userdel "$name" 2>/dev/null; }
    done < "$USER_DB"
    ipt_remove_all raw PREROUTING -p udp --dport 53 -j NOTRACK
    ipt_remove_all raw OUTPUT -p udp --sport 53 -j NOTRACK
    ipt_remove_all nat PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300
    rm -f "$IPT_RULES" "$SYSCTL_FILE" "$LIMITS_FILE" "$SSHD_DROPIN" "$CRON_FILE" /etc/modules-load.d/slowdns.conf /etc/logrotate.d/dnstt
    rm -f /etc/sysctl.d/99-dnstt-ultra-v2.conf /etc/sysctl.d/99-dnstt-512b-tunnel.conf /etc/security/limits.d/99-dnstt-ultra-v2.conf
    rm -f "$DNSTT_SERVER" "$DNSTT_CLIENT"
    rm -rf "$INSTALL_DIR" "$DATA_DIR" "$LOG_DIR"
    # Give DNS back to the system
    chattr -i /etc/resolv.conf 2>/dev/null || true
    if systemctl list-unit-files systemd-resolved.service >/dev/null 2>&1; then
        systemctl enable --now systemd-resolved >/dev/null 2>&1 || true
        [[ -e /run/systemd/resolve/stub-resolv.conf ]] && ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
    fi
    systemctl restart ssh 2>/dev/null || systemctl restart sshd 2>/dev/null
    systemctl daemon-reload
    sysctl --system >/dev/null 2>&1 || true
    log_success "Uninstalled"
    sleep 2
    exit 0
}

#============================================
# MENUS
#============================================

users_menu() {
    while true; do
        show_banner
        title_box "USERS"
        echo -e "  ${GREEN}1)${NC} Add V2Ray (VLESS) user"
        echo -e "  ${GREEN}2)${NC} Add SSH user"
        echo -e "  ${CYAN}3)${NC} List users"
        echo -e "  ${CYAN}4)${NC} Show user config"
        echo -e "  ${YELLOW}5)${NC} Renew user"
        echo -e "  ${RED}6)${NC} Delete user"
        echo -e "  ${WHITE}0)${NC} Back"
        echo ""
        read -rp "Choice: " c
        case $c in
            1) add_vless_user ;; 2) add_ssh_user ;; 3) list_users ;;
            4) show_user ;; 5) renew_user ;; 6) delete_user ;; 0) return ;;
        esac
    done
}

speed_menu() {
    while true; do
        show_banner
        title_box "SPEED SETTINGS"
        echo -e "  ${GREEN}1)${NC} KCP window  (now $KCP_WINDOW)  ${GREEN}← biggest speed lever${NC}"
        echo -e "  ${CYAN}2)${NC} MTU         (now $MTU)"
        echo -e "  ${CYAN}3)${NC} Re-apply network tuning"
        echo -e "  ${WHITE}0)${NC} Back"
        echo ""
        read -rp "Choice: " c
        case $c in
            1) change_kcp_window ;; 2) change_mtu ;;
            3) apply_system_tuning; press_enter ;; 0) return ;;
        esac
    done
}

main_menu() {
    while true; do
        load_settings
        show_banner
        if is_installed; then
            local st
            systemctl is-active --quiet dnstt && st="${GREEN}● RUNNING${NC}" || st="${RED}● STOPPED${NC}"
            echo -e "  $st   ${WHITE}$(mode_label)${NC}   ${DIM}MTU $MTU • KCP $KCP_WINDOW • $TUNNEL_DOMAIN${NC}"
        else
            echo -e "  ${YELLOW}Not installed yet — choose 1${NC}"
        fi
        echo ""
        echo -e "  ${GREEN}1)${NC} 🚀 Install / Reinstall"
        echo -e "  ${GREEN}2)${NC} 👥 Users"
        echo -e "  ${CYAN}3)${NC} 🔀 Tunnel mode (V2Ray / SSH)"
        echo -e "  ${CYAN}4)${NC} ⚡ Speed settings (KCP window, MTU)"
        echo -e "  ${CYAN}5)${NC} 📋 Server info"
        echo -e "  ${YELLOW}6)${NC} 📊 Status + packet drops"
        echo -e "  ${YELLOW}7)${NC} 📈 Live speed test"
        echo -e "  ${YELLOW}8)${NC} 📜 Logs"
        echo -e "  ${BLUE}9)${NC} 🔄 Restart services"
        echo -e "  ${RED}10)${NC} 🗑  Uninstall"
        echo -e "  ${WHITE}0)${NC} Exit"
        echo ""
        echo -e "${DIM}v$VERSION • Created By THE KING 👑 💯${NC}"
        read -rp "Choice: " c
        case $c in
            1) setup_all ;; 2) users_menu ;; 3) switch_mode ;; 4) speed_menu ;;
            5) show_server_info ;; 6) view_status ;; 7) bandwidth_test ;; 8) view_logs ;;
            9) restart_services ;; 10) uninstall_all ;;
            0) echo -e "${GREEN}Bye 👑${NC}"; exit 0 ;;
        esac
    done
}

create_menu_command() {
    local self
    self=$(readlink -f "$0")
    local cmd
    for cmd in menu slowdns dnstt-menu; do
        # install.sh makes these symlinks to the script itself — never write through them
        [[ "$(readlink -f "/usr/local/bin/$cmd" 2>/dev/null)" == "$self" ]] && continue
        rm -f "/usr/local/bin/$cmd"
        printf '#!/bin/bash\nexec bash "%s" "$@"\n' "$self" > "/usr/local/bin/$cmd"
        chmod +x "/usr/local/bin/$cmd"
    done
}

main() {
    check_root
    check_os
    init_dirs
    load_settings
    if [[ "${1:-}" == "--cron-expire" ]]; then
        cron_expire
        exit 0
    fi
    create_menu_command 2>/dev/null || true
    main_menu
}

# Run only when executed (not when sourced by tests)
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
