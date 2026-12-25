#!/bin/sh
# Read-only DHCP evidence collector for OpenWrt/FriendlyWrt.
# Run on the router: sh openwrt-dhcp-doctor.sh > /tmp/dhcp-report.txt

set -u

section() {
  printf '\n===== %s =====\n' "$1"
}

section "time and uptime"
date
uptime 2>/dev/null || true
uname -a 2>/dev/null || true

section "IPv4 interfaces and routes"
if command -v ip >/dev/null 2>&1; then
  ip -br -4 addr 2>/dev/null || true
  ip -4 route show 2>/dev/null || true
else
  printf 'ip command unavailable\n'
fi

section "DHCP UCI"
if command -v uci >/dev/null 2>&1; then
  uci show dhcp 2>/dev/null | grep -E '^dhcp\.(lan|@dnsmasq\[[0-9]+\]|@host\[[0-9]+\])' || true
else
  printf 'uci command unavailable\n'
fi

section "generated dnsmasq DHCP directives"
found_generated=0
for file in /var/etc/dnsmasq.conf.*; do
  if [ -f "$file" ]; then
    found_generated=1
    printf '%s\n' "-- $file"
    grep -E '^(dhcp-authoritative|dhcp-range|dhcp-host|dhcp-option|dhcp-ignore|dhcp-leasefile)' "$file" || true
  fi
done
[ "$found_generated" = 1 ] || printf 'No generated dnsmasq config found.\n'

section "dnsmasq process and DHCP listener"
pgrep -af '[d]nsmasq' 2>/dev/null || true
if command -v netstat >/dev/null 2>&1; then
  netstat -lunp 2>/dev/null | grep -E ':(67|68)[[:space:]]' || printf 'No UDP/67 or UDP/68 listener found.\n'
elif command -v ss >/dev/null 2>&1; then
  ss -lunp 2>/dev/null | grep -E ':(67|68)[[:space:]]' || printf 'No UDP/67 or UDP/68 listener found.\n'
else
  printf 'Neither netstat nor ss is available.\n'
fi

section "active IPv4 leases"
if [ -s /tmp/dhcp.leases ]; then
  cat /tmp/dhcp.leases
else
  printf 'No entries in /tmp/dhcp.leases (file empty or absent).\n'
fi

section "IPv4 neighbors"
if command -v ip >/dev/null 2>&1; then
  ip -4 neigh show 2>/dev/null || true
fi

section "recent DHCP protocol events"
if command -v logread >/dev/null 2>&1; then
  logread 2>/dev/null | grep -Ei 'dnsmasq-dhcp.*DHCP(DISCOVER|OFFER|REQUEST|ACK|NAK|DECLINE|RELEASE|INFORM)' | tail -n 120 || true
else
  printf 'logread unavailable\n'
fi

section "how to read this report"
cat <<'EOF'
- ignored: match the full MAC against exact dhcp-host rules; do not infer from a rule name.
- OFFER without REQUEST/ACK: a lease was offered, not completed.
- ACK plus a lease line: the DHCP exchange completed.
- no client DISCOVER: first check whether clients are static and on the same L2 as the router.
- address obtained but no Internet: investigate option 3, upstream forwarding, DNS and proxy separately.
EOF
