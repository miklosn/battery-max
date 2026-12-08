.pragma library

// Sysfs power readings are micro-units; anything that isn't a plain integer
// (missing file, ENODEV from firmware without a reading) is null.
function microToUnit(raw) {
  var value = parseInteger(raw)
  return value === null ? null : value / 1000000
}

function parseInteger(raw) {
  var text = String(raw === undefined || raw === null ? "" : raw).trim()
  return /^-?[0-9]+$/.test(text) ? parseInt(text, 10) : null
}

// The first Mains supply and the first system Battery from discover.sh's
// "supply <dir> <type> <scope>" lines.
function discoverSupplies(listing) {
  var found = { mains: "", battery: "" }
  var lines = String(listing || "").split("\n")
  for (var i = 0; i < lines.length; i++) {
    var fields = lines[i].split("\t")
    if (fields[0] !== "supply" || fields.length < 3) continue
    if (fields[2] === "Mains" && !found.mains) found.mains = fields[1]
    if (fields[2] === "Battery" && fields[3] !== "Device" && !found.battery) found.battery = fields[1]
  }
  return found
}

// Minutes from the battery's own time_to_full_now / time_to_empty_now
// (seconds), or -1 when it gives none for the current direction. Apple's SMC
// counts to 100% regardless of a charge limit, so under one its time to full
// is ignored and the estimate to the limit is used instead.
function hardwareMinutes(status, secondsToFull, secondsToEmpty, limitPercent) {
  if (status === "Charging" && limitPercent < 100) return -1
  var seconds = status === "Charging" ? secondsToFull : status === "Discharging" ? secondsToEmpty : null
  if (seconds === null || seconds <= 0) return -1
  return Math.round(seconds / 60)
}

// Instantaneous battery power swings by several watts between samples, so the
// time estimate divides by the mean over a window instead.
function pushSample(samples, atMs, watts, windowMs) {
  var kept = []
  for (var i = 0; i < samples.length; i++)
    if (atMs - samples[i].at <= windowMs) kept.push(samples[i])
  if (watts !== null) kept.push({ at: atMs, watts: watts })
  return kept
}

function meanWatts(samples) {
  if (samples.length === 0) return null
  var sum = 0
  for (var i = 0; i < samples.length; i++) sum += samples[i].watts
  return sum / samples.length
}

// Minutes until the charge target (charging) or empty (discharging), or -1
// when the averaged flow is too small to say anything useful.
function minutesRemaining(energyWh, fullWh, limitPercent, averageWatts) {
  if (energyWh === null || fullWh === null || averageWatts === null) return -1
  if (Math.abs(averageWatts) < 0.5) return -1
  var hours
  if (averageWatts > 0) {
    var targetWh = fullWh * limitPercent / 100
    if (energyWh >= targetWh) return -1
    hours = (targetWh - energyWh) / averageWatts
  } else {
    hours = energyWh / -averageWatts
  }
  var minutes = Math.round(hours * 60)
  // Above an hour, five-minute steps keep the estimate from ticking every sample.
  if (minutes >= 60) minutes = Math.round(minutes / 5) * 5
  return minutes
}

function formatMinutes(minutes) {
  if (minutes < 0) return "—"
  if (minutes < 60) return minutes + "m"
  var hours = Math.floor(minutes / 60)
  var rest = minutes % 60
  return rest === 0 ? hours + "h" : hours + "h " + rest + "m"
}

// Discharge levels the bar warns at: above the first it turns the warning
// colour, above the second the urgent one.
var DRAW_BANDS_WATTS = [20, 25]

// 0 under the first band, 1 past the first, 2 past the second.
function drawBand(watts) {
  if (watts === null || watts === undefined) return 0
  var band = 0
  for (var i = 0; i < DRAW_BANDS_WATTS.length; i++) {
    if (watts > DRAW_BANDS_WATTS[i]) band = i + 1
  }
  return band
}

function formatWatts(watts, decimals) {
  if (watts === null) return "—"
  return watts.toFixed(decimals) + "W"
}
