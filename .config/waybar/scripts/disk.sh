#!/bin/bash
# Emits waybar JSON with used/total space summed over every mounted filesystem
# on the drive that hosts /

json_escape() {
  local s=$1
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\n'/\\n}
  printf '%s' "$s"
}

na() {
  printf '{"text": "N/A", "tooltip": "%s", "class": ""}\n' "$(json_escape "$1")"
  exit 0
}

human() { numfmt --to=iec --round=nearest "$1"; }

# Walk up from / (through any crypt/lvm layers) to the physical drive
DISK=$(lsblk -nsro NAME,TYPE "$(findmnt -nvo SOURCE /)" 2>/dev/null | awk '$2 == "disk" { print $1; exit }')
[ -n "$DISK" ] || na "Drive hosting / not found"

declare -A ON_DISK
while read -r dev; do
  ON_DISK[$dev]=1
done < <(lsblk -lnpo NAME "/dev/$DISK")

# Group mountpoints by source so bind mounts and subvolumes count once
declare -A TARGETS FIRST
ORDER=()
while read -r src target; do
  [ -n "${ON_DISK[$src]}" ] || continue
  printf -v target '%b' "$target"  # findmnt -r escapes spaces as \x20
  if [ -z "${FIRST[$src]}" ]; then
    FIRST[$src]=$target
    ORDER+=("$src")
  fi
  TARGETS[$src]+="${TARGETS[$src]:+, }$target"
done < <(findmnt -rnvo SOURCE,TARGET)
[ "${#ORDER[@]}" -gt 0 ] || na "No mounted filesystems on /dev/$DISK"

USED=0
TOTAL=0
LINES=""
for src in "${ORDER[@]}"; do
  read -r used size < <(df -B1 --output=used,size "${FIRST[$src]}" 2>/dev/null | tail -n 1)
  [[ "$used" =~ ^[0-9]+$ && "$size" =~ ^[0-9]+$ ]] || continue
  USED=$(( USED + used ))
  TOTAL=$(( TOTAL + size ))
  LINES+=$'\n'"${TARGETS[$src]}: $(human "$used")/$(human "$size")"
done
(( TOTAL > 0 )) || na "Could not read usage for /dev/$DISK"

MODEL=$(lsblk -ndo MODEL "/dev/$DISK" 2>/dev/null)
MODEL="${MODEL%"${MODEL##*[![:space:]]}"}"

printf '{"text": "%s/%s", "tooltip": "%s", "class": ""}\n' \
  "$(human "$USED")" "$(human "$TOTAL")" "$(json_escape "$DISK${MODEL:+ ($MODEL)}$LINES")"
