#!/bin/bash
# Prints "<model> <util>% <temp>°C (<hotspot>°C/<max hotspot>°C)" for the first NVIDIA GPU

# Rounds a non-negative decimal up to a whole number (29.71 -> 30, 30.00 -> 30); empty if not numeric
ceil() {
  [[ "$1" =~ ^([0-9]+)(\.([0-9]*))?$ ]] || return
  local int=$(( 10#${BASH_REMATCH[1]} )) frac=${BASH_REMATCH[3]}
  [[ "$frac" =~ [1-9] ]] && int=$(( int + 1 ))
  printf '%s' "$int"
}

IFS=',' read -r NAME UTIL TEMP < <(nvidia-smi --query-gpu=name,utilization.gpu,temperature.gpu \
  --format=csv,nounits,noheader 2>/dev/null | head -n1)

# Drop vendor/brand words so "NVIDIA GeForce RTX 5080" reads "RTX 5080"
read -ra WORDS <<< "$NAME"
NAME=""
for w in "${WORDS[@]}"; do
  case "$w" in NVIDIA|GeForce) ;; *) NAME+="${NAME:+ }$w" ;; esac
done
UTIL=$(ceil "${UTIL//[[:space:]]/}")
TEMP=$(ceil "${TEMP//[[:space:]]/}")

if [ -z "$NAME" ] || [ -z "$UTIL" ] || [ -z "$TEMP" ]; then
  echo "GPU N/A"
  exit 0
fi
# Pad single-digit load with a figure space (digit-wide under tabular figures) so the bar doesn't jitter
(( UTIL < 10 )) && UTIL=$'\xe2\x80\x87'"$UTIL"
BASE="$NAME ${UTIL}% ${TEMP}°C"

# Max hotspot since boot; tmpfs so it clears on reboot
STATE="${XDG_RUNTIME_DIR:-/tmp}/waybar-gpu-hotspot-max"
MAX=$(cat "$STATE" 2>/dev/null)
[[ "$MAX" =~ ^[0-9]+$ ]] || MAX=""

# Hotspot only comes from lact; timeout guards a hung daemon
HOTSPOT=$(timeout 1 lact cli stats 2>/dev/null | grep -oP 'GPU Hotspot: \K[0-9]+' | head -n1)

if [[ "$HOTSPOT" =~ ^[0-9]+$ ]]; then
  if [ -z "$MAX" ] || (( HOTSPOT > MAX )); then
    MAX=$HOTSPOT
    # One bar per monitor runs this concurrently; replace atomically so readers never see it empty
    TMP=$(mktemp "$STATE.XXXXXX" 2>/dev/null) \
      && { echo "$MAX" > "$TMP" && mv -f "$TMP" "$STATE"; } 2>/dev/null || rm -f "$TMP"
  fi
  echo "$BASE (${HOTSPOT}°C/${MAX}°C)"
elif [ -n "$MAX" ]; then
  echo "$BASE (N/A/${MAX}°C)"
else
  echo "$BASE (N/A)"
fi
