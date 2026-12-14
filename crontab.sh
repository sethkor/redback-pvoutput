#!/bin/bash
# test crontab.sh to run on my mac, you may need a different one but give it a go
# Load the shell environment
# shellcheck source=/dev/null
source ~/.zshrc
PATH=/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/System/Cryptexes/App/usr/bin:/usr/bin:/bin:/usr/sbin:/sbin:/Library/Apple/usr/bin:/var/run/com.apple.security.cryptexd/codex.system/bootstrap/usr/local/bin:/var/run/com.apple.security.cryptexd/codex.system/bootstrap/usr/bin:/var/run/com.apple.security.cryptexd/codex.system/bootstrap/usr/appleinternal/bin
# Execute your desired command or script
/Users/seth/dev/redback-pvoutput/redback-pvoutput.sh
