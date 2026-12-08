# Battery Max

A bar widget for the [Omarchy](https://omarchy.org/) shell that shows what your
charger, laptop and battery are really doing, read straight from sysfs and the
Apple SMC.

![The widget on the bar](preview.png)

In the bar: a battery filled to the charge level, and beside it the capacity
the charger negotiated while plugged in (the averaged discharge on battery).

Click it for an energy card: power flowing from the charger to the system and
the battery, with moving dots. Click a part for its details below:

- **Charger**: negotiated capacity, watts delivered, voltage × current, how
  much of the capacity is in use, the left and right USB-C sides'
  temperatures, and input over the last half hour.
- **System**: total power over the last half hour, where it goes (CPU,
  Thunderbolt/IO, memory, Radeon, SSD, Wi-Fi, display and the rest; click one
  to draw its own history over the total), CPU clock,
  power profile, CPU, case and palm rest temperatures, fans and heat
  throttling.
- **Battery**: charge level and charge/discharge power over the last half hour,
  time to full or empty, its three temperature sensors, health against design
  capacity, charge cycles, voltage and charge limit.

Right click opens Omarchy's power panel.

## Requirements

- Omarchy with its shell.
- A laptop whose battery and charger appear under `/sys/class/power_supply`.
  The charger's negotiated capacity comes from its `input_power_limit`.
- For the per-rail power, temperatures and fans: the Apple SMC hwmon driver
  (`macsmc_hwmon`). Without it the card shows the charger and battery only.

Built and tested on a 2019 16" Intel MacBook Pro (T2) running Omarchy.

## Install

```sh
omarchy plugin add https://github.com/miklosn/battery-max.git --enable
```

## Notes

- Battery health is computed from charge (mAh), not energy: the driver's
  `energy_*` values are charge times the voltage of the moment, which runs
  above the nominal voltage batteries are rated at.
- The graphs' last half hour is saved in
  `~/.local/state/omarchy/io.github.miklosn.battery-max/history.json`, so it
  survives shell restarts.
- Which port the charger is plugged into isn't exposed; the side it's in
  usually runs warmer.

## Development

The sampling and parsing logic lives in `Energy.js` and `Model.js`, with tests:

```sh
node --test tests/*.test.js
```

Check the widget with `omarchy plugin validate .` and
`omarchy agent look plugin .`, then `omarchy restart shell` to load changes.

## License

MIT
