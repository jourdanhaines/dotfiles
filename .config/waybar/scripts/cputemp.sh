#!/bin/bash
CRIT="${CPU_TEMP_CRIT:-85}"

# hwmon index changes across boots; find k10temp by name
SENSOR=""
for dir in /sys/class/hwmon/hwmon*; do
  if [ "$(cat "$dir/name" 2>/dev/null)" = "k10temp" ]; then
    SENSOR="$dir/temp1_input"
    break
  fi
done

RAW=$(cat "$SENSOR" 2>/dev/null)
if ! [[ "$RAW" =~ ^[0-9]+$ ]]; then
  echo '{"text": "N/A", "tooltip": "CPU Tctl: sensor unavailable", "class": ""}'
  exit 0
fi

# Tctl in millidegrees C
TEMP=$(( RAW / 1000 ))

# Max since boot; tmpfs so it clears on reboot
STATE="${XDG_RUNTIME_DIR:-/tmp}/waybar-cpu-temp-max"
MAX=$(cat "$STATE" 2>/dev/null)
[[ "$MAX" =~ ^[0-9]+$ ]] || MAX=""

if [ -z "$MAX" ] || (( TEMP > MAX )); then
  MAX=$TEMP
  echo "$MAX" > "$STATE" 2>/dev/null
fi

CLASS=""
[[ "$CRIT" =~ ^[0-9]+$ ]] && (( TEMP >= CRIT )) && CLASS="critical"

printf '{"text": "%s°C/%s°C", "tooltip": "CPU Tctl: %s°C\\nMax since boot: %s°C", "class": "%s"}\n' \
  "$TEMP" "$MAX" "$TEMP" "$MAX" "$CLASS"
