import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// OxidePM status in the bar (read-only). The only thing this widget runs is bin/oxidepm-widget-status, which
// runs `oxidepm --version` and `oxidepm status --json` and prints one normalized JSON line. It never starts the
// daemon and has no button that changes anything. Left click toggles the popup.
Panel {
  id: root
  moduleName: "io.github.oxidekit.oxidepm"
  ipcTarget: "oxidepm"

  // The bar sizes each slot from the widget's implicit size; without these the widget collapses to zero width.
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property string installLine: "curl -fsSL https://raw.githubusercontent.com/oxidekit/oxidepm/prod/scripts/install.sh | OXIDEPM_VERSION=0.5.0-rc.3 sh"
  readonly property string startLine: "oxidepm resurrect"
  readonly property string helper: decodeURIComponent(Qt.resolvedUrl("bin/oxidepm-widget-status").toString().replace(/^file:\/\//, ""))

  property var status: ({ state: "pending", version: null, counts: ({}), apps: [], message: "" })
  readonly property string st: status && status.state ? status.state : "error"
  readonly property var counts: status && status.counts ? status.counts : ({})
  readonly property var apps: status && status.apps ? status.apps : []

  readonly property color fg: root.bar ? root.bar.foreground : Commons.Color.foreground
  readonly property color dim: Qt.rgba(fg.r, fg.g, fg.b, 0.6)
  readonly property color bad: root.bar && root.bar.urgent ? root.bar.urgent : Commons.Color.urgent
  readonly property string ff: root.bar ? root.bar.fontFamily : Style.font.family
  readonly property int valueSize: Math.max(9, Math.round(Style.bar.iconFont * 0.92))
  readonly property int down: (counts.errored || 0) + (counts.backoff || 0)
  readonly property bool unhealthy: st === "ok" && down > 0
  readonly property bool quiet: st === "daemon_down" || st === "missing" || st === "old" || st === "daemon_old" || st === "pending"

  readonly property string readout: {
    if (st === "missing") return "OX n/a"
    if (st === "old") return "OX old"
    if (st === "daemon_old") return "OX restart"
    if (st === "daemon_down") return "OX off"
    if (st === "error") return "OX ?"
    if (st !== "ok") return "OX …"
    if (apps.length === 0) return "OX none"
    var s = "OX " + (counts.online || 0) + " up"
    if (down > 0) s += " " + down + " down"
    if ((counts.held || 0) > 0) s += " " + counts.held + " held"
    return s
  }
  readonly property color readoutColor: unhealthy ? bad : (quiet ? dim : fg)

  function refresh() {
    if (proc.running) return
    proc.command = ["python3", root.helper]
    proc.running = true
  }

  function fmtBytes(b) {
    if (!b) return "0 B"
    var u = ["B", "KiB", "MiB", "GiB", "TiB"]
    var i = Math.min(u.length - 1, Math.floor(Math.log(b) / Math.log(1024)))
    var v = b / Math.pow(1024, i)
    return (i === 0 ? v.toFixed(0) : v.toFixed(v < 10 ? 1 : 0)) + " " + u[i]
  }

  function stateColor(s) {
    if (s === "running") return Commons.Color.accent
    if (s === "errored" || s === "backoff" || s === "unhealthy") return root.bad
    return root.dim
  }

  function detail(a) {
    var bits = []
    if (a.hold_reason) bits.push("held: " + a.hold_reason)
    if (a.waiting_reason) bits.push("waiting: " + a.waiting_reason)
    if (a.last_exit) bits.push("last exit " + a.last_exit)
    return bits.join(" · ")
  }

  function open() {
    root.controller.show()
    refresh()
  }

  Process {
    id: proc
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          root.status = JSON.parse(text)
        } catch (e) {
          root.status = { state: "error", version: null, counts: {}, apps: [], message: "Unreadable helper output" }
        }
      }
    }
  }

  Timer {
    interval: Math.max(2, Number(root.setting("refreshIntervalSec", 5))) * 1000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    labelVisible: false
    hasVisualContent: true
    horizontalMargin: 6
    tooltipText: root.opened ? "" : (root.st === "ok" ? "OxidePM " + (root.status.version || "") : root.status.message)
    fixedWidth: vertical ? -1 : Math.ceil(label.implicitWidth + button.scaledHorizontalMargin * 2)
    fixedHeight: vertical ? Math.ceil(label.implicitHeight + Style.space(8)) : -1

    onPressed: function(b) { root.toggle() }

    Text {

      textFormat: Text.PlainText
      id: label
      anchors.centerIn: parent
      text: root.readout
      color: root.readoutColor
      font.family: root.ff
      font.pixelSize: root.valueSize
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(460))
    contentHeight: panel.fittedContentHeight(column.implicitHeight, Style.space(640))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onMoveRequested: function(dx, dy) { if (dy !== 0) list.flick(0, -dy * 900) }
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Column {
        id: column
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Style.space(10)

        Text {

          textFormat: Text.PlainText
          width: parent.width
          elide: Text.ElideRight
          text: root.st === "ok" && root.status.version ? "OxidePM " + root.status.version : "OxidePM"
          color: root.fg
          font.family: root.ff
          font.pixelSize: Style.font.title
          font.bold: true
        }

        // ---------- Not ready: one message, plus a line to copy where there is one ----------
        Column {
          visible: root.st !== "ok"
          width: parent.width
          spacing: Style.space(6)

          Text {

            textFormat: Text.PlainText
            width: parent.width
            wrapMode: Text.Wrap
            color: root.st === "error" ? root.bad : root.fg
            font.family: root.ff
            font.pixelSize: Style.font.bodySmall
            text: root.st === "missing" ? "OxidePM is not installed. Install it with this line (select and copy; the widget never runs it):"
                : root.st === "old" ? "Needs OxidePM 0.5 or newer" + (root.status.version ? " (found " + root.status.version + ")" : "")
                : root.st === "daemon_down" ? "OxidePM daemon is not running"
                : root.st === "pending" ? "Reading status…"
                : (root.status.message || "OxidePM status could not be read")
          }
          Text {
            textFormat: Text.PlainText
            visible: root.st === "daemon_down"
            width: parent.width
            wrapMode: Text.Wrap
            text: "Start it from a terminal (select and copy):"
            color: root.dim
            font.family: root.ff
            font.pixelSize: Style.font.caption
          }
          TextEdit {
            textFormat: TextEdit.PlainText
            visible: root.st === "missing" || root.st === "daemon_down"
            width: parent.width
            readOnly: true
            selectByMouse: true
            wrapMode: TextEdit.Wrap
            text: root.st === "missing" ? root.installLine : root.startLine
            color: root.fg
            selectionColor: Commons.Color.accent
            font.family: root.ff
            font.pixelSize: Style.font.bodySmall
          }
        }

        // ---------- App list ----------
        Text {
          textFormat: Text.PlainText
          visible: root.st === "ok" && root.apps.length === 0
          width: parent.width
          wrapMode: Text.Wrap
          text: "No apps are registered."
          color: root.dim
          font.family: root.ff
          font.pixelSize: Style.font.bodySmall
        }

        PanelSeparator {
          visible: root.st === "ok" && root.apps.length > 0
          foreground: root.fg
        }

        Flickable {
          id: list
          visible: root.st === "ok" && root.apps.length > 0
          width: parent.width
          height: Math.min(rows.implicitHeight, Style.space(480))
          contentHeight: rows.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds

          Column {
            id: rows
            width: list.width
            spacing: Style.space(8)

            Repeater {
              model: root.apps

              Item {
                id: row
                required property var modelData
                width: rows.width
                implicitHeight: top.implicitHeight + (sub.visible ? sub.implicitHeight + Style.space(1) : 0)

                Row {
                  id: top
                  width: parent.width
                  spacing: Style.space(8)
                  Text {
                    textFormat: Text.PlainText
                    width: parent.width * 0.4
                    elide: Text.ElideRight
                    text: row.modelData.name
                    color: root.fg
                    font.family: root.ff
                    font.pixelSize: Style.font.bodySmall
                  }
                  Text {
                    textFormat: Text.PlainText
                    width: parent.width * 0.18
                    text: row.modelData.state
                    color: root.stateColor(row.modelData.state)
                    font.family: root.ff
                    font.pixelSize: Style.font.bodySmall
                  }
                  Text {
                    textFormat: Text.PlainText
                    width: parent.width * 0.16
                    text: row.modelData.restarts + " restarts"
                    color: root.dim
                    font.family: root.ff
                    font.pixelSize: Style.font.caption
                  }
                  Text {
                    textFormat: Text.PlainText
                    width: parent.width * 0.18
                    horizontalAlignment: Text.AlignRight
                    text: root.fmtBytes(row.modelData.memory_bytes)
                    color: root.dim
                    font.family: root.ff
                    font.pixelSize: Style.font.caption
                  }
                }
                Text {
                  textFormat: Text.PlainText
                  id: sub
                  visible: text !== ""
                  anchors.top: top.bottom
                  anchors.topMargin: Style.space(1)
                  width: parent.width
                  wrapMode: Text.Wrap
                  maximumLineCount: 3
                  elide: Text.ElideRight
                  text: root.detail(row.modelData)
                  color: root.dim
                  font.family: root.ff
                  font.pixelSize: Style.font.caption
                }
              }
            }
          }
        }
      }
    }
  }
}
