#!/bin/bash
# Prints the CPU's model token from /proc/cpuinfo: "AMD Ryzen 7 9800X3D 8-Core Processor" -> "9800X3D",
# "Intel(R) Core(TM) i7-13700K CPU @ 3.40GHz" -> "i7-13700K". Falls back to "CPU".

model=$(grep -m1 '^model name' "${CPUINFO:-/proc/cpuinfo}" 2>/dev/null)
model=${model#*:}
# Drop clock speed and integrated-graphics suffixes
model=${model%%@*}
model=${model%% with *}
model=${model%% w/*}
# Drop trademark marks: "FX(tm)-8350" -> "FX-8350"
for mark in '(R)' '(r)' '(TM)' '(tm)'; do model=${model//"$mark"/}; done

# First token with three or more digits that isn't a core count, a placeholder
# number (engineering samples report "0000") or too long for a bar label
read -ra toks <<< "$model"
for tok in "${toks[@]}"; do
  case "$tok" in *-[Cc]ore|*-[Tt]hread|*GHz|*MHz) continue ;; esac
  digits=${tok//[!0-9]/}
  [[ "$digits" =~ ^0*$ ]] && continue
  (( ${#tok} >= 12 )) && continue
  if (( ${#digits} >= 3 )); then
    echo "$tok"
    exit 0
  fi
done
echo "CPU"
