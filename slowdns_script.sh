#!/bin/bash

##############################################################################
#  SLOWDNS MANAGER v9.3  —  DNSTT + V2RAY (VLESS) EDITION
#  Created By THE KING 👑 💯
#
#  Two tunnel modes over the same SlowDNS (dnstt) tunnel:
#    • V2RAY mode : phone → DNS → dnstt → Xray VLESS + WebSocket   (recommended)
#    • SSH mode   : phone → DNS → dnstt → OpenSSH
#
#  Speed work (MTU stays 512):
#    1. Adjustable KCP window inside dnstt (patched at build time)
#    2. dnstt answers UDP 53 itself, DNS packets skip conntrack
#    3. 4 MB default UDP buffers (no drops on 512-byte bursts)
#    4. V2Ray mode: no double encryption
#    5. BBR + fq on the internet side
##############################################################################

set -o pipefail 2>/dev/null || true

# UTF-8 so spinners, lines and alignment render correctly on fresh servers
if locale -a 2>/dev/null | grep -qiE '^c\.utf-?8$'; then
    export LC_ALL=C.UTF-8
fi

VERSION="9.4.0"

#============================================
# PATHS & DEFAULTS
#============================================

INSTALL_DIR="/etc/dnstt"
DATA_DIR="/etc/slowdns"
SETTINGS="$DATA_DIR/settings.conf"
USER_DB="$DATA_DIR/users.db"
OLD_USER_DB="$DATA_DIR/users.txt"
LOG_DIR="/var/log/dnstt"
STEP_LOG="$LOG_DIR/install.log"
DNSTT_SERVER="/usr/local/bin/dnstt-server"
DNSTT_CLIENT="/usr/local/bin/dnstt-client"
KCP_PATCH_FLAG="$INSTALL_DIR/kcp_patch_ok"
COMPAT_FLAG="$INSTALL_DIR/client_compat_ok"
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
# dnstt release to build. v1.20220208.0 is the release SlowDNS apps (HTTP Custom,
# etc.) are made for; newer ones changed the handshake. Override: DNSTT_VERSION=latest
DNSTT_VERSION="${DNSTT_VERSION:-v1.20220208.0}"
DNSTT_BUILD_ID="${DNSTT_VERSION}+fill1"   # bump when the source patches change
XRAY_INSTALLER="https://github.com/XTLS/Xray-install/raw/main/install-release.sh"

STATUS_SAMPLE_SECS="${SLOWDNS_SAMPLE_SECS:-10}"
SPEEDTEST_SECS="${SLOWDNS_SPEEDTEST_SECS:-30}"

# Settings (saved in settings.conf)
MODE="vless"
MTU=512
KCP_WINDOW=512
NS_DOMAIN=""
TUNNEL_DOMAIN=""
SSH_PORT=22
XRAY_PORT=10085
WS_PATH=""
LISTEN_PORT=53
CLIENT_DNS="169.255.187.58"
SERVER_IP=""

#============================================
# LOOK & FEEL
#============================================
# Layout rules:
#  • every box/rule is ui_width() wide, so it fits a phone (~40 columns) and
#    stays tidy on a wide screen
#  • right borders are drawn only when the line fits; long values (keys, links)
#    are printed under the card, undecorated, so they copy cleanly on a phone

shopt -s extglob

UTF8=0
case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in *[Uu][Tt][Ff]-8*|*[Uu][Tt][Ff]8*) UTF8=1 ;; esac

if (( UTF8 )); then
    B_TL='╭' B_TR='╮' B_BL='╰' B_BR='╯' B_H='─' B_V='│' B_LT='├' B_RT='┤'
else
    B_TL='+' B_TR='+' B_BL='+' B_BR='+' B_H='-' B_V='|' B_LT='+' B_RT='+'
fi

LOGO=(
"╔═╗╦  ╔═╗╦ ╦╔╦╗╔╗╔╔═╗"
"╚═╗║  ║ ║║║║ ║║║║║╚═╗"
"╚═╝╩═╝╚═╝╚╩╝═╩╝╝╚╝╚═╝")

UI_BOXED=0
CARD_EXTRA=()

setup_colors() {
    NC="" BOLD="" DIM="" C1="" C2="" C3="" GOLD="" GRN="" RED="" YEL="" GRY="" WHT="" FRM=""
    GRAD=()
    [[ -t 1 && -z "${NO_COLOR:-}" ]] || return 0
    NC=$'\e[0m' BOLD=$'\e[1m' DIM=$'\e[2m'
    if (( $(tput colors 2>/dev/null || echo 8) >= 256 )); then
        C1=$'\e[38;5;45m'      # cyan    — section titles, info
        C2=$'\e[38;5;141m'     # violet  — accents
        C3=$'\e[38;5;81m'      # sky     — SSH
        GOLD=$'\e[1;38;5;220m' # keys / numbers
        GRN=$'\e[38;5;84m'
        RED=$'\e[38;5;203m'
        YEL=$'\e[38;5;221m'
        GRY=$'\e[38;5;246m'
        WHT=$'\e[1;38;5;255m'
        FRM=$'\e[38;5;61m'     # box frames
        GRAD=($'\e[1;38;5;51m' $'\e[1;38;5;45m' $'\e[1;38;5;39m' $'\e[1;38;5;69m' $'\e[1;38;5;105m' $'\e[1;38;5;141m')
    else
        C1=$'\e[0;36m' C2=$'\e[0;35m' C3=$'\e[0;34m' GOLD=$'\e[1;33m' GRN=$'\e[0;32m'
        RED=$'\e[0;31m' YEL=$'\e[0;33m' GRY=$'\e[0;37m' WHT=$'\e[1;37m' FRM=$'\e[0;34m'
        GRAD=($'\e[1;36m' $'\e[1;36m' $'\e[1;34m' $'\e[1;34m' $'\e[1;35m' $'\e[1;35m')
    fi
}

term_cols() { local c; c=$(tput cols 2>/dev/null || echo 80); [[ "$c" =~ ^[0-9]+$ ]] || c=80; echo "$c"; }

# Width of every box and rule
ui_width() {
    local c w
    c=$(term_cols)
    w=$(( c - 4 ))
    (( w > 58 )) && w=58
    (( w < 30 )) && w=$(( c - 2 ))
    (( w < 20 )) && w=20
    echo "$w"
}

strip_ansi() { printf '%s' "${1//$'\e['*([0-9;])m/}"; }
vis_len() { local s; s=$(strip_ansi "$1"); echo "${#s}"; }
rep_char() { local s; printf -v s '%*s' "$1" ''; printf '%s' "${s// /$2}"; }

ui_rule() {
    printf '  %s%s%s\n' "$FRM" "$(rep_char "${1:-$(ui_width)}" "$B_H")" "$NC"
}

# ╭─ TITLE ──────╮
ui_box_top() {
    local w t="${1:-}" fill
    w=$(ui_width)
    if [[ -n "$t" ]]; then
        fill=$(( w - 5 - ${#t} )); (( fill < 1 )) && fill=1
        printf '  %s%s%s %s%s%s %s%s%s\n' "$FRM" "$B_TL$B_H" "$NC" "$C1$BOLD" "$t" "$NC" "$FRM" "$(rep_char "$fill" "$B_H")$B_TR" "$NC"
    else
        printf '  %s%s%s%s%s\n' "$FRM" "$B_TL" "$(rep_char $(( w - 2 )) "$B_H")" "$B_TR" "$NC"
    fi
}

# ├─ TITLE ──────┤
ui_box_sep() {
    local w t="$1" fill
    w=$(ui_width)
    fill=$(( w - 5 - ${#t} )); (( fill < 1 )) && fill=1
    printf '  %s%s%s %s%s%s %s%s%s\n' "$FRM" "$B_LT$B_H" "$NC" "$C1$BOLD" "$t" "$NC" "$FRM" "$(rep_char "$fill" "$B_H")$B_RT" "$NC"
}

ui_box_bottom() {
    local w; w=$(ui_width)
    printf '  %s%s%s%s%s\n' "$FRM" "$B_BL" "$(rep_char $(( w - 2 )) "$B_H")" "$B_BR" "$NC"
}

# │ content     │   (no right border if it would not fit)
ui_box_line() {
    local w len pad
    w=$(ui_width); len=$(vis_len "$1"); pad=$(( w - 4 - len ))
    if (( pad >= 0 && UTF8 )); then
        printf '  %s%s%s %s%*s %s%s%s\n' "$FRM" "$B_V" "$NC" "$1" "$pad" '' "$FRM" "$B_V" "$NC"
    else
        printf '  %s%s%s %s\n' "$FRM" "$B_V" "$NC" "$1"
    fi
}

# Logo with a left-to-right colour gradient
ui_logo() {
    local line i n ch out k
    for line in "${LOGO[@]}"; do
        n=${#line}; out=""
        for (( i = 0; i < n; i++ )); do
            ch="${line:i:1}"
            k=$(( i * ${#GRAD[@]} / (n > 0 ? n : 1) ))
            out+="${GRAD[$k]:-}$ch"
        done
        LOGO_OUT+=("$out$NC")
    done
}

ui_header() {
    clear 2>/dev/null || true
    echo ""
    if [[ "${1:-}" == "big" ]] && (( UTF8 )) && (( $(term_cols) >= 34 )); then
        LOGO_OUT=(); ui_logo
        printf '  %s\n' "${LOGO_OUT[0]}"
        printf '  %s  %sMANAGER%s\n' "${LOGO_OUT[1]}" "$WHT" "$NC"
        printf '  %s  %sv%s%s\n' "${LOGO_OUT[2]}" "$GRY" "$VERSION" "$NC"
        printf '  %sDNSTT · V2RAY · SSH%s   %sby THE KING%s 👑\n' "$C1" "$NC" "$GOLD" "$NC"
    else
        printf '  %s◆%s %sSLOWDNS MANAGER%s  %sv%s%s\n' "$C1" "$NC" "$WHT" "$NC" "$GRY" "$VERSION" "$NC"
    fi
    ui_rule
}

svc_dot() { # coloured dot for a service
    if systemctl is-active --quiet "$1" 2>/dev/null; then printf '%s●%s' "$GRN" "$NC"
    else printf '%s●%s' "$RED" "$NC"; fi
}

svc_badge() {
    if systemctl is-active --quiet "$1" 2>/dev/null; then printf '%s● running%s' "$GRN" "$NC"
    else printf '%s● stopped%s' "$RED" "$NC"; fi
}

# Status box under the header
ui_statusbar() {
    echo ""
    ui_box_top "STATUS"
    if is_installed; then
        local x
        if [[ "$MODE" == "vless" ]]; then x="$(svc_dot xray) ${WHT}xray${NC}"; else x="${GRY}○ xray off${NC}"; fi
        ui_box_line "$(svc_dot dnstt) ${WHT}dnstt${NC}   $x   ${GRY}mode${NC} ${C1}$(mode_label)${NC}"
        ui_box_line "${GRY}IP${NC}   ${WHT}${SERVER_IP:-?}${NC}"
        ui_box_line "${GRY}MTU${NC} $MTU  ${GRY}·  KCP${NC} $KCP_WINDOW  ${GRY}·${NC}  $(active_user_count) ${GRY}users${NC}"
    elif [[ -z "$(next_missing_step)" ]]; then
        ui_box_line "${C1}●${NC} ${WHT}Parts installed${NC}"
        ui_box_line "${GRY}Choose${NC} ${GOLD}1${NC} ${GRY}to configure and start${NC}"
    elif step_done packages || step_done go || step_done dnstt; then
        ui_box_line "${YEL}●${NC} ${WHT}Partly installed${NC}"
        ui_box_line "${GRY}Next:${NC} slowdns --step $(next_missing_step)"
    else
        ui_box_line "${YEL}●${NC} ${WHT}Not installed${NC}"
        ui_box_line "${GRY}Choose${NC} ${GOLD}1${NC} ${GRY}to install everything${NC}"
    fi
    ui_box_bottom
}

ui_title() { # page title
    echo ""
    printf '  %s▌%s %s%s%s\n' "$C2" "$NC" "$WHT" "$1" "$NC"
    echo ""
}

ui_section() { printf '\n  %s▸%s %s%s%s\n' "$C2" "$NC" "$C1$BOLD" "$1" "$NC"; }

# ui_item key label [description] [color]  — boxed inside menus
ui_item() {
    local key="$1" label="$2" desc="${3:-}" color="${4:-$WHT}" s w room
    w=$(ui_width)
    printf -v s '%s%2s%s  %s' "$GOLD" "$key" "$NC" "$color$label$NC"
    room=$(( w - 4 - 2 - 2 - 22 - 1 ))
    if [[ -n "$desc" ]] && (( ${#label} <= 22 && ${#desc} <= room )); then
        printf -v s '%s%2s%s  %s%-22s%s %s%s%s' "$GOLD" "$key" "$NC" "$color" "$label" "$NC" "$GRY" "$desc" "$NC"
    fi
    if (( UI_BOXED )); then ui_box_line "$s"; else printf '   %s\n' "$s"; fi
}

ui_kv() { printf '   %s%-16s%s %s\n' "$GRY" "$1" "$NC" "$2"; }

# Cards: short values inside the box, long ones (keys, links) printed under it
CARD_LW=13
ui_card_top() { CARD_EXTRA=(); ui_box_top "$1"; }
ui_card_row() {
    local s w
    w=$(ui_width)
    printf -v s '%s%-*s%s %s' "$GRY" "$CARD_LW" "$1" "$NC" "$2"
    if (( $(vis_len "$s") > w - 4 )); then
        ui_box_line "$(printf '%s%-*s%s %s↓ below%s' "$GRY" "$CARD_LW" "$1" "$NC" "$DIM" "$NC")"
        CARD_EXTRA+=("$1" "$2")
    else
        ui_box_line "$s"
    fi
}
ui_card_text() { ui_box_line "$1"; }
ui_card_bottom() {
    ui_box_bottom
    local i
    for (( i = 0; i < ${#CARD_EXTRA[@]}; i += 2 )); do
        ui_copy "${CARD_EXTRA[i]}" "${CARD_EXTRA[i+1]}"
    done
    CARD_EXTRA=()
}
ui_card_head() { ui_box_line "${C2}${BOLD}$1${NC}"; }   # small heading inside a card

# A value meant to be copied: label, then the value alone on its own line
ui_copy() { printf '   %s%s%s\n   %s%s%s\n' "$GRY" "$1" "$NC" "$WHT" "$2" "$NC"; }

ui_ok()   { printf '  %s✔%s %s\n' "$GRN" "$NC" "$1"; logf "OK $1"; }
ui_err()  { printf '  %s✖%s %s\n' "$RED" "$NC" "$1"; logf "ERROR $1"; }
ui_warn() { printf '  %s!%s %s\n' "$YEL" "$NC" "$1"; logf "WARN $1"; }
ui_info() { printf '  %s➜%s %s\n' "$C1" "$NC" "$1"; }

logf() {
    mkdir -p "$LOG_DIR" 2>/dev/null || return 0
    printf '[%s] %s\n' "$(date '+%F %T')" "$1" | sed 's/\x1b\[[0-9;]*m//g' >> "$LOG_DIR/manager.log" 2>/dev/null || true
}

ui_ask() { # ui_ask "Question" [default] -> REPLY
    local q="$1" def="${2:-}"
    if [[ -n "$def" ]]; then
        printf '  %s❯%s %s%s%s %s[%s]%s ' "$C1" "$NC" "$WHT" "$q" "$NC" "$GRY" "$def" "$NC"
    else
        printf '  %s❯%s %s%s%s ' "$C1" "$NC" "$WHT" "$q" "$NC"
    fi
    IFS= read -r REPLY || REPLY=""
    [[ -z "$REPLY" ]] && REPLY="$def"
    return 0
}

ui_confirm() { # ui_confirm "Question" [Y|N]
    local def="${2:-Y}" hint
    [[ "$def" == "Y" ]] && hint="Y/n" || hint="y/N"
    printf '  %s❯%s %s%s%s %s[%s]%s ' "$C1" "$NC" "$WHT" "$1" "$NC" "$GRY" "$hint" "$NC"
    local a
    IFS= read -r a || a=""
    a=${a:-$def}
    [[ "$a" =~ ^[Yy] ]]
}

ui_pause() {
    echo ""
    printf '  %s⏎  Press Enter to continue%s' "$GRY" "$NC"
    read -r _ || true
}

# Run a long step with a spinner; full output goes to the install log.
run_step() { # run_step "Label" command args...
    local label="$1"; shift
    local start=$SECONDS rc=0 lw
    lw=$(( $(ui_width) - 10 )); (( lw > 36 )) && lw=36
    mkdir -p "$LOG_DIR"
    printf '\n=== [%s] %s\n' "$(date '+%F %T')" "$label" >> "$STEP_LOG"
    if [[ -t 1 ]]; then
        "$@" >> "$STEP_LOG" 2>&1 &
        local pid=$! i=0 frames='⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'
        tput civis 2>/dev/null || true
        while kill -0 "$pid" 2>/dev/null; do
            printf '\r  %s%s%s %s' "$C1" "${frames:$(( i % 10 )):1}" "$NC" "$label"
            i=$(( i + 1 ))
            sleep 0.1
        done
        wait "$pid" || rc=$?
        tput cnorm 2>/dev/null || true
        printf '\r\e[K'
    else
        "$@" >> "$STEP_LOG" 2>&1 || rc=$?
    fi
    local t=$(( SECONDS - start ))
    if (( rc == 0 )); then
        printf '  %s✔%s %-*s %s%ss%s\n' "$GRN" "$NC" "$lw" "$label" "$GRY" "$t" "$NC"
        logf "STEP OK $label"
    else
        printf '  %s✖%s %-*s %sfailed%s\n' "$RED" "$NC" "$lw" "$label" "$RED" "$NC"
        logf "STEP FAILED $label"
        printf '  %sLast lines of %s:%s\n' "$GRY" "$STEP_LOG" "$NC"
        tail -n 8 "$STEP_LOG" | sed 's/^/      /'
    fi
    return $rc
}

#============================================
# GENERAL HELPERS
#============================================

check_root() {
    if [[ $EUID -ne 0 ]]; then
        echo "ERROR: run as root:  sudo bash $0"
        exit 1
    fi
}

check_os() {
    if [[ ! -f /etc/debian_version ]]; then
        echo "ERROR: this script supports Debian / Ubuntu only"
        exit 1
    fi
}

init_dirs() {
    mkdir -p "$INSTALL_DIR" "$DATA_DIR" "$LOG_DIR"
    chmod 700 "$DATA_DIR" "$INSTALL_DIR"
    # Migrate v8 users (user|pass|expiry|created) -> v9 (type|user|secret|expiry|created)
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
CLIENT_DNS="$CLIENT_DNS"
SERVER_IP="$SERVER_IP"
EOF
    chmod 600 "$SETTINGS"
}

detect_public_ip() {
    local ip
    ip=$(curl -4 -s --max-time 6 https://api.ipify.org 2>/dev/null)
    [[ "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || ip=$(curl -4 -s --max-time 6 https://ifconfig.me 2>/dev/null)
    [[ "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || ip=$(hostname -I 2>/dev/null | awk '{print $1}')
    echo "${ip:-YOUR_SERVER_IP}"
}

is_installed() { [[ -x "$DNSTT_SERVER" && -f "$SETTINGS" && -s "$INSTALL_DIR/server.key" ]]; }

mode_label() { if [[ "$MODE" == "vless" ]]; then echo "V2Ray"; else echo "SSH"; fi; }

new_uuid() { cat /proc/sys/kernel/random/uuid; }

valid_name() { [[ "$1" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]{1,31}$ ]]; }

valid_domain() { [[ "$1" =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,}$ ]]; }

active_user_count() {
    awk -F'|' -v t="$(date +%F)" 'NF>=4 && $4 > t {n++} END {print n+0}' "$USER_DB" 2>/dev/null || echo 0
}

kcp_note() { [[ -f "$KCP_PATCH_FLAG" ]] || printf ' %s(stock build — inactive)%s' "$YEL" "$NC"; }

#============================================
# DEPENDENCIES
#============================================

install_dependencies() {
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -q || return 1
    apt-get install -y -q curl wget git ca-certificates jq dnsutils iproute2 iptables \
        openssh-server bc cron unzip procps e2fsprogs ncurses-bin || return 1
    systemctl enable --now cron || true
    systemctl enable --now ssh || systemctl enable --now sshd || true
}

install_golang() {
    export PATH="$PATH:/usr/local/go/bin"
    if command -v go >/dev/null 2>&1; then
        local have
        have=$(go version | awk '{print $3}' | sed 's/^go//')
        if [[ "$(printf '%s\n%s\n' "1.21" "$have" | sort -V | head -1)" == "1.21" ]]; then
            echo "Go $have already installed"
            return 0
        fi
    fi
    local arch
    case "$(uname -m)" in
        x86_64)  arch="amd64" ;;
        aarch64) arch="arm64" ;;
        armv7l)  arch="armv6l" ;;
        *)       arch="amd64" ;;
    esac
    local tarball="go${GO_VERSION_WANTED}.linux-${arch}.tar.gz"
    wget -q -O "/tmp/$tarball" "https://go.dev/dl/$tarball" || return 1
    rm -rf /usr/local/go
    tar -C /usr/local -xzf "/tmp/$tarball" || return 1
    rm -f "/tmp/$tarball"
    echo 'export PATH=$PATH:/usr/local/go/bin' > /etc/profile.d/golang.sh
    command -v go >/dev/null 2>&1 && go version
}

#============================================
# DNSTT: FETCH, PATCH (KCP WINDOW), BUILD
#============================================

fetch_dnstt_source() { # dest
    local dest="$1"
    rm -rf "$dest"
    local branch=()
    [[ "$DNSTT_VERSION" != "latest" ]] && branch=(--branch "$DNSTT_VERSION")
    if git clone -q --depth 1 "${branch[@]}" "$DNSTT_GIT" "$dest" 2>/dev/null; then
        echo "dnstt source: bamsoftware.com ($DNSTT_VERSION)"
        return 0
    fi
    local tmp dir
    tmp=$(mktemp -d)
    dir=$(cd "$tmp" && GOPROXY="https://proxy.golang.org,direct" \
          go mod download -json "${DNSTT_MODULE}@${DNSTT_VERSION}" 2>/dev/null | jq -r '.Dir // empty')
    rm -rf "$tmp"
    if [[ -n "$dir" && -d "$dir/dnstt-server" ]]; then
        cp -r "$dir" "$dest" && chmod -R u+w "$dest"
        echo "dnstt source: proxy.golang.org ($DNSTT_VERSION)"
        return 0
    fi
    return 1
}

# Make the KCP window settable via DNSTT_KCP_WINDOW, enlarge packet queues.
# Returns 0 only if the window patch applied.
patch_dnstt_source() {
    local src="$1" applied=1 f
    cat > "$src/dnstt-server/kcpwindow.go" << 'GOEOF'
package main

// Added by slowdns-manager: the KCP window size can be tuned with the
// DNSTT_KCP_WINDOW environment variable.

import (
	"os"
	"strconv"
)

func kcpWindow(def int) int {
	if v, err := strconv.Atoi(os.Getenv("DNSTT_KCP_WINDOW")); err == nil && v >= 32 && v <= 8192 {
		return v
	}
	return def
}
GOEOF
    for f in "$src"/dnstt-server/*.go; do
        [[ "$f" == *kcpwindow.go ]] && continue
        if grep -q 'SetWindowSize(' "$f"; then
            sed -i -E 's/\.SetWindowSize\(([^,()]+),[[:space:]]*([^()]+)\)/.SetWindowSize(kcpWindow(\1), kcpWindow(\2))/' "$f"
            grep -q 'SetWindowSize(kcpWindow(' "$f" && applied=0
        fi
    done
    if [[ $applied -ne 0 ]]; then
        rm -f "$src/dnstt-server/kcpwindow.go"
        return 1
    fi
    while IFS= read -r f; do
        sed -i -E 's/(QueueSize[[:space:]]*=[[:space:]]*)[0-9]+/\12048/' "$f"
    done < <(grep -rlE 'QueueSize[[:space:]]*=[[:space:]]*[0-9]+' "$src" --include='*.go' 2>/dev/null)
    return 0
}

# dnstt v1.20260501+ rejects a Noise handshake that carries a payload
# ("unexpected client payload"). HTTP Custom and other SlowDNS apps send one,
# so turn that check off, as in older dnstt releases.
patch_dnstt_compat() {
    local f="$1/noise/noise.go"
    [[ -f "$f" ]] || return 0
    sed -i 's/if len(payload) != 0 {/if false \&\& len(payload) != 0 {/' "$f"
    return 0
}

# dnstt sizes every DNS reply for the worst case (a 255-byte query name), which
# leaves ~215 bytes of data in a 512-byte reply. Most queries (polls, ACKs) are
# far shorter, so fill each reply up to the space that is really left, still
# never above -mtu. Same wire format: any dnstt client reads it.
patch_dnstt_fill() {
    local f="$1/dnstt-server/main.go" snip
    [[ -f "$f" ]] || return 0
    grep -q 'slowdns-manager: fill' "$f" && return 0
    grep -q 'limit := maxEncodedPayload$' "$f" || return 0
    snip=$(mktemp)
    cat > "$snip" << 'GOEOF'
			// slowdns-manager: fill this reply to the space really left
			rec.Resp.Answer[0].Data = dns.EncodeRDataTXT(nil)
			if b, err := rec.Resp.WireFormat(); err == nil {
				t := maxUDPPayload - (len(b) - 1)
				n := t - 1
				for n > 0 && n+n/255+1 > t {
					n--
				}
				if n > limit {
					limit = n
				}
			}
GOEOF
    awk -v snip="$snip" '{ print } /limit := maxEncodedPayload$/ && !done { while ((getline l < snip) > 0) print l; done = 1 }' \
        "$f" > "$f.new" && mv "$f.new" "$f"
    rm -f "$snip"
    grep -q 'slowdns-manager: fill' "$f"
}

go_build() { # pkgdir output
    (cd "$1" && CGO_ENABLED=0 GOTOOLCHAIN=auto go build -trimpath -ldflags="-s -w" -o "$2" .)
}

build_dnstt() {
    export PATH="$PATH:/usr/local/go/bin"
    export GOPATH=/root/go GOCACHE=/root/.cache/go-build GOTOOLCHAIN=auto
    local src=/tmp/dnstt-src
    fetch_dnstt_source "$src" || { echo "Could not download dnstt source"; return 1; }
    rm -f "$KCP_PATCH_FLAG" "$COMPAT_FLAG"
    patch_dnstt_compat "$src"
    patch_dnstt_fill "$src" || echo "fill patch not applied (unknown dnstt source)"
    if patch_dnstt_source "$src" && go_build "$src/dnstt-server" "$DNSTT_SERVER"; then
        touch "$KCP_PATCH_FLAG"
        echo "dnstt-server built with adjustable KCP window"
    else
        echo "KCP patch not usable on this dnstt version — building stock dnstt"
        fetch_dnstt_source "$src" || return 1
        patch_dnstt_compat "$src"
        patch_dnstt_fill "$src" || true
        go_build "$src/dnstt-server" "$DNSTT_SERVER" || return 1
    fi
    go_build "$src/dnstt-client" "$DNSTT_CLIENT" || true
    chmod +x "$DNSTT_SERVER" "$DNSTT_CLIENT" 2>/dev/null || true
    rm -rf "$src"
    [[ -x "$DNSTT_SERVER" ]] && echo "$DNSTT_BUILD_ID" > "$COMPAT_FLAG"
    [[ -x "$DNSTT_SERVER" ]]
}

generate_keys() { # keep(yes/no)
    cd "$INSTALL_DIR" || return 1
    if [[ "$1" == "yes" && -s server.key && -s server.pub ]]; then
        echo "Keeping existing keys"
        return 0
    fi
    rm -f server.key server.pub
    "$DNSTT_SERVER" -gen-key -privkey-file server.key -pubkey-file server.pub || return 1
    chmod 600 server.key
    chmod 644 server.pub
    [[ -s server.pub ]]
}

#============================================
# XRAY (V2RAY VLESS + WEBSOCKET)
#============================================

install_xray() {
    if [[ -x "$XRAY_BIN" ]]; then
        echo "Xray already installed"
        return 0
    fi
    bash -c "$(curl -fsSL "$XRAY_INSTALLER")" @ install || return 1
    [[ -x "$XRAY_BIN" ]]
}

xray_clients_json() {
    awk -F'|' -v today="$(date +%F)" '$1=="vless" && $4 > today {print $3"\t"$2}' "$USER_DB" \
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
      # Block QUIC (UDP 443). Over a DNS tunnel QUIC stalls; YouTube, Chrome and
      # most apps then fall back to TCP, which is much faster through the tunnel.
      routing: {rules: [{type: "field", network: "udp", port: "443", outboundTag: "block"}]},
      policy: {levels: {"0": {handshake: 60, connIdle: 600, uplinkOnly: 5, downlinkOnly: 10, bufferSize: 64}}}
    }'
}

# Write Xray config from the user DB; restart Xray only if something changed.
apply_xray_config() {
    [[ -x "$XRAY_BIN" ]] || return 0
    mkdir -p "$(dirname "$XRAY_CONFIG")"
    local tmp strip='del(.inbounds[0].settings.clients[] | select(.email=="placeholder-no-users"))'
    # The .json ending matters: Xray picks the config format from the file name
    # and refuses a file without one ("Failed to get format").
    tmp=$(mktemp /tmp/slowdns-xray-XXXXXX.json)
    xray_config_json > "$tmp" || { rm -f "$tmp"; return 1; }
    if [[ -f "$XRAY_CONFIG" ]] && diff -q <(jq "$strip" "$tmp" 2>/dev/null) <(jq "$strip" "$XRAY_CONFIG" 2>/dev/null) >/dev/null; then
        rm -f "$tmp"
    else
        local test_out
        if ! test_out=$("$XRAY_BIN" run -test -format json -config "$tmp" 2>&1); then
            rm -f "$tmp"
            ui_err "Xray rejected the new config (kept the old one)"
            logf "Xray config test: $(printf '%s' "$test_out" | tail -n 1)"
            printf '  %s%s%s\n' "$GRY" "$(printf '%s' "$test_out" | tail -n 1)" "$NC"
            return 1
        fi
        mv "$tmp" "$XRAY_CONFIG"
        chmod 644 "$XRAY_CONFIG"
        [[ "$MODE" == "vless" ]] && systemctl restart xray >/dev/null 2>&1
    fi
    if [[ "$MODE" == "vless" ]]; then
        systemctl enable xray >/dev/null 2>&1
        systemctl is-active --quiet xray || systemctl restart xray >/dev/null 2>&1
    else
        systemctl disable --now xray >/dev/null 2>&1 || true
    fi
    return 0
}

#============================================
# SYSTEM TUNING (ONE PROFILE FOR 512-BYTE DNS PACKETS)
#============================================

apply_system_tuning() {
    rm -f /etc/sysctl.d/99-dnstt-ultra-v2.conf /etc/sysctl.d/99-dnstt-512b-tunnel.conf \
          /etc/security/limits.d/99-dnstt-ultra-v2.conf
    local cc="cubic"
    modprobe tcp_bbr 2>/dev/null || true
    if grep -qw bbr /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null; then
        cc="bbr"
        echo "tcp_bbr" > /etc/modules-load.d/slowdns.conf
    fi
    cat > "$SYSCTL_FILE" << EOF
# slowdns-manager v$VERSION — tuning profile (THE KING)
# Tunnel side: many small (512B) UDP packets -> big default UDP buffers.
# Internet side: Xray/SSH talking to websites -> BBR + fq.
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = $cc
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.core.rmem_default = 4194304
net.core.wmem_default = 4194304
net.ipv4.udp_rmem_min = 16384
net.ipv4.udp_wmem_min = 16384
net.core.netdev_max_backlog = 50000
net.core.somaxconn = 65535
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
    sysctl -p "$SYSCTL_FILE" || true
    cat > "$LIMITS_FILE" << 'EOF'
* soft nofile 1048576
* hard nofile 1048576
root soft nofile 1048576
root hard nofile 1048576
EOF
    echo "congestion control: $cc"
}

#============================================
# SSH SERVER
#============================================

configure_sshd() {
    if grep -q "DNSTT 512B MTU Edition\|# DNSTT ULTRA" /etc/ssh/sshd_config 2>/dev/null; then
        [[ -f /etc/ssh/sshd_config.backup ]] && cp /etc/ssh/sshd_config.backup /etc/ssh/sshd_config
    fi
    [[ -f /etc/ssh/sshd_config.backup ]] || cp /etc/ssh/sshd_config /etc/ssh/sshd_config.backup
    mkdir -p /etc/ssh/sshd_config.d
    if ! grep -qE '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' /etc/ssh/sshd_config; then
        sed -i '1i Include /etc/ssh/sshd_config.d/*.conf' /etc/ssh/sshd_config
    fi
    cat > "$SSHD_DROPIN" << 'EOF'
# slowdns-manager v9 (THE KING)
PasswordAuthentication yes
KbdInteractiveAuthentication yes
AllowTcpForwarding yes
UseDNS no
TCPKeepAlive yes
ClientAliveInterval 30
ClientAliveCountMax 4
MaxSessions 100
MaxStartups 100:30:300
PrintMotd no
PrintLastLog no
EOF
    if sshd -t; then
        systemctl restart ssh 2>/dev/null || systemctl restart sshd
    else
        echo "sshd config test failed — removing drop-in"
        rm -f "$SSHD_DROPIN"
        systemctl restart ssh 2>/dev/null || systemctl restart sshd
        return 1
    fi
}

detect_ssh_port() {
    local p
    p=$(sshd -T 2>/dev/null | awk '$1=="port"{print $2; exit}')
    [[ "$p" =~ ^[0-9]+$ ]] && SSH_PORT=$p || SSH_PORT=22
}

#============================================
# PORT 53 + FIREWALL
#============================================

prepare_port_53() {
    if systemctl is-active --quiet systemd-resolved 2>/dev/null; then
        systemctl disable --now systemd-resolved || true
        chattr -i /etc/resolv.conf 2>/dev/null || true
        rm -f /etc/resolv.conf
        printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > /etc/resolv.conf
        chattr +i /etc/resolv.conf 2>/dev/null || true
    fi
    systemctl stop dnstt 2>/dev/null || true
    sleep 1
}

detect_listen_port() {
    if ss -Hlun 'sport = :53' 2>/dev/null | grep -q .; then LISTEN_PORT=5300; else LISTEN_PORT=53; fi
}

ipt_ensure() {
    local t="$1" c="$2"; shift 2
    iptables -t "$t" -C "$c" "$@" 2>/dev/null || iptables -t "$t" -I "$c" 1 "$@"
}
ipt_remove_all() {
    local t="$1" c="$2" n=0; shift 2
    while iptables -t "$t" -C "$c" "$@" 2>/dev/null && (( n++ < 50 )); do
        iptables -t "$t" -D "$c" "$@" || break
    done
    return 0
}

configure_firewall() {
    ipt_remove_all nat PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300
    ipt_remove_all raw PREROUTING -p udp --dport 53 -j NOTRACK
    ipt_remove_all raw OUTPUT -p udp --sport 53 -j NOTRACK
    if [[ "$LISTEN_PORT" == "53" ]]; then
        ipt_ensure raw PREROUTING -p udp --dport 53 -j NOTRACK
        ipt_ensure raw OUTPUT -p udp --sport 53 -j NOTRACK
    else
        ipt_ensure nat PREROUTING -p udp --dport 53 -j REDIRECT --to-ports "$LISTEN_PORT"
        ipt_ensure filter INPUT -p udp --dport "$LISTEN_PORT" -j ACCEPT
    fi
    ipt_ensure filter INPUT -p udp --dport 53 -j ACCEPT
    ipt_ensure filter INPUT -p tcp --dport "$SSH_PORT" -j ACCEPT
    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
        ufw allow 53/udp || true
        ufw allow "$SSH_PORT"/tcp || true
    fi
    mkdir -p /etc/iptables
    iptables-save > "$IPT_RULES"
    if command -v netfilter-persistent >/dev/null 2>&1; then
        netfilter-persistent save || true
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
        systemctl enable slowdns-iptables || true
    fi
    systemctl disable iptables-restore-dnstt 2>/dev/null || true
    rm -f /etc/systemd/system/iptables-restore-dnstt.service
}

#============================================
# DNSTT SERVICE
#============================================

tunnel_target_port() { if [[ "$MODE" == "vless" ]]; then echo "$XRAY_PORT"; else echo "$SSH_PORT"; fi; }

write_dnstt_service() {
    cat > /etc/systemd/system/dnstt.service << EOF
[Unit]
Description=SlowDNS dnstt server - $(mode_label) mode (slowdns-manager v$VERSION)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=$INSTALL_DIR
Environment=DNSTT_KCP_WINDOW=$KCP_WINDOW
Environment=GOGC=200
ExecStart=$DNSTT_SERVER -udp :$LISTEN_PORT -privkey-file $INSTALL_DIR/server.key -mtu $MTU $TUNNEL_DOMAIN 127.0.0.1:$(tunnel_target_port)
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
        ui_ok "Tunnel running  ${GRY}(${NC}$(mode_label)${GRY} · MTU ${NC}$MTU${GRY} · KCP ${NC}$KCP_WINDOW${GRY})${NC}"
        return 0
    fi
    ui_err "dnstt failed to start — last log lines:"
    tail -n 10 "$LOG_DIR/dnstt-server.log" 2>/dev/null | sed 's/^/      /'
    return 1
}

install_cron() {
    cat > "$CRON_FILE" << EOF
# slowdns-manager: remove expired users every hour
17 * * * * root /bin/bash $(readlink -f "$0") --cron-expire >/dev/null 2>&1
EOF
    chmod 644 "$CRON_FILE"
}

#============================================
# INSTALL
#============================================

setup_all() {
    ui_header
    ui_title "INSTALL / REINSTALL"
    load_settings

    # ---- 1. Questions first, then everything runs by itself ----
    ui_box_top "DNS RECORDS"
    ui_box_line "${GRY}Add these at your domain provider:${NC}"
    ui_box_line "${GOLD}A ${NC}  ns.yourdomain.com → server IP"
    ui_box_line "${GOLD}NS${NC}  t.yourdomain.com → ns.yourdomain.com"
    ui_box_bottom
    echo ""

    ui_ask "Nameserver domain (A record)" "${NS_DOMAIN:-}"
    NS_DOMAIN=$(echo "$REPLY" | tr 'A-Z' 'a-z' | sed 's/\.\.*/./g; s/\.$//; s/ //g')
    local def_t="$TUNNEL_DOMAIN"
    [[ -z "$def_t" && -n "$NS_DOMAIN" ]] && def_t="t.$(echo "$NS_DOMAIN" | awk -F. '{print $(NF-1)"."$NF}')"
    ui_ask "Tunnel domain (NS record)" "$def_t"
    TUNNEL_DOMAIN=$(echo "$REPLY" | tr 'A-Z' 'a-z' | sed 's/\.\.*/./g; s/\.$//; s/ //g')
    if ! valid_domain "$TUNNEL_DOMAIN"; then
        ui_err "Tunnel domain looks wrong: '$TUNNEL_DOMAIN' (example: t.yourdomain.com)"
        ui_pause; return 1
    fi

    echo ""
    UI_BOXED=1
    ui_box_top "TUNNEL MODE"
    ui_item 1 "V2Ray (VLESS + WS)" "recommended" "$GRN"
    ui_item 2 "SSH" "classic SlowDNS"
    ui_box_bottom
    UI_BOXED=0
    echo ""
    ui_ask "Choose mode" "1"
    if [[ "$REPLY" == "2" ]]; then MODE="ssh"; else MODE="vless"; fi

    local keep="no"
    if [[ -s "$INSTALL_DIR/server.key" && -s "$INSTALL_DIR/server.pub" ]]; then
        echo ""
        ui_info "Existing tunnel keys found — keeping them keeps old client configs working."
        ui_confirm "Keep existing keys?" Y && keep="yes"
    fi

    # dnstt already built (e.g. with: slowdns --step dnstt) — rebuilding takes minutes
    local rebuild="yes"
    if [[ -x "$DNSTT_SERVER" && -f "$KCP_PATCH_FLAG" && "$(cat "$COMPAT_FLAG" 2>/dev/null)" == "$DNSTT_BUILD_ID" ]]; then
        echo ""
        ui_info "dnstt is already built with the KCP patch."
        ui_confirm "Rebuild dnstt anyway?" N || rebuild="no"
    fi

    MTU=${MTU:-512}
    KCP_WINDOW=${KCP_WINDOW:-512}
    CLIENT_DNS=${CLIENT_DNS:-169.255.187.58}
    [[ -n "$WS_PATH" ]] || WS_PATH="/$(tr -dc 'a-z0-9' < /dev/urandom | head -c 8)/vless"

    echo ""
    ui_card_top "SUMMARY"
    ui_card_row "Tunnel domain" "$TUNNEL_DOMAIN"
    ui_card_row "Mode" "$(mode_label)"
    ui_card_row "MTU / KCP" "$MTU / $KCP_WINDOW"
    ui_card_row "Keys" "$([[ $keep == yes ]] && echo "keep existing" || echo "generate new")"
    ui_card_row "dnstt" "$([[ $rebuild == yes ]] && echo "build" || echo "keep existing build")"
    ui_card_bottom
    echo ""
    ui_confirm "Start installation?" Y || return 0

    # ---- 2. Install ----
    ui_section "INSTALLING  ${GRY}(details: $STEP_LOG)${NC}"
    echo ""
    run_step "System packages"            install_dependencies || { ui_pause; return 1; }
    run_step "Go toolchain"               install_golang       || { ui_pause; return 1; }
    if [[ "$rebuild" == "yes" ]]; then
        run_step "Build dnstt (KCP patch)" build_dnstt         || { ui_pause; return 1; }
    else
        ui_ok "dnstt already built  ${GRY}(kept)${NC}"
    fi
    if ! run_step "Xray core (V2Ray)"     install_xray; then
        [[ "$MODE" == "vless" ]] && { MODE="ssh"; ui_warn "Xray unavailable — switched to SSH mode"; }
    fi
    run_step "Tunnel keys"                generate_keys "$keep" || { ui_pause; return 1; }
    run_step "Network tuning"             apply_system_tuning
    run_step "SSH server"                 configure_sshd
    detect_ssh_port
    run_step "Free port 53"               prepare_port_53
    detect_listen_port
    run_step "Firewall (UDP $LISTEN_PORT, SSH $SSH_PORT)" configure_firewall
    SERVER_IP=$(detect_public_ip)
    save_settings
    install_cron
    echo ""
    restart_tunnel || { ui_pause; return 1; }
    [[ "$LISTEN_PORT" != "53" ]] && ui_warn "Port 53 was busy — using $LISTEN_PORT with redirect"
    [[ -f "$KCP_PATCH_FLAG" ]] || ui_warn "Stock dnstt build — KCP window setting is not active"

    echo ""
    printf '  %s%s%s\n' "$GRN" "$(rep_char "$(ui_width)" '━')" "$NC"
    printf '  %s✔  INSTALLATION COMPLETE%s\n' "$GRN$BOLD" "$NC"
    printf '  %s%s%s\n' "$GRN" "$(rep_char "$(ui_width)" '━')" "$NC"
    echo ""
    CARD_LW=10
    ui_card_top "SERVER"
    ui_card_row "Server IP" "$SERVER_IP"
    ui_card_row "Tunnel" "$TUNNEL_DOMAIN"
    ui_card_row "Mode" "$(mode_label)"
    ui_card_bottom
    echo ""
    CARD_LW=3
    ui_card_top "DNS RECORDS"
    ui_card_row "A" "${NS_DOMAIN:-ns.yourdomain.com} → $SERVER_IP"
    ui_card_row "NS" "$TUNNEL_DOMAIN → ${NS_DOMAIN:-ns.yourdomain.com}"
    ui_card_bottom
    CARD_LW=13
    echo ""
    ui_copy "Public key" "$(cat "$INSTALL_DIR/server.pub")"
    echo ""
    if ui_confirm "Create the first user now?" Y; then
        if [[ "$MODE" == "vless" ]]; then add_vless_user; else add_ssh_user; fi
    else
        ui_pause
    fi
}

#============================================
# USERS
#============================================

ask_days() {
    echo ""
    UI_BOXED=1
    ui_box_top "VALIDITY"
    ui_item 1 "1 day"
    ui_item 2 "7 days"
    ui_item 3 "30 days" "default" "$GRN"
    ui_item 4 "90 days"
    ui_item 5 "365 days"
    ui_item 6 "Custom"
    ui_box_bottom
    UI_BOXED=0
    echo ""
    ui_ask "Choose" "3"
    case $REPLY in
        1) DAYS=1 ;; 2) DAYS=7 ;; 3) DAYS=30 ;; 4) DAYS=90 ;; 5) DAYS=365 ;;
        6) ui_ask "Number of days" "30"; [[ "$REPLY" =~ ^[0-9]+$ && "$REPLY" -ge 1 && "$REPLY" -le 3650 ]] && DAYS=$REPLY || DAYS=30 ;;
        *) DAYS=30 ;;
    esac
}

user_exists_db() { awk -F'|' -v n="$1" '$2==n {f=1} END {exit !f}' "$USER_DB"; }

add_ssh_user() {
    ui_header
    ui_title "ADD SSH USER"
    ui_ask "Username"
    local username="$REPLY" password exp
    if ! valid_name "$username"; then ui_err "Use 2–32 letters, numbers, _ . -"; ui_pause; return; fi
    if id "$username" >/dev/null 2>&1 || user_exists_db "$username"; then ui_err "User already exists"; ui_pause; return; fi
    ui_ask "Password"
    password="$REPLY"
    if [[ ${#password} -lt 4 || "$password" == *"|"* || "$password" == *:* ]]; then
        ui_err "Password must be 4+ characters, without | or :"; ui_pause; return
    fi
    ask_days
    exp=$(date -d "+$DAYS days" +%F)
    if ! useradd -M -s /bin/false "$username" 2>/dev/null; then ui_err "Could not create Linux user"; ui_pause; return; fi
    echo "$username:$password" | chpasswd
    chage -E "$exp" "$username"
    echo "ssh|$username|$password|$exp|$(date +%F)" >> "$USER_DB"
    echo ""
    ui_ok "SSH user ${WHT}$username${NC} created (valid $DAYS day$( (( DAYS == 1 )) || echo s))"
    [[ "$MODE" != "ssh" ]] && ui_warn "Tunnel is in V2Ray mode — switch to SSH mode for this user to work."
    echo ""
    print_user_config "$username"
    ui_pause
}

add_vless_user() {
    ui_header
    ui_title "ADD V2RAY (VLESS) USER"
    if [[ ! -x "$XRAY_BIN" ]]; then ui_err "Xray is not installed. Run Install first."; ui_pause; return; fi
    ui_ask "Name (a label for this user)"
    local name="$REPLY" uuid exp
    if ! valid_name "$name"; then ui_err "Use 2–32 letters, numbers, _ . -"; ui_pause; return; fi
    if user_exists_db "$name"; then ui_err "That name is already used"; ui_pause; return; fi
    uuid=$(new_uuid)
    ask_days
    exp=$(date -d "+$DAYS days" +%F)
    echo "vless|$name|$uuid|$exp|$(date +%F)" >> "$USER_DB"
    echo ""
    if apply_xray_config; then
        ui_ok "V2Ray user ${WHT}$name${NC} created (valid $DAYS day$( (( DAYS == 1 )) || echo s))"
    else
        ui_err "User saved, but Xray did not accept the config — check Logs"
    fi
    [[ "$MODE" != "vless" ]] && ui_warn "Tunnel is in SSH mode — switch to V2Ray mode for this user to work."
    echo ""
    print_user_config "$name"
    ui_pause
}

list_users() {
    ui_header
    ui_title "USERS"
    if [[ ! -s "$USER_DB" ]]; then ui_info "No users yet"; ui_pause; return; fi
    local now total=0 active=0 w nw
    now=$(date +%s)
    w=$(ui_width)
    nw=$(( w - 28 )); (( nw > 20 )) && nw=20; (( nw < 8 )) && nw=8
    printf '   %s  %-*s %-5s %-10s %4s%s\n' "$GRY" "$nw" "NAME" "TYPE" "EXPIRES" "DAYS" "$NC"
    ui_rule
    while IFS='|' read -r type name _ exp _; do
        [[ -z "$name" ]] && continue
        total=$((total + 1))
        local e left dot tcol shown
        e=$(date -d "$exp" +%s 2>/dev/null || echo 0)
        left=$(( (e - now + 86399) / 86400 ))
        if (( e <= now )); then dot="${RED}●${NC}"; left=0
        elif (( left <= 3 )); then dot="${YEL}●${NC}"; active=$((active + 1))
        else dot="${GRN}●${NC}"; active=$((active + 1)); fi
        [[ "$type" == "vless" ]] && tcol="$C2" || tcol="$C3"
        shown="$name"; (( ${#shown} > nw )) && shown="${shown:0:$(( nw - 1 ))}…"
        printf '   %s %s%-*s%s %s%-5s%s %-10s %4s\n' "$dot" "$WHT" "$nw" "$shown" "$NC" "$tcol" "$type" "$NC" "$exp" "$left"
    done < "$USER_DB"
    ui_rule
    printf '   %sTotal%s %s   %s●%s %s active   %s●%s %s expired\n' \
        "$GRY" "$NC" "$total" "$GRN" "$NC" "$active" "$RED" "$NC" "$((total - active))"
    printf '   %s(%s●%s%s ends within 3 days)%s\n' "$GRY" "$YEL" "$NC" "$GRY" "$NC"
    ui_pause
}

renew_user() {
    ui_header
    ui_title "RENEW USER"
    ui_ask "Name"
    local name="$REPLY" type exp
    user_exists_db "$name" || { ui_err "User not found"; ui_pause; return; }
    type=$(awk -F'|' -v n="$name" '$2==n {print $1; exit}' "$USER_DB")
    ask_days
    exp=$(date -d "+$DAYS days" +%F)
    awk -F'|' -v OFS='|' -v n="$name" -v e="$exp" '$2==n {$4=e} {print}' "$USER_DB" > "$USER_DB.tmp" && mv "$USER_DB.tmp" "$USER_DB"
    chmod 600 "$USER_DB"
    if [[ "$type" == "ssh" ]]; then chage -E "$exp" "$name" 2>/dev/null; usermod -U "$name" 2>/dev/null || true
    else apply_xray_config; fi
    echo ""
    ui_ok "$name renewed until ${WHT}$exp${NC}"
    ui_pause
}

delete_user() {
    ui_header
    ui_title "DELETE USER"
    ui_ask "Name"
    local name="$REPLY" type
    user_exists_db "$name" || { ui_err "User not found"; ui_pause; return; }
    type=$(awk -F'|' -v n="$name" '$2==n {print $1; exit}' "$USER_DB")
    ui_confirm "Delete $type user '$name'?" N || { ui_info "Cancelled"; ui_pause; return; }
    awk -F'|' -v n="$name" '$2!=n' "$USER_DB" > "$USER_DB.tmp" && mv "$USER_DB.tmp" "$USER_DB"
    chmod 600 "$USER_DB"
    if [[ "$type" == "ssh" ]]; then
        pkill -KILL -u "$name" 2>/dev/null || true
        userdel -r "$name" 2>/dev/null || userdel "$name" 2>/dev/null || true
    else
        apply_xray_config
    fi
    ui_ok "$name deleted"
    ui_pause
}

show_user() {
    ui_header
    ui_title "USER CONFIG"
    ui_ask "Name"
    user_exists_db "$REPLY" || { ui_err "User not found"; ui_pause; return; }
    echo ""
    print_user_config "$REPLY"
    ui_pause
}

urlencode() { jq -rn --arg s "$1" '$s|@uri'; }

print_user_config() {
    local name="$1" type secret exp pub left
    IFS='|' read -r type _ secret exp _ < <(awk -F'|' -v n="$name" '$2==n {print; exit}' "$USER_DB")
    pub=$(cat "$INSTALL_DIR/server.pub" 2>/dev/null)
    [[ -n "$SERVER_IP" ]] || SERVER_IP=$(detect_public_ip)
    left=$(( ( $(date -d "$exp" +%s 2>/dev/null || echo 0) - $(date +%s) + 86399 ) / 86400 ))
    (( left < 0 )) && left=0

    CARD_LW=9
    ui_card_top "HTTP CUSTOM · $name"
    ui_card_head "SLOWDNS"
    ui_card_row "NS" "$TUNNEL_DOMAIN"
    ui_card_row "KCP" "$KCP_WINDOW"
    if [[ "$type" == "vless" ]]; then
        ui_card_head "V2RAY · VLESS"
        ui_card_row "Network" "WebSocket · TLS off"
        ui_card_row "Path" "$WS_PATH"
        ui_card_row "Address" "127.0.0.1:443"
    else
        ui_card_head "SSH"
        ui_card_row "User" "$name"
        ui_card_row "Port" "$SSH_PORT"
    fi
    ui_card_row "Expires" "$exp ${GRY}($left days)${NC}"
    ui_card_bottom
    CARD_LW=13

    echo ""
    printf '  %s▸%s %sCOPY INTO HTTP CUSTOM%s\n' "$C2" "$NC" "$C1$BOLD" "$NC"
    ui_copy "DNS (SlowDNS)" "udp://$CLIENT_DNS:53"
    ui_copy "Public key" "$pub"
    if [[ "$type" == "vless" ]]; then
        ui_copy "UUID" "$secret"
        ui_copy "VLESS link ${GRY}(V2Ray › Import)${NC}" \
            "vless://$secret@127.0.0.1:443?encryption=none&security=none&type=ws&host=$TUNNEL_DOMAIN&path=$(urlencode "$WS_PATH")#$(urlencode "$name")"
    else
        ui_copy "SSH account" "$SERVER_IP:$SSH_PORT@$name:$secret"
    fi
}

cron_expire() {
    load_settings
    [[ -f "$USER_DB" ]] || return 0
    local today
    today=$(date +%F)
    while IFS='|' read -r type name _ exp _; do
        if [[ "$type" == "ssh" && -n "$name" && ! "$exp" > "$today" ]]; then
            pkill -KILL -u "$name" 2>/dev/null || true
        fi
    done < "$USER_DB"
    apply_xray_config >/dev/null 2>&1 || true
}

#============================================
# MODE / SPEED SETTINGS
#============================================

switch_mode() {
    ui_header
    ui_title "TUNNEL MODE   ${GRY}now: ${NC}$(mode_label)"
    is_installed || { ui_err "Install first"; ui_pause; return; }
    UI_BOXED=1
    ui_box_top "CHOOSE MODE"
    ui_item 1 "V2Ray (VLESS + WS)" "recommended" "$GRN"
    ui_item 2 "SSH"
    ui_box_bottom
    UI_BOXED=0
    echo ""
    ui_ask "Choose mode (Enter = cancel)"
    case $REPLY in
        1) MODE="vless" ;;
        2) MODE="ssh" ;;
        *) return ;;
    esac
    if [[ "$MODE" == "vless" && ! -x "$XRAY_BIN" ]]; then
        run_step "Xray core (V2Ray)" install_xray || { MODE="ssh"; ui_pause; return; }
    fi
    save_settings
    echo ""
    restart_tunnel
    ui_info "Clients must now use $(mode_label) settings."
    ui_pause
}

change_mtu() {
    ui_header
    ui_title "MTU   ${GRY}now: ${NC}$MTU"
    ui_info "Biggest DNS answer the server sends. Your carrier passes ~512 — keep 512"
    ui_info "unless a test proves a bigger value works on your SIM."
    echo ""
    UI_BOXED=1
    ui_box_top "MTU"
    ui_item 1 "256"
    ui_item 2 "384"
    ui_item 3 "512" "recommended" "$GRN"
    ui_item 4 "768"
    ui_item 5 "1024"
    ui_item 6 "1232"
    ui_item 7 "Custom"
    ui_box_bottom
    UI_BOXED=0
    echo ""
    ui_ask "Choose (Enter = cancel)"
    case $REPLY in
        1) MTU=256 ;; 2) MTU=384 ;; 3) MTU=512 ;; 4) MTU=768 ;; 5) MTU=1024 ;; 6) MTU=1232 ;;
        7) ui_ask "MTU (128–4096)"
           if [[ "$REPLY" =~ ^[0-9]+$ && "$REPLY" -ge 128 && "$REPLY" -le 4096 ]]; then MTU=$REPLY
           else ui_err "Invalid value"; ui_pause; return; fi ;;
        *) return ;;
    esac
    save_settings
    echo ""
    restart_tunnel
    ui_pause
}

change_kcp_window() {
    ui_header
    ui_title "KCP WINDOW   ${GRY}now: ${NC}$KCP_WINDOW"
    if [[ ! -f "$KCP_PATCH_FLAG" ]]; then
        ui_err "This dnstt is a stock build — the window cannot be changed."
        ui_info "Run Install again to rebuild with the patch."
        ui_pause; return
    fi
    ui_info "Packets 'in flight' before waiting for replies. Bigger = faster on slow"
    ui_info "DNS paths, until the carrier starts dropping. Test each with Live speed."
    echo ""
    UI_BOXED=1
    ui_box_top "KCP WINDOW"
    ui_item 1 "128"
    ui_item 2 "256"
    ui_item 3 "512" "recommended start" "$GRN"
    ui_item 4 "1024"
    ui_item 5 "2048"
    ui_item 6 "Custom"
    ui_box_bottom
    UI_BOXED=0
    echo ""
    ui_ask "Choose (Enter = cancel)"
    case $REPLY in
        1) KCP_WINDOW=128 ;; 2) KCP_WINDOW=256 ;; 3) KCP_WINDOW=512 ;; 4) KCP_WINDOW=1024 ;; 5) KCP_WINDOW=2048 ;;
        6) ui_ask "Window (32–8192)"
           if [[ "$REPLY" =~ ^[0-9]+$ && "$REPLY" -ge 32 && "$REPLY" -le 8192 ]]; then KCP_WINDOW=$REPLY
           else ui_err "Invalid value"; ui_pause; return; fi ;;
        *) return ;;
    esac
    save_settings
    echo ""
    restart_tunnel
    ui_info "Set the same KCP window in HTTP Custom if your version has the field."
    ui_pause
}

change_client_dns() {
    ui_header
    ui_title "CLIENT DNS RESOLVER   ${GRY}now: ${NC}$CLIENT_DNS"
    ui_info "The DNS server your phone uses for SlowDNS (shown in user configs)."
    ui_info "Usually your carrier's DNS, e.g. 169.255.187.58"
    echo ""
    ui_ask "Resolver IP (Enter = keep)" "$CLIENT_DNS"
    if [[ "$REPLY" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] && awk -F. '{for (i = 1; i <= 4; i++) if ($i > 255) exit 1}' <<< "$REPLY"; then
        CLIENT_DNS="$REPLY"
        save_settings
        ui_ok "Client DNS set to $CLIENT_DNS"
    else
        ui_err "Not a valid IPv4 address"
    fi
    ui_pause
}

#============================================
# INFO / STATUS / TESTS
#============================================

show_server_info() {
    ui_header
    ui_title "SERVER INFO"
    is_installed || { ui_err "Not installed yet"; ui_pause; return; }
    SERVER_IP=$(detect_public_ip)
    save_settings
    CARD_LW=10
    ui_card_top "SERVER"
    ui_card_row "Server IP" "$SERVER_IP"
    ui_card_row "Mode" "$(mode_label)"
    ui_card_row "NS host" "${NS_DOMAIN:-—}"
    ui_card_row "Tunnel" "$TUNNEL_DOMAIN"
    ui_card_row "Listening" "UDP $LISTEN_PORT$([[ $LISTEN_PORT == 53 ]] && echo ' · no conntrack')"
    ui_card_row "MTU / KCP" "$MTU / $KCP_WINDOW$(kcp_note)"
    [[ "$MODE" == "vless" ]] && ui_card_row "VLESS path" "$WS_PATH"
    ui_card_row "Client DNS" "$CLIENT_DNS"
    ui_card_bottom
    echo ""
    CARD_LW=3
    ui_card_top "DNS RECORDS"
    ui_card_row "A" "${NS_DOMAIN:-ns.yourdomain.com} → $SERVER_IP"
    ui_card_row "NS" "$TUNNEL_DOMAIN → ${NS_DOMAIN:-ns.yourdomain.com}"
    ui_card_bottom
    CARD_LW=13
    echo ""
    ui_copy "Public key" "$(cat "$INSTALL_DIR/server.pub")"
    echo ""
    ui_info "User settings: menu 2 › 4"
    ui_pause
}

udp_counters() { # InDatagrams InErrors RcvbufErrors SndbufErrors
    awk '/^Udp:/ { if (!h) { for (i = 2; i <= NF; i++) k[i] = $i; h = 1 }
                   else    { for (i = 2; i <= NF; i++) v[k[i]] = $i } }
         END { print v["InDatagrams"]+0, v["InErrors"]+0, v["RcvbufErrors"]+0, v["SndbufErrors"]+0 }' /proc/net/snmp
}

view_status() {
    ui_header
    ui_title "STATUS & PACKET DROPS"
    ui_card_top "SERVICES"
    ui_card_row "dnstt" "$(svc_badge dnstt)"
    if [[ "$MODE" == "vless" ]]; then ui_card_row "xray" "$(svc_badge xray)"; else ui_card_row "xray" "${GRY}○ off (SSH mode)${NC}"; fi
    ui_card_row "ssh" "$(svc_badge ssh)"
    local pid
    pid=$(systemctl show dnstt -p MainPID --value 2>/dev/null)
    if [[ "$pid" =~ ^[0-9]+$ && "$pid" != "0" ]]; then
        ui_card_row "dnstt CPU/RAM" "$(ps -o %cpu= -p "$pid" | tr -d ' ')%  ·  $(ps -o rss= -p "$pid" | awk '{printf "%.1f MB", $1/1024}')"
    fi
    ui_card_bottom
    echo ""
    ui_card_top "TUNING"
    ui_card_row "Mode" "$(mode_label)"
    ui_card_row "MTU / KCP" "$MTU / $KCP_WINDOW$(kcp_note)"
    ui_card_row "Congestion" "$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)"
    ui_card_row "UDP buffer" "$(( $(sysctl -n net.core.rmem_default 2>/dev/null || echo 0) / 1024 )) KB default"
    ui_card_bottom
    echo ""
    ui_info "Measuring UDP for ${STATUS_SAMPLE_SECS}s — best while a phone is downloading…"
    local a b
    read -r -a a < <(udp_counters)
    sleep "$STATUS_SAMPLE_SECS"
    read -r -a b < <(udp_counters)
    local rb=$(( b[2] - a[2] )) sb=$(( b[3] - a[3] ))
    echo ""
    ui_card_top "UDP (last ${STATUS_SAMPLE_SECS}s)"
    ui_card_row "Packets in" "$(( b[0] - a[0] ))"
    if (( rb > 0 )); then ui_card_row "Receive drops" "${RED}$rb${NC}  ← server too slow / buffers too small"
    else ui_card_row "Receive drops" "${GRN}0${NC}"; fi
    if (( sb > 0 )); then ui_card_row "Send drops" "${RED}$sb${NC}"; else ui_card_row "Send drops" "${GRN}0${NC}"; fi
    ui_card_bottom
    ui_pause
}

bandwidth_test() {
    ui_header
    ui_title "LIVE SPEED"
    systemctl is-active --quiet dnstt || { ui_err "dnstt is not running"; ui_pause; return; }
    local nic
    nic=$(ip route show default 2>/dev/null | awk '{print $5; exit}')
    [[ -n "$nic" && -r "/sys/class/net/$nic/statistics/tx_bytes" ]] || { ui_err "No network interface found"; ui_pause; return; }
    ui_info "Start a download on your phone through the tunnel, then watch here."
    echo ""
    printf '   %s%-5s %14s %14s%s\n' "$GRY" "SEC" "TO PHONE" "FROM PHONE" "$NC"
    local rx tx prx ptx peak=0 sum=0 i d u bar
    prx=$(cat "/sys/class/net/$nic/statistics/rx_bytes")
    ptx=$(cat "/sys/class/net/$nic/statistics/tx_bytes")
    for (( i = 1; i <= SPEEDTEST_SECS; i++ )); do
        sleep 1
        rx=$(cat "/sys/class/net/$nic/statistics/rx_bytes")
        tx=$(cat "/sys/class/net/$nic/statistics/tx_bytes")
        d=$(( (tx - ptx) * 8 / 1000 ))
        u=$(( (rx - prx) * 8 / 1000 ))
        (( d > peak )) && peak=$d
        sum=$(( sum + d ))
        printf -v bar '%*s' $(( d / 100 > 20 ? 20 : d / 100 )) ''
        printf '   %-5s %s%9s kbps%s %9s kbps  %s%s%s\n' "${i}s" "$C1" "$d" "$NC" "$u" "$C2" "${bar// /▮}" "$NC"
        prx=$rx; ptx=$tx
    done
    echo ""
    ui_card_top "RESULT"
    ui_card_row "Average" "${GRN}$(( sum / SPEEDTEST_SECS )) kbps${NC} to phone"
    ui_card_row "Peak" "${GRN}$peak kbps${NC}"
    ui_card_row "Settings" "MTU $MTU · KCP $KCP_WINDOW · $(mode_label)"
    ui_card_bottom
    ui_info "Counts all server traffic. Compare KCP values with the same download."
    ui_pause
}

view_logs() {
    ui_header
    ui_title "LOGS"
    ui_item 1 "dnstt server log"
    ui_item 2 "Xray log"
    ui_item 3 "Install log"
    ui_item 4 "Manager log"
    ui_item 5 "Live dnstt log" "Ctrl+C to stop"
    echo ""
    ui_ask "Choose (Enter = back)"
    case $REPLY in
        1) tail -n 40 "$LOG_DIR/dnstt-server.log" 2>/dev/null || ui_info "Empty"; ui_pause ;;
        2) journalctl -u xray -n 40 --no-pager 2>/dev/null; ui_pause ;;
        3) tail -n 60 "$STEP_LOG" 2>/dev/null || ui_info "Empty"; ui_pause ;;
        4) tail -n 40 "$LOG_DIR/manager.log" 2>/dev/null || ui_info "Empty"; ui_pause ;;
        5) tail -f "$LOG_DIR/dnstt-server.log" ;;
    esac
}

restart_services() {
    ui_header
    ui_title "RESTART SERVICES"
    is_installed || { ui_err "Not installed"; ui_pause; return; }
    restart_tunnel
    systemctl restart ssh 2>/dev/null || systemctl restart sshd 2>/dev/null || true
    ui_ok "SSH restarted"
    ui_pause
}

uninstall_all() {
    ui_header
    ui_title "UNINSTALL"
    ui_warn "This removes dnstt, Xray, all settings and all tunnel users."
    ui_confirm "Are you sure?" N || { ui_info "Cancelled"; ui_pause; return; }
    ui_ask "Type UNINSTALL to confirm"
    [[ "$REPLY" == "UNINSTALL" ]] || { ui_info "Cancelled"; ui_pause; return; }
    echo ""
    systemctl disable --now dnstt slowdns-iptables iptables-restore-dnstt >/dev/null 2>&1 || true
    rm -f /etc/systemd/system/dnstt.service "$IPT_RESTORE_UNIT" /etc/systemd/system/iptables-restore-dnstt.service
    ui_ok "dnstt service removed"
    if [[ -x "$XRAY_BIN" ]]; then
        bash -c "$(curl -fsSL "$XRAY_INSTALLER")" @ remove --purge >/dev/null 2>&1 || systemctl disable --now xray >/dev/null 2>&1 || true
        ui_ok "Xray removed"
    fi
    while IFS='|' read -r type name _; do
        if [[ "$type" == "ssh" && -n "$name" ]]; then
            pkill -KILL -u "$name" 2>/dev/null || true
            userdel -r "$name" 2>/dev/null || userdel "$name" 2>/dev/null || true
        fi
    done < "$USER_DB"
    ui_ok "Tunnel users removed"
    ipt_remove_all raw PREROUTING -p udp --dport 53 -j NOTRACK
    ipt_remove_all raw OUTPUT -p udp --sport 53 -j NOTRACK
    ipt_remove_all nat PREROUTING -p udp --dport 53 -j REDIRECT --to-ports 5300
    ipt_remove_all filter INPUT -p udp --dport 53 -j ACCEPT
    ipt_remove_all filter INPUT -p udp --dport 5300 -j ACCEPT
    # (the SSH accept rule is kept on purpose, so you can never lock yourself out)
    rm -f "$IPT_RULES" "$SYSCTL_FILE" "$LIMITS_FILE" "$SSHD_DROPIN" "$CRON_FILE" \
          /etc/modules-load.d/slowdns.conf /etc/logrotate.d/dnstt \
          /etc/sysctl.d/99-dnstt-ultra-v2.conf /etc/sysctl.d/99-dnstt-512b-tunnel.conf \
          /etc/security/limits.d/99-dnstt-ultra-v2.conf "$DNSTT_SERVER" "$DNSTT_CLIENT"
    rm -rf "$INSTALL_DIR" "$DATA_DIR" "$LOG_DIR"
    ui_ok "Settings, tuning and firewall rules removed"
    chattr -i /etc/resolv.conf 2>/dev/null || true
    if systemctl list-unit-files systemd-resolved.service 2>/dev/null | grep -q systemd-resolved; then
        systemctl enable --now systemd-resolved >/dev/null 2>&1 || true
        [[ -e /run/systemd/resolve/stub-resolv.conf ]] && ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
    fi
    ui_ok "System DNS restored"
    systemctl restart ssh 2>/dev/null || systemctl restart sshd 2>/dev/null || true
    systemctl daemon-reload 2>/dev/null || true
    sysctl --system >/dev/null 2>&1 || true
    rm -f /usr/local/bin/menu /usr/local/bin/slowdns /usr/local/bin/dnstt-menu 2>/dev/null || true
    echo ""
    ui_ok "${WHT}SlowDNS Manager fully uninstalled.${NC}"
    echo ""
    exit 0
}

#============================================
# SELF-TEST  (slowdns --selftest [RESOLVER])
# Runs a real dnstt client on this server, through a public DNS resolver,
# the same path a phone uses: resolver -> NS record -> dnstt -> Xray/SSH.
#============================================

# Run an Xray VLESS client with the share-link settings against the local tunnel
# port and fetch a page through it. Prints: ok | no-user | bad-cfg MSG | http CODE
self_test_vless_client() {
    local tport="$1" sport=17854 uuid cfg xpid code msg
    uuid=$(awk -F'|' '$1=="vless" {print $3; exit}' "$USER_DB" 2>/dev/null)
    [[ -n "$uuid" ]] || { echo "no-user"; return; }
    cfg=$(mktemp /tmp/slowdns-client-XXXXXX.json)
    jq -n --arg id "$uuid" --arg path "$WS_PATH" --arg host "$TUNNEL_DOMAIN" \
          --argjson tport "$tport" --argjson sport "$sport" '
    {
      log: {loglevel: "warning"},
      inbounds: [{listen: "127.0.0.1", port: $sport, protocol: "socks", settings: {udp: false}}],
      outbounds: [{
        protocol: "vless",
        settings: {address: "127.0.0.1", port: $tport, id: $id, encryption: "none"},
        streamSettings: {network: "ws", security: "none", wsSettings: {path: $path, host: $host}}
      }]
    }' > "$cfg"
    if ! msg=$("$XRAY_BIN" run -test -format json -config "$cfg" 2>&1); then
        rm -f "$cfg"; echo "bad-cfg $(printf '%s' "$msg" | tail -n 1)"; return
    fi
    "$XRAY_BIN" run -format json -config "$cfg" > /tmp/slowdns-selftest-xray.log 2>&1 &
    xpid=$!
    sleep 2
    code=$(curl -s -m 90 --noproxy '' -o /dev/null -w '%{http_code}' --socks5-hostname "127.0.0.1:$sport" \
           http://www.gstatic.com/generate_204 2>/dev/null)
    kill "$xpid" 2>/dev/null; wait "$xpid" 2>/dev/null
    rm -f "$cfg"
    if [[ "$code" == "204" ]]; then echo "ok"; else echo "http ${code:-000}"; fi
}

self_test() {
    local resolver="${1:-8.8.8.8}" port=17853 log="/tmp/slowdns-selftest.log"
    local pid line target ok=1
    ui_title "Tunnel self-test"
    [[ -n "$TUNNEL_DOMAIN" ]] || { ui_err "Not configured yet — open the menu and choose 1"; return 1; }
    [[ -x "$DNSTT_CLIENT" ]] || { ui_err "dnstt-client missing — run: slowdns --step dnstt"; return 1; }
    [[ -s "$INSTALL_DIR/server.pub" ]] || { ui_err "No public key — open the menu and choose 1"; return 1; }
    if [[ "$MODE" == "vless" ]]; then target="Xray (VLESS · WS $WS_PATH)"; else target="SSH"; fi
    ui_info "Resolver : $resolver"
    ui_info "Domain   : $TUNNEL_DOMAIN"
    ui_info "Target   : $target"
    echo ""
    systemctl is-active --quiet dnstt && ui_ok "dnstt service running" || { ui_err "dnstt service is not running"; ok=0; }
    if [[ "$MODE" == "vless" ]]; then
        systemctl is-active --quiet xray && ui_ok "xray service running" || { ui_err "xray service is not running"; ok=0; }
    fi
    pkill -f "dnstt-client.*127.0.0.1:$port" 2>/dev/null
    "$DNSTT_CLIENT" -udp "$resolver:53" -pubkey-file "$INSTALL_DIR/server.pub" \
        "$TUNNEL_DOMAIN" "127.0.0.1:$port" > "$log" 2>&1 &
    pid=$!
    sleep 1
    ui_info "Connecting through the tunnel (up to 60 s)..."
    line=""
    if exec 3<>"/dev/tcp/127.0.0.1/$port"; then
        if [[ "$MODE" == "vless" ]]; then
            printf 'GET %s HTTP/1.1\r\nHost: %s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n' \
                "$WS_PATH" "$TUNNEL_DOMAIN" >&3
        fi
        read -r -t 60 line <&3 || true
        exec 3<&- 3>&-
    fi
    line="${line%$'\r'}"
    # V2Ray mode: also run a real VLESS client built from the same settings as the
    # share link (127.0.0.1:443 -> here the local tunnel port, UUID, WS path, host,
    # no TLS) and load a page through the whole chain.
    local vless_res=""
    if [[ "$MODE" == "vless" && "$line" == "HTTP/1.1 101"* ]]; then
        vless_res=$(self_test_vless_client "$port")
    fi
    kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
    echo ""
    if [[ "$MODE" == "vless" && "$line" == "HTTP/1.1 101"* ]]; then
        ui_ok "Tunnel works end to end: $line"
        case "$vless_res" in
            ok)       ui_ok "VLESS link settings work: a page loaded through V2Ray + the tunnel" ;;
            no-user)  ui_info "Add a V2Ray user (menu 2) to test the VLESS link too" ;;
            bad-cfg*) ui_err "Xray refused the client settings: ${vless_res#bad-cfg }"; ok=0 ;;
            *)        ui_err "VLESS client could not load a page through the tunnel (${vless_res})"; ok=0
                      echo "  --- xray client ---"; tail -n 5 /tmp/slowdns-selftest-xray.log 2>/dev/null | sed 's/^/  /' ;;
        esac
    elif [[ "$MODE" != "vless" && "$line" == SSH-* ]]; then
        ui_ok "Tunnel works end to end: $line"
    else
        ok=0
        if [[ -n "$line" ]]; then
            ui_err "Tunnel reached the target but got: $line"
            [[ "$MODE" == "vless" ]] && ui_info "Check the WS path and that the user exists (menu 2)"
        else
            ui_err "No answer through the tunnel"
            ui_info "Check the NS/A records and that UDP 53 is open; try: slowdns --selftest 1.1.1.1"
        fi
        echo "  --- dnstt-client ---"; tail -n 5 "$log" 2>/dev/null | sed 's/^/  /'
        echo "  --- dnstt-server ---"; tail -n 5 "$LOG_DIR/dnstt-server.log" 2>/dev/null | sed 's/^/  /'
    fi
    [[ $ok -eq 1 ]]
}

#============================================
# STEP-BY-STEP INSTALL   (slowdns --step NAME, slowdns --check)
#============================================
# Each prerequisite can be installed on its own, in this order, before
# running menu option 1. Option 1 then only configures and starts things.

STEP_ORDER=(packages go dnstt xray tuning ssh)

step_title() {
    case "$1" in
        packages) echo "System packages" ;;
        go)       echo "Go toolchain" ;;
        dnstt)    echo "Build dnstt (KCP patch)" ;;
        xray)     echo "Xray core (V2Ray)" ;;
        tuning)   echo "Network tuning" ;;
        ssh)      echo "SSH server" ;;
    esac
}

# Is this step already done? (used by --check and to suggest the next step)
step_done() {
    case "$1" in
        packages)
            local c
            for c in curl wget git jq dig ip iptables sshd bc crontab unzip; do
                command -v "$c" >/dev/null 2>&1 || return 1
            done ;;
        go)     [[ -x /usr/local/go/bin/go ]] || command -v go >/dev/null 2>&1 ;;
        dnstt)  [[ -x "$DNSTT_SERVER" && "$(cat "$COMPAT_FLAG" 2>/dev/null)" == "$DNSTT_BUILD_ID" ]] ;;
        xray)   [[ -x "$XRAY_BIN" ]] ;;
        tuning) [[ -f "$SYSCTL_FILE" ]] ;;
        ssh)    [[ -f "$SSHD_DROPIN" ]] ;;
        *)      return 1 ;;
    esac
}

# Refuse to start a step whose earlier steps are missing, and say which one to run.
step_needs() { # step_needs THIS_STEP REQUIRED_STEP...
    local this="$1" need; shift
    for need in "$@"; do
        if ! step_done "$need"; then
            ui_err "'$this' needs '$need' first:  ${WHT}slowdns --step $need${NC}"
            return 1
        fi
    done
}

run_single_step() {
    export PATH="$PATH:/usr/local/go/bin"
    case "$1" in
        packages) run_step "$(step_title packages)" install_dependencies ;;
        go)       step_needs go packages     && run_step "$(step_title go)" install_golang ;;
        dnstt)    step_needs dnstt packages go && run_step "$(step_title dnstt)" build_dnstt ;;
        xray)     step_needs xray packages   && run_step "$(step_title xray)" install_xray ;;
        tuning)   run_step "$(step_title tuning)" apply_system_tuning ;;
        ssh)      step_needs ssh packages    && run_step "$(step_title ssh)" configure_sshd ;;
        *)
            ui_err "Unknown step: '$1'"
            printf '   Steps, in order: %s%s%s\n' "$WHT" "${STEP_ORDER[*]}" "$NC"
            return 2 ;;
    esac
}

# First missing required step. Xray is optional (SSH mode works without it,
# and menu option 1 installs it anyway when V2Ray mode is chosen).
next_missing_step() {
    local s
    for s in "${STEP_ORDER[@]}"; do
        [[ "$s" == "xray" ]] && continue
        step_done "$s" || { echo "$s"; return; }
    done
}

# Print what to do next (after --step or --check)
print_next_hint() {
    local next
    next=$(next_missing_step)
    if [[ -n "$next" ]]; then
        ui_info "Next step:  ${WHT}slowdns --step $next${NC}"
        return
    fi
    if ! step_done xray; then
        ui_info "Xray not installed — needed for V2Ray mode:  ${WHT}slowdns --step xray${NC}  ${GRY}(skip for SSH mode)${NC}"
    fi
    if ! is_installed || ! systemctl is-active --quiet dnstt 2>/dev/null; then
        ui_info "All required parts installed. Next:  ${WHT}menu${NC}  →  ${WHT}1${NC} Install / Reinstall"
    else
        ui_ok "Everything is installed and running."
    fi
}

check_row() { # check_row ok|bad|warn "Title" "detail or hint"
    local mark
    case "$1" in
        ok)   mark="${GRN}✔${NC}" ;;
        bad)  mark="${RED}✖${NC}" ;;
        *)    mark="${YEL}●${NC}" ;;
    esac
    local line
    printf -v line '%s %s%-24s%s %s%s%s' "$mark" "$WHT" "$2" "$NC" "$GRY" "$3" "$NC"
    if (( $(vis_len "$line") <= $(ui_width) - 4 )); then
        ui_box_line "$line"
    else
        ui_box_line "$mark $WHT$2$NC"
        [[ -n "$3" ]] && ui_box_line "  $GRY$3$NC"
    fi
}

check_install() {
    export PATH="$PATH:/usr/local/go/bin"
    load_settings
    ui_header
    ui_title "INSTALL CHECK"
    ui_box_top "PARTS"
    local s n=0 detail
    for s in "${STEP_ORDER[@]}"; do
        n=$((n + 1))
        detail=""
        case "$s" in
            go)     step_done go && detail=$(go version 2>/dev/null | awk '{print $3}') ;;
            dnstt)  step_done dnstt && { [[ -f "$KCP_PATCH_FLAG" ]] && detail="KCP patch on" || detail="stock build"; } ;;
            xray)   step_done xray && detail=$("$XRAY_BIN" version 2>/dev/null | awk 'NR==1{print $1" "$2}') ;;
            tuning) step_done tuning && detail="$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)" ;;
        esac
        if step_done "$s"; then
            check_row ok "$n. $(step_title "$s")" "$detail"
        elif [[ "$s" == "xray" ]]; then
            check_row warn "$n. $(step_title "$s")" "slowdns --step xray"
        else
            check_row bad "$n. $(step_title "$s")" "slowdns --step $s"
        fi
    done
    ui_box_sep "TUNNEL"
    local holder
    holder=$(ss -Hlunp 'sport = :53' 2>/dev/null | grep -o 'users:(("[^"]*"' | head -1 | cut -d'"' -f2)
    if [[ -z "$holder" ]]; then
        check_row warn "UDP port 53" "free"
    elif [[ "$holder" == "dnstt-server" ]]; then
        check_row ok "UDP port 53" "dnstt-server"
    else
        check_row warn "UDP port 53" "used by $holder"
    fi
    if is_installed && systemctl is-active --quiet dnstt; then
        check_row ok "Configured" "$TUNNEL_DOMAIN"
    else
        check_row bad "Configured" "menu → 1"
    fi
    ui_box_bottom
    echo ""
    print_next_hint
}

usage() {
    cat << EOF
SlowDNS Manager v$VERSION

  slowdns                     open the menu
  slowdns --check             show which parts are installed and what to do next
  slowdns --step NAME [...]   install one part (or several, in order)
  slowdns --selftest [DNS]    test the whole tunnel from this server (default DNS 8.8.8.8)
  slowdns --help              this help

Steps, in order:
  packages   system packages (curl, git, jq, iptables, openssh-server, ...)
  go         Go toolchain, needed to build dnstt
  dnstt      download and build dnstt-server with the KCP window patch
  xray       Xray core for V2Ray (VLESS) mode   (skip if you only use SSH mode)
  tuning     UDP buffers, BBR + fq
  ssh        SSH server settings for tunnel users

Then open the menu and choose 1 (Install / Reinstall) to set your domains,
create the keys, free port 53, open the firewall and start the tunnel.

Full guide: https://github.com/Samwelmushi23/slowdns-manager/blob/main/docs/STEP-BY-STEP.md
EOF
}

#============================================
# MENUS
#============================================

users_menu() {
    while true; do
        ui_header
        ui_statusbar
        echo ""
        UI_BOXED=1
        ui_box_top "USERS"
        ui_item 1 "Add V2Ray user" "VLESS · UUID" "$C2"
        ui_item 2 "Add SSH user" "user · password" "$C3"
        ui_item 3 "List users"
        ui_item 4 "Show user config" "for HTTP Custom"
        ui_item 5 "Renew user"
        ui_item 6 "Delete user" "" "$RED"
        ui_item 0 "Back" "" "$GRY"
        ui_box_bottom
        UI_BOXED=0
        echo ""
        ui_ask "Choose"
        case $REPLY in
            1) add_vless_user ;; 2) add_ssh_user ;; 3) list_users ;;
            4) show_user ;; 5) renew_user ;; 6) delete_user ;; 0|"") return ;;
        esac
    done
}

settings_menu() {
    while true; do
        ui_header
        ui_statusbar
        echo ""
        UI_BOXED=1
        ui_box_top "SPEED & SETTINGS"
        ui_item 1 "KCP window" "now $KCP_WINDOW" "$GRN"
        ui_item 2 "MTU" "now $MTU"
        ui_item 3 "Client DNS resolver" "now $CLIENT_DNS"
        ui_item 4 "Re-apply network tuning"
        ui_item 0 "Back" "" "$GRY"
        ui_box_bottom
        UI_BOXED=0
        echo ""
        ui_ask "Choose"
        case $REPLY in
            1) change_kcp_window ;; 2) change_mtu ;; 3) change_client_dns ;;
            4) echo ""; run_step "Network tuning" apply_system_tuning; ui_pause ;;
            0|"") return ;;
        esac
    done
}

main_menu() {
    while true; do
        load_settings
        ui_header big
        ui_statusbar
        echo ""
        UI_BOXED=1
        ui_box_top "SETUP"
        ui_item 1 "Install / Reinstall" "build & configure" "$GRN"
        ui_item 2 "Users" "add · list · renew"
        ui_item 3 "Tunnel mode" "V2Ray ⇄ SSH"
        ui_item 4 "Speed & settings" "KCP · MTU · DNS"
        ui_box_sep "MONITOR"
        ui_item 5 "Server info" "domains · key"
        ui_item 6 "Status & packet drops"
        ui_item 7 "Live speed test"
        ui_item 8 "Logs"
        ui_box_sep "SYSTEM"
        ui_item 9 "Restart services"
        ui_item 10 "Uninstall" "" "$RED"
        ui_item 0 "Exit" "" "$GRY"
        ui_box_bottom
        UI_BOXED=0
        echo ""
        ui_ask "Choose an option"
        case $REPLY in
            1) setup_all ;; 2) users_menu ;; 3) switch_mode ;; 4) settings_menu ;;
            5) show_server_info ;; 6) view_status ;; 7) bandwidth_test ;; 8) view_logs ;;
            9) restart_services ;; 10) uninstall_all ;;
            0) echo ""; printf '  %sGoodbye%s 👑\n\n' "$C1" "$NC"; exit 0 ;;
        esac
    done
}

create_menu_command() {
    local self cmd
    self=$(readlink -f "$0")
    [[ -f "$self" ]] || return 0
    for cmd in menu slowdns dnstt-menu; do
        # install.sh makes these symlinks to the script itself — never write through them
        [[ "$(readlink -f "/usr/local/bin/$cmd" 2>/dev/null)" == "$self" ]] && continue
        rm -f "/usr/local/bin/$cmd"
        printf '#!/bin/bash\nexec bash "%s" "$@"\n' "$self" > "/usr/local/bin/$cmd"
        chmod +x "/usr/local/bin/$cmd"
    done
}

main() {
    setup_colors
    check_root
    check_os
    init_dirs
    load_settings
    case "${1:-}" in
        --cron-expire)
            cron_expire
            exit 0 ;;
        --check)
            check_install
            exit 0 ;;
        --selftest|--test)
            self_test "${2:-}"
            exit $? ;;
        --step)
            shift
            [[ $# -gt 0 ]] || { usage; exit 2; }
            local s
            for s in "$@"; do
                run_single_step "$s" || exit 1
            done
            echo ""
            print_next_hint
            exit 0 ;;
        --help|-h)
            usage
            exit 0 ;;
        "") ;;
        *)
            echo "Unknown option: $1"
            usage
            exit 2 ;;
    esac
    trap 'tput cnorm 2>/dev/null; echo; exit 130' INT
    create_menu_command 2>/dev/null || true
    main_menu
}

# Run only when executed (not when sourced by tests)
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
