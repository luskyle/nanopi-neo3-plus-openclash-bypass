#!/usr/bin/env bash
set -u

NANOPI_IP="${1:-192.168.9.250}"
failures=0

pass() {
  printf '[PASS] %s\n' "$*"
}

warn() {
  printf '[WARN] %s\n' "$*"
}

fail() {
  printf '[FAIL] %s\n' "$*"
  failures=$((failures + 1))
}

echo "== Routes =="
ip -4 route show default || true
gateways="$(ip -4 route show default | awk '{for (i=1;i<=NF;i++) if ($i=="via") print $(i+1)}')"
if printf '%s\n' "$gateways" | grep -Fxq "$NANOPI_IP"; then
  pass "default route uses NanoPi $NANOPI_IP"
elif [ -n "$gateways" ]; then
  warn "default gateways: $(printf '%s ' $gateways). Client may still be using main router."
else
  fail "no IPv4 default route"
fi

echo
echo "== NanoPi management =="
if curl --noproxy '*' -sS -o /dev/null --connect-timeout 4 --max-time 8 \
  -w 'LuCI http=%{http_code} time=%{time_total}s\n' "http://$NANOPI_IP/"; then
  pass "NanoPi LuCI reachable"
else
  fail "NanoPi LuCI unreachable at $NANOPI_IP"
fi

echo
echo "== DNS through NanoPi =="
if command -v dig >/dev/null 2>&1; then
  answer="$(dig +time=3 +tries=1 "@$NANOPI_IP" www.baidu.com A +short 2>/dev/null | head -n 1)"
  if [ -n "$answer" ]; then
    pass "DNS via $NANOPI_IP answered: $answer"
  else
    fail "DNS via $NANOPI_IP returned no answer"
  fi
else
  warn "dig not installed; skipping direct DNS query"
fi

echo
echo "== HTTPS through system route (no local app proxy) =="
check_url() {
  local label="$1"
  local url="$2"
  local expected="$3"
  local result
  local http_code
  if result="$(curl --noproxy '*' -4 -sS -o /dev/null \
    --connect-timeout 6 --max-time 25 \
    -w '%{http_code} %{time_total}' "$url" 2>&1)"; then
    http_code="${result%% *}"
    if [ "$http_code" = "$expected" ]; then
      pass "$label http=$http_code time=${result#* }s"
    else
      fail "$label unexpected http=$http_code"
    fi
  else
    fail "$label request failed: $result"
  fi
}

check_url "Baidu (direct rule)" "https://www.baidu.com/" "200"
check_url "Google (proxy rule)" "https://www.google.com/generate_204" "204"
check_url "YouTube home (streaming group)" "https://www.youtube.com/" "200"
check_url "Googlevideo redirector (streaming group)" "https://redirector.googlevideo.com/generate_204" "204"

echo
echo "== IPv6 check =="
if command -v ip >/dev/null 2>&1; then
  global_v6="$(ip -6 addr show scope global 2>/dev/null | grep -c 'inet6' || true)"
  if [ "$global_v6" = "0" ]; then
    pass "no global IPv6 address on client"
  else
    warn "client has $global_v6 global IPv6 address(es); IPv6 may bypass IPv4 OpenClash"
  fi
fi

echo
if [ "$failures" -eq 0 ]; then
  echo "RESULT: basic bypass checks passed"
  exit 0
fi

echo "RESULT: $failures check(s) failed"
exit 1

