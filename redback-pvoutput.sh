#!/bin/bash

RB_API='https://api.redbacktech.com/Api/v2'
RB_PAGE=0
RB_PAGE_SIZE=100

# Function to get bearer token
get_bearer_token() {
  RB_RESPONSE=$(curl -s "$RB_API/Auth/token" \
    -H 'Authorization: Basic '"$(printf '%s' "$RB_CLIENT_ID:$RB_CLIENT_SECRET" | base64 | tr -d '\n')" \
    -H 'Content-Type: application/x-www-form-urlencoded' \
    --data-raw 'grant_type=client_credentials' \
    --compressed)

  echo "$RB_RESPONSE"
}

# Function to extract bearer token from response
extract_bearer_token() {
  local bearer_token
  bearer_token=$(echo "$1" | jq -r '.access_token')
  echo "$bearer_token"
}

# Function to get dynamic data for a site
get_dynamic_data() {
  local bearer_token=$1
  local site_id=$2

  RB_RESPONSE=$(curl -s "$RB_API/EnergyData/$site_id/Dynamic" \
    -H "Authorization: Bearer $bearer_token" \
    --compressed)

  echo "$RB_RESPONSE"
}

# Function to upload data to PVOutput API
upload_to_pvoutput() {
  local api_key=$1
  local system_id=$2
  local dynamic_data=$3

  # Extract the required fields from the dynamic data
  local utc_timestamp
  utc_timestamp=$(echo "$dynamic_data" | jq -r '.Data.TimestampUtc')
  # Check if the system is macOS
  if [[ $(uname) == "Darwin" ]]; then
    date_cmd="gdate"
  else
    date_cmd="date"
  fi

  # Convert UTC timestamp to local date and time
  local_datetime=$($date_cmd -d "$utc_timestamp" +"%Y%m%d %H:%M")

  local_date=${local_datetime% *}
  local_time=${local_datetime#* }

  local power_generation
  power_generation=$(echo "$dynamic_data" | jq -r '.Data.PvPowerInstantaneouskW * 1000')

  if (( $(echo "$power_generation > 0" | bc -l) )); then
    # Called directly, not through eval, so a quote in a value can't change the command
    PV_RESPONSE=$(curl -s -w '%{http_code}' 'https://pvoutput.org/service/r2/addstatus.jsp' \
      -H "X-Pvoutput-Apikey: $api_key" \
      -H "X-Pvoutput-SystemId: $system_id" \
      -d "d=$local_date" \
      -d "t=$local_time" \
      -d "v2=$power_generation" \
      --compressed)
    http_response_code=${PV_RESPONSE: -3}

    if [[ $http_response_code != "2"* ]]; then
      echo "PVOutput Response: $PV_RESPONSE"
    fi
  fi
}

# Get bearer token
RB_RESPONSE=$(get_bearer_token)

# Extract bearer token
BEARER_TOKEN=$(extract_bearer_token "$RB_RESPONSE")

# Get site IDs
SITE_IDS=$(curl -s "$RB_API/EnergyData?page=$RB_PAGE&pageSize=$RB_PAGE_SIZE" \
  -H "Authorization: Bearer $BEARER_TOKEN" \
  --compressed)

# Loop through each site ID and fetch dynamic data
for SITE_ID in $(echo "$SITE_IDS" | jq -r '.Data[]'); do

  # Get dynamic data for site
  DYNAMIC_DATA=$(get_dynamic_data "$BEARER_TOKEN" "$SITE_ID")


  # Upload data to PVOutput API
  upload_to_pvoutput "$PVOUTPUT_API_KEY" "$PVOUTPUT_SYSTEM_ID" "$DYNAMIC_DATA"
done
