#!/bin/bash
# The cron wrapper I use on macOS, where cron's PATH doesn't reach Homebrew's gdate and jq.
# crontab -e:  */5 * * * * /path/to/crontab.sh
# It reads the variables from ~/.redback-pvoutput.env (README, Setup), or the file REDBACK_PVOUTPUT_ENV names.
PATH=/opt/homebrew/bin:/usr/local/bin:$PATH
env_file=${REDBACK_PVOUTPUT_ENV:-$HOME/.redback-pvoutput.env}
# shellcheck source=/dev/null
. "$env_file" || { echo "crontab.sh: can't read $env_file" >&2; exit 1; }
# bash, not the script itself: a script downloaded from a release isn't executable
exec bash "$(dirname "$0")/redback-pvoutput.sh"
