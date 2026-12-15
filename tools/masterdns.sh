#!/usr/bin/env bash
# masterdns.sh — EXPERIMENTAL: run a MasterDnsVPN server beside dnstt.
#
# MasterDnsVPN (https://github.com/masterking32/MasterDnsVPN) is an open-source
# DNS tunnel that can spread traffic over several resolvers at once. This helper
# builds it from source, runs it on its own subdomain and UDP port 5300, and
# sends only the DNS queries for that subdomain to it. dnstt keeps port 53 and
# everything else, so existing clients keep working.
#
#   bash masterdns.sh install m.yourdomain.com   build, configure, start
#   bash masterdns.sh status                      service, rules, key, log
#   bash masterdns.sh remove                      stop and remove everything
#
# DNS: add an NS record  m -> ns.yourdomain.com  (same ns A record as dnstt).
set -uo pipefail

DIR=/opt/masterdnsvpn
SRC=/opt/masterdnsvpn-src
PORT=5300
UNIT=/etc/systemd/system/masterdnsvpn.service
RULES="$DIR/rules.sh"
REPO=https://github.com/masterking32/MasterDnsVPN.git
export PATH="$PATH:/usr/local/go/bin" GOTOOLCHAIN=auto

G=$'\e[32m' R=$'\e[31m' Y=$'\e[33m' C=$'\e[36m' N=$'\e[0m'
ok()   { printf '  %s✔%s %s\n' "$G" "$N" "$*"; }
err()  { printf '  %s✘%s %s\n' "$R" "$N" "$*"; }
info() { printf '  %s•%s %s\n' "$C" "$N" "$*"; }
die()  { err "$*"; exit 1; }

[[ $EUID -eq 0 ]] || die "Run as root"

# Wire-format name as an iptables hex pattern: m.example.com -> |01|m|07|example|03|com|00|
hex_name() {
    local d="${1%.}" out="" l
    IFS=. read -ra parts <<< "$d"
    for l in "${parts[@]}"; do out+=$(printf '|%02x|%s' "${#l}" "$l"); done
    printf '%s|00|' "$out"
}

write_rules() { # domain
    local hex; hex=$(hex_name "$1")
    cat > "$RULES" << EOF
#!/bin/sh
# Send DNS queries for $1 to MasterDnsVPN on port $PORT.
# raw ACCEPT keeps these packets tracked (dnstt NOTRACKs the rest of UDP 53),
# because REDIRECT needs connection tracking for the replies.
M="-p udp --dport 53 -m string --algo bm --icase --hex-string $hex"
while iptables -t raw -D PREROUTING \$M -j ACCEPT 2>/dev/null; do :; done
while iptables -t nat -D PREROUTING \$M -j REDIRECT --to-ports $PORT 2>/dev/null; do :; done
[ "\${1:-}" = "off" ] && exit 0
iptables -t raw -I PREROUTING 1 \$M -j ACCEPT
iptables -t nat -I PREROUTING 1 \$M -j REDIRECT --to-ports $PORT
EOF
    chmod 755 "$RULES"
}

install() {
    local domain="${1:-}"
    [[ -n "$domain" ]] || die "Usage: bash masterdns.sh install m.yourdomain.com"
    domain="${domain%.}"
    echo ""; printf '  %sMasterDnsVPN (experimental)%s  domain %s%s%s, port %s\n\n' "$Y" "$N" "$C" "$domain" "$N" "$PORT"

    command -v go >/dev/null || die "Go not found — run: slowdns --step go"
    if [[ -d "$SRC/.git" ]]; then
        git -C "$SRC" pull -q --ff-only || die "git pull failed"
    else
        git clone -q --depth 1 "$REPO" "$SRC" || die "git clone failed"
    fi
    ok "Source: $(git -C "$SRC" log -1 --format='%h %cs')"

    mkdir -p "$DIR"
    info "Building the server (first build can take a few minutes)..."
    ( cd "$SRC" && go build -o "$DIR/masterdnsvpn-server.new" ./cmd/server ) > "$DIR/build.log" 2>&1 \
        || { tail -n 15 "$DIR/build.log"; die "Build failed (see $DIR/build.log)"; }
    mv "$DIR/masterdnsvpn-server.new" "$DIR/masterdnsvpn-server"
    ok "Built $DIR/masterdnsvpn-server"

    if [[ ! -f "$DIR/server_config.toml" ]]; then
        cp "$SRC/server_config.toml.simple" "$DIR/server_config.toml"
    fi
    sed -i -E "s|^DOMAIN[[:space:]]*=.*$|DOMAIN = [\"$domain\"]|;
               s|^UDP_PORT[[:space:]]*=.*$|UDP_PORT = $PORT|;
               s|^UDP_HOST[[:space:]]*=.*$|UDP_HOST = \"\"|" "$DIR/server_config.toml"
    ok "Config: $DIR/server_config.toml"

    write_rules "$domain"
    cat > "$UNIT" << EOF
[Unit]
Description=MasterDnsVPN server (experimental, $domain)
After=network-online.target dnstt.service slowdns-iptables.service
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=$DIR
ExecStartPre=$RULES
ExecStart=$DIR/masterdnsvpn-server -config $DIR/server_config.toml
ExecStopPost=$RULES off
Restart=always
RestartSec=3
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable masterdnsvpn >/dev/null 2>&1
    systemctl restart masterdnsvpn
    sleep 3
    systemctl is-active --quiet masterdnsvpn && ok "Service running" || { journalctl -u masterdnsvpn -n 15 --no-pager -o cat; die "Service failed"; }
    status
}

status() {
    echo ""
    systemctl is-active --quiet masterdnsvpn && ok "masterdnsvpn running" || err "masterdnsvpn not running"
    iptables -t nat -S PREROUTING 2>/dev/null | grep -q "to-ports $PORT" && ok "DNS redirect rule active" || err "DNS redirect rule missing"
    grep -m1 '^DOMAIN' "$DIR/server_config.toml" 2>/dev/null | sed 's/^/  • /'
    if [[ -s "$DIR/encrypt_key.txt" ]]; then
        printf '  %s•%s Encryption key:\n\n    %s%s%s\n\n' "$C" "$N" "$G" "$(cat "$DIR/encrypt_key.txt")" "$N"
    else
        err "No encrypt_key.txt yet (the server writes it on first start)"
    fi
    echo "  --- last log lines ---"
    journalctl -u masterdnsvpn -n 8 --no-pager -o cat 2>/dev/null | sed 's/^/  /'
}

remove() {
    systemctl disable --now masterdnsvpn >/dev/null 2>&1 || true
    [[ -x "$RULES" ]] && "$RULES" off
    rm -f "$UNIT"; systemctl daemon-reload
    rm -rf "$DIR" "$SRC"
    ok "MasterDnsVPN removed (dnstt untouched)"
}

case "${1:-}" in
    install) install "${2:-}" ;;
    status)  status ;;
    remove)  remove ;;
    *) echo "Usage: bash masterdns.sh install DOMAIN | status | remove"; exit 1 ;;
esac
