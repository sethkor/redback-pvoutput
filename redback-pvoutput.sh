#!/bin/bash
# Reads a Redback site's current generation, consumption, inverter temperature and grid voltage and uploads them
# to PVOutput. Run it every 5 minutes from cron.
# Needs RB_CLIENT_ID, RB_CLIENT_SECRET, PVOUTPUT_API_KEY and PVOUTPUT_SYSTEM_ID; RB_SITE_ID picks the site when
# the Redback account has more than one. Errors go to stderr and the exit status is 1, so cron reports them.
# --dry-run: reads Redback and prints what it would upload, without sending anything to PVOutput (the PVOutput
# variables aren't needed then).
set -o pipefail

DRY_RUN=0

RB_API='https://api.redbacktech.com/Api/v2'
PVOUTPUT_URL='https://pvoutput.org/service/r2/addstatus.jsp'
RB_PAGE=0
RB_PAGE_SIZE=100
CURL_CONNECT_TIMEOUT=10
CURL_MAX_TIME=30

die() {
  echo "redback-pvoutput: $*" >&2
  exit 1
}

# Checks the variables and tools before anything is sent; sets DATE to a GNU date
preflight() {
  local var tool vars=(RB_CLIENT_ID RB_CLIENT_SECRET)
  ((DRY_RUN)) || vars+=(PVOUTPUT_API_KEY PVOUTPUT_SYSTEM_ID)
  for var in "${vars[@]}"; do
    [[ -n ${!var} ]] || die "$var isn't set (see the README's Setup)"
    # A line break would end the header it's sent in
    [[ ${!var} != *[$'\n\r']* ]] || die "$var contains a line break"
  done
  [[ -z $RB_SITE_ID || $RB_SITE_ID =~ ^[A-Za-z0-9_.-]+$ ]] || die "RB_SITE_ID '$RB_SITE_ID' isn't a site ID"
  for tool in curl jq base64; do
    command -v "$tool" >/dev/null || die "$tool isn't installed"
  done
  if command -v gdate >/dev/null; then DATE='gdate'; else DATE='date'; fi
  [[ $($DATE -u -d @0 +%Y 2>/dev/null) == 1970 ]] ||
    die "needs GNU date (on macOS: brew install coreutils, which installs it as gdate)"
}

# header <name: value>: one line of curl config. Headers go to curl on stdin (--config -), not as arguments,
# so the credentials in them don't show in ps.
header() {
  local value=${1//\\/\\\\}
  value=${value//\"/\\\"}
  printf 'header = "%s"\n' "$value"
}

# request <what> <config> <curl argument>...: sets BODY and CODE. Returns 1, with a message, when curl fails
# or the answer isn't 2xx.
request() {
  local what=$1 config=$2 out rc=0
  shift 2
  out=$(printf '%s' "$config" | curl --silent --show-error --compressed \
    --connect-timeout "$CURL_CONNECT_TIMEOUT" --max-time "$CURL_MAX_TIME" \
    --write-out '\n%{http_code}' --config - "$@") || rc=$?
  CODE=${out##*$'\n'}
  BODY=${out%$'\n'*}
  if ((rc)); then
    echo "redback-pvoutput: $what: curl failed (exit $rc)" >&2
    return 1
  fi
  if [[ $CODE != 2?? ]]; then
    echo "redback-pvoutput: $what: HTTP $CODE: $BODY" >&2
    return 1
  fi
}

# Prints a bearer token for the Redback API
get_bearer_token() {
  local basic token
  # tr: GNU base64 wraps at 76 characters, which would split the header (issue #6)
  basic=$(printf '%s' "$RB_CLIENT_ID:$RB_CLIENT_SECRET" | base64 | tr -d '\n')
  request 'Redback token' "$(header "Authorization: Basic $basic")" "$RB_API/Auth/token" \
    -H 'Content-Type: application/x-www-form-urlencoded' \
    --data-raw 'grant_type=client_credentials' || return 1
  token=$(jq -r '.access_token // empty' <<<"$BODY" 2>/dev/null)
  if [[ -z $token || $token == *[$'\n\r']* ]]; then
    echo "redback-pvoutput: Redback token: no access_token in the answer" >&2
    return 1
  fi
  printf '%s' "$token"
}

# get_site_id <token>: prints RB_SITE_ID, or the account's only site
get_site_id() {
  local sites count
  if [[ -n $RB_SITE_ID ]]; then
    printf '%s' "$RB_SITE_ID"
    return
  fi
  request 'Redback sites' "$(header "Authorization: Bearer $1")" \
    "$RB_API/EnergyData?page=$RB_PAGE&pageSize=$RB_PAGE_SIZE" || return 1
  if ! sites=$(jq -r '.Data | if type == "array" and all(type == "string") then .[] else error("no list") end' \
    <<<"$BODY" 2>/dev/null); then
    echo "redback-pvoutput: Redback sites: no Data list of site IDs in the answer" >&2
    return 1
  fi
  count=$(grep -c . <<<"$sites")
  if ((count == 0)); then
    echo "redback-pvoutput: the Redback account has no sites" >&2
    return 1
  fi
  if ((count > 1)); then
    # They'd all land on one PVOutput system and overwrite each other: one cron line per site instead
    echo "redback-pvoutput: the Redback account has $count sites ($(paste -sd ' ' - <<<"$sites")):" \
      "set RB_SITE_ID to one, with the PVOUTPUT_SYSTEM_ID that goes with it" >&2
    return 1
  fi
  if [[ ! $sites =~ ^[A-Za-z0-9_.-]+$ ]]; then
    echo "redback-pvoutput: Redback sites: '$sites' isn't a site ID" >&2
    return 1
  fi
  printf '%s' "$sites"
}

# extra_readings <dynamic data>: prints PVOutput's other fields, one name=value a line, for each reading the data
# has: lifetime generation and consumption energy (v1, v3, Wh, with c1 saying which are lifetime), consumption power
# (v4, W: generation + import - export + battery discharge), inverter temperature (v5, C) and the average phase
# voltage (v6, V). A reading that's missing or isn't a number is left out, not an error: the inverter or the API
# may not have it.
extra_readings() {
  jq -r '
    def num: if type == "number" then . else empty end;
    def wh: num | . * 1000 | round;
    def tenths: (. * 10 | round + 0) as $t
      | if $t < 0 then "-" + (-. | tenths) else "\($t / 10 | floor).\($t % 10)" end;
    .Data as $d
    | ($d.Phases | if type == "array" then . else [] end) as $phases
    | [($d.PvAllTimeEnergykWh | wh | "v1=\(.)"), ($d.LoadAllTimeEnergykWh | wh | "v3=\(.)")] as $energy
    | $energy[],
      (if ($energy | length) == 2 then "c1=1" elif ($energy[0] // "" | startswith("v1=")) then "c1=2"
       elif ($energy | length) == 1 then "c1=3" else empty end),
      (if ($phases | length) > 0 and ($d.PvPowerInstantaneouskW | type) == "number"
          and all($phases[]; (.ActiveImportedPowerInstantaneouskW | type) == "number"
            and (.ActiveExportedPowerInstantaneouskW | type) == "number")
       then ($d.PvPowerInstantaneouskW + ([$phases[].ActiveImportedPowerInstantaneouskW] | add)
         - ([$phases[].ActiveExportedPowerInstantaneouskW] | add)
         + (($d.BatteryPowerNegativeIsChargingkW | num) // 0)) * 1000 | round
         | if . < 0 then 0 else . end | "v4=\(.)"
       else empty end),
      ($d.InverterTemperatureC | num | "v5=\(tenths)"),
      ([$phases[] | objects | .VoltageInstantaneousV | num]
       | if length > 0 then add / length | "v6=\(tenths)" else empty end)' <<<"$1" 2>/dev/null
}

# upload_to_pvoutput <dynamic data>: uploads the readings in it. Nothing is uploaded when there's no generation and
# no other reading.
upload_to_pvoutput() {
  local utc_timestamp local_datetime local_date local_time power extras field
  local -a fields
  utc_timestamp=$(jq -r '.Data.TimestampUtc // empty' <<<"$1" 2>/dev/null)
  if [[ -z $utc_timestamp ]]; then
    echo "redback-pvoutput: Redback data: no Data.TimestampUtc" >&2
    return 1
  fi
  # It's UTC: without a zone, date would read it as local time
  [[ $utc_timestamp == *[Zz] || $utc_timestamp =~ [+-][0-9]{2}:?[0-9]{2}$ ]] || utc_timestamp+=Z

  # PVOutput takes the system's local date and time: this machine's time zone, or TZ, has to be the system's
  if ! local_datetime=$($DATE -d "$utc_timestamp" +'%Y%m%d %H:%M' 2>/dev/null); then
    echo "redback-pvoutput: Redback data: can't read the time '$utc_timestamp'" >&2
    return 1
  fi
  local_date=${local_datetime% *}
  local_time=${local_datetime#* }

  # Watts, rounded: 0.3 kW * 1000 is 300.00000000000006 in floating point
  if ! power=$(jq -r '.Data.PvPowerInstantaneouskW |
    if type == "number" then . * 1000 | round else error("not a number") end' <<<"$1" 2>/dev/null); then
    echo "redback-pvoutput: Redback data: no Data.PvPowerInstantaneouskW" >&2
    return 1
  fi
  extras=$(extra_readings "$1")

  fields=("d=$local_date" "t=$local_time" "v2=$power")
  while IFS= read -r field; do
    [[ -n $field ]] && fields+=("$field")
  done <<<"$extras"

  if ((DRY_RUN)); then
    echo "dry run: Redback time $utc_timestamp, generation ${power} W"
    if ((power > 0)) || [[ -n $extras ]]; then
      echo "dry run: would upload ${fields[*]} (time zone: ${TZ:-the machine default})"
    else
      echo 'dry run: no readings, so nothing would be uploaded'
    fi
    return 0
  fi
  ((power > 0)) || [[ -n $extras ]] || return 0
  local -a args=()
  for field in "${fields[@]}"; do args+=(-d "$field"); done
  request 'PVOutput upload' \
    "$(header "X-Pvoutput-Apikey: $PVOUTPUT_API_KEY"; header "X-Pvoutput-SystemId: $PVOUTPUT_SYSTEM_ID")" \
    "$PVOUTPUT_URL" "${args[@]}"
}

main() {
  local token site_id
  case ${1:-} in
    '') ;;
    --dry-run) DRY_RUN=1 ;;
    -h | --help) sed -n '2,7s/^# \{0,1\}//p' "$0"; exit 0 ;;
    *) die "unknown option '$1' (--dry-run, --help)" ;;
  esac
  preflight
  token=$(get_bearer_token) || exit 1
  site_id=$(get_site_id "$token") || exit 1
  ((DRY_RUN)) && echo "dry run: Redback token OK, site $site_id"
  request 'Redback data' "$(header "Authorization: Bearer $token")" "$RB_API/EnergyData/$site_id/Dynamic" ||
    exit 1
  upload_to_pvoutput "$BODY" || exit 1
}

main "$@"
