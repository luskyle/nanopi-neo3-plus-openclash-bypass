#!/bin/sh
set -eu

# Manage exact MAC ignore rules for DHCP on OpenWrt/FriendlyWrt.
# Run as root on the router. This script never changes the DHCP pool or options.

usage() {
  cat <<'EOF'
Usage (on OpenWrt/FriendlyWrt as root):
  openwrt-dhcp-guard.sh list
  openwrt-dhcp-guard.sh add <MAC> [rule-name]
  openwrt-dhcp-guard.sh remove <MAC>

Only pass a full, verified MAC belonging to the router/CPE itself. Never pass
a downstream client's MAC and never ignore an entire vendor OUI.
EOF
}

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

normalize_mac() {
  case "$1" in
    [0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]) ;;
    *) die "invalid MAC (expected six colon-separated octets): $1" ;;
  esac
  printf '%s\n' "$1" | tr 'abcdef' 'ABCDEF'
}

matching_sections() {
  uci show dhcp | awk -v wanted="$1" '
    /^dhcp\.@host\[[0-9]+\]\.mac=/ {
      value = $0
      sub(/^[^=]*=/, "", value)
      quote = sprintf("%c", 39)
      dquote = sprintf("%c", 34)
      if (substr(value, 1, 1) == quote || substr(value, 1, 1) == dquote) value = substr(value, 2)
      if (substr(value, length(value), 1) == quote || substr(value, length(value), 1) == dquote) value = substr(value, 1, length(value) - 1)
      if (toupper(value) == wanted) {
        section = $0
        sub(/\.mac=.*/, "", section)
        sub(/^dhcp\./, "", section)
        print section
      }
    }
  '
}

generated_config() {
  for file in /var/etc/dnsmasq.conf.*; do
    if [ -f "$file" ]; then
      printf '%s\n' "$file"
      return 0
    fi
  done
  return 1
}

restart_dnsmasq() {
  /etc/init.d/dnsmasq restart >/dev/null 2>&1
}

rollback() {
  backup=$1
  reason=$2
  cp -p "$backup" /etc/config/dhcp
  restart_dnsmasq || true
  printf 'ERROR: %s; restored %s and restarted dnsmasq\n' "$reason" "$backup" >&2
  exit 1
}

validate_service() {
  backup=$1
  mac=$2
  expected_present=$3
  cfg=$(generated_config) || rollback "$backup" "no generated dnsmasq config found"
  if ! dnsmasq --test -C "$cfg" >/dev/null 2>&1; then
    rollback "$backup" "generated dnsmasq config failed syntax check"
  fi
  present=0
  if grep -Fiq "dhcp-host=$mac," "$cfg"; then
    present=1
  fi
  if [ "$expected_present" = 1 ] && [ "$present" != 1 ]; then
    rollback "$backup" "new ignore rule is absent from $cfg"
  fi
  if [ "$expected_present" = 0 ] && [ "$present" = 1 ]; then
    rollback "$backup" "MAC is still present in $cfg"
  fi
}

ACTION=${1:-}
[ -n "$ACTION" ] || { usage >&2; exit 2; }

case "$ACTION" in
  -h|--help|help)
    usage
    exit 0
    ;;
esac

[ "$(id -u)" = 0 ] || die "run as root on OpenWrt/FriendlyWrt"
command -v uci >/dev/null 2>&1 || die "uci not found; run this on OpenWrt/FriendlyWrt"
[ -x /etc/init.d/dnsmasq ] || die "/etc/init.d/dnsmasq not found"
command -v dnsmasq >/dev/null 2>&1 || die "dnsmasq not found"

case "$ACTION" in
  list)
    [ "$#" -eq 1 ] || { usage >&2; exit 2; }
    rules=$(uci show dhcp | grep -E '^dhcp\.@host\[[0-9]+\]\.(name|mac|ip)=' || true)
    if [ -n "$rules" ]; then
      printf '%s\n' "$rules"
    else
      printf 'No dhcp host rules found.\n'
    fi
    ;;

  add)
    [ "$#" -ge 2 ] && [ "$#" -le 3 ] || { usage >&2; exit 2; }
    mac=$(normalize_mac "$2")
    name=${3:-cpe-self-ignore-$(printf '%s' "$mac" | tr 'A-F:' 'a-f-')}
    printf '%s\n' "$name" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9._-]*$' || die "invalid rule name: $name"

    sections=$(matching_sections "$mac")
    if [ -n "$sections" ]; then
      first=$(printf '%s\n' "$sections" | head -n 1)
      current=$(uci -q get "dhcp.$first.ip" || true)
      count=$(printf '%s\n' "$sections" | wc -l | tr -d ' ')
      if [ "$count" = 1 ] && [ "$current" = ignore ]; then
        printf 'MAC %s is already ignored by %s.\n' "$mac" "$first"
        exit 0
      fi
      die "MAC $mac already has a non-ignore or duplicate dhcp host rule; inspect it with list"
    fi

    backup="/root/dhcp.backup.$(date +%Y%m%d-%H%M%S)"
    cp -p /etc/config/dhcp "$backup"
    section=$(uci add dhcp host) || rollback "$backup" "uci add failed"
    uci set "dhcp.$section.name=$name" || rollback "$backup" "failed to set rule name"
    uci set "dhcp.$section.mac=$mac" || rollback "$backup" "failed to set MAC"
    uci set "dhcp.$section.ip=ignore" || rollback "$backup" "failed to set ignore action"
    uci commit dhcp || rollback "$backup" "uci commit failed"
    restart_dnsmasq || rollback "$backup" "dnsmasq restart failed"
    validate_service "$backup" "$mac" 1
    printf 'Added: %s -> %s (ignore).\nBackup: %s\n' "$mac" "$name" "$backup"
    ;;

  remove)
    [ "$#" -eq 2 ] || { usage >&2; exit 2; }
    mac=$(normalize_mac "$2")
    sections=$(matching_sections "$mac")
    [ -n "$sections" ] || die "no dhcp host rule found for $mac"
    for section in $sections; do
      current=$(uci -q get "dhcp.$section.ip" || true)
      [ "$current" = ignore ] || die "$section for $mac is not an ignore rule; refusing to delete it"
    done
    backup="/root/dhcp.backup.$(date +%Y%m%d-%H%M%S)"
    cp -p /etc/config/dhcp "$backup"
    while :; do
      sections=$(matching_sections "$mac")
      [ -n "$sections" ] || break
      first=$(printf '%s\n' "$sections" | head -n 1)
      uci delete "dhcp.$first" || rollback "$backup" "failed to delete $first"
    done
    uci commit dhcp || rollback "$backup" "uci commit failed"
    restart_dnsmasq || rollback "$backup" "dnsmasq restart failed"
    validate_service "$backup" "$mac" 0
    printf 'Removed dhcp host rule(s) for %s.\nBackup: %s\n' "$mac" "$backup"
    ;;

  *)
    usage >&2
    exit 2
    ;;
esac
