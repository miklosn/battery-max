import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Energy.js" as Energy

// A line chart of one reading over Energy.HISTORY_WINDOW_MS. Time runs across
// the whole window, so a fresh history fills in from the right rather than
// stretching a few minutes over the width.
Column {
  id: root

  property string title: ""
  property string caption: ""
  property string emptyText: ""
  property string startLabel: ""
  property string endLabel: ""
  // [{ at, value }], oldest first.
  property var points: []
  property color color: Commons.Color.accent
  readonly property color textColor: Commons.Color.popups.text
  // A fixed range when both are set; otherwise from zero (or below it, for
  // negative values) to a little above the highest value.
  property real fixedMin: NaN
  property real fixedMax: NaN
  property real minimumSpan: 10
  // A dashed reference line, such as the charge limit; NaN for none.
  property real markerValue: NaN
  // A second series drawn over the first on the same scale, such as one
  // consumer's share of the total. While it shows, the first is a muted line.
  property var overlayPoints: []
  property color overlayColor: Commons.Color.accent
  readonly property bool overlaid: overlayPoints.length >= 2

  readonly property real lowest: {
    var low = 0
    for (var i = 0; i < points.length; i++) low = Math.min(low, points[i].value)
    return low
  }
  readonly property real highest: {
    var high = 0
    for (var i = 0; i < points.length; i++) high = Math.max(high, points[i].value)
    for (var j = 0; j < overlayPoints.length; j++) high = Math.max(high, overlayPoints[j].value)
    return high
  }
  readonly property real rangeMin: !isNaN(fixedMin) ? fixedMin : lowest * 1.15
  readonly property real rangeMax: !isNaN(fixedMax) ? fixedMax : Math.max(rangeMin + minimumSpan, highest * 1.15)

  spacing: Style.space(6)

  component Caption: Text {
    textFormat: Text.PlainText
    color: root.textColor
    font.family: Style.font.family
    font.pixelSize: Style.font.caption
  }

  Item {
    width: parent.width
    implicitHeight: titleLabel.implicitHeight
    Caption { id: titleLabel; text: root.title; font.bold: true; font.letterSpacing: 1; opacity: 0.6 }
    Caption { anchors.right: parent.right; text: root.caption; opacity: 0.6 }
  }

  Caption {
    visible: root.points.length < 2
    text: root.emptyText
    opacity: 0.5
  }

  Canvas {
    id: chart
    visible: root.points.length >= 2
    width: parent.width
    height: Style.space(56)

    onWidthChanged: requestPaint()
    Connections {
      target: root
      function onPointsChanged() { chart.requestPaint() }
      function onRangeMinChanged() { chart.requestPaint() }
      function onRangeMaxChanged() { chart.requestPaint() }
      function onColorChanged() { chart.requestPaint() }
      function onMarkerValueChanged() { chart.requestPaint() }
      function onOverlayPointsChanged() { chart.requestPaint() }
      function onOverlayColorChanged() { chart.requestPaint() }
    }

    onPaint: {
      var ctx = getContext("2d")
      ctx.reset()
      var points = root.points
      if (points.length < 2) return

      var end = points[points.length - 1].at
      var start = end - Energy.HISTORY_WINDOW_MS
      var lineWidth = Math.max(1, Style.space(1.5))
      var span = root.rangeMax - root.rangeMin
      if (span <= 0) return
      function px(at) { return (at - start) / Energy.HISTORY_WINDOW_MS * width }
      function py(value) {
        var clamped = Math.max(root.rangeMin, Math.min(root.rangeMax, value))
        return height - lineWidth - (clamped - root.rangeMin) / span * (height - lineWidth * 2)
      }
      var baseline = py(Math.max(root.rangeMin, Math.min(root.rangeMax, 0)))
      var muted = Qt.rgba(root.textColor.r, root.textColor.g, root.textColor.b, 0.25)

      if (root.rangeMin < 0) {
        ctx.fillStyle = muted
        ctx.fillRect(0, Math.round(baseline), width, 1)
      }

      if (!isNaN(root.markerValue)) {
        ctx.fillStyle = muted
        var markerY = Math.round(py(root.markerValue))
        var dash = Style.space(4)
        for (var x = 0; x < width; x += dash * 2) ctx.fillRect(x, markerY, dash, 1)
      }

      // Draws a series as runs of points without a gap, each on its own,
      // with or without the area under it.
      function drawSeries(series, color, filled) {
        var runs = [[series[0]]]
        for (var i = 1; i < series.length; i++) {
          if (series[i].at - series[i - 1].at > Energy.HISTORY_GAP_MS) runs.push([])
          runs[runs.length - 1].push(series[i])
        }
        ctx.fillStyle = Qt.rgba(color.r, color.g, color.b, 0.18)
        ctx.strokeStyle = color
        ctx.lineWidth = lineWidth
        ctx.lineJoin = "round"
        for (var r = 0; r < runs.length; r++) {
          var run = runs[r]
          if (run.length < 2) continue
          if (filled) {
            ctx.beginPath()
            ctx.moveTo(px(run[0].at), baseline)
            for (var j = 0; j < run.length; j++) ctx.lineTo(px(run[j].at), py(run[j].value))
            ctx.lineTo(px(run[run.length - 1].at), baseline)
            ctx.closePath()
            ctx.fill()
          }
          ctx.beginPath()
          ctx.moveTo(px(run[0].at), py(run[0].value))
          for (var n = 1; n < run.length; n++) ctx.lineTo(px(run[n].at), py(run[n].value))
          ctx.stroke()
        }
      }

      if (root.overlaid) {
        drawSeries(points, Qt.rgba(root.textColor.r, root.textColor.g, root.textColor.b, 0.4), false)
        drawSeries(root.overlayPoints, root.overlayColor, true)
      } else {
        drawSeries(points, root.color, true)
      }
    }
  }

  Item {
    visible: chart.visible
    width: parent.width
    implicitHeight: startCaption.implicitHeight
    Caption { id: startCaption; text: root.startLabel; opacity: 0.5 }
    Caption { anchors.right: parent.right; text: root.endLabel; opacity: 0.5 }
  }
}
