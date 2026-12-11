#!/bin/bash
# Usage: temp.sh <cpu|ram|ssd>
# Emits waybar JSON: hottest current temp / max since boot across all sensors of that kind
# Critical threshold per kind via CPU_TEMP_CRIT, RAM_TEMP_CRIT or SSD_TEMP_CRIT (°C)

KIND="$1"
case "$KIND" in
  cpu) DRIVER="k10temp"; CRIT_DEFAULT=85; CRIT_ENV="${CPU_TEMP_CRIT-}"; TITLE="CPU" ;;
  ram) DRIVER="spd5118"; CRIT_DEFAULT=55; CRIT_ENV="${RAM_TEMP_CRIT-}"; TITLE="RAM" ;;
  ssd) DRIVER="nvme";    CRIT_DEFAULT=70; CRIT_ENV="${SSD_TEMP_CRIT-}"; TITLE="SSD" ;;
  *)
    echo "usage: ${0##*/} <cpu|ram|ssd>" >&2
    echo '{"text": "N/A", "tooltip": "Unknown sensor kind", "class": ""}'
    exit 0
    ;;
esac

# Base 10 so leading zeros aren't read as octal; anything else uses the default
CRIT=$CRIT_DEFAULT
[[ "$CRIT_ENV" =~ ^[0-9]{1,3}$ ]] && CRIT=$(( 10#$CRIT_ENV ))

# Max since boot lives on tmpfs so it clears on reboot
STATE_DIR="${XDG_RUNTIME_DIR:-/tmp}"
LEGACY_CPU_STATE="$STATE_DIR/waybar-cpu-temp-max"
LOCK_FILE="$STATE_DIR/waybar-temp-$KIND.lock"

# Makes a system-supplied string safe as one line of Pango markup text
markup_text() {
  local s=$1
  s=${s//[[:cntrl:]]/ }
  s=${s//'&'/'&amp;'}
  s=${s//'<'/'&lt;'}
  s=${s//'>'/'&gt;'}
  printf '%s' "$s"
}

# Newlines are kept as tooltip line breaks; other control characters are dropped
json_escape() {
  local s=$1
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\n'/\\n}
  s=${s//[[:cntrl:]]/ }
  printf '%s' "$s"
}

# Prints a state file's value as a plain integer; nothing if missing or garbage
read_state() {
  local v
  v=$(cat "$1" 2>/dev/null)
  [[ "$v" =~ ^[0-9]{1,3}$ ]] && printf '%s' "$(( 10#$v ))"
}

# Replaces the state file atomically so concurrent readers never see it empty
write_state() {
  local tmp="$1.tmp"
  { printf '%s\n' "$2" > "$tmp" && mv -f "$tmp" "$1"; } 2>/dev/null || rm -f "$tmp"
}

# $1 = position in sorted device list (1-based), $2 = hwmon dir, $3 = device name
label_for() {
  case "$KIND" in
    cpu) printf 'Tctl' ;;
    ram) printf 'DIMM %s' "$1" ;;
    ssd)
      local model
      model=$(tr -d '\000-\037' < "$2/device/model" 2>/dev/null)
      model="${model#"${model%%[![:space:]]*}"}"
      model="${model%"${model##*[![:space:]]}"}"
      printf '%s' "$(markup_text "$3${model:+ ($model)}")"
      # The controller dir holds its namespaces, e.g. nvme0/nvme0n1
      [ -n "$ROOT_DISK" ] && [ -e "$2/device/$ROOT_DISK" ] && printf ' [system]'
      ;;
  esac
}

# Drive hosting /, so the SSD tooltip can flag it
ROOT_DISK=""
[ "$KIND" = ssd ] && ROOT_DISK=$(lsblk -nsro NAME,TYPE "$(findmnt -nvo SOURCE /)" 2>/dev/null \
  | awk '$2 == "disk" { print $1; exit }')

# hwmon indices change across boots; match by driver name, order by device name
DEVICES=""
for dir in /sys/class/hwmon/hwmon*; do
  [ "$(cat "$dir/name" 2>/dev/null)" = "$DRIVER" ] || continue
  DEVICES+="$(basename "$(readlink -f "$dir/device")") $dir"$'\n'
done

# One bar per monitor runs this concurrently; serialise the state update per kind.
# If the lock can't be had in time, still report but leave the state alone.
LOCKED=""
if { exec {LOCK_FD}>>"$LOCK_FILE"; } 2>/dev/null && flock -w 2 "$LOCK_FD" 2>/dev/null; then
  LOCKED=1
fi

# Carry over the max tracked by the old cpu-only script
LEGACY=""
[ "$KIND" = cpu ] && LEGACY=$(read_state "$LEGACY_CPU_STATE")

HOTTEST=""
MAX_ALL=""
DETAILS=""
n=0
while read -r dev dir; do
  [ -n "$dev" ] || continue
  n=$(( n + 1 ))
  raw=$(cat "$dir/temp1_input" 2>/dev/null)
  [[ "$raw" =~ ^[0-9]+$ ]] || continue
  cur=$(( raw / 1000 ))  # millidegrees C

  state="$STATE_DIR/waybar-temp-$KIND-$dev-max"
  stored=$(read_state "$state")
  max=$stored
  if [ -n "$LEGACY" ] && { [ -z "$max" ] || (( LEGACY > max )); }; then max=$LEGACY; fi
  if [ -z "$max" ] || (( cur > max )); then max=$cur; fi
  [ -n "$LOCKED" ] && [ "$max" != "$stored" ] && write_state "$state" "$max"

  if [ -z "$HOTTEST" ] || (( cur > HOTTEST )); then HOTTEST=$cur; fi
  if [ -z "$MAX_ALL" ] || (( max > MAX_ALL )); then MAX_ALL=$max; fi
  DETAILS+=$'\n'"$(label_for "$n" "$dir" "$dev"): ${cur}°C (max ${max}°C)"
done < <(printf '%s' "$DEVICES" | sort)

if [ -z "$HOTTEST" ]; then
  printf '{"text": "N/A", "tooltip": "%s", "class": ""}\n' \
    "$(json_escape "$TITLE: no $DRIVER sensor available")"
  exit 0
fi

[ "$KIND" = cpu ] && [ -n "$LOCKED" ] && [ -e "$LEGACY_CPU_STATE" ] && rm -f "$LEGACY_CPU_STATE"

CLASS=""
(( HOTTEST >= CRIT )) && CLASS="critical"

printf '{"text": "%s°C/%s°C", "tooltip": "%s", "class": "%s"}\n' \
  "$HOTTEST" "$MAX_ALL" "$(json_escape "$TITLE temperature$DETAILS")" "$CLASS"
