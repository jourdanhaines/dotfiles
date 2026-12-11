#!/bin/bash
# Prints the cached "<emoji> <temp>°C" and refreshes it from Open-Meteo in the background.
# Every bar runs this, and a successful fetch signals waybar to re-run it; the lock and
# attempt stamp keep that to one fetch per refresh window instead of a self-feeding loop.

CACHE="$HOME/.cache/waybar-weather"
FORECAST_CACHE="$HOME/.cache/waybar-weather-forecast"
STAMP="$CACHE.attempt"
LOCK="$CACHE.lock"
MIN_GAP=540  # seconds between fetch attempts; just under the 600s module interval
API_URL="https://api.open-meteo.com/v1/forecast?latitude=-41.52&longitude=146.66&current=temperature_2m,weather_code&hourly=temperature_2m,weather_code&timezone=Australia/Hobart&forecast_days=2"

# Output cached value or placeholder immediately
if [ -f "$CACHE" ]; then
    cat "$CACHE"
else
    echo "..."
fi

weather_emoji() {
    local code=$1 hour=$2
    local is_night=false
    if [ "$hour" -ge 20 ] || [ "$hour" -lt 6 ]; then
        is_night=true
    fi

    case $code in
        0)
            if $is_night; then echo "🌙"; else echo "☀️"; fi ;;
        1|2)
            if $is_night; then echo "☁️"; else echo "⛅"; fi ;;
        3) echo "☁️" ;;
        45|48) echo "🌫️" ;;
        51|53|55) echo "🌦️" ;;
        56|57|61|63|65|66|67) echo "🌧️" ;;
        71|73|75|77) echo "🌨️" ;;
        80|81|82) echo "🌦️" ;;
        85|86) echo "🌨️" ;;
        95|96|99) echo "⛈️" ;;
        *) echo "❓" ;;
    esac
}

# Skip if another run holds the lock (it is fetching) or an attempt was made recently.
# The background fetch inherits the lock, so it stays held until the fetch finishes.
mkdir -p "${CACHE%/*}"
{ exec {LOCK_FD}>>"$LOCK"; } 2>/dev/null || exit 0
flock -n "$LOCK_FD" || exit 0
printf -v now '%(%s)T' -1
last=$(stat -c %Y "$STAMP" 2>/dev/null) || last=0
(( now - last < MIN_GAP )) && exit 0
touch "$STAMP"

# Write via temp file + mv so a concurrent reader never sees a partial file
replace() {
    local tmp
    tmp=$(mktemp "$1.XXXXXX") || return 1
    { printf '%s\n' "$2" > "$tmp" && mv -f "$tmp" "$1"; } || rm -f "$tmp"
}

(
    json=$(curl -s --max-time 10 "$API_URL" 2>/dev/null)
    if [ -n "$json" ] && echo "$json" | jq -e '.current' > /dev/null 2>&1; then
        code=$(echo "$json" | jq -r '.current.weather_code')
        temp=$(echo "$json" | jq -r '.current.temperature_2m | round')
        current_hour=$(date +%-H)
        emoji=$(weather_emoji "$code" "$current_hour")
        replace "$CACHE" "${emoji} ${temp}°C"

        # Cache full JSON for the forecast click handler
        replace "$FORECAST_CACHE" "$json"

        # Show the new value now; the re-runs this triggers see a fresh stamp and don't fetch
        pkill -SIGRTMIN+8 waybar
    fi
) > /dev/null 2>&1 &
