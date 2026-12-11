#!/bin/bash
# Emits waybar JSON with used/total space summed over every mounted filesystem
# on the drive that hosts /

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

na() {
  printf '{"text": "N/A", "tooltip": "%s", "class": ""}\n' "$(json_escape "$1")"
  exit 0
}

human() { numfmt --to=iec --round=nearest "$1"; }

# True if df's source names the same device as findmnt's, e.g. /dev/mapper/x vs /dev/dm-0
same_source() {
  [ "$1" = "$2" ] && return 0
  [[ "$1" == /dev/* && "$2" == /dev/* ]] || return 1
  [ "$(readlink -f -- "$1")" = "$(readlink -f -- "$2")" ]
}

# Walk up from / (through any crypt/lvm layers) to the physical drive
DISK=$(lsblk -nsro NAME,TYPE "$(findmnt -nvo SOURCE /)" 2>/dev/null | awk '$2 == "disk" { print $1; exit }')
[ -n "$DISK" ] || na "Drive hosting / not found"

declare -A ON_DISK
while read -r dev; do
  ON_DISK[$dev]=1
done < <(lsblk -lnpo NAME "/dev/$DISK")

# Group mountpoints by source so bind mounts and subvolumes count once.
# Targets are kept findmnt-escaped (no whitespace) until used.
declare -A RAW_TARGETS SHOWN
ORDER=()
while read -r src target; do
  [ -n "${ON_DISK[$src]}" ] || continue
  [ -n "${RAW_TARGETS[$src]}" ] || ORDER+=("$src")
  RAW_TARGETS[$src]+=" $target"
  printf -v target '%b' "$target"  # findmnt -r escapes spaces as \x20
  SHOWN[$src]+="${SHOWN[$src]:+, }$(markup_text "$target")"
done < <(findmnt -rnvo SOURCE,TARGET)
[ "${#ORDER[@]}" -gt 0 ] || na "No mounted filesystems on /dev/$DISK"

USED=0
TOTAL=0
DETAILS=""
for src in "${ORDER[@]}"; do
  # A target may be overmounted by another filesystem; use one df still attributes to src
  found=""
  read -ra targets <<< "${RAW_TARGETS[$src]}"
  for target in "${targets[@]}"; do
    printf -v target '%b' "$target"
    read -r dfsrc used size < <(df -B1 --output=source,used,size -- "$target" 2>/dev/null | tail -n 1)
    [[ "$used" =~ ^[0-9]+$ && "$size" =~ ^[0-9]+$ ]] || continue
    same_source "$dfsrc" "$src" && { found=1; break; }
  done
  [ -n "$found" ] || continue
  USED=$(( USED + used ))
  TOTAL=$(( TOTAL + size ))
  DETAILS+=$'\n'"${SHOWN[$src]}: $(human "$used")/$(human "$size")"
done
(( TOTAL > 0 )) || na "Could not read usage for /dev/$DISK"

MODEL=$(lsblk -ndo MODEL "/dev/$DISK" 2>/dev/null)
MODEL="${MODEL%"${MODEL##*[![:space:]]}"}"

printf '{"text": "%s/%s", "tooltip": "%s", "class": ""}\n' \
  "$(human "$USED")" "$(human "$TOTAL")" \
  "$(json_escape "$(markup_text "$DISK${MODEL:+ ($MODEL)}")$DETAILS")"
