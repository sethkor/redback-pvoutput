#!/bin/bash
# Runs redback-pvoutput.sh against a stub curl: no network and no real credentials.
# Usage: tests/test.sh (needs bash, jq, bc, base64, and GNU date, as gdate on macOS)
set -u

here=$(cd "$(dirname "$0")" && pwd)
script="$here/../redback-pvoutput.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fails=0

mkdir "$work/bin"
cat >"$work/bin/curl" <<'STUB'
#!/bin/bash
# Stub curl: saves each call's arguments, one per line, and answers by URL.
n=$(find "$STUB_LOG" -name 'call-*' | wc -l | tr -d ' ')
printf '%s\n' "$@" >"$STUB_LOG/call-$n"
for arg in "$@"; do
  case $arg in
    */Auth/token) echo '{"access_token":"stub-token"}'; exit 0 ;;
    */EnergyData\?*) echo '{"Data":["site-1"]}'; exit 0 ;;
    */EnergyData/site-1/Dynamic) echo "$STUB_DYNAMIC"; exit 0 ;;
    *pvoutput.org*) printf '%s%s' "$STUB_PV_BODY" "$STUB_PV_CODE"; exit 0 ;;
  esac
done
echo "stub curl: unexpected call: $*" >&2
exit 1
STUB
chmod +x "$work/bin/curl"

dynamic() { # dynamic <kW>: a Dynamic response at 2026-12-14 01:00 UTC
  printf '{"Data":{"TimestampUtc":"2026-12-14T01:00:00Z","PvPowerInstantaneouskW":%s}}' "$1"
}

# run <name> [VAR=value]...: runs the script with defaults overridden; sets $log and $out
run() {
  local name=$1; shift
  log="$work/$name"
  mkdir "$log"
  out=$(env PATH="$work/bin:$PATH" TZ=UTC STUB_LOG="$log" \
    RB_CLIENT_ID=client RB_CLIENT_SECRET=secret \
    PVOUTPUT_API_KEY=pv-key PVOUTPUT_SYSTEM_ID=12345 \
    STUB_DYNAMIC="$(dynamic 1.5)" STUB_PV_BODY='OK 200: Added Status' STUB_PV_CODE=200 \
    "$@" bash "$script" 2>&1)
}

call_to() { grep -l -e "$1" "$log"/call-* 2>/dev/null | head -n 1; }

pass() { echo "ok   $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }

expect_arg() { # expect_arg <test> <call file> <exact argument>
  if [[ -n $2 ]] && grep -qxF -e "$3" "$2"; then pass "$1"; else fail "$1: no argument '$3'"; fi
}

# 1. Long credentials (issue #6): GNU base64 wraps at 76 characters, which split the header
long_id=$(printf 'i%.0s' {1..60})
long_secret=$(printf 's%.0s' {1..60})
run long-credentials RB_CLIENT_ID="$long_id" RB_CLIENT_SECRET="$long_secret"
auth=$(call_to 'Auth/token')
basic=$(grep '^Authorization: Basic ' "$auth" | head -n 1)
basic=${basic#Authorization: Basic }
if [[ $(printf '%s' "$basic" | base64 -d 2>/dev/null) == "$long_id:$long_secret" ]]; then
  pass 'long credentials: the Basic auth header is one line and decodes to id:secret'
else
  fail "long credentials: the Basic auth header was '$basic'"
fi

# 2. Generation above zero is uploaded with the site's local date, time and power in watts
run upload
pv=$(call_to 'pvoutput.org')
expect_arg 'upload: date' "$pv" 'd=20261214'
expect_arg 'upload: time' "$pv" 't=01:00'
expect_arg 'upload: power in watts' "$pv" 'v2=1500'
expect_arg 'upload: API key header' "$pv" 'X-Pvoutput-Apikey: pv-key'
expect_arg 'upload: system ID header' "$pv" 'X-Pvoutput-SystemId: 12345'
expect_arg 'upload: bearer token used for the site' "$(call_to 'Dynamic')" 'Authorization: Bearer stub-token'
if [[ -z $out ]]; then pass 'upload: a 200 prints nothing'; else fail "upload: printed '$out'"; fi

# 3. A quote in a credential stays data (the upload used to be built as a string and eval'd)
run quoted-key PVOUTPUT_API_KEY="pv'key\"x"
expect_arg 'quoted key: sent unchanged' "$(call_to 'pvoutput.org')" "X-Pvoutput-Apikey: pv'key\"x"

# 4. No generation, nothing uploaded
run zero-power STUB_DYNAMIC="$(dynamic 0)"
if [[ -z $(call_to 'pvoutput.org') ]]; then pass 'zero power: no upload'; else fail 'zero power: uploaded'; fi

# 5. PVOutput refusing the upload is reported
run refused STUB_PV_BODY='Bad request 400: Invalid API Key' STUB_PV_CODE=401
if [[ $out == *'PVOutput Response: Bad request 400: Invalid API Key401'* ]]; then
  pass 'refused: the response is printed'
else
  fail "refused: printed '$out'"
fi

if ((fails)); then echo "$fails failed"; exit 1; fi
echo 'all passed'
