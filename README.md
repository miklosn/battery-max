# Battery Max

A bar widget for the [Omarchy](https://omarchy.org/) shell that shows what your
charger, laptop and battery are really doing, read straight from sysfs and the
Apple SMC.

![The widget on the bar](preview.png)

In the bar: a battery filled to the charge level, and beside it the capacity
the charger negotiated while plugged in, or the time left on battery as
h:mm (`2:40`), which keeps the same width as it counts down. The time
comes from the average draw over the last five minutes, so it doesn't jump
with every spike; an arrow beside it (`↓` or `↑`) shows where it's heading when
the last minute's draw is at least 2 W and 20% off that average. When the
averaged draw on battery goes above 20 W, the watts appear after the time and
the fill and watts take the theme's warning colour; above 25 W the urgent
colour, with the watts in bold (`DRAW_BANDS_WATTS` in `Model.js`).

Click it for an energy card: power flowing from the charger to the system and
the battery, with arrows showing which way it flows. Nothing in it animates,
so an open card only redraws when a reading changes. Click a part for its
details below:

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

Built and tested on:

- MacBook Pro 16-inch, 2019 (`MacBookPro16,1`): Intel Core i9-9880H, T2
  chip, Radeon graphics, 100 Wh battery, 100 W USB-C charger
- Omarchy 4.6.0 with the `linux-t2` kernel 7.3.6

Other machines may expose different sensors or none; the card leaves out
what it can't read.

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
