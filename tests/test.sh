#!/bin/bash
# Runs redback-pvoutput.sh against a stub curl: no network and no real credentials.
# Usage: tests/test.sh (needs bash, jq, base64, and GNU date, as gdate on macOS)
# TEST_BASH: the bash that runs the script (default: the first on PATH)
set -u

here=$(cd "$(dirname "$0")" && pwd)
script="$here/../redback-pvoutput.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fails=0

mkdir "$work/bin"
cat >"$work/bin/curl" <<'STUB'
#!/bin/bash
# Stub curl. Saves each call's arguments, one per line, to call-N.args, and the headers it was given as
# config on stdin (--config -) to call-N.headers, unescaped; then answers by URL, as --write-out '\n%{http_code}'
# would: the body, a line break, the status.
n=$(find "$STUB_LOG" -name 'call-*.args' | wc -l | tr -d ' ')
printf '%s\n' "$@" >"$STUB_LOG/call-$n.args"
# The answer below is what curl prints with this --write-out, and only with it
if [[ $'\n'"$(printf '%s\n' "$@")"$'\n' != *$'\n--write-out\n\\n%{http_code}\n'* ]]; then
  echo "stub curl: no --write-out '\\n%{http_code}'" >&2
  exit 2
fi
: >"$STUB_LOG/call-$n.headers"
if [[ " $* " == *' --config - '* ]]; then
  while IFS= read -r line || [[ -n $line ]]; do
    if [[ $line =~ ^header\ =\ \"(.*)\"$ ]]; then
      v=${BASH_REMATCH[1]}; v=${v//\\\"/\"}; v=${v//\\\\/\\}
      printf '%s\n' "$v" >>"$STUB_LOG/call-$n.headers"
    fi
  done
fi
answer() { # answer <name>: the STUB_<name>_* answer, or curl failing with STUB_<name>_EXIT
  local exit_var="STUB_$1_EXIT" body_var="STUB_$1_BODY" code_var="STUB_$1_CODE"
  if [[ -n ${!exit_var:-} ]]; then printf '\n000'; exit "${!exit_var}"; fi
  printf '%s\n%s' "${!body_var}" "${!code_var:-200}"
  exit 0
}
for arg in "$@"; do
  case $arg in
    */Auth/token) answer TOKEN ;;
    */EnergyData\?*) answer SITES ;;
    */EnergyData/*/Dynamic) answer DYNAMIC ;;
    *pvoutput.org*) answer PV ;;
  esac
done
echo "stub curl: unexpected call: $*" >&2
exit 1
STUB
chmod +x "$work/bin/curl"

dynamic() { # dynamic <kW> [UTC time]: a Dynamic response, at 2026-12-14 01:00 UTC unless given
  printf '{"Data":{"TimestampUtc":"%s","PvPowerInstantaneouskW":%s}}' "${2:-2026-12-14T01:00:00Z}" "$1"
}

# run <name> [VAR=value]...: runs the script with defaults overridden (SCRIPT_ARGS: its options); sets $log, $out
# and $status
run() {
  local name=$1; shift
  log="$work/$name"
  mkdir "$log"
  status=0
  # SCRIPT_ARGS expands in that sh, unquoted, so an empty one passes nothing
  # shellcheck disable=SC2016
  out=$(env PATH="$work/bin:$PATH" TZ=UTC STUB_LOG="$log" \
    RB_CLIENT_ID=stub-client-id RB_CLIENT_SECRET=stub-client-secret \
    PVOUTPUT_API_KEY=pv-key PVOUTPUT_SYSTEM_ID=12345 RB_SITE_ID= \
    STUB_TOKEN_BODY='{"access_token":"stub-token"}' STUB_SITES_BODY='{"Data":["site-1"]}' \
    STUB_DYNAMIC_BODY="$(dynamic 1.5)" STUB_PV_BODY='OK 200: Added Status' STUB_PV_CODE=200 \
    SCRIPT_ARGS= "$@" sh -c 'exec "$0" "$1" $SCRIPT_ARGS' "${TEST_BASH:-bash}" "$script" 2>&1) || status=$?
}

# call_to <pattern>: the first call whose arguments match; call_headers <call>: its headers file
call_to() { grep -l -e "$1" "$log"/call-*.args 2>/dev/null | head -n 1; }
call_headers() { [[ -n $1 ]] && echo "${1%.args}.headers"; }
calls() { find "$log" -name 'call-*.args' | wc -l | tr -d ' '; }

pass() { echo "ok   $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }

expect_line() { # expect_line <test> <file> <exact line>
  if [[ -n $2 ]] && grep -qxF -e "$3" "$2"; then pass "$1"; else fail "$1: no line '$3'"; fi
}
expect_out() { # expect_out <test> <exit status> <text in the output>
  if [[ $status == "$2" && $out == *"$3"* ]]; then pass "$1"; else fail "$1: exit $status, printed '$out'"; fi
}
expect_no_upload() { # expect_no_upload <test>
  if [[ -z $(call_to 'pvoutput.org') ]]; then pass "$1: nothing uploaded"; else fail "$1: uploaded"; fi
}

# 1. Long credentials (issue #6): GNU base64 wraps at 76 characters, which split the header
long_id=$(printf 'i%.0s' {1..60})
long_secret=$(printf 's%.0s' {1..60})
run long-credentials RB_CLIENT_ID="$long_id" RB_CLIENT_SECRET="$long_secret"
basic=$(grep '^Authorization: Basic ' "$(call_headers "$(call_to 'Auth/token')")" | head -n 1)
basic=${basic#Authorization: Basic }
if [[ $(printf '%s' "$basic" | base64 -d 2>/dev/null) == "$long_id:$long_secret" ]]; then
  pass 'long credentials: the Basic auth header is one line and decodes to id:secret'
else
  fail "long credentials: the Basic auth header was '$basic'"
fi

# 2. Generation above zero is uploaded with the local date, time and power in watts
run upload
pv=$(call_to 'pvoutput.org')
expect_line 'upload: date' "$pv" 'd=20261214'
expect_line 'upload: time' "$pv" 't=01:00'
expect_line 'upload: power in watts' "$pv" 'v2=1500'
expect_line 'upload: API key header' "$(call_headers "$pv")" 'X-Pvoutput-Apikey: pv-key'
expect_line 'upload: system ID header' "$(call_headers "$pv")" 'X-Pvoutput-SystemId: 12345'
expect_line 'upload: bearer token used for the site' "$(call_headers "$(call_to 'site-1/Dynamic')")" \
  'Authorization: Bearer stub-token'
if [[ $status == 0 && -z $out ]]; then pass 'upload: a 200 prints nothing'
else fail "upload: exit $status, printed '$out'"; fi

# 3. No credential or token is on curl's command line, where ps shows it
basic=$(printf 'stub-client-id:stub-client-secret' | base64 | tr -d '\n')
leaks=$(grep -l -F -e stub-client -e pv-key -e stub-token -e "$basic" \
  "$log"/call-*.args)
if (($(calls) >= 3)) && [[ -z $leaks ]]; then pass 'no credentials in curl arguments'; else fail "credentials in $leaks"; fi

# 4. Every call has timeouts, so a hung API can't pile up runs
timed=$(grep -l -x -e '--max-time' "$log"/call-*.args | wc -l | tr -d ' ')
if (($(calls) >= 3)) && [[ $timed == "$(calls)" ]]; then pass "timeouts on all $timed calls"; else fail "timeouts on $timed of $(calls) calls"; fi

# 5. A quote or backslash in a credential stays data
run quoted-key PVOUTPUT_API_KEY="pv'key\"x\\y"
expect_line 'quoted key: sent unchanged' "$(call_headers "$(call_to 'pvoutput.org')")" \
  "X-Pvoutput-Apikey: pv'key\"x\\y"

# 6. Power is rounded to whole watts (0.3 kW * 1000 is 300.00000000000006 in floating point)
run rounding STUB_DYNAMIC_BODY="$(dynamic 0.3)"
expect_line 'rounding: 0.3 kW' "$(call_to 'pvoutput.org')" 'v2=300'
run rounding-2 STUB_DYNAMIC_BODY="$(dynamic 2.7184)"
expect_line 'rounding: 2.7184 kW' "$(call_to 'pvoutput.org')" 'v2=2718'

# 7. No generation, nothing uploaded, no error
run zero-power STUB_DYNAMIC_BODY="$(dynamic 0)"
expect_no_upload 'zero power'
expect_out 'zero power: exits 0' 0 ''

# 8. PVOutput refusing the upload is reported, body and status apart, and the exit status is 1
run refused STUB_PV_BODY='Bad request 400: Invalid API Key' STUB_PV_CODE=401
expect_out 'refused: reported' 1 'PVOutput upload: HTTP 401: Bad request 400: Invalid API Key'

# 9. A missing variable stops it before anything is sent
run missing-variable PVOUTPUT_API_KEY=
expect_out 'missing variable: named' 1 'PVOUTPUT_API_KEY'
if [[ $(calls) == 0 ]]; then pass 'missing variable: nothing sent'; else fail "missing variable: $(calls) calls"; fi

# 10. Redback refusing the credentials stops it, with Redback's answer
run bad-credentials STUB_TOKEN_BODY='{"error":"invalid_client"}' STUB_TOKEN_CODE=401
expect_out 'bad credentials: reported' 1 'Redback token: HTTP 401: {"error":"invalid_client"}'
if [[ $(calls) == 1 ]]; then pass 'bad credentials: no more calls'; else fail "bad credentials: $(calls) calls"; fi

# 11. An answer without a token stops it, rather than going on with "Bearer null"
run no-token STUB_TOKEN_BODY='{}'
expect_out 'no token: reported' 1 'no access_token'
if [[ $(calls) == 1 ]]; then pass 'no token: no more calls'; else fail "no token: $(calls) calls"; fi

# 12. curl failing (28: timed out) is reported
run curl-fails STUB_DYNAMIC_EXIT=28
expect_out 'curl fails: reported' 1 'Redback data: curl failed (exit 28)'
expect_no_upload 'curl fails'

# 13. Data without the power reading is reported
run no-power STUB_DYNAMIC_BODY='{"Data":{"TimestampUtc":"2026-12-14T01:00:00Z"}}'
expect_out 'no power: reported' 1 'no Data.PvPowerInstantaneouskW'
expect_no_upload 'no power'

# 14. The date and time are local to TZ, here across midnight UTC
run time-zone TZ=Australia/Perth STUB_DYNAMIC_BODY="$(dynamic 1.5 2026-12-13T20:00:00Z)"
expect_line 'time zone: date' "$(call_to 'pvoutput.org')" 'd=20261214'
expect_line 'time zone: time' "$(call_to 'pvoutput.org')" 't=04:00'

# 15. A timestamp without a zone is still read as UTC
run no-zone TZ=Australia/Perth STUB_DYNAMIC_BODY="$(dynamic 1.5 2026-12-13T20:00:00)"
expect_line 'no zone: read as UTC' "$(call_to 'pvoutput.org')" 't=04:00'

# 16. More than one site, without RB_SITE_ID: stop rather than upload them all to one system
run two-sites STUB_SITES_BODY='{"Data":["site-1","site-2"]}'
expect_out 'two sites: names them' 1 '2 sites (site-1 site-2)'
expect_no_upload 'two sites'

# 17. RB_SITE_ID picks the site, without listing them
run site-id RB_SITE_ID=site-2 STUB_SITES_BODY='{"Data":["site-1","site-2"]}'
if [[ -n $(call_to 'site-2/Dynamic') && -z $(call_to 'EnergyData?') ]]; then
  pass 'site ID: that site, no listing'
else
  fail 'site ID: wrong calls'
fi
expect_line 'site ID: uploaded' "$(call_to 'pvoutput.org')" 'v2=1500'

# 18. A site ID from the API that isn't one is refused, not put in the URL
run bad-site-id STUB_SITES_BODY='{"Data":["../x"]}'
expect_out 'bad site ID from Redback: refused' 1 "'../x' isn't a site ID"
run null-site-id STUB_SITES_BODY='{"Data":[null]}'
expect_out 'null site ID from Redback: refused' 1 'no Data list of site IDs'
if [[ -z $(call_to 'Dynamic') ]]; then pass 'null site ID: no data call'; else fail 'null site ID: data call'; fi

# 19. A bad RB_SITE_ID, or a line break in a variable, stops it before anything is sent
run bad-rb-site-id RB_SITE_ID='a/b'
expect_out 'bad RB_SITE_ID: refused' 1 "RB_SITE_ID 'a/b' isn't a site ID"
run line-break PVOUTPUT_SYSTEM_ID=$'123\nheader = "X: y"'
expect_out 'line break: refused' 1 'PVOUTPUT_SYSTEM_ID contains a line break'
if [[ $(calls) == 0 ]]; then pass 'line break: nothing sent'; else fail "line break: $(calls) calls"; fi

# 20. curl failing on the token (6: couldn't resolve the host) is reported
run token-curl-fails STUB_TOKEN_EXIT=6
expect_out 'token curl fails: reported' 1 'Redback token: curl failed (exit 6)'

# 21. Without GNU date it stops and says how to get it (a gdate that isn't GNU's comes first on PATH)
mkdir "$work/nodate"
printf '#!/bin/sh\necho "date: illegal option -- d" >&2\nexit 1\n' >"$work/nodate/gdate"
chmod +x "$work/nodate/gdate"
run no-gnu-date PATH="$work/nodate:$work/bin:$PATH"
expect_out 'no GNU date: reported' 1 'needs GNU date'

# 22. --dry-run reads Redback, prints the upload and sends nothing to PVOutput, which needs no variables then
run dry-run PVOUTPUT_API_KEY= PVOUTPUT_SYSTEM_ID= SCRIPT_ARGS=--dry-run
expect_out 'dry run: prints the upload' 0 'would upload d=20261214 t=01:00 v2=1500'
expect_out 'dry run: names the site' 0 'site site-1'
expect_no_upload 'dry run'
run dry-run-zero SCRIPT_ARGS=--dry-run STUB_DYNAMIC_BODY="$(dynamic 0)"
expect_out 'dry run, no generation: says so' 0 'nothing would be uploaded'

# 23. An unknown option is refused before anything is sent
run bad-option SCRIPT_ARGS=--bogus
expect_out 'unknown option: refused' 1 "unknown option '--bogus'"
if [[ $(calls) == 0 ]]; then pass 'unknown option: nothing sent'; else fail "unknown option: $(calls) calls"; fi

# 24. The other readings go up too: lifetime energy (Wh, c1=1), consumption power (generation + import - export +
# battery discharge), inverter temperature and the average phase voltage
full='{"Data":{"TimestampUtc":"2026-12-14T01:00:00Z","PvPowerInstantaneouskW":2.5,"PvAllTimeEnergykWh":12345.6,
"LoadAllTimeEnergykWh":2000.25,"InverterTemperatureC":45.95,"BatteryPowerNegativeIsChargingkW":-1.0,"Phases":[
{"VoltageInstantaneousV":233.1,"ActiveImportedPowerInstantaneouskW":0,"ActiveExportedPowerInstantaneouskW":0.3},
{"VoltageInstantaneousV":235.3,"ActiveImportedPowerInstantaneouskW":0.1,"ActiveExportedPowerInstantaneouskW":0.2},
{"VoltageInstantaneousV":236.1,"ActiveImportedPowerInstantaneouskW":0,"ActiveExportedPowerInstantaneouskW":0.1}]}}'
run all-readings STUB_DYNAMIC_BODY="$full"
pv=$(call_to 'pvoutput.org')
for line in v2=2500 v1=12345600 v3=2000250 c1=1 v4=1000 v5=46.0 v6=234.8; do
  expect_line "all readings: $line" "$pv" "$line"
done

# 25. At night, with no generation, consumption still goes up, with v2=0
night='{"Data":{"TimestampUtc":"2026-12-14T12:00:00Z","PvPowerInstantaneouskW":0,"LoadAllTimeEnergykWh":5,
"BatteryPowerNegativeIsChargingkW":0.8,"Phases":[{"ActiveImportedPowerInstantaneouskW":0.2,
"ActiveExportedPowerInstantaneouskW":0}]}}'
run night STUB_DYNAMIC_BODY="$night"
pv=$(call_to 'pvoutput.org')
for line in v2=0 v3=5000 c1=3 v4=1000; do expect_line "night: $line" "$pv" "$line"; done

# 26. A reading that isn't a number is left out, and the rest still go up; a negative temperature keeps its sign
odd='{"Data":{"TimestampUtc":"2026-12-14T01:00:00Z","PvPowerInstantaneouskW":1.5,"PvAllTimeEnergykWh":"x",
"InverterTemperatureC":-3.26,"Phases":[{"VoltageInstantaneousV":null,"ActiveImportedPowerInstantaneouskW":0}]}}'
run odd-readings STUB_DYNAMIC_BODY="$odd"
pv=$(call_to 'pvoutput.org')
expect_line 'odd readings: power still uploaded' "$pv" 'v2=1500'
expect_line 'odd readings: negative temperature' "$pv" 'v5=-3.3'
if [[ -n $pv ]] && ! grep -qE '^(v1|v3|v4|v6|c1)=' "$pv"; then pass 'odd readings: the bad ones left out'
else fail 'odd readings: a bad reading was sent'; fi

# 27. --dry-run shows the other readings too
run dry-run-all SCRIPT_ARGS=--dry-run STUB_DYNAMIC_BODY="$full"
expect_out 'dry run: other readings' 0 'v2=2500 v1=12345600 v3=2000250 c1=1 v4=1000 v5=46.0 v6=234.8'

if ((fails)); then echo "$fails failed"; exit 1; fi
echo 'all passed'
