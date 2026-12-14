#!/bin/bash
##############################################################################
#  SlowDNS Manager — quick installer
#  Created By THE KING 👑 💯
#
#  bash <(curl -fsSL https://raw.githubusercontent.com/Samwelmushi23/slowdns-manager/main/install.sh)
#
#  Options:
#    --no-menu        only install the script, don't open the menu
#                     (use this for the step-by-step install: docs/STEP-BY-STEP.md)
#    --check / --step NAME / --help   passed on to the script
#  Optional: SLOWDNS_BRANCH=<branch> to install from another branch.
##############################################################################

set -o pipefail

REPO="Samwelmushi23/slowdns-manager"
BRANCH="${SLOWDNS_BRANCH:-main}"
SCRIPT_NAME="slowdns_script.sh"
# The ?t=… part skips GitHub's few-minute cache, so an update always gets the newest script
SCRIPT_URL="https://raw.githubusercontent.com/${REPO}/${BRANCH}/${SCRIPT_NAME}?t=$(date +%s)"
SCRIPT_PATH="/usr/local/bin/${SCRIPT_NAME}"

if [[ -t 1 ]]; then
    C1=$'\e[38;5;45m' GRN=$'\e[38;5;84m' RED=$'\e[38;5;203m' GRY=$'\e[38;5;245m'
    GOLD=$'\e[1;38;5;220m' WHT=$'\e[1;38;5;255m' NC=$'\e[0m'
else
    C1="" GRN="" RED="" GRY="" GOLD="" WHT="" NC=""
fi

ok()   { printf '  %s✔%s %s\n' "$GRN" "$NC" "$1"; }
fail() { printf '  %s✖%s %s\n' "$RED" "$NC" "$1"; }

echo ""
printf '  %s╔═╗╦  ╔═╗╦ ╦╔╦╗╔╗╔╔═╗%s\n' "$C1" "$NC"
printf '  %s╚═╗║  ║ ║║║║ ║║║║║╚═╗%s  %sMANAGER%s\n' "$C1" "$NC" "$WHT" "$NC"
printf '  %s╚═╝╩═╝╚═╝╚╩╝═╩╝╝╚╝╚═╝%s  %sinstaller%s\n' "$C1" "$NC" "$GRY" "$NC"
printf '  %sDNSTT · V2RAY · SSH%s   %sby THE KING%s 👑\n' "$C1" "$NC" "$GOLD" "$NC"
printf '  %s────────────────────────────────────%s\n\n' "$GRY" "$NC"

if [[ $EUID -ne 0 ]]; then
    fail "Run as root:  sudo bash install.sh"
    exit 1
fi
if [[ ! -f /etc/debian_version ]]; then
    fail "Debian / Ubuntu only"
    exit 1
fi
ok "Running as root on $(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-Debian/Ubuntu}")"

if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
    printf '  %s…%s installing curl\n' "$C1" "$NC"
    apt-get update -qq >/dev/null 2>&1
    apt-get install -y -qq curl >/dev/null 2>&1 || { fail "Could not install curl"; exit 1; }
fi

tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
if command -v curl >/dev/null 2>&1; then
    curl -fsSL "$SCRIPT_URL" -o "$tmp"
else
    wget -qO "$tmp" "$SCRIPT_URL"
fi
if [[ ! -s "$tmp" ]] || ! head -1 "$tmp" | grep -q '^#!/bin/bash' || ! bash -n "$tmp"; then
    fail "Download failed or file is not a valid script"
    printf '    %s%s%s\n' "$GRY" "$SCRIPT_URL" "$NC"
    exit 1
fi
ok "Downloaded slowdns_script.sh ($BRANCH)"

install -m 755 "$tmp" "$SCRIPT_PATH"
for cmd in slowdns menu; do
    ln -sf "$SCRIPT_PATH" "/usr/local/bin/$cmd"
done
ok "Installed — open with ${WHT}menu${NC} or ${WHT}slowdns${NC}"
echo ""

if [[ "${1:-}" == "--no-menu" ]]; then
    printf '  %sStep-by-step install, one at a time:%s\n' "$GRY" "$NC"
    for step in packages go dnstt xray tuning ssh; do
        printf '    %sslowdns --step %s%s\n' "$WHT" "$step" "$NC"
    done
    printf '  %sthen%s %smenu%s %s→ 1 Install / Reinstall%s\n' "$GRY" "$NC" "$WHT" "$NC" "$GRY" "$NC"
    printf '  %sProgress any time:%s %sslowdns --check%s\n\n' "$GRY" "$NC" "$WHT" "$NC"
    exit 0
fi

sleep 1
exec bash "$SCRIPT_PATH" "$@"
