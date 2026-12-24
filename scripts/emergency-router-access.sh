#!/usr/bin/env bash
set -euo pipefail

IFACE="${1:-eno1}"
ROUTER_IP="${2:-${ROUTER_IP:-192.168.9.1}}"
HOST_IP="${HOST_IP:-$(printf '%s' "$ROUTER_IP" | awk -F. '{print $1"."$2"."$3".222"}')}"
PREFIX="${PREFIX:-24}"
PROFILE="${PROFILE:-router-emergency}"

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

command -v nmcli >/dev/null 2>&1 || die "nmcli (NetworkManager) is required"
command -v curl >/dev/null 2>&1 || die "curl is required"
command -v awk >/dev/null 2>&1 || die "awk is required"

ip link show dev "$IFACE" >/dev/null 2>&1 || die "interface not found: $IFACE"

if ! ip link show dev "$IFACE" | grep -q 'LOWER_UP'; then
  die "$IFACE has no link. Connect it directly to a main-router LAN port first."
fi

router_prefix="${ROUTER_IP%.*}"
host_prefix="${HOST_IP%.*}"
if [ "$router_prefix" != "$host_prefix" ]; then
  die "ROUTER_IP and HOST_IP must be in the same /24: $ROUTER_IP vs $HOST_IP"
fi

if nmcli -t -f NAME connection show | grep -Fxq "$PROFILE"; then
  nmcli connection modify "$PROFILE" \
    connection.interface-name "$IFACE" \
    ipv4.method manual \
    ipv4.addresses "$HOST_IP/$PREFIX" \
    ipv4.gateway "" \
    ipv4.dns "" \
    ipv4.never-default yes \
    ipv6.method disabled \
    connection.autoconnect no
else
  nmcli connection add \
    type ethernet \
    ifname "$IFACE" \
    con-name "$PROFILE" \
    ipv4.method manual \
    ipv4.addresses "$HOST_IP/$PREFIX" \
    ipv4.never-default yes \
    ipv6.method disabled \
    connection.autoconnect no
fi

nmcli connection up "$PROFILE"

printf '\nInterface address:\n'
ip -4 -br addr show "$IFACE"

printf '\nDefault route (must stay on WiFi/hotspot):\n'
ip route show default || true

printf '\nTesting http://%s/ through %s only...\n' "$ROUTER_IP" "$IFACE"
if curl --noproxy '*' --interface "$IFACE" \
  -sS -o /dev/null --connect-timeout 4 --max-time 8 \
  -w "router_http=%{http_code}\n" "http://$ROUTER_IP/"; then
  printf '\nNEXT: open http://%s in a browser, enable main-router DHCP, save, then restore clients.\n' "$ROUTER_IP"
  printf 'The temporary profile is %s; it does not replace your WiFi default route.\n' "$PROFILE"
else
  printf '\nThe wired link is up, but http://%s did not respond.\n' "$ROUTER_IP" >&2
  printf 'Try the router actual gateway (for example: ROUTER_IP=192.168.8.1 %s %s).\n' "$0" "$IFACE" >&2
  exit 1
fi

