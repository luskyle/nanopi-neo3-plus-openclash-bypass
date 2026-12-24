#!/bin/sh
set -eu

usage() {
  cat <<'EOF'
Usage:
  migrate-nanopi-subnet.sh <new-ipv4> <gateway-ipv4> [reboot]

Environment overrides:
  NETMASK=255.255.255.0
  START=100
  LIMIT=150
  LEASETIME=12h

This script runs on the OpenWrt/FriendlyWrt device as root.
It assumes a /24 subnet and a single eth0 LAN.
EOF
}

valid_ipv4() {
  printf '%s\n' "$1" | awk -F. '
    NF != 4 { exit 1 }
    {
      for (i = 1; i <= 4; i++) {
        if ($i !~ /^[0-9]+$/ || $i < 0 || $i > 255) exit 1
      }
    }
  '
}

NEW_IP="${1:-}"
GATEWAY="${2:-}"
ACTION="${3:-}"
NETMASK="${NETMASK:-255.255.255.0}"
START="${START:-100}"
LIMIT="${LIMIT:-150}"
LEASETIME="${LEASETIME:-12h}"

if [ -z "$NEW_IP" ] || [ -z "$GATEWAY" ]; then
  usage >&2
  exit 2
fi

valid_ipv4 "$NEW_IP" || { echo "Invalid new IPv4: $NEW_IP" >&2; exit 2; }
valid_ipv4 "$GATEWAY" || { echo "Invalid gateway IPv4: $GATEWAY" >&2; exit 2; }
[ "$NETMASK" = "255.255.255.0" ] || { echo "This script currently supports /24 only" >&2; exit 2; }

if [ "${NEW_IP%.*}" != "${GATEWAY%.*}" ]; then
  echo "New IP and gateway must be in the same /24" >&2
  exit 2
fi

[ "$(id -u)" = "0" ] || { echo "Run as root on NanoPi" >&2; exit 1; }
command -v uci >/dev/null 2>&1 || { echo "uci not found: run this on OpenWrt/FriendlyWrt" >&2; exit 1; }
command -v fw4 >/dev/null 2>&1 || { echo "fw4 not found" >&2; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="/root/openwrt-config-before-subnet-${STAMP}.tar.gz"

echo "Backing up /etc/config to $BACKUP"
tar -czf "$BACKUP" /etc/config
chmod 600 "$BACKUP"

echo "Updating LAN to $NEW_IP/24 via $GATEWAY"
uci set network.lan.device='eth0'
uci set network.lan.proto='static'
uci set network.lan.ipaddr="$NEW_IP"
uci set network.lan.netmask="$NETMASK"
uci set network.lan.gateway="$GATEWAY"
uci set network.lan.dns="$GATEWAY"
uci set network.lan.ipv6='0'
uci set network.lan.delegate='0'
uci -q delete network.lan.ip6assign || true
uci commit network

echo "Updating DHCP pool and options 3/6"
while uci -q delete dhcp.lan.dhcp_option; do :; done
uci add_list dhcp.lan.dhcp_option="3,$NEW_IP"
uci add_list dhcp.lan.dhcp_option="6,$NEW_IP"
uci set dhcp.lan.interface='lan'
uci set dhcp.lan.start="$START"
uci set dhcp.lan.limit="$LIMIT"
uci set dhcp.lan.leasetime="$LEASETIME"
uci set dhcp.lan.dhcpv4='server'
uci -q delete dhcp.lan.ignore || true
uci set dhcp.lan.dhcpv6='disabled'
uci set dhcp.lan.ra='disabled'
uci set dhcp.lan.ndp='disabled'
uci commit dhcp

echo "Validating firewall configuration"
fw4 check

echo
echo "New network configuration:"
uci show network | grep -E 'network\.lan\.(device|proto|ipaddr|netmask|gateway|dns|ipv6|delegate)=' || true
uci show dhcp.lan | grep -E 'dhcp\.lan\.(start|limit|leasetime|dhcpv4|dhcp_option|ignore)=' || true
echo "Backup: $BACKUP"

if [ "$ACTION" = "reboot" ]; then
  echo "Rebooting..."
  sync
  reboot
else
  echo "Changes committed. Reboot when ready: reboot"
fi

