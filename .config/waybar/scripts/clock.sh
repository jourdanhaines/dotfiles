#!/bin/bash
# Long-running waybar feed: one JSON line per wall-clock second with the time,
# and uptime (refreshed each minute) as the tooltip. Exits once waybar stops reading.

export TZ="${CLOCK_TZ:-Australia/Hobart}"
UPTIME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/uptime.sh"

# Fork-free sleep: read -t on a pipe that never receives data
exec {SLEEP_FD}<> <(:)

last=-1
tip=""
while :; do
  now=$EPOCHREALTIME
  sec=${now%[.,]*}
  usec=${now#*[.,]}
  if (( sec != last )); then
    if (( last < 0 || sec / 60 != last / 60 )); then
      up=$("$UPTIME" 2>/dev/null)
      tip=${up:+Up $up}
    fi
    printf -v hms '%(%H:%M:%S)T' "$sec"
    printf '{"text":"%s","tooltip":"%s"}\n' "$hms" "$tip" || exit 0
    last=$sec
  fi
  # Wake just after the next second boundary
  us=$(( 1002000 - 10#$usec ))
  printf -v wait '%d.%06d' $(( us / 1000000 )) $(( us % 1000000 ))
  read -r -t "$wait" -u "$SLEEP_FD"
done
