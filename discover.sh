#!/bin/sh
# Prints the power supplies ("supply <dir> <type> <scope>") and the Apple SMC
# power rails, temperatures and fans ("rail|temp|fan <KEY> <input file>"),
# tab-separated. hwmon numbers move
# between boots, so the widget looks them up by label once at start.
# Also creates the state directory given as $1, where the graphs' history is
# saved between shell restarts.
[ -n "$1" ] && mkdir -p -- "$1"

for dir in /sys/class/power_supply/*; do
  printf 'supply\t%s\t%s\t%s\n' "$dir" "$(cat "$dir/type" 2>/dev/null)" "$(cat "$dir/scope" 2>/dev/null)"
done

for hwmon in /sys/class/hwmon/hwmon*; do
  [ "$(cat "$hwmon/name" 2>/dev/null)" = macsmc_hwmon ] || continue
  for label in "$hwmon"/power*_label "$hwmon"/temp*_label; do
    key=$(sed -n 's/.*(\([A-Za-z0-9]\{4\}\))$/\1/p' "$label")
    [ -n "$key" ] || continue
    case $label in
      */power*) printf 'rail\t%s\t%s\n' "$key" "${label%_label}_input" ;;
      */temp*) printf 'temp\t%s\t%s\n' "$key" "${label%_label}_input" ;;
    esac
  done
  for fan in "$hwmon"/fan*_input; do
    [ -e "$fan" ] && printf 'fan\t%s\t%s\n' "$(basename "$fan" _input)" "$fan"
  done
done
