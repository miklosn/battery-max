.pragma library

// SMC rails behind each slice of the "where it goes" bar. PSTR is the
// system total; whatever the named rails don't cover (mostly the display
// backlight) is shown as the remainder.
var CONSUMERS = [
  { id: "cpu", rails: ["PC0R"] },
  { id: "io", rails: ["POLR", "PORR"] },
  { id: "memory", rails: ["PM0C"] },
  { id: "dgpu", rails: ["PG0R"] },
  { id: "drives", rails: ["PH0R", "PH1R"] },
  { id: "wifi", rails: ["PAPC"] }
]
var SYSTEM_TOTAL_RAIL = "PSTR"
// Every slice's id, in stacking order, ending with the remainder.
var CONSUMER_IDS = CONSUMERS.map(function(consumer) { return consumer.id }).concat(["rest"])

function railKeys() {
  var keys = [SYSTEM_TOTAL_RAIL]
  for (var i = 0; i < CONSUMERS.length; i++) keys = keys.concat(CONSUMERS[i].rails)
  return keys
}

// Temperatures the card shows: hottest CPU core; the battery's three sensors;
// the case's top, bottom and palm rest, and the SMC's estimate of the room;
// the left and right Thunderbolt controllers, next to the USB-C ports.
var TEMPERATURE_KEYS = ["TCXC", "TB0T", "TB1T", "TB2T", "Ts1S", "Ts0S", "Ts0P", "TA0V", "TTLD", "TTRD"]
var BATTERY_TEMPERATURE_KEYS = ["TB0T", "TB1T", "TB2T"]

// The rails' files from discover.sh's "<kind> <KEY> <file>" lines, as
// { KEY: file }. The widget reads these itself on every sample, open or not,
// so the graphs have each consumer's history.
function railFiles(listing) {
  var wanted = railKeys()
  var files = {}
  var lines = String(listing || "").split("\n")
  for (var i = 0; i < lines.length; i++) {
    var fields = lines[i].split("\t")
    if (fields.length >= 3 && fields[0] === "rail" && wanted.indexOf(fields[1]) >= 0) files[fields[1]] = fields[2]
  }
  return files
}

// Sensor files for details.sh, which reads them only while the card is open,
// as ["kind:KEY=file", ...]: the temperatures the card shows, and every fan.
function sensorArguments(listing) {
  var wanted = { temp: TEMPERATURE_KEYS }
  var args = []
  var lines = String(listing || "").split("\n")
  for (var i = 0; i < lines.length; i++) {
    var fields = lines[i].split("\t")
    if (fields.length < 3) continue
    if (fields[0] === "fan" || (wanted[fields[0]] && wanted[fields[0]].indexOf(fields[1]) >= 0))
      args.push(fields[0] + ":" + fields[1] + "=" + fields[2])
  }
  return args
}

// Throttle events per minute between two { at, count } readings, or null.
function throttlePerMinute(previous, current) {
  if (!previous || !current || current.at <= previous.at || current.count < previous.count) return null
  return (current.count - previous.count) * 60000 / (current.at - previous.at)
}

// [{ id, watts }] for each consumer, then "rest" for the remainder of the
// system total. Missing rails count as nothing.
function breakdown(railWatts) {
  var total = railWatts[SYSTEM_TOTAL_RAIL]
  if (total === undefined || total === null) return []
  var slices = []
  var named = 0
  for (var i = 0; i < CONSUMERS.length; i++) {
    var watts = 0
    for (var j = 0; j < CONSUMERS[i].rails.length; j++) watts += railWatts[CONSUMERS[i].rails[j]] || 0
    named += watts
    slices.push({ id: CONSUMERS[i].id, watts: watts })
  }
  slices.push({ id: "rest", watts: Math.max(0, total - named) })
  return slices
}

// Readings for the card's graphs ({ at, system, input, battery, level } and
// each consumer's watts by id, any of them null): a record every
// HISTORY_STEP_MS, kept for HISTORY_WINDOW_MS.
// The open card samples faster; those extra readings are skipped so the
// graphs' spacing stays even.
var HISTORY_WINDOW_MS = 30 * 60 * 1000
var HISTORY_STEP_MS = 10000
// Longer between records means the shell was down or the laptop asleep; the
// graphs break the line there instead of bridging it.
var HISTORY_GAP_MS = HISTORY_STEP_MS * 3
var HISTORY_KEYS = ["system", "input", "battery", "level"].concat(CONSUMER_IDS)

function pushHistory(history, atMs, record) {
  var last = history.length > 0 ? history[history.length - 1] : null
  if (last && atMs - last.at < HISTORY_STEP_MS * 0.9) return history
  var kept = []
  for (var i = 0; i < history.length; i++)
    if (atMs - history[i].at <= HISTORY_WINDOW_MS) kept.push(history[i])
  record.at = atMs
  kept.push(record)
  return kept
}

// The saved history file as records still inside the window, oldest first.
// A damaged or hand-edited file gives what's usable in it, never an error.
function parseHistory(text, nowMs) {
  var parsed
  try {
    parsed = JSON.parse(text)
  } catch (error) {
    return []
  }
  if (!Array.isArray(parsed)) return []
  var records = []
  for (var i = 0; i < parsed.length; i++) {
    var item = parsed[i]
    if (!item || typeof item.at !== "number" || !isFinite(item.at)) continue
    if (item.at > nowMs || nowMs - item.at > HISTORY_WINDOW_MS) continue
    var record = { at: item.at }
    for (var k = 0; k < HISTORY_KEYS.length; k++) {
      var value = item[HISTORY_KEYS[k]]
      record[HISTORY_KEYS[k]] = typeof value === "number" && isFinite(value) && Math.abs(value) < 10000 ? value : null
    }
    records.push(record)
  }
  records.sort(function(left, right) { return left.at - right.at })
  return records
}

// Watts to a tenth are plenty for a graph and keep the file small.
function serializeHistory(history) {
  var compact = []
  for (var i = 0; i < history.length; i++) {
    var record = { at: history[i].at }
    for (var k = 0; k < HISTORY_KEYS.length; k++) {
      var value = history[i][HISTORY_KEYS[k]]
      record[HISTORY_KEYS[k]] = value === null || value === undefined ? null : Math.round(value * 10) / 10
    }
    compact.push(record)
  }
  return JSON.stringify(compact)
}

// One reading out of the history as [{ at, value }], skipping gaps.
function series(history, key) {
  var points = []
  for (var i = 0; i < history.length; i++) {
    var value = history[i][key]
    if (value !== null && value !== undefined) points.push({ at: history[i].at, value: value })
  }
  return points
}

function peak(points) {
  if (points.length === 0) return null
  var high = points[0].value
  for (var i = 1; i < points.length; i++) high = Math.max(high, points[i].value)
  return high
}

// What the battery holds when full now, as a percent of its design capacity.
function healthPercent(full, design) {
  if (full === null || design === null || design <= 0) return null
  return Math.round(full / design * 100)
}
