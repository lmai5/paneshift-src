#!/bin/bash
# Samples Paneshift's CPU and memory.
# Usage: Scripts/monitor.sh [interval_seconds=5] [samples=0 (until the app quits)]
interval=${1:-5}
samples=${2:-0}
pid=$(pgrep -x Paneshift) || { echo "Paneshift is not running"; exit 1; }

printf "%-9s %6s %10s %10s %10s\n" TIME "CPU%" MEMORY PEAK CPU_TIME
n=0
while kill -0 "$pid" 2>/dev/null; do
    fp=$(footprint "$pid" 2>/dev/null)
    mem=$(sed -n 's/.*Footprint: \([0-9.]* [KMG]B\).*/\1/p' <<<"$fp")
    peak=$(sed -n 's/.*phys_footprint_peak: *//p' <<<"$fp")
    read -r cpu cputime < <(ps -o %cpu=,time= -p "$pid")
    printf "%-9s %6s %10s %10s %10s\n" "$(date +%H:%M:%S)" "$cpu" "$mem" "$peak" "$cputime"
    n=$((n + 1))
    [[ $samples -gt 0 && $n -ge $samples ]] && break
    sleep "$interval"
done
