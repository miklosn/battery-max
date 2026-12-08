#!/bin/sh
# Readings for the open card, tab-separated:
#   <kind> <KEY> <raw value>   for each kind:KEY=<file> argument
#   throttle <n>   package thermal throttle events since boot
#   cpufreq <kHz>   average clock across CPU cores
for arg in "$@"; do
  kind=${arg%%:*}
  pair=${arg#*:}
  printf '%s\t%s\t%s\n' "$kind" "${pair%%=*}" "$(cat "${pair#*=}" 2>/dev/null)"
done

throttle=/sys/devices/system/cpu/cpu0/thermal_throttle/package_throttle_count
if [ -r "$throttle" ]; then
  printf 'throttle\t%s\n' "$(cat "$throttle")"
fi

cat /sys/devices/system/cpu/cpu*/cpufreq/scaling_cur_freq 2>/dev/null |
  awk '{ sum += $1; n++ } END { if (n) printf "cpufreq\t%d\n", sum / n }'
