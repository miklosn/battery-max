// Run with: node --test tests/*.test.js
// Energy.js and Model.js are QML JavaScript libraries; dropping their
// ".pragma library" line makes them plain scripts node can evaluate.
const test = require("node:test")
const assert = require("node:assert/strict")
const fs = require("node:fs")
const path = require("node:path")
const vm = require("node:vm")

function loadLibrary(name) {
  const source = fs.readFileSync(path.join(__dirname, "..", name), "utf8").replace(/^\.pragma library\n/, "")
  const context = vm.createContext({})
  vm.runInContext(source, context)
  return context
}

// Values made inside the vm context have its own prototypes, so results are
// copied through JSON before deep comparisons.
const Energy = loadLibrary("Energy.js")
const Model = loadLibrary("Model.js")

// A parsed record: every history key present, null unless given.
function record(fields) {
  const full = { at: fields.at }
  for (const key of Energy.HISTORY_KEYS) full[key] = fields[key] === undefined ? null : fields[key]
  return full
}

test("history keeps one record per step and only the last half hour", () => {
  const start = 1_000_000_000
  let history = []
  history = Energy.pushHistory(history, start, { system: 20, input: null, battery: -5, level: 50 })
  const skipped = Energy.pushHistory(history, start + 2000, { system: 99, input: null, battery: 0, level: 50 })
  assert.equal(skipped, history, "a reading inside the step is skipped")
  history = Energy.pushHistory(history, start + 10000, { system: 21, input: null, battery: -5, level: 50 })
  assert.equal(history.length, 2)
  history = Energy.pushHistory(history, start + Energy.HISTORY_WINDOW_MS + 5000, { system: 22, input: null, battery: -5, level: 49 })
  assert.deepEqual(JSON.parse(JSON.stringify(history.map(record => record.system))), [21, 22], "records older than the window are dropped")
})

test("saved history round-trips, rounded to a tenth", () => {
  const now = 2_000_000_000
  const saved = Energy.serializeHistory([{ at: now - 1000, system: 25.123, input: 86, battery: -3.456, level: 40 }])
  assert.deepEqual(JSON.parse(JSON.stringify(Energy.parseHistory(saved, now))),
    [record({ at: now - 1000, system: 25.1, input: 86, battery: -3.5, level: 40 })])
})

test("a damaged or hostile history file yields only what is usable", () => {
  const now = 2_000_000_000
  assert.equal(Energy.parseHistory("not json", now).length, 0)
  assert.equal(Energy.parseHistory('{"at": 1}', now).length, 0)
  const parsed = Energy.parseHistory(JSON.stringify([
    { at: now - 40 * 60000, system: 5 },
    { at: now + 60000, system: 5 },
    { at: "soon", system: 5 },
    { at: now - 5000, system: "<b>bold</b>", input: 1e9, level: 50 },
    { at: now - 9000, system: 7 }
  ]), now)
  assert.deepEqual(JSON.parse(JSON.stringify(parsed)), [
    record({ at: now - 9000, system: 7 }),
    record({ at: now - 5000, level: 50 })
  ])
})

test("each consumer's watts are kept in the saved history", () => {
  const now = 2_000_000_000
  const slices = Energy.breakdown({ PSTR: 20, PC0R: 8.04, POLR: 2, PORR: 1 })
  const fields = { at: now - 1000, system: 20 }
  for (const slice of slices) fields[slice.id] = slice.watts
  const parsed = Energy.parseHistory(Energy.serializeHistory([fields]), now)
  assert.equal(parsed[0].cpu, 8)
  assert.equal(parsed[0].io, 3)
  assert.equal(parsed[0].rest, 9)
  assert.deepEqual(JSON.parse(JSON.stringify(Energy.CONSUMER_IDS)), ["cpu", "io", "memory", "dgpu", "drives", "wifi", "rest"])
})

test("rail files are picked out of the discovery listing", () => {
  const files = Energy.railFiles([
    "rail\tPSTR\t/sys/class/hwmon/hwmon5/power40_input",
    "rail\tPC0R\t/sys/class/hwmon/hwmon5/power1_input",
    "rail\tPZ1G\t/sys/class/hwmon/hwmon5/power60_input",
    "temp\tTCXC\t/sys/class/hwmon/hwmon5/temp3_input"
  ].join("\n"))
  assert.deepEqual(JSON.parse(JSON.stringify(files)), {
    PSTR: "/sys/class/hwmon/hwmon5/power40_input",
    PC0R: "/sys/class/hwmon/hwmon5/power1_input"
  })
  const args = Energy.sensorArguments("rail\tPSTR\t/a\ntemp\tTCXC\t/b\nfan\tfan1\t/c")
  assert.deepEqual(JSON.parse(JSON.stringify(args)), ["temp:TCXC=/b", "fan:fan1=/c"], "the card's reader gets no rails")
})

test("series skips gaps and peak finds the highest value", () => {
  const history = [{ at: 1, input: 80 }, { at: 2, input: null }, { at: 3, input: 90 }]
  const points = Energy.series(history, "input")
  assert.deepEqual(JSON.parse(JSON.stringify(points)), [{ at: 1, value: 80 }, { at: 3, value: 90 }])
  assert.equal(Energy.peak(points), 90)
  assert.equal(Energy.peak([]), null)
})

test("breakdown names each consumer and leaves the rest of the system total", () => {
  const slices = Energy.breakdown({ PSTR: 20, PC0R: 8, PM0C: 1 })
  const byId = Object.fromEntries(slices.map(slice => [slice.id, slice.watts]))
  assert.equal(byId.cpu, 8)
  assert.equal(byId.memory, 1)
  assert.equal(byId.rest, 11)
})

test("health compares full capacity with design", () => {
  assert.equal(Energy.healthPercent(6984, 8790), 79)
  assert.equal(Energy.healthPercent(null, 8790), null)
  assert.equal(Energy.healthPercent(6984, 0), null)
})

test("time estimates stop at the charge limit", () => {
  // 50 of 100 Wh charging at 25 W towards an 80% limit: 1h12m, in 5-minute steps.
  assert.equal(Model.minutesRemaining(50, 100, 80, 25), 70)
  assert.equal(Model.minutesRemaining(85, 100, 80, 25), -1, "already past the limit")
  assert.equal(Model.minutesRemaining(30, 100, 100, -15), 120)
  assert.equal(Model.minutesRemaining(30, 100, 100, 0.2), -1, "too little flow to say")
})

test("the battery's own estimate is used only in its direction", () => {
  assert.equal(Model.hardwareMinutes("Charging", 6720, 0, 100), 112)
  assert.equal(Model.hardwareMinutes("Discharging", 6720, 0, 100), -1)
  assert.equal(Model.hardwareMinutes("Full", 0, 0, 100), -1)
})

test("under a charge limit the time to full is not used", () => {
  // The SMC counts to 100%: at 75% with an 80% limit it said 63 minutes.
  assert.equal(Model.hardwareMinutes("Charging", 3780, 0, 80), -1)
  assert.equal(Model.hardwareMinutes("Discharging", 0, 5400, 80), 90, "discharging is unaffected")
  // The estimate to the limit instead: 65.3 of 86.9 Wh at 43.7 W to 80%.
  assert.equal(Model.minutesRemaining(65.3, 86.9, 80, 43.7), 6)
})

test("supplies are found by type, skipping device batteries", () => {
  const found = Model.discoverSupplies([
    "supply\t/sys/class/power_supply/hid-mouse\tBattery\tDevice",
    "supply\t/sys/class/power_supply/macsmc-ac\tMains\t",
    "supply\t/sys/class/power_supply/macsmc-battery\tBattery\tSystem"
  ].join("\n"))
  assert.equal(found.mains, "/sys/class/power_supply/macsmc-ac")
  assert.equal(found.battery, "/sys/class/power_supply/macsmc-battery")
})

test("draw bands warn above 20W and 25W", () => {
  assert.equal(Model.drawBand(null), 0)
  assert.equal(Model.drawBand(12), 0)
  assert.equal(Model.drawBand(20), 0, "the band starts above its limit")
  assert.equal(Model.drawBand(20.5), 1)
  assert.equal(Model.drawBand(25), 1)
  assert.equal(Model.drawBand(31), 2)
})

// A sample every ten seconds from startMs, one watts value per sample.
function samplesEvery10s(startMs, wattsList) {
  return wattsList.map((watts, index) => ({ at: startMs + index * 10000, watts }))
}

test("the mean weights each sample by how long it held", () => {
  assert.equal(Model.meanWatts([]), null)
  assert.equal(Model.meanWatts([{ at: 0, watts: -12 }]), -12)
  // 50 s at -10 W, then a burst of quick -30 W samples over 2 s.
  const samples = [{ at: 0, watts: -10 }, { at: 50000, watts: -10 }, { at: 51000, watts: -30 }, { at: 52000, watts: -30 }]
  assert.ok(Math.abs(Model.meanWatts(samples) - -10.77) < 0.01, "the quick burst counts for 2 s, not half the samples")
})

test("draw trend needs two minutes of samples and a real change", () => {
  assert.equal(Model.drawTrend(samplesEvery10s(0, Array(10).fill(-12).concat([-30, -30]))), 0, "under two minutes of history")
  const steady = Array(24).fill(-12)
  assert.equal(Model.drawTrend(samplesEvery10s(0, steady)), 0)
  assert.equal(Model.drawTrend(samplesEvery10s(0, steady.concat([-13, -13, -13, -13, -13, -13]))), 0, "1 W is noise")
  assert.equal(Model.drawTrend(samplesEvery10s(0, steady.concat([-25, -25, -25, -25, -25, -25]))), 1, "the draw jumped")
  assert.equal(Model.drawTrend(samplesEvery10s(0, Array(24).fill(-25).concat([-8, -8, -8, -8, -8, -8]))), -1, "the draw dropped")
  assert.equal(Model.drawTrend(samplesEvery10s(0, Array(24).fill(30).concat([60, 60, 60, 60, 60, 60]))), 1, "charging reads by size too")
})

test("the bar's clock time keeps one width", () => {
  assert.equal(Model.formatClock(180), "3:00")
  assert.equal(Model.formatClock(160), "2:40")
  assert.equal(Model.formatClock(45), "0:45")
  assert.equal(Model.formatClock(5), "0:05")
  assert.equal(Model.formatClock(-1), "—")
})
