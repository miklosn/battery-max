import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model
import "Energy.js" as Energy

// EV-style energy screen: charger -> laptop <-> battery with moving dots,
// always on top. Clicking a node opens its details and half-hour graphs
// below it: the charger's delivery, the system's power, heat and consumers,
// and the battery's charge, flow and health.
Column {
  id: root

  property var strings: null
  property bool animate: false
  property bool pluggedIn: false
  property var chargerLimitWatts: null
  property var inputWatts: null
  property var systemWatts: null
  property var batteryWatts: null
  property int levelPercent: -1
  property bool charging: false
  property string timeText: ""
  property var slices: []
  property var cpuTemperature: null
  property var batteryTemperature: null
  // Every temperature read, by SMC key, in °C.
  property var temperatures: ({})
  property var fanRpms: []
  property var throttlePerMinute: null
  property var history: []
  property var healthPercent: null
  property var fullMah: null
  property var designMah: null
  property var cycleCount: null
  property var chargerVolts: null
  property var chargerAmps: null
  property string powerProfile: "balanced"
  property var cpuGhz: null
  property int chargeLimitPercent: 100
  property var batteryVolts: null

  // The node whose details show under the diagram: "", "charger", "system"
  // or "battery".
  property string page: ""
  // The consumer whose history is drawn over the system total, or "".
  property string focusedConsumer: ""
  onPageChanged: focusedConsumer = ""
  onAnimateChanged: if (!animate) { page = ""; focusedConsumer = "" }

  readonly property color textColor: Commons.Color.popups.text
  readonly property color accent: Commons.Color.accent
  readonly property color urgent: Commons.Color.urgent
  // Themes often make "warning" red, so discharging uses the text color: it's
  // normal, not an alert. Slices are shades of the accent and the text color.
  readonly property color batteryFlowColor: charging ? accent : textColor
  readonly property var sliceColors: ({
    cpu: accent, io: Qt.alpha(accent, 0.55), memory: Qt.alpha(textColor, 0.6), dgpu: urgent,
    drives: Qt.alpha(textColor, 0.4), wifi: Qt.alpha(textColor, 0.3), rest: Qt.alpha(textColor, 0.15)
  })

  readonly property var inputPoints: Energy.series(history, "input")
  readonly property var systemPoints: Energy.series(history, "system")
  readonly property var batteryPoints: Energy.series(history, "battery")
  readonly property var levelPoints: Energy.series(history, "level")

  function t(key) { return strings ? strings.t(key) : key }
  function degrees(value) { return value === null ? "—" : Math.round(value) + "°C" }
  // On the charger but not charging. Under a limit the SMC pauses a few
  // percent below it and holds there, so this isn't tied to reaching it.
  readonly property bool paused: pluggedIn && !charging
  readonly property bool limited: chargeLimitPercent < 100
  // Under the battery in the diagram: what the time counts to, or why there
  // is none.
  readonly property string nodeTimeText: {
    if (paused) return limited ? t("battery.limitShort").arg(chargeLimitPercent) : ""
    if (charging && limited && timeText) return t("battery.toLimitShort").arg(timeText).arg(chargeLimitPercent)
    return timeText
  }
  readonly property var timeTile: {
    if (paused && limited) return { title: t("battery.paused"), value: t("battery.limitValue").arg(chargeLimitPercent), hot: false }
    if (paused) return { title: t("battery.onCharger"), value: levelPercent >= 99 ? t("battery.full") : t("battery.notCharging"), hot: false }
    if (!charging) return { title: t("battery.emptyIn"), value: timeText || "—", hot: false }
    return { title: limited ? t("battery.limitIn").arg(chargeLimitPercent) : t("battery.fullIn"), value: timeText || "—", hot: false }
  }
  function temperature(key) { return temperatures[key] === undefined ? null : temperatures[key] }
  readonly property var batteryTemperatures: {
    var values = []
    for (var i = 0; i < Energy.BATTERY_TEMPERATURE_KEYS.length; i++) {
      var value = temperature(Energy.BATTERY_TEMPERATURE_KEYS[i])
      if (value !== null) values.push(value)
    }
    return values
  }
  readonly property var hottestBatteryTemperature: batteryTemperatures.length ? Math.max.apply(null, batteryTemperatures) : batteryTemperature
  function watts(value, decimals) { return Model.formatWatts(value, decimals === undefined ? 1 : decimals) }
  function opaque(color) { return Qt.rgba(color.r, color.g, color.b, 1) }
  function fixed(value, decimals) { return value === null || value === undefined ? "—" : value.toFixed(decimals) }

  spacing: Style.space(10)

  component Label: Text {
    textFormat: Text.PlainText
    color: root.textColor
    font.family: Style.font.family
    font.pixelSize: Style.font.body
  }

  component SectionTitle: Label {
    font.pixelSize: Style.font.caption
    font.bold: true
    font.letterSpacing: 1
    opacity: 0.6
  }

  // A link between two nodes: a faint track with dots moving along it, faster
  // for more watts. Constant motion, so linear; still when animations are off.
  component FlowLine: Item {
    id: line
    property real watts: 0
    property bool reversed: false
    property color color: root.accent
    readonly property bool flowing: watts > 0.5
    readonly property int dotCount: 5
    property real phase: 0
    implicitHeight: Style.space(8)

    Rectangle {
      anchors.verticalCenter: parent.verticalCenter
      width: parent.width
      height: Math.max(1, Style.space(2))
      radius: height / 2
      color: line.color
      opacity: line.flowing ? 0.25 : 0.08
    }

    Repeater {
      model: line.flowing ? line.dotCount : 0
      Rectangle {
        readonly property real position: (line.phase + index / line.dotCount) % 1
        width: Style.space(5)
        height: width
        radius: width / 2
        color: line.color
        anchors.verticalCenter: parent.verticalCenter
        x: (line.reversed ? 1 - position : position) * (line.width - width)
        opacity: Math.sin(position * Math.PI)
      }
    }

    NumberAnimation on phase {
      from: 0
      to: 1
      loops: Animation.Infinite
      running: root.animate && line.flowing && Style.duration(1000) > 0
      duration: Math.max(600, Math.round(6000 / Math.sqrt(Math.max(1, line.watts))))
    }
  }

  // Makes a node toggle its details: highlighted while they're open, softly
  // on hover.
  component NodeHit: MouseArea {
    id: hit
    property string target: ""
    readonly property bool selected: root.page === target
    anchors.fill: parent
    anchors.margins: -Style.space(4)
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onClicked: root.page = selected ? "" : target

    Rectangle {
      anchors.fill: parent
      radius: Style.space(6)
      color: hit.selected ? root.accent : root.textColor
      opacity: hit.selected ? 0.16 : (hit.containsMouse ? 0.08 : 0)
      Behavior on opacity { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
    }
  }

  component Node: Item {
    id: node
    property string glyph: ""
    property string title: ""
    property string value: ""
    property bool dimmed: false
    property string target: ""
    width: Style.space(78)
    implicitHeight: nodeColumn.implicitHeight
    Column {
      id: nodeColumn
      width: parent.width
      spacing: Style.space(2)
      Label { anchors.horizontalCenter: parent.horizontalCenter; text: node.glyph; font.pixelSize: Style.font.display; opacity: node.dimmed ? 0.35 : 1 }
      Label { anchors.horizontalCenter: parent.horizontalCenter; text: node.title; font.pixelSize: Style.font.caption; opacity: 0.7 }
      Label { anchors.horizontalCenter: parent.horizontalCenter; text: node.value; font.bold: true; opacity: node.dimmed ? 0.35 : 1 }
    }
    NodeHit { target: node.target }
  }

  // Big figures side by side: [{ title, value, hot }].
  component Tiles: Row {
    id: tiles
    property var model: []
    width: parent.width
    Repeater {
      model: tiles.model
      Column {
        width: tiles.width / Math.max(1, tiles.model.length)
        spacing: Style.space(1)
        Label { width: parent.width; elide: Text.ElideRight; text: modelData.title; font.pixelSize: Style.font.caption; opacity: 0.7 }
        Label { width: parent.width; elide: Text.ElideRight; text: modelData.value; font.pixelSize: Style.font.title; font.bold: true; color: modelData.hot ? root.urgent : root.textColor }
      }
    }
  }

  // Label and value rows: [{ title, value }].
  component InfoRows: Column {
    id: rows
    property var model: []
    width: parent.width
    spacing: Style.space(4)
    Repeater {
      model: rows.model
      Item {
        width: rows.width
        implicitHeight: rowValue.implicitHeight
        Label { anchors.verticalCenter: parent.verticalCenter; text: modelData.title; font.pixelSize: Style.font.caption; opacity: 0.7 }
        Label { id: rowValue; anchors.right: parent.right; text: modelData.value; font.bold: true }
      }
    }
  }

  // A thin bar filled to `fraction`, for "how much of the most".
  component Meter: Item {
    id: meter
    property real fraction: 0
    property color color: root.accent
    width: parent.width
    implicitHeight: Style.space(8)
    Rectangle {
      anchors.fill: parent
      radius: height / 2
      color: root.textColor
      opacity: 0.1
    }
    Rectangle {
      height: parent.height
      width: parent.width * Math.max(0, Math.min(1, meter.fraction))
      radius: height / 2
      color: meter.color
      Behavior on width { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
    }
  }

  // ───────────── Flow diagram ─────────────
  Column {
    width: parent.width
    spacing: Style.space(8)

    Item {
      width: parent.width
      implicitHeight: flowRow.implicitHeight

      Row {
        id: flowRow
        width: parent.width
        readonly property real lineWidth: (width - chargerNode.width - laptopNode.width - batteryNode.width) / 2

        Node {
          id: chargerNode
          glyph: "󰚥"
          title: root.pluggedIn ? root.t("flow.charger") : root.t("flow.unplugged")
          value: root.pluggedIn ? root.watts(root.chargerLimitWatts, 0) : "—"
          dimmed: !root.pluggedIn
          target: "charger"
        }
        Column {
          width: flowRow.lineWidth
          anchors.top: parent.top
          anchors.topMargin: Style.space(8)
          spacing: Style.space(2)
          Label { anchors.horizontalCenter: parent.horizontalCenter; text: root.pluggedIn ? root.watts(root.inputWatts, 0) : ""; font.bold: true }
          FlowLine { width: parent.width; watts: root.pluggedIn ? (root.inputWatts || 0) : 0; color: root.accent }
        }
        Node {
          id: laptopNode
          glyph: "󰌢"
          title: root.t("flow.system")
          value: root.watts(root.systemWatts, 1)
          target: "system"
        }
        Column {
          width: flowRow.lineWidth
          anchors.top: parent.top
          anchors.topMargin: Style.space(8)
          spacing: Style.space(2)
          Label {
            anchors.horizontalCenter: parent.horizontalCenter
            text: root.batteryWatts === null ? "" : root.watts(Math.abs(root.batteryWatts), 0)
            font.bold: true
            color: root.batteryFlowColor
          }
          // Into the battery while charging, out of it towards the laptop otherwise.
          FlowLine {
            width: parent.width
            watts: root.batteryWatts === null ? 0 : Math.abs(root.batteryWatts)
            reversed: !root.charging
            color: root.batteryFlowColor
          }
        }
        Item {
          id: batteryNode
          width: Style.space(78)
          implicitHeight: batteryColumn.implicitHeight

          Column {
            id: batteryColumn
            width: parent.width
            spacing: Style.space(2)

            // Battery body filled to the level, with a terminal nub.
            Item {
              anchors.horizontalCenter: parent.horizontalCenter
              width: Style.space(52)
              height: Style.font.display
              Rectangle {
                id: batteryBody
                width: parent.width - nub.width
                height: parent.height - Style.space(6)
                anchors.verticalCenter: parent.verticalCenter
                radius: Style.space(3)
                color: "transparent"
                border.color: root.textColor
                border.width: Math.max(1, Style.space(1.5))
                Rectangle {
                  x: Style.space(3)
                  anchors.verticalCenter: parent.verticalCenter
                  height: parent.height - Style.space(6)
                  width: Math.max(0, (parent.width - Style.space(6)) * Math.max(0, root.levelPercent) / 100)
                  radius: Style.space(1.5)
                  color: root.levelPercent >= 0 && root.levelPercent <= 10 && !root.charging ? root.urgent : root.batteryFlowColor
                  Behavior on width { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
                }
              }
              Rectangle {
                id: nub
                anchors.left: batteryBody.right
                anchors.verticalCenter: parent.verticalCenter
                width: Style.space(3)
                height: batteryBody.height / 2.5
                radius: Style.space(1)
                color: root.textColor
              }
            }
            Label { anchors.horizontalCenter: parent.horizontalCenter; text: root.levelPercent < 0 ? "" : root.levelPercent + "%"; font.pixelSize: Style.font.caption; opacity: 0.7 }
            Label { anchors.horizontalCenter: parent.horizontalCenter; text: root.nodeTimeText; font.bold: true }
          }
          NodeHit { target: "battery" }
        }
      }
    }

    Label {
      visible: root.page === ""
      anchors.horizontalCenter: parent.horizontalCenter
      text: root.t("flow.hint")
      font.pixelSize: Style.font.caption
      opacity: 0.5
    }
  }

  Rectangle {
    visible: root.page !== ""
    width: parent.width
    height: 1
    color: root.textColor
    opacity: 0.12
  }

  // ───────────── Charger details ─────────────
  Column {
    width: parent.width
    spacing: Style.space(12)
    visible: root.page === "charger"

    Label {
      visible: !root.pluggedIn
      text: root.t("charger.unplugged")
      opacity: 0.6
    }

    Tiles {
      visible: root.pluggedIn
      model: [
        { title: root.t("charger.capacity"), value: root.watts(root.chargerLimitWatts, 0), hot: false },
        { title: root.t("charger.delivering"), value: root.watts(root.inputWatts, 0), hot: false },
        { title: root.t("charger.voltsAmps"), value: root.t("charger.voltsAmpsValue").arg(root.fixed(root.chargerVolts, 1)).arg(root.fixed(root.chargerAmps, 1)), hot: false }
      ]
    }

    Column {
      visible: root.pluggedIn && root.chargerLimitWatts !== null && root.inputWatts !== null
      width: parent.width
      spacing: Style.space(4)
      readonly property real fraction: root.chargerLimitWatts > 0 ? root.inputWatts / root.chargerLimitWatts : 0
      Label {
        text: root.t("charger.usage").arg(Math.round(parent.fraction * 100))
        font.pixelSize: Style.font.caption
        opacity: 0.7
      }
      Meter { fraction: parent.fraction }
    }

    // Which port the charger is in isn't exposed; the controller beside it
    // usually runs warmer, so the two sides are shown together.
    Column {
      width: parent.width
      spacing: Style.space(6)
      visible: root.temperature("TTLD") !== null || root.temperature("TTRD") !== null

      SectionTitle { text: root.t("section.ports") }
      Tiles {
        model: [
          { title: root.t("ports.left"), value: root.degrees(root.temperature("TTLD")), hot: false },
          { title: root.t("ports.right"), value: root.degrees(root.temperature("TTRD")), hot: false }
        ]
      }
      Label {
        width: parent.width
        wrapMode: Text.WordWrap
        text: root.t("ports.hint")
        font.pixelSize: Style.font.caption
        opacity: 0.5
      }
    }

    HistoryChart {
      width: parent.width
      title: root.t("chart.input")
      caption: root.inputPoints.length ? root.t("chart.peak").arg(root.watts(Energy.peak(root.inputPoints), 0)) : ""
      emptyText: root.t("chart.collecting")
      startLabel: root.t("chart.start")
      endLabel: root.t("chart.now")
      points: root.inputPoints
      color: root.accent
      markerValue: root.chargerLimitWatts === null ? NaN : root.chargerLimitWatts
      minimumSpan: root.chargerLimitWatts === null ? 10 : root.chargerLimitWatts
    }
  }

  // ───────────── System details ─────────────
  Column {
    width: parent.width
    spacing: Style.space(12)
    visible: root.page === "system"

    Tiles {
      model: [
        { title: root.t("system.now"), value: root.watts(root.systemWatts, 1), hot: false },
        { title: root.t("system.cpuClock"), value: root.cpuGhz === null ? "—" : root.t("system.ghz").arg(root.fixed(root.cpuGhz, 1)), hot: false },
        { title: root.t("system.profile"), value: root.t("profile." + root.powerProfile), hot: false }
      ]
    }

    // The total, with the consumer picked in the legend below drawn over it.
    HistoryChart {
      id: systemChart
      width: parent.width
      readonly property var focusPoints: root.focusedConsumer ? Energy.series(root.history, root.focusedConsumer) : []
      title: root.t("chart.system")
      caption: root.focusedConsumer
        ? (focusPoints.length ? root.t("chart.focusPeak").arg(root.t("consumer." + root.focusedConsumer)).arg(root.watts(Energy.peak(focusPoints), 1)) : "")
        : (root.systemPoints.length ? root.t("chart.peak").arg(root.watts(Energy.peak(root.systemPoints), 0)) : "")
      emptyText: root.t("chart.collecting")
      startLabel: root.t("chart.start")
      endLabel: root.t("chart.now")
      points: root.systemPoints
      color: root.accent
      overlayPoints: focusPoints
      overlayColor: root.focusedConsumer ? root.opaque(root.sliceColors[root.focusedConsumer]) : root.accent
    }

    // Where the system's power goes now; click one to graph it above.
    Column {
      width: parent.width
      spacing: Style.space(6)
      visible: root.slices.length > 0

      SectionTitle { text: root.t("section.consumers") }

      Row {
        id: stackedBar
        width: parent.width
        height: Style.space(10)
        readonly property real total: {
          var sum = 0
          for (var i = 0; i < root.slices.length; i++) sum += root.slices[i].watts
          return sum
        }
        Repeater {
          model: root.slices
          Rectangle {
            height: stackedBar.height
            width: stackedBar.total > 0 ? stackedBar.width * modelData.watts / stackedBar.total : 0
            color: root.sliceColors[modelData.id]
            Behavior on width { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
          }
        }
      }

      Flow {
        width: parent.width
        spacing: Style.space(10)
        Repeater {
          model: root.slices
          Item {
            id: legendItem
            readonly property bool selected: root.focusedConsumer === modelData.id
            readonly property real padding: Style.space(4)
            visible: modelData.watts >= 0.05 || selected
            implicitWidth: legendRow.implicitWidth + padding * 2
            implicitHeight: legendRow.implicitHeight + padding

            Rectangle {
              anchors.fill: parent
              radius: Style.space(4)
              color: legendItem.selected ? root.accent : root.textColor
              opacity: legendItem.selected ? 0.16 : (legendHit.containsMouse ? 0.08 : 0)
            }
            Row {
              id: legendRow
              anchors.centerIn: parent
              spacing: Style.space(4)
              Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: Style.space(8)
                height: width
                radius: Style.space(2)
                color: root.sliceColors[modelData.id]
              }
              Label { text: root.t("consumer." + modelData.id); opacity: legendItem.selected ? 1 : 0.7; font.pixelSize: Style.font.caption }
              Label { text: root.watts(modelData.watts, 1); font.pixelSize: Style.font.caption; font.bold: true }
            }
            MouseArea {
              id: legendHit
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.focusedConsumer = legendItem.selected ? "" : modelData.id
            }
          }
        }
      }

      Label {
        visible: root.focusedConsumer === ""
        text: root.t("consumers.hint")
        font.pixelSize: Style.font.caption
        opacity: 0.5
      }
    }

    // Thermals
    Column {
      width: parent.width
      spacing: Style.space(6)
      visible: root.cpuTemperature !== null || root.fanRpms.length > 0

      SectionTitle { text: root.t("section.thermals") }

      Tiles {
        model: [
          { title: root.t("thermal.cpu"), value: root.degrees(root.cpuTemperature), hot: root.cpuTemperature !== null && root.cpuTemperature >= 90 },
          { title: root.t("thermal.fans"), value: root.fanRpms.length ? root.fanRpms.map(function(rpm) { return Math.round(rpm) }).join(" / ") : "—", hot: false }
        ]
      }

      Tiles {
        visible: root.temperature("Ts1S") !== null || root.temperature("Ts0S") !== null || root.temperature("Ts0P") !== null
        model: [
          { title: root.t("surface.top"), value: root.degrees(root.temperature("Ts1S")), hot: root.temperature("Ts1S") !== null && root.temperature("Ts1S") >= 45 },
          { title: root.t("surface.bottom"), value: root.degrees(root.temperature("Ts0S")), hot: root.temperature("Ts0S") !== null && root.temperature("Ts0S") >= 45 },
          { title: root.t("surface.palmRest"), value: root.degrees(root.temperature("Ts0P")), hot: root.temperature("Ts0P") !== null && root.temperature("Ts0P") >= 40 },
          { title: root.t("surface.room"), value: root.degrees(root.temperature("TA0V")), hot: false }
        ]
      }

      Label {
        width: parent.width
        wrapMode: Text.WordWrap
        font.pixelSize: Style.font.caption
        readonly property bool throttling: root.throttlePerMinute !== null && root.throttlePerMinute >= 1
        text: root.throttlePerMinute === null ? root.t("thermal.throttleMeasuring")
          : (throttling ? root.t("thermal.throttling").arg(Math.round(root.throttlePerMinute)) : root.t("thermal.notThrottling"))
        color: throttling ? root.urgent : root.textColor
        opacity: throttling ? 1 : 0.6
      }
    }
  }

  // ───────────── Battery details ─────────────
  Column {
    width: parent.width
    spacing: Style.space(12)
    visible: root.page === "battery"

    Tiles {
      model: [
        { title: root.t("battery.charge"), value: root.levelPercent < 0 ? "—" : root.levelPercent + "%", hot: false },
        root.timeTile,
        { title: root.t("battery.temperature"), value: root.degrees(root.hottestBatteryTemperature), hot: root.hottestBatteryTemperature !== null && root.hottestBatteryTemperature >= 40 }
      ]
    }

    HistoryChart {
      width: parent.width
      title: root.t("chart.level")
      caption: root.chargeLimitPercent < 100 ? root.t("chart.limit").arg(root.chargeLimitPercent) : ""
      emptyText: root.t("chart.collecting")
      startLabel: root.t("chart.start")
      endLabel: root.t("chart.now")
      points: root.levelPoints
      color: root.batteryFlowColor
      fixedMin: 0
      fixedMax: 100
      markerValue: root.chargeLimitPercent < 100 ? root.chargeLimitPercent : NaN
    }

    HistoryChart {
      width: parent.width
      title: root.t("chart.battery")
      caption: root.t("chart.batteryCaption")
      emptyText: root.t("chart.collecting")
      startLabel: root.t("chart.start")
      endLabel: root.t("chart.now")
      points: root.batteryPoints
      color: root.batteryFlowColor
    }

    // Health: what the battery holds now against what it held new.
    Column {
      width: parent.width
      spacing: Style.space(6)

      SectionTitle { text: root.t("section.health") }

      Label {
        text: root.healthPercent === null ? "—"
          : root.t("battery.healthValue").arg(root.healthPercent).arg(root.fullMah).arg(root.designMah)
        font.bold: true
      }
      Meter {
        fraction: root.healthPercent === null ? 0 : root.healthPercent / 100
        color: root.healthPercent !== null && root.healthPercent < 80 ? root.urgent : root.accent
      }

      InfoRows {
        model: [
          { title: root.t("battery.cycles"), value: root.cycleCount === null ? "—" : String(root.cycleCount) },
          { title: root.t("battery.sensors"), value: root.batteryTemperatures.length ? root.batteryTemperatures.map(function(value) { return value.toFixed(1) }).join(" / ") + "°C" : "—" },
          { title: root.t("battery.voltage"), value: root.batteryVolts === null ? "—" : root.t("battery.voltageValue").arg(root.fixed(root.batteryVolts, 2)) },
          { title: root.t("battery.limit"), value: root.chargeLimitPercent < 100 ? root.chargeLimitPercent + "%" : root.t("battery.noLimit") }
        ]
      }
    }
  }
}
