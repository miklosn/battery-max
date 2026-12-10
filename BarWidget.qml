import QtQuick
import QtQml.Models
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model
import "Energy.js" as Energy

// Takes its numbers from /sys/class/power_supply, using UPower only for
// change signals: UPower's
// rate and time estimates lag and swing, and it doesn't expose the charger's
// negotiated input limit at all.
BarWidget {
  id: root
  moduleName: "io.github.miklosn.battery-max"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight
  visible: batteryDir !== ""

  // Plug, unplug and charge state changes arrive as UPower signals and sample
  // at once; the timer only keeps the watts and the average current.
  readonly property int sampleIntervalMs: popupOpen ? 5000 : 10000
  readonly property int averageWindowMs: Model.AVERAGE_WINDOW_MS

  property string mainsDir: ""
  property string batteryDir: ""

  property bool pluggedIn: false
  property var chargerLimitWatts: null
  property var inputWatts: null
  property var batteryWatts: null
  property var energyWh: null
  property var fullWh: null
  property int levelPercent: -1
  property int chargeLimitPercent: 100
  property string batteryStatus: ""
  property int hardwareMinutesLeft: -1
  property var batterySamples: []
  property var chargerVolts: null
  property var chargerAmps: null
  property var fullMah: null
  property var designMah: null
  property var cycleCount: null
  property var batteryVolts: null
  // SMC power rails by key, read on every sample so the graphs have each
  // consumer's history, not only while the card is open.
  property var railFiles: ({})
  property var history: []
  // The graphs' history survives shell restarts in this file: loaded on the
  // first sample, saved every HISTORY_SAVE_EVERY records and on shutdown.
  readonly property string stateDir: {
    var stateHome = Quickshell.env("XDG_STATE_HOME")
    if (!stateHome) stateHome = Quickshell.env("HOME") + "/.local/state"
    return stateHome + "/omarchy/io.github.miklosn.battery-max"
  }
  readonly property int historySaveEvery: 6
  property bool historyLoaded: false
  property int recordsSinceSave: 0

  // SMC rail watts by key, from the latest sample.
  property var railWatts: ({})
  // Card-only readings: temperatures and fans, thermal throttling.
  property var sensorArguments: []
  property var temperatures: ({})
  property var fanRpms: []
  property var throttleReading: null
  property var throttlePerMinute: null
  property var cpuKhz: null
  readonly property string powerProfile: PowerProfiles.profile === PowerProfile.PowerSaver ? "powerSaver"
    : (PowerProfiles.profile === PowerProfile.Performance ? "performance" : "balanced")
  readonly property var systemWatts: railWatts[Energy.SYSTEM_TOTAL_RAIL] === undefined ? null : railWatts[Energy.SYSTEM_TOTAL_RAIL]

  readonly property var averageBatteryWatts: Model.meanWatts(batterySamples)
  // Charging, the battery's own estimate (Apple's SMC fills time_to_full_now)
  // allows for charging slowing near full; it counts to 100%, so a charge
  // limit uses the averaged estimate. On battery the SMC's time_to_empty_now
  // follows the draw of the moment, so the five-minute average is used, with
  // the SMC only until there are samples.
  readonly property int averagedMinutesLeft: Model.minutesRemaining(energyWh, fullWh, chargeLimitPercent, averageBatteryWatts)
  readonly property bool hardwareTime: hardwareMinutesLeft >= 0 && (charging || averagedMinutesLeft < 0)
  // On the charger but not charging (paused at a limit, or full) there is no
  // time to give; the averaged flow would still hold the charging before it.
  readonly property int minutesLeft: pluggedIn && !charging ? -1
    : (hardwareTime ? hardwareMinutesLeft : averagedMinutesLeft)
  // Which way the draw is heading: 1 rising, -1 falling, 0 steady.
  readonly property int drawTrend: minutesLeft < 0 ? 0 : Model.drawTrend(batterySamples)
  readonly property bool charging: batteryStatus !== ""
    ? batteryStatus === "Charging"
    : averageBatteryWatts !== null && averageBatteryWatts > 0

  property bool popupOpen: false
  function close() { popupOpen = false }

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  component SysfsFile: FileView {
    blockLoading: true
    printErrors: false
    function readText() {
      if (path === "") return ""
      reload()
      return text()
    }
    function readMicro() { return Model.microToUnit(readText()) }
    function readInteger() { return Model.parseInteger(readText()) }
  }

  SysfsFile { id: mainsOnline; path: root.mainsDir ? root.mainsDir + "/online" : "" }
  SysfsFile { id: mainsPower; path: root.mainsDir ? root.mainsDir + "/power_now" : "" }
  SysfsFile { id: mainsLimit; path: root.mainsDir ? root.mainsDir + "/input_power_limit" : "" }
  SysfsFile { id: batteryPower; path: root.batteryDir ? root.batteryDir + "/power_now" : "" }
  SysfsFile { id: batteryEnergy; path: root.batteryDir ? root.batteryDir + "/energy_now" : "" }
  SysfsFile { id: batteryFull; path: root.batteryDir ? root.batteryDir + "/energy_full" : "" }
  SysfsFile { id: batteryLevel; path: root.batteryDir ? root.batteryDir + "/capacity" : "" }
  SysfsFile { id: batteryStatusFile; path: root.batteryDir ? root.batteryDir + "/status" : "" }
  SysfsFile { id: batteryTimeToFull; path: root.batteryDir ? root.batteryDir + "/time_to_full_now" : "" }
  SysfsFile { id: batteryTimeToEmpty; path: root.batteryDir ? root.batteryDir + "/time_to_empty_now" : "" }
  SysfsFile { id: batteryEndThreshold; path: root.batteryDir ? root.batteryDir + "/charge_control_end_threshold" : "" }
  SysfsFile { id: mainsVoltage; path: root.mainsDir ? root.mainsDir + "/voltage_now" : "" }
  SysfsFile { id: mainsCurrent; path: root.mainsDir ? root.mainsDir + "/current_now" : "" }
  // Capacity in charge, not energy: the driver's energy_* figures are charge
  // times the voltage of the moment, which runs above the nominal voltage the
  // battery is rated at (a 100 Wh battery reads about 107 Wh near full).
  SysfsFile { id: batteryChargeFull; path: root.batteryDir ? root.batteryDir + "/charge_full" : "" }
  SysfsFile { id: batteryChargeFullDesign; path: root.batteryDir ? root.batteryDir + "/charge_full_design" : "" }
  SysfsFile { id: batteryCycles; path: root.batteryDir ? root.batteryDir + "/cycle_count" : "" }
  SysfsFile { id: batteryVoltage; path: root.batteryDir ? root.batteryDir + "/voltage_now" : "" }
  Instantiator {
    id: railReaders
    model: Object.keys(root.railFiles)
    delegate: SysfsFile {
      required property string modelData
      path: root.railFiles[modelData]
    }
  }

  function readRails() {
    var rails = {}
    for (var i = 0; i < railReaders.count; i++) {
      var reader = railReaders.objectAt(i)
      if (!reader) continue
      var watts = reader.readMicro()
      if (watts !== null) rails[reader.modelData] = watts
    }
    return rails
  }

  function sample() {
    var wasPluggedIn = pluggedIn
    pluggedIn = mainsOnline.readInteger() === 1
    // The average straddling a plug or unplug describes neither state.
    if (pluggedIn !== wasPluggedIn) batterySamples = []

    chargerLimitWatts = pluggedIn ? mainsLimit.readMicro() : null
    inputWatts = pluggedIn ? mainsPower.readMicro() : null
    chargerVolts = pluggedIn ? mainsVoltage.readMicro() : null
    chargerAmps = pluggedIn ? mainsCurrent.readMicro() : null
    batteryWatts = batteryPower.readMicro()
    energyWh = batteryEnergy.readMicro()
    fullWh = batteryFull.readMicro()

    var level = batteryLevel.readInteger()
    levelPercent = level === null ? -1 : level
    var threshold = batteryEndThreshold.readInteger()
    chargeLimitPercent = threshold === null || threshold <= 0 ? 100 : threshold

    batteryStatus = batteryStatusFile.readText().trim()
    hardwareMinutesLeft = Model.hardwareMinutes(batteryStatus, batteryTimeToFull.readInteger(), batteryTimeToEmpty.readInteger(), chargeLimitPercent)

    batterySamples = Model.pushSample(batterySamples, Date.now(), batteryWatts, averageWindowMs)
    railWatts = readRails()
    var record = {
      system: systemWatts,
      input: inputWatts,
      battery: batteryWatts,
      level: levelPercent >= 0 ? levelPercent : null
    }
    var slices = Energy.breakdown(railWatts)
    for (var i = 0; i < slices.length; i++) record[slices[i].id] = slices[i].watts

    if (!historyLoaded) loadHistory()
    // Assigned only when a record was added, so the charts repaint once per
    // history step rather than on every sample.
    var nextHistory = Energy.pushHistory(history, Date.now(), record)
    if (nextHistory !== history) {
      history = nextHistory
      if (++recordsSinceSave >= historySaveEvery) saveHistory()
    }
    if (popupOpen) {
      batteryVolts = batteryVoltage.readMicro()
      refreshDetails()
    }
  }

  function loadHistory() {
    historyFile.reload()
    history = Energy.parseHistory(historyFile.text(), Date.now())
    historyLoaded = true
  }

  function saveHistory() {
    if (!historyLoaded || stateDir === "") return
    historyFile.setText(Energy.serializeHistory(history) + "\n")
    recordsSinceSave = 0
  }

  Component.onDestruction: saveHistory()

  FileView {
    id: historyFile
    path: root.stateDir + "/history.json"
    blockLoading: true
    atomicWrites: true
    printErrors: false
  }

  function refreshDetails() {
    if (detailsProcess.running) return
    detailsProcess.command = [Qt.resolvedUrl("details.sh").toString().replace("file://", "")].concat(sensorArguments)
    detailsProcess.running = true
  }

  function applyDetails(output) {
    var temps = {}
    var fans = []
    var throttle = null
    var khz = null
    var lines = String(output).split("\n")
    for (var i = 0; i < lines.length; i++) {
      var fields = lines[i].split("\t")
      if (fields[0] === "temp" && fields.length >= 3) {
        var milliDegrees = Model.parseInteger(fields[2])
        if (milliDegrees !== null) temps[fields[1]] = milliDegrees / 1000
      } else if (fields[0] === "fan" && fields.length >= 3) {
        var rpm = Model.parseInteger(fields[2])
        if (rpm !== null) fans.push(rpm)
      } else if (fields[0] === "throttle") {
        var count = Model.parseInteger(fields[1])
        if (count !== null) throttle = { at: Date.now(), count: count }
      } else if (fields[0] === "cpufreq") {
        khz = Model.parseInteger(fields[1])
      }
    }
    temperatures = temps
    fanRpms = fans
    cpuKhz = khz
    // Only consecutive readings of one open card make a rate.
    var rate = Energy.throttlePerMinute(throttleReading, throttle)
    if (rate !== null) throttlePerMinute = rate
    throttleReading = throttle
  }

  Process {
    id: detailsProcess
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.applyDetails(text) }
  }

  Process {
    id: discoverProcess
    running: true
    command: [Qt.resolvedUrl("discover.sh").toString().replace("file://", ""), root.stateDir]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var found = Model.discoverSupplies(text)
        root.mainsDir = found.mains
        root.batteryDir = found.battery
        root.sensorArguments = Energy.sensorArguments(text)
        root.railFiles = Energy.railFiles(text)
        if (root.batteryDir) root.sample()
      }
    }
  }

  Timer {
    interval: root.sampleIntervalMs
    running: root.batteryDir !== ""
    repeat: true
    onTriggered: root.sample()
  }

  Connections {
    target: UPower
    function onOnBatteryChanged() { root.sample() }
  }

  Connections {
    target: UPower.displayDevice
    function onStateChanged() { root.sample() }
  }

  onPopupOpenChanged: {
    throttleReading = null
    throttlePerMinute = null
    if (popupOpen && batteryDir) {
      // Capacity and cycles change over months; once per opening is plenty.
      var fullAh = batteryChargeFull.readMicro()
      var designAh = batteryChargeFullDesign.readMicro()
      fullMah = fullAh === null ? null : Math.round(fullAh * 1000)
      designMah = designAh === null ? null : Math.round(designAh * 1000)
      cycleCount = batteryCycles.readInteger()
      sample()
    }
  }

  // The averaged discharge on battery, so the band doesn't flicker.
  readonly property var drawWatts: {
    if (pluggedIn) return null
    var watts = averageBatteryWatts !== null ? averageBatteryWatts : batteryWatts
    return watts === null ? null : Math.abs(watts)
  }
  readonly property int drawBand: Model.drawBand(drawWatts)
  // Beside the battery: the capacity the charger negotiated when plugged in;
  // on battery the time left, or the draw until there is an estimate.
  readonly property string barText: {
    if (pluggedIn) return chargerLimitWatts === null ? "" : Math.round(chargerLimitWatts) + "W"
    if (minutesLeft >= 0) return Model.formatClock(minutesLeft)
    return drawWatts === null ? "" : Math.round(drawWatts) + "W"
  }
  // Past a draw band the watts join the time, so the warning shows in
  // grayscale themes too, where the warning and urgent colours are grey.
  // Where the time is heading: down while the draw rises. Its slot stays
  // reserved on battery, so the bar doesn't shift when it comes and goes.
  readonly property string barTrendText: drawTrend > 0 ? "↓" : (drawTrend < 0 ? "↑" : "")
  readonly property string barDrawText: drawBand > 0 && minutesLeft >= 0 && drawWatts !== null
    ? Math.round(drawWatts) + "W" : ""
  readonly property bool lowBattery: !pluggedIn && levelPercent >= 0 && levelPercent <= 10

  function signedWatts(watts) {
    if (watts === null) return "—"
    return (watts > 0 ? "+" : "") + watts.toFixed(1) + "W"
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    hasVisualContent: root.levelPercent >= 0
    labelVisible: false
    active: root.lowBattery
    fixedWidth: vertical ? -1 : gauge.implicitWidth + scaledHorizontalMargin * 2
    fixedHeight: vertical ? gauge.implicitHeight + scaledVerticalPadding * 2 : -1
    tooltipText: root.popupOpen ? "" : (root.pluggedIn
      ? strings.t("tooltipPlugged").arg(Model.formatWatts(root.chargerLimitWatts, 0)).arg(Model.formatWatts(root.inputWatts, 1)).arg(root.signedWatts(root.batteryWatts))
      : strings.t("tooltipBattery").arg(Model.formatWatts(root.averageBatteryWatts === null ? null : -root.averageBatteryWatts, 1)).arg(Model.formatMinutes(root.minutesLeft))
        + (root.drawTrend > 0 ? "\n" + strings.t("trendRising") : (root.drawTrend < 0 ? "\n" + strings.t("trendFalling") : "")))
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) {
        root.popupOpen = false
        if (!root.bar) return
        if (!root.bar.shell || typeof root.bar.shell.toggle !== "function" || !root.bar.shell.toggle("omarchy.power", "{}"))
          root.bar.run("omarchy-shell shell toggle omarchy.power")
      } else {
        root.popupOpen = !root.popupOpen
      }
    }

    Grid {
      id: gauge
      anchors.centerIn: parent
      columns: button.vertical ? 1 : 4
      columnSpacing: Style.space(6)
      rowSpacing: Style.space(2)
      horizontalItemAlignment: Grid.AlignHCenter
      verticalItemAlignment: Grid.AlignVCenter
      scale: button.pressScale

      readonly property color ink: button.active ? button.activeColor : button.foreground
      // Past the draw bands the fill and the watts take the warning, then the
      // urgent colour; the outline and the time stay the bar's.
      readonly property color drawInk: root.lowBattery || root.drawBand >= 2 ? button.activeColor
        : (root.drawBand === 1 ? Commons.Color.warning : gauge.ink)

      // A battery outline filled to the charge level; the watts sit beside it
      // in the bar's own font, where they stay readable.
      Item {
        id: battery
        width: Style.space(22)
        height: Style.space(12)

        readonly property real stroke: Math.max(1, Style.space(1.2))
        readonly property real inset: stroke + Style.space(1)
        readonly property color fillColor: root.charging ? Commons.Color.accent : gauge.drawInk

        Rectangle {
          id: body
          width: parent.width - nub.width
          height: parent.height
          radius: Style.space(2.5)
          color: "transparent"
          border.color: gauge.ink
          border.width: battery.stroke

          Item {
            id: fill
            x: battery.inset
            y: battery.inset
            height: body.height - battery.inset * 2
            width: (body.width - battery.inset * 2) * Math.max(0, Math.min(100, root.levelPercent)) / 100

            Rectangle {
              anchors.fill: parent
              radius: Style.space(1.5)
              color: battery.fillColor
            }
          }
        }

        Rectangle {
          id: nub
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          width: Style.space(2.5)
          height: body.height / 2.5
          radius: Style.space(1)
          color: gauge.ink
        }
      }

      Text {
        textFormat: Text.PlainText
        visible: text !== ""
        text: root.barText
        color: root.lowBattery ? button.activeColor : gauge.ink
        font.family: button.fontFamily
        font.pixelSize: button.vertical ? Style.font.caption : button.fontSize
      }

      Text {
        textFormat: Text.PlainText
        visible: !root.pluggedIn && root.minutesLeft >= 0
        width: Math.ceil(Math.max(downArrow.advanceWidth, upArrow.advanceWidth))
        horizontalAlignment: Text.AlignHCenter
        text: root.barTrendText
        color: gauge.ink
        font.family: button.fontFamily
        font.pixelSize: button.vertical ? Style.font.caption : button.fontSize

        TextMetrics {
          id: downArrow
          text: "↓"
          font.family: button.fontFamily
          font.pixelSize: button.vertical ? Style.font.caption : button.fontSize
        }
        TextMetrics {
          id: upArrow
          text: "↑"
          font.family: button.fontFamily
          font.pixelSize: button.vertical ? Style.font.caption : button.fontSize
        }
      }

      Text {
        textFormat: Text.PlainText
        visible: text !== ""
        text: root.barDrawText
        color: gauge.drawInk
        font.family: button.fontFamily
        font.pixelSize: button.vertical ? Style.font.caption : button.fontSize
        font.bold: root.drawBand >= 2
      }
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(380))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(10)

      EnergyFlow {
        width: parent.width
        strings: strings
        cardOpen: root.popupOpen
        pluggedIn: root.pluggedIn
        chargerLimitWatts: root.chargerLimitWatts
        inputWatts: root.inputWatts
        systemWatts: root.systemWatts
        batteryWatts: root.batteryWatts
        levelPercent: root.levelPercent
        charging: root.charging
        timeText: root.minutesLeft < 0 ? ""
          : (root.hardwareTime ? Model.formatMinutes(root.minutesLeft) : strings.t("estimated").arg(Model.formatMinutes(root.minutesLeft)))
        slices: Energy.breakdown(root.railWatts)
        cpuTemperature: root.temperatures.TCXC === undefined ? null : root.temperatures.TCXC
        batteryTemperature: root.temperatures.TB0T === undefined ? null : root.temperatures.TB0T
        temperatures: root.temperatures
        fanRpms: root.fanRpms
        throttlePerMinute: root.throttlePerMinute
        history: root.history
        chargeLimitPercent: root.chargeLimitPercent
        batteryVolts: root.batteryVolts
        healthPercent: Energy.healthPercent(root.fullMah, root.designMah)
        fullMah: root.fullMah
        designMah: root.designMah
        cycleCount: root.cycleCount
        chargerVolts: root.chargerVolts
        chargerAmps: root.chargerAmps
        powerProfile: root.powerProfile
        cpuGhz: root.cpuKhz === null ? null : root.cpuKhz / 1000000
      }

      Text {
        textFormat: Text.PlainText
        text: strings.t("hint")
        color: Commons.Color.popups.text
        opacity: 0.5
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }
    }
  }
}
