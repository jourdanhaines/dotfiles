#!/bin/bash
# Usage: temp.sh <cpu|ram|ssd>
# Emits waybar JSON: hottest current temp / max since boot across all sensors of that kind

KIND="$1"
case "$KIND" in
  cpu) DRIVER="k10temp"; CRIT="${TEMP_CRIT:-85}"; TITLE="CPU" ;;
  ram) DRIVER="spd5118"; CRIT="${TEMP_CRIT:-55}"; TITLE="RAM" ;;
  ssd) DRIVER="nvme";    CRIT="${TEMP_CRIT:-70}"; TITLE="SSD" ;;
  *)
    echo "usage: ${0##*/} <cpu|ram|ssd>" >&2
    echo '{"text": "N/A", "tooltip": "Unknown sensor kind", "class": ""}'
    exit 0
    ;;
esac

# Max since boot lives on tmpfs so it clears on reboot
STATE_DIR="${XDG_RUNTIME_DIR:-/tmp}"
LEGACY_CPU_STATE="$STATE_DIR/waybar-cpu-temp-max"

json_escape() {
  local s=$1
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\n'/\\n}
  printf '%s' "$s"
}

# Prints a state file's value as a plain integer; nothing if missing or garbage
read_state() {
  local v
  v=$(cat "$1" 2>/dev/null)
  [[ "$v" =~ ^[0-9]{1,3}$ ]] && printf '%s' "$(( 10#$v ))"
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
      printf '%s' "$3${model:+ ($model)}"
      # The controller dir holds its namespaces, e.g. nvme0/nvme0n1
      [ -n "$ROOT_DISK" ] && [ -e "$2/device/$ROOT_DISK" ] && printf ' [system]'
      ;;
  esac
}

# Drive hosting /, so the SSD tooltip can flag it
ROOT_DISK=""
[ "$KIND" = ssd ] && ROOT_DISK=$(lsblk -nsro NAME,TYPE "$(findmnt -nvo SOURCE /)" 2>/dev/null \
  | awk '$2 == "disk" { print $1; exit }')

# Carry over the max tracked by the old cpu-only script
LEGACY=""
[ "$KIND" = cpu ] && LEGACY=$(read_state "$LEGACY_CPU_STATE")

# hwmon indices change across boots; match by driver name, order by device name
DEVICES=""
for dir in /sys/class/hwmon/hwmon*; do
  [ "$(cat "$dir/name" 2>/dev/null)" = "$DRIVER" ] || continue
  DEVICES+="$(basename "$(readlink -f "$dir/device")") $dir"$'\n'
done

HOTTEST=""
MAX_ALL=""
LINES=""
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
  [ "$max" = "$stored" ] || echo "$max" > "$state" 2>/dev/null

  if [ -z "$HOTTEST" ] || (( cur > HOTTEST )); then HOTTEST=$cur; fi
  if [ -z "$MAX_ALL" ] || (( max > MAX_ALL )); then MAX_ALL=$max; fi
  LINES+=$'\n'"$(label_for "$n" "$dir" "$dev"): ${cur}°C (max ${max}°C)"
done < <(printf '%s' "$DEVICES" | sort)

if [ -z "$HOTTEST" ]; then
  printf '{"text": "N/A", "tooltip": "%s", "class": ""}\n' \
    "$(json_escape "$TITLE: no $DRIVER sensor available")"
  exit 0
fi

[ "$KIND" = cpu ] && rm -f "$LEGACY_CPU_STATE"

CLASS=""
[[ "$CRIT" =~ ^[0-9]{1,3}$ ]] && (( HOTTEST >= CRIT )) && CLASS="critical"

printf '{"text": "%s°C/%s°C", "tooltip": "%s", "class": "%s"}\n' \
  "$HOTTEST" "$MAX_ALL" "$(json_escape "$TITLE temperature$LINES")" "$CLASS"
