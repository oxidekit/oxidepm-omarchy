import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The widget reads status every few seconds with `oxidepm --version` and `oxidepm status --json`.
// On request, the import helper uses `oxidepm --version` and `oxidepm import procfile --stdout` to preview.
// Only the confirmation button runs `oxidepm import procfile` to write oxidepm.config.toml beside the
// Procfile and `oxidepm start` to start its apps. The widget never starts the daemon by itself.
// The confirmed start can launch the daemon. Left click toggles the popup.
Panel {
  id: root
  moduleName: "io.github.oxidekit.oxidepm"
  ipcTarget: "oxidepm"

  // The bar sizes each slot from the widget's implicit size; without these the widget collapses to zero width.
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property string installLine: "curl -fsSL https://raw.githubusercontent.com/oxidekit/oxidepm/prod/scripts/install.sh | sh"
  readonly property string startLine: "oxidepm resurrect"
  readonly property string helper: decodeURIComponent(Qt.resolvedUrl("bin/oxidepm-widget-status").toString().replace(/^file:\/\//, ""))
  readonly property string importHelper: decodeURIComponent(Qt.resolvedUrl("bin/oxidepm-widget-import").toString().replace(/^file:\/\//, ""))

  property var status: ({ state: "pending", version: null, counts: ({}), apps: [], message: "" })
  readonly property string st: status && status.state ? status.state : "error"
  readonly property var counts: status && status.counts ? status.counts : ({})
  readonly property var apps: status && status.apps ? status.apps : []
  property bool refreshPending: false

  property var importResult: null
  // The folder typed in the panel. The field lives in the panel's lazily built content,
  // so the text is kept here for the preview command.
  property string folderText: ""
  readonly property bool canImport: st === "ok" || st === "daemon_down"
  readonly property var preview: importResult && importResult.state === "ready" ? importResult : null
  readonly property var previewApps: preview ? preview.apps : []
  readonly property var unreadableImport: ({ state: "error", message: "Unreadable helper output" })

  // A vertical bar is 28 px wide, so the readout drops to a short two-line form there.
  property bool compact: button.vertical

  // Popup colors follow the theme's popup surface; the bar label takes the bar's own
  // foreground through WidgetButton, which also follows a clear or glassy bar.
  readonly property color popupText: Commons.Color.popups.text
  readonly property color dim: Qt.alpha(popupText, 0.6)
  readonly property color bad: Commons.Color.urgent
  readonly property string ff: root.bar ? root.bar.fontFamily : Style.font.family
  readonly property int down: (counts.errored || 0) + (counts.backoff || 0)
  readonly property bool unhealthy: st === "ok" && down > 0
  readonly property bool quiet: st === "daemon_down" || st === "missing" || st === "old" || st === "daemon_old" || st === "pending"

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function num(value) { return Commons.I18n.formatNumber(value) }

  // Fills %1, %2, ... in one pass, so a value that itself contains "%2" is never filled again.
  function fill(template, values) {
    return String(template).replace(/%(\d)/g, function(marker, n) {
      var value = values[Number(n) - 1]
      return value === undefined ? marker : String(value)
    })
  }

  function readoutFor(short) {
    var key = short ? "compact." : "bar."
    if (st === "missing") return strings.t(key + "missing")
    if (st === "old") return strings.t(key + "old")
    if (st === "daemon_old") return strings.t(key + "restart")
    if (st === "daemon_down") return strings.t(key + "off")
    if (st === "error") return strings.t(key + "error")
    if (st !== "ok") return strings.t(key + "pending")
    if (apps.length === 0) return strings.t(key + "none")
    var up = num(counts.online || 0)
    var held = counts.held || 0
    if (short) return down > 0 ? fill(strings.t("compact.down"), [num(down)]) : fill(strings.t("compact.up"), [up])
    if (down > 0 && held > 0) return fill(strings.t("bar.upDownHeld"), [up, num(down), num(held)])
    if (down > 0) return fill(strings.t("bar.upDown"), [up, num(down)])
    if (held > 0) return fill(strings.t("bar.upHeld"), [up, num(held)])
    return fill(strings.t("bar.up"), [up])
  }

  readonly property string readout: readoutFor(compact)
  readonly property string fullReadout: readoutFor(false)

  // Text handed to a shell-owned sink (the bar tooltip) loses angle brackets first, so it can
  // never be read as markup even if that sink stops forcing plain text.
  function neutral(text) {
    return String(text === undefined || text === null ? "" : text).replace(/</g, "\u2039").replace(/>/g, "\u203a")
  }

  readonly property string tooltip: {
    if (root.opened) return ""
    if (st === "ok") {
      var head = fill(strings.t("tooltip.version"), [status.version || ""])
      return compact ? head + "\n" + fullReadout : head
    }
    return status.message || (compact ? fullReadout : "")
  }

  function refresh(afterImport) {
    if (proc.running) {
      if (afterImport) refreshPending = true
      return
    }
    refreshPending = false
    proc.command = ["python3", root.helper]
    proc.running = true
  }

  function previewFolder() {
    if (!opened || !canImport || importProc.running || !root.folderText.trim()) return
    importProc.command = ["python3", root.importHelper, "preview", root.folderText]
    importResult = unreadableImport
    importProc.running = true
  }

  function applyPreview() {
    if (!opened || !canImport || importProc.running || !preview) return
    importProc.command = ["python3", root.importHelper, "apply", root.preview.dir,
                          "--fingerprint", root.preview.fingerprint]
    importResult = unreadableImport
    importProc.running = true
  }

  function parseImportResult(output, mode) {
    try {
      if (/[\r\n]/.test(output.trim())) return unreadableImport
      const result = JSON.parse(output)
      if (!result || typeof result.message !== "string") return unreadableImport
      switch (result.state) {
      case "ready":
        if (mode === "preview"
            && typeof result.dir === "string" && result.dir.startsWith("/")
            && typeof result.tag === "string" && result.tag !== ""
            && typeof result.fingerprint === "string" && /^[a-f0-9]{64}$/.test(result.fingerprint)
            && Array.isArray(result.commands) && result.commands.length === 2
            && result.commands.every(command => typeof command === "string")
            && Array.isArray(result.apps) && result.apps.length > 0
            && result.apps.every(app => app && typeof app.name === "string"
              && (app.port === null || Number.isInteger(app.port))
              && (app.command === null || typeof app.command === "string"))) return result
        break
      case "started":
        if (mode === "apply" && typeof result.stop_line === "string") return result
        break
      case "import_failed":
      case "start_failed":
        if (mode === "apply") return result
        break
      case "refused":
      case "error":
        return result
      }
    } catch (e) {
      return unreadableImport
    }
    return unreadableImport
  }

  function fmtBytes(b) {
    if (!b) return num(0) + " B"
    var u = ["B", "KiB", "MiB", "GiB", "TiB"]
    var i = Math.min(u.length - 1, Math.floor(Math.log(b) / Math.log(1024)))
    var v = b / Math.pow(1024, i)
    return Commons.I18n.formatNumber(v, i === 0 ? 0 : (v < 10 ? 1 : 0)) + " " + u[i]
  }

  function stateColor(s) {
    if (s === "running") return Commons.Color.accent
    if (s === "errored" || s === "backoff" || s === "unhealthy") return root.bad
    return root.dim
  }

  function stateLabel(s) {
    return strings.t("appState." + s, s)
  }

  function detail(a) {
    var bits = []
    if (a.hold_reason) bits.push(strings.t("app.held").arg(a.hold_reason))
    if (a.waiting_reason) bits.push(strings.t("app.waiting").arg(a.waiting_reason))
    if (a.last_exit) bits.push(strings.t("app.lastExit").arg(a.last_exit))
    return bits.join(" · ")
  }

  function open() {
    root.controller.show()
    refresh()
  }

  Process {
    id: proc
    onRunningChanged: if (!running && root.refreshPending) Qt.callLater(root.refresh)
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

  Process {
    id: importProc
    stdout: StdioCollector {
      onStreamFinished: {
        root.importResult = root.parseImportResult(text, importProc.command[2])
        if (root.importResult.state === "started") root.refresh(true)
      }
    }
  }

  // Polls only once the widget sits on a bar; a widget created anywhere else starts no processes.
  Timer {
    interval: Math.max(2, Number(root.setting("refreshIntervalSec", 5))) * 1000
    running: root.bar !== null
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    foreground: root.barForeground
    fontSize: button.vertical ? Style.font.caption : Style.font.body
    text: root.readout
    active: root.unhealthy
    dimmed: root.quiet
    horizontalMargin: 6
    tooltipText: root.neutral(root.tooltip)

    onPressed: function(b) { root.toggle() }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(460))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(640))

    content: PanelKeyCatcher {
      id: keyCatcher
      implicitHeight: column.implicitHeight
      anchors.fill: parent
      enabled: panel.open
      blocked: folderField.activeFocus
      onMoveRequested: function(dx, dy) {
        if (dy === 0) return
        if (body.contentHeight > body.height) body.flick(0, -dy * 900)
        else if (list.visible) list.flick(0, -dy * 900)
      }
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Flickable {
        id: body
        anchors.fill: parent
        contentWidth: width
        contentHeight: column.implicitHeight
        flickableDirection: Flickable.VerticalFlick
        boundsBehavior: Flickable.StopAtBounds
        clip: true

        Column {
          id: column
          width: body.width
          spacing: Style.space(10)

          Text {
            textFormat: Text.PlainText
            width: parent.width
            elide: Text.ElideRight
            text: root.st === "ok" && root.status.version ? strings.t("title.version").arg(root.status.version) : strings.t("title")
            color: root.popupText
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
              color: root.st === "error" ? root.bad : root.popupText
              font.family: root.ff
              font.pixelSize: Style.font.bodySmall
              text: root.st === "missing" ? strings.t("state.missing")
                  : root.st === "old" ? (root.status.version ? strings.t("state.oldFound").arg(root.status.version) : strings.t("state.old"))
                  : root.st === "daemon_down" ? strings.t("state.daemonDown")
                  : root.st === "pending" ? strings.t("state.pending")
                  : (root.status.message || strings.t("state.unreadable"))
            }
            Text {
              textFormat: Text.PlainText
              visible: root.st === "daemon_down"
              width: parent.width
              wrapMode: Text.Wrap
              text: strings.t("state.startHint")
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
              color: root.popupText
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
            text: strings.t("apps.none")
            color: root.dim
            font.family: root.ff
            font.pixelSize: Style.font.bodySmall
          }

          PanelSeparator {
            visible: root.st === "ok" && root.apps.length > 0
            foreground: root.popupText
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
                      color: root.popupText
                      font.family: root.ff
                      font.pixelSize: Style.font.bodySmall
                    }
                    Text {
                      textFormat: Text.PlainText
                      width: parent.width * 0.18
                      elide: Text.ElideRight
                      text: root.stateLabel(row.modelData.state)
                      color: root.stateColor(row.modelData.state)
                      font.family: root.ff
                      font.pixelSize: Style.font.bodySmall
                    }
                    Text {
                      textFormat: Text.PlainText
                      width: parent.width * 0.16
                      elide: Text.ElideRight
                      text: strings.tn("app.restarts", row.modelData.restarts).arg(root.num(row.modelData.restarts))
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

          PanelSeparator {
            visible: root.canImport
            foreground: root.popupText
          }

          Column {
            visible: root.canImport
            width: parent.width
            spacing: Style.space(6)

            Text {
              textFormat: Text.PlainText
              text: strings.t("import.title")
              width: parent.width
              wrapMode: Text.Wrap
              color: root.popupText
              font.family: root.ff
              font.pixelSize: Style.font.body
              font.bold: true
            }

            Text {
              textFormat: Text.PlainText
              text: strings.t("import.folderHint")
              width: parent.width
              wrapMode: Text.Wrap
              color: root.dim
              font.family: root.ff
              font.pixelSize: Style.font.caption
            }

            Row {
              width: parent.width
              spacing: Style.space(6)

              TextField {
                id: folderField
                width: Math.max(1, parent.width - previewButton.width - parent.spacing)
                placeholderText: strings.t("import.placeholder")
                maximumLength: 4096
                readOnly: importProc.running
                foreground: root.popupText
                font.family: root.ff
                onTextChanged: {
                  if (root.folderText !== text) {
                    root.folderText = text
                    root.importResult = null
                  }
                }
                onAccepted: root.previewFolder()
                Keys.onEscapePressed: root.close()
              }

              Button {
                id: previewButton
                anchors.verticalCenter: folderField.verticalCenter
                text: strings.t("import.preview")
                foreground: root.popupText
                bordered: true
                enabled: !importProc.running && root.folderText.trim() !== ""
                opacity: enabled ? 1 : 0.55
                onClicked: root.previewFolder()
              }
            }

            Text {
              textFormat: Text.PlainText
              visible: importProc.running || (root.importResult !== null && root.preview === null)
              width: parent.width
              wrapMode: Text.Wrap
              text: importProc.running ? (importProc.command[2] === "preview" ? strings.t("import.previewing") : strings.t("import.applying"))
                                      : root.importResult ? root.importResult.message : ""
              color: root.popupText
              font.family: root.ff
              font.pixelSize: Style.font.bodySmall
            }

            Text {
              textFormat: Text.PlainText
              visible: !importProc.running && root.importResult !== null && root.importResult.state === "started"
              width: parent.width
              wrapMode: Text.Wrap
              text: visible ? strings.t("import.stopLater").arg(root.importResult.stop_line) : ""
              color: root.dim
              font.family: root.ff
              font.pixelSize: Style.font.bodySmall
            }

            Rectangle {
              id: consentCard
              readonly property int inset: Style.space(10)
              visible: root.preview !== null
              width: parent.width
              implicitHeight: consentBody.implicitHeight + inset * 2
              color: "transparent"
              border.color: root.dim
              radius: Style.cornerRadius

              Column {
                id: consentBody
                x: consentCard.inset
                y: consentCard.inset
                width: Math.max(1, consentCard.width - consentCard.inset * 2)
                spacing: Style.space(8)

                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  wrapMode: Text.Wrap
                  text: root.preview ? strings.t("import.consent").arg(root.preview.dir) : ""
                  color: root.popupText
                  font.family: root.ff
                  font.pixelSize: Style.font.bodySmall
                }

                Repeater {
                  model: root.previewApps

                  Column {
                    id: previewApp
                    required property var modelData
                    width: consentBody.width

                    Text {
                      textFormat: Text.PlainText
                      width: parent.width
                      wrapMode: Text.Wrap
                      text: root.fill(strings.t("import.appLine"), [previewApp.modelData.name,
                            previewApp.modelData.port === null ? strings.t("import.noPort")
                            : root.fill(strings.t("import.port"), [root.num(previewApp.modelData.port)])])
                      color: root.popupText
                      font.family: root.ff
                      font.pixelSize: Style.font.bodySmall
                      font.bold: true
                    }

                    Text {
                      textFormat: Text.PlainText
                      width: parent.width
                      wrapMode: Text.Wrap
                      maximumLineCount: 2
                      elide: Text.ElideRight
                      text: previewApp.modelData.command || ""
                      color: root.dim
                      font.family: root.ff
                      font.pixelSize: Style.font.bodySmall
                    }
                  }
                }

                TextEdit {
                  textFormat: TextEdit.PlainText
                  width: parent.width
                  readOnly: true
                  selectByMouse: true
                  wrapMode: TextEdit.Wrap
                  text: root.preview ? root.preview.commands.join("\n") : ""
                  color: root.popupText
                  selectionColor: Commons.Color.accent
                  font.family: root.ff
                  font.pixelSize: Style.font.bodySmall
                  Keys.onEscapePressed: root.close()
                }

                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  wrapMode: Text.Wrap
                  text: root.preview ? strings.t("import.stopLater").arg("oxidepm stop @" + root.preview.tag) : ""
                  color: root.dim
                  font.family: root.ff
                  font.pixelSize: Style.font.bodySmall
                }

                Flow {
                  width: parent.width
                  spacing: Style.space(6)

                  Button {
                    text: strings.t("import.cancel")
                    foreground: root.popupText
                    bordered: true
                    enabled: !importProc.running
                    onClicked: root.importResult = null
                  }

                  Button {
                    id: applyButton
                    text: strings.tn("import.apply", root.previewApps.length).arg(root.num(root.previewApps.length))
                    foreground: root.popupText
                    bordered: true
                    focusable: false
                    enabled: !importProc.running && root.preview !== null
                    onClicked: root.applyPreview()
                  }
                }
              }
            }
          }
        }
      }
    }
  }
}
