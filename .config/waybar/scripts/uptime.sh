#!/bin/bash
# Prints compact uptime: "3d 4h 12m", "4h 12m" or "12m"

read -r up _ < /proc/uptime
s=${up%%.*}
d=$(( s / 86400 )) h=$(( s % 86400 / 3600 )) m=$(( s % 3600 / 60 ))
if (( d > 0 )); then
  echo "${d}d ${h}h ${m}m"
elif (( h > 0 )); then
  echo "${h}h ${m}m"
else
  echo "${m}m"
fi
