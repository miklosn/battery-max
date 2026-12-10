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
var AVERAGE_WINDOW_MS = 300000
// The draw trend compares the last minute with the whole window, once the
// window holds at least two minutes, and only counts a change of at least
// 2 W and 20%: smaller moves are noise.
var TREND_RECENT_MS = 60000
var TREND_MIN_SPAN_MS = 120000
var TREND_MIN_WATTS = 2
var TREND_MIN_RATIO = 0.2

function pushSample(samples, atMs, watts, windowMs) {
  var kept = []
  for (var i = 0; i < samples.length; i++)
    if (atMs - samples[i].at <= windowMs) kept.push(samples[i])
  if (watts !== null) kept.push({ at: atMs, watts: watts })
  return kept
}

// The time-weighted mean: each sample counts for as long as it held, so a
// burst of quick samples while the card is open doesn't outweigh the rest.
function meanWatts(samples) {
  if (samples.length === 0) return null
  if (samples.length === 1) return samples[0].watts
  var weighted = 0
  var span = 0
  for (var i = 1; i < samples.length; i++) {
    var held = samples[i].at - samples[i - 1].at
    weighted += samples[i].watts * held
    span += held
  }
  return span > 0 ? weighted / span : samples[samples.length - 1].watts
}

// 1 when the draw over the last minute is clearly above the window's mean,
// -1 when clearly below, 0 otherwise or without enough history. Works on the
// size of the draw, so it reads the same charging or discharging.
function drawTrend(samples) {
  if (samples.length < 3) return 0
  var newest = samples[samples.length - 1].at
  if (newest - samples[0].at < TREND_MIN_SPAN_MS) return 0
  var overall = meanWatts(samples)
  // One sample before the cut-off, so the recent mean spans the full minute.
  var recentStart = newest - TREND_RECENT_MS
  var firstRecent = 0
  while (firstRecent < samples.length - 1 && samples[firstRecent + 1].at <= recentStart) firstRecent++
  var recent = meanWatts(samples.slice(firstRecent))
  if (overall === null || recent === null) return 0
  var change = Math.abs(recent) - Math.abs(overall)
  if (Math.abs(change) < TREND_MIN_WATTS) return 0
  if (Math.abs(change) < Math.abs(overall) * TREND_MIN_RATIO) return 0
  return change > 0 ? 1 : -1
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

// The bar's compact time, "2:40": always h:mm, so its width holds steady as
// the minutes change.
function formatClock(minutes) {
  if (minutes < 0) return "—"
  var rest = minutes % 60
  return Math.floor(minutes / 60) + ":" + (rest < 10 ? "0" : "") + rest
}

function formatWatts(watts, decimals) {
  if (watts === null) return "—"
  return watts.toFixed(decimals) + "W"
}
