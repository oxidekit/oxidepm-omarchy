import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The widget reads status every few seconds with `oxidepm --version`, `oxidepm status --json`,
// and optionally `oxidepm approvals list --json` (read-only).
// Per-app logs (`oxidepm logs <app> --lines 30 --json`) run on demand, and single-app restart/stop
// actions run only after explicit inline confirmation.
// Procfile preview runs `oxidepm import procfile --stdout`; only the confirmation button writes
// `oxidepm.config.toml` and runs `oxidepm start`. The widget never starts the daemon by itself.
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
  readonly property string actionHelper: decodeURIComponent(Qt.resolvedUrl("bin/oxidepm-widget-action").toString().replace(/^file:\/\//, ""))

  readonly property bool showApprovalsEnabled: root.setting("showApprovals", true) !== false
  readonly property bool watchSentinelEnabled: root.setting("watchSentinel", false) === true
  readonly property bool desktopNotificationsEnabled: root.setting("desktopNotifications", false) === true

  readonly property string oxidepmHome: {
    var envHome = Quickshell.env("OXIDEPM_HOME")
    if (envHome && envHome.length > 0) return envHome.replace(/\/+$/, "")
    return (Quickshell.env("HOME") || "").replace(/\/+$/, "") + "/.oxidepm"
  }
  readonly property string sentinelFeedPath: oxidepmHome + "/adapters/state/sentinel/feed.json"

  property var status: ({ state: "pending", version: null, counts: ({}), apps: [], approvals: [], message: "" })
  readonly property string st: status && status.state ? status.state : "error"
  readonly property var counts: status && status.counts ? status.counts : ({})
  readonly property var apps: status && status.apps ? status.apps : []
  readonly property var pendingApprovals: status && Array.isArray(status.approvals) ? status.approvals : []
  readonly property int pendingApprovalCount: Math.max(Number(counts.pending_approvals || 0), pendingApprovals.length)
  property bool refreshPending: false

  // Per-app detail drawer, bounded logs, and confirmed action state.
  property string selectedAppName: ""
  property var pendingConfirm: null
  property var actionFeedback: null
  property string logsApp: ""
  property var logsLines: []
  property string logsError: ""
  property bool logsLoading: false

  // Debounced crash transition tracker for optional desktop notifications.
  property bool hasStatusBaseline: false
  property var prevAppStates: ({})
  property var lastNotifiedAt: ({})
  readonly property int notifyCooldownMs: 60000
  readonly property int notifyBatchMax: 3

  // Optional Sentinel feed state (bound to WatchedFile when watchSentinel is enabled).
  property string sentinelRawOverride: ""
  readonly property var sentinelFeed: parseSentinelFeed(sentinelRawOverride !== "" ? sentinelRawOverride : sentinelFile.text)
  readonly property bool hasSentinelAlerts: watchSentinelEnabled && sentinelFeed !== null
    && (sentinelFeed.unresolved > 0 || sentinelFeed.feedClass !== "ok")

  property var importResult: null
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
  readonly property color warnColor: Commons.Color.warning
  readonly property string ff: root.bar ? root.bar.fontFamily : Style.font.family
  readonly property int down: (counts.errored || 0) + (counts.backoff || 0)
  readonly property bool unhealthy: (st === "ok" && down > 0)
    || (hasSentinelAlerts && sentinelFeed && sentinelFeed.feedClass === "critical")
  readonly property bool quiet: st === "daemon_down" || st === "missing" || st === "old" || st === "daemon_old" || st === "pending"

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Commons.WatchedFile {
    id: sentinelFile
    path: root.watchSentinelEnabled && root.bar !== null ? root.sentinelFeedPath : ""
  }

  function num(value) { return Commons.I18n.formatNumber(value) }

  // Fills %1, %2, ... in one pass, so a value that itself contains "%2" is never filled again.
  function fill(template, values) {
    return String(template).replace(/%(\d)/g, function(marker, n) {
      var value = values[Number(n) - 1]
      return value === undefined ? marker : String(value)
    })
  }

  function stripControl(value, cap) {
    var text = String(value === undefined || value === null ? "" : value)
      .replace(/[\u0000-\u001f\u007f-\u009f\u200e\u200f\u2028-\u202e\u2066-\u2069]/g, " ")
      .replace(/\s+/g, " ")
      .trim()
    if (cap && text.length > cap) return text.slice(0, cap - 1) + "…"
    return text
  }

  // Text handed to a shell-owned sink (bar tooltip or notification) loses angle brackets first,
  // so it can never be read as markup even if that sink stops forcing plain text.
  function neutral(text) {
    return String(text === undefined || text === null ? "" : text).replace(/</g, "\u2039").replace(/>/g, "\u203a")
  }

  function parseSentinelFeed(raw) {
    if (!raw || typeof raw !== "string" || raw.length > 65536) return null
    try {
      var doc = JSON.parse(raw)
      if (!doc || typeof doc !== "object" || doc.schema !== 1 || !Array.isArray(doc.items)) return null
      var cls = (doc.class === "ok" || doc.class === "warning" || doc.class === "critical") ? doc.class : "warning"
      var unresolved = Math.max(0, Number(doc.unresolved || 0))
      var items = []
      var limit = Math.min(doc.items.length, 20)
      for (var i = 0; i < limit; i++) {
        var row = doc.items[i]
        if (!row || typeof row !== "object") continue
        var expl = (row.explanation && typeof row.explanation === "object" && typeof row.explanation.summary === "string")
          ? stripControl(row.explanation.summary, 180) : ""
        items.push({
          id: stripControl(row.id, 64),
          kind: stripControl(row.kind, 48),
          severity: row.severity === "critical" ? "critical" : "warning",
          app: stripControl(row.app, 64),
          age_secs: Math.max(0, Number(row.age_secs || 0)),
          summary: expl
        })
      }
      return {
        feedClass: cls,
        text: stripControl(doc.text, 22),
        unresolved: unresolved,
        items: items
      }
    } catch (e) {
      return null
    }
  }

  function isDownState(state) {
    return state === "errored" || state === "backoff" || state === "unhealthy"
  }

  function maybeNotifyTransitions(nextStatus) {
    if (!nextStatus || nextStatus.state !== "ok" || !Array.isArray(nextStatus.apps)) return
    var nextStates = ({})
    var now = Date.now()
    var sent = 0
    for (var i = 0; i < nextStatus.apps.length; i++) {
      var app = nextStatus.apps[i]
      if (!app || typeof app.name !== "string") continue
      nextStates[app.name] = app.state
      if (!root.hasStatusBaseline || !root.desktopNotificationsEnabled || !root.bar) continue
      if (sent >= root.notifyBatchMax) continue
      var prev = root.prevAppStates[app.name]
      if (isDownState(app.state) && !isDownState(prev)) {
        var lastAt = Number(root.lastNotifiedAt[app.name] || 0)
        if (now - lastAt >= root.notifyCooldownMs) {
          root.lastNotifiedAt[app.name] = now
          var safeName = root.neutral(root.stripControl(app.name, 64))
          var safeState = root.neutral(root.stateLabel(app.state))
          var headline = root.fill(strings.t("notify.headline"), [safeName])
          var body = app.last_exit
            ? root.fill(strings.t("notify.bodyExit"), [safeState, root.neutral(root.stripControl(app.last_exit, 40))])
            : root.fill(strings.t("notify.body"), [safeState])
          Quickshell.execDetached(["omarchy-notification-send", "--app-name", "OxidePM", "-u", "critical", headline, body])
          sent++
        }
      }
    }
    root.prevAppStates = nextStates
    root.hasStatusBaseline = true
  }

  function readoutFor(short) {
    var key = short ? "compact." : "bar."
    if (st === "missing") return strings.t(key + "missing")
    if (st === "old") return strings.t(key + "old")
    if (st === "daemon_old") return strings.t(key + "restart")
    if (st === "daemon_down") return strings.t(key + "off")
    if (st === "error") return strings.t(key + "error")
    if (st !== "ok") return strings.t(key + "pending")
    var hasApr = showApprovalsEnabled && pendingApprovalCount > 0
    if (apps.length === 0) {
      var emptyLabel = strings.t(key + "none")
      if (!short && hasApr) return emptyLabel + fill(strings.tn("bar.approvalsSuffix", pendingApprovalCount), [num(pendingApprovalCount)])
      return emptyLabel
    }
    var up = num(counts.online || 0)
    var held = counts.held || 0
    if (short) return (down > 0 || hasApr) ? fill(strings.t("compact.down"), [num(down > 0 ? down : pendingApprovalCount)]) : fill(strings.t("compact.up"), [up])
    var base = ""
    if (down > 0 && held > 0) base = fill(strings.t("bar.upDownHeld"), [up, num(down), num(held)])
    else if (down > 0) base = fill(strings.t("bar.upDown"), [up, num(down)])
    else if (held > 0) base = fill(strings.t("bar.upHeld"), [up, num(held)])
    else base = fill(strings.t("bar.up"), [up])
    if (hasApr) base += fill(strings.tn("bar.approvalsSuffix", pendingApprovalCount), [num(pendingApprovalCount)])
    return base
  }

  readonly property string readout: readoutFor(compact)
  readonly property string fullReadout: readoutFor(false)

  readonly property string tooltip: {
    if (root.opened) return ""
    var lines = []
    if (st === "ok") {
      lines.push(fill(strings.t("tooltip.version"), [status.version || ""]))
      if (compact) lines.push(fullReadout)
      if (showApprovalsEnabled && pendingApprovalCount > 0) {
        lines.push(fill(strings.tn("tooltip.approvals", pendingApprovalCount), [num(pendingApprovalCount)]))
      }
      if (hasSentinelAlerts && sentinelFeed) {
        lines.push(fill(strings.t("tooltip.sentinel"), [sentinelFeed.text || sentinelFeed.feedClass]))
      }
      return lines.join("\n")
    }
    return status.message || (compact ? fullReadout : "")
  }

  function refresh(afterAction) {
    if (proc.running) {
      if (afterAction) refreshPending = true
      return
    }
    refreshPending = false
    proc.command = root.showApprovalsEnabled ? ["python3", root.helper, "--with-approvals"] : ["python3", root.helper]
    proc.running = true
  }

  function toggleApp(name) {
    if (root.selectedAppName === name) {
      root.selectedAppName = ""
      root.pendingConfirm = null
      return
    }
    root.selectedAppName = name
    root.pendingConfirm = null
    root.actionFeedback = null
  }

  function requestConfirm(appName, action, label) {
    if (actionProc.running) return
    root.pendingConfirm = {
      app: appName,
      action: action,
      label: label,
      command: "oxidepm " + action + " " + appName
    }
    root.actionFeedback = null
  }

  function runConfirmedAction() {
    if (!opened || actionProc.running || !root.pendingConfirm) return
    var req = root.pendingConfirm
    root.pendingConfirm = null
    root.actionFeedback = null
    actionProc.command = ["python3", root.actionHelper, req.action, req.app]
    actionProc.running = true
  }

  function fetchLogs(appName) {
    if (!opened || actionProc.running || !appName) return
    root.logsApp = appName
    root.logsLines = []
    root.logsError = ""
    root.logsLoading = true
    actionProc.command = ["python3", root.actionHelper, "logs", appName, "--lines", "30"]
    actionProc.running = true
  }

  function toggleLogs(appName) {
    if (root.logsApp === appName && !root.logsLoading) {
      root.logsApp = ""
      root.logsLines = []
      root.logsError = ""
      return
    }
    fetchLogs(appName)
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
    if (a.hold_reason) bits.push(fill(strings.t("app.held"), [a.hold_reason]))
    if (a.waiting_reason) bits.push(fill(strings.t("app.waiting"), [a.waiting_reason]))
    if (a.last_exit) bits.push(fill(strings.t("app.lastExit"), [a.last_exit]))
    return bits.join(" · ")
  }

  function appMeta(a) {
    var bits = []
    bits.push(a.pid !== null && a.pid !== undefined ? fill(strings.t("app.pid"), [num(a.pid)]) : strings.t("app.noPid"))
    bits.push(fill(strings.t("app.cpu"), [Commons.I18n.formatNumber(a.cpu || 0, 1)]))
    if (a.process_count > 0) bits.push(fill(strings.tn("app.procs", a.process_count), [num(a.process_count)]))
    if (a.seconds_since_output !== null && a.seconds_since_output !== undefined) {
      bits.push(fill(strings.t("app.lastOutput"), [num(a.seconds_since_output)]))
    }
    if (a.health_failures > 0) bits.push(fill(strings.tn("app.healthFail", a.health_failures), [num(a.health_failures)]))
    if (a.hold_until) bits.push(fill(strings.t("app.holdUntil"), [a.hold_until]))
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
          var parsed = JSON.parse(text)
          root.maybeNotifyTransitions(parsed)
          root.status = parsed
        } catch (e) {
          root.status = { state: "error", version: null, counts: {}, apps: [], approvals: [], message: "Unreadable helper output" }
        }
      }
    }
  }

  Process {
    id: actionProc
    stdout: StdioCollector {
      onStreamFinished: {
        root.logsLoading = false
        try {
          var res = JSON.parse(text)
          if (res.action === "logs") {
            if (res.state === "ok" && Array.isArray(res.lines)) {
              root.logsLines = res.lines
              root.logsError = ""
            } else {
              root.logsLines = []
              root.logsError = String(res.message || "Could not read logs")
            }
          } else {
            root.actionFeedback = {
              app: String(res.app || root.selectedAppName),
              state: String(res.state || "error"),
              message: String(res.message || "Action failed")
            }
            if (res.state === "ok") root.refresh(true)
          }
        } catch (e) {
          root.actionFeedback = { app: root.selectedAppName, state: "error", message: "Unreadable helper output" }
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
    contentWidth: panel.fittedContentWidth(Style.space(480))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(680))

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
            text: root.st === "ok" && root.status.version ? root.fill(strings.t("title.version"), [root.status.version]) : strings.t("title")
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
                  : root.st === "old" ? (root.status.version ? root.fill(strings.t("state.oldFound"), [root.status.version]) : strings.t("state.old"))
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

          // ---------- Optional Sentinel alerts (read-only local feed.json) ----------
          Column {
            visible: root.hasSentinelAlerts && root.sentinelFeed !== null
            width: parent.width
            spacing: Style.space(6)

            PanelSeparator { foreground: root.popupText }

            Text {
              textFormat: Text.PlainText
              width: parent.width
              wrapMode: Text.Wrap
              text: root.sentinelFeed ? root.fill(strings.tn("sentinel.title", root.sentinelFeed.unresolved), [root.num(root.sentinelFeed.unresolved)]) : ""
              color: root.sentinelFeed && root.sentinelFeed.feedClass === "critical" ? root.bad : root.warnColor
              font.family: root.ff
              font.pixelSize: Style.font.body
              font.bold: true
            }

            Repeater {
              model: root.sentinelFeed ? root.sentinelFeed.items : []

              Column {
                id: sItem
                required property var modelData
                width: column.width
                spacing: Style.space(2)

                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  wrapMode: Text.Wrap
                  text: root.fill(strings.t("sentinel.item"), [sItem.modelData.severity, sItem.modelData.app, sItem.modelData.kind])
                  color: sItem.modelData.severity === "critical" ? root.bad : root.popupText
                  font.family: root.ff
                  font.pixelSize: Style.font.bodySmall
                }
                Text {
                  textFormat: Text.PlainText
                  visible: sItem.modelData.summary !== ""
                  width: parent.width
                  wrapMode: Text.Wrap
                  maximumLineCount: 2
                  elide: Text.ElideRight
                  text: sItem.modelData.summary
                  color: root.dim
                  font.family: root.ff
                  font.pixelSize: Style.font.caption
                }
              }
            }
          }

          // ---------- Pending approvals (read-only + TTY-safe copyable commands) ----------
          Column {
            visible: root.st === "ok" && root.showApprovalsEnabled && root.pendingApprovalCount > 0
            width: parent.width
            spacing: Style.space(6)

            PanelSeparator { foreground: root.popupText }

            Text {
              textFormat: Text.PlainText
              width: parent.width
              wrapMode: Text.Wrap
              text: root.fill(strings.tn("approvals.title", root.pendingApprovalCount), [root.num(root.pendingApprovalCount)])
              color: Commons.Color.accent
              font.family: root.ff
              font.pixelSize: Style.font.body
              font.bold: true
            }

            Text {
              textFormat: Text.PlainText
              width: parent.width
              wrapMode: Text.Wrap
              text: strings.t("approvals.terminalNote")
              color: root.dim
              font.family: root.ff
              font.pixelSize: Style.font.caption
            }

            Repeater {
              model: root.pendingApprovals

              Rectangle {
                id: aprCard
                required property var modelData
                readonly property int inset: Style.space(8)
                width: column.width
                implicitHeight: aprCol.implicitHeight + inset * 2
                color: "transparent"
                border.color: root.dim
                radius: Style.cornerRadius

                Column {
                  id: aprCol
                  x: aprCard.inset
                  y: aprCard.inset
                  width: Math.max(1, aprCard.width - aprCard.inset * 2)
                  spacing: Style.space(4)

                  Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    wrapMode: Text.Wrap
                    text: root.fill(strings.t("approvals.meta"), [aprCard.modelData.kind, aprCard.modelData.subject])
                    color: root.popupText
                    font.family: root.ff
                    font.pixelSize: Style.font.bodySmall
                    font.bold: true
                  }
                  Text {
                    textFormat: Text.PlainText
                    visible: aprCard.modelData.requester !== ""
                    width: parent.width
                    wrapMode: Text.Wrap
                    text: root.fill(strings.t("approvals.requester"), [aprCard.modelData.requester])
                    color: root.dim
                    font.family: root.ff
                    font.pixelSize: Style.font.caption
                  }
                  Text {
                    textFormat: Text.PlainText
                    visible: aprCard.modelData.purpose !== ""
                    width: parent.width
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    text: aprCard.modelData.purpose
                    color: root.popupText
                    font.family: root.ff
                    font.pixelSize: Style.font.caption
                  }
                  Text {
                    textFormat: Text.PlainText
                    visible: !!aprCard.modelData.expires_at
                    width: parent.width
                    wrapMode: Text.Wrap
                    text: aprCard.modelData.expires_at ? root.fill(strings.t("approvals.expires"), [aprCard.modelData.expires_at]) : ""
                    color: root.dim
                    font.family: root.ff
                    font.pixelSize: Style.font.caption
                  }
                  TextEdit {
                    textFormat: TextEdit.PlainText
                    width: parent.width
                    readOnly: true
                    selectByMouse: true
                    wrapMode: TextEdit.Wrap
                    text: aprCard.modelData.show_line + "\n" + aprCard.modelData.approve_line
                    color: root.popupText
                    selectionColor: Commons.Color.accent
                    font.family: root.ff
                    font.pixelSize: Style.font.caption
                    Keys.onEscapePressed: root.close()
                  }
                }
              }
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

          Text {
            textFormat: Text.PlainText
            visible: root.st === "ok" && root.apps.length > 0
            width: parent.width
            wrapMode: Text.Wrap
            text: strings.t("apps.clickHint")
            color: root.dim
            font.family: root.ff
            font.pixelSize: Style.font.caption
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

                Column {
                  id: row
                  required property var modelData
                  readonly property bool expanded: root.selectedAppName === row.modelData.name
                  readonly property bool isStopped: row.modelData.state === "stopped" || row.modelData.state === "errored"
                  readonly property bool showingConfirm: root.pendingConfirm !== null && root.pendingConfirm.app === row.modelData.name
                  readonly property bool showingLogs: root.logsApp === row.modelData.name
                  width: rows.width
                  spacing: Style.space(4)

                  Item {
                    width: parent.width
                    implicitHeight: top.implicitHeight + (sub.visible ? sub.implicitHeight + Style.space(1) : 0)

                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.toggleApp(row.modelData.name)
                    }

                    Row {
                      id: top
                      width: parent.width
                      spacing: Style.space(8)
                      Text {
                        textFormat: Text.PlainText
                        width: parent.width * 0.4
                        elide: Text.ElideRight
                        text: (row.expanded ? "▾ " : "▸ ") + row.modelData.name
                        color: root.popupText
                        font.family: root.ff
                        font.pixelSize: Style.font.bodySmall
                        font.bold: row.expanded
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
                        text: root.fill(strings.tn("app.restarts", row.modelData.restarts), [root.num(row.modelData.restarts)])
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

                  // ---------- Expanded per-app detail drawer ----------
                  Rectangle {
                    id: drawer
                    readonly property int inset: Style.space(8)
                    visible: row.expanded
                    width: parent.width
                    implicitHeight: drawerCol.implicitHeight + inset * 2
                    color: "transparent"
                    border.color: root.dim
                    radius: Style.cornerRadius

                    Column {
                      id: drawerCol
                      x: drawer.inset
                      y: drawer.inset
                      width: Math.max(1, drawer.width - drawer.inset * 2)
                      spacing: Style.space(6)

                      Text {
                        textFormat: Text.PlainText
                        width: parent.width
                        wrapMode: Text.Wrap
                        text: root.appMeta(row.modelData)
                        color: root.dim
                        font.family: root.ff
                        font.pixelSize: Style.font.caption
                      }

                      Flow {
                        width: parent.width
                        spacing: Style.space(6)

                        Button {
                          text: row.showingLogs ? strings.t("app.hideLogs") : strings.t("app.logs")
                          foreground: root.popupText
                          bordered: true
                          enabled: !actionProc.running
                          onClicked: root.toggleLogs(row.modelData.name)
                        }

                        Button {
                          text: row.isStopped ? strings.t("app.start") : strings.t("app.restart")
                          foreground: root.popupText
                          bordered: true
                          enabled: !actionProc.running
                          onClicked: root.requestConfirm(row.modelData.name, "restart", row.isStopped ? strings.t("app.start") : strings.t("app.restart"))
                        }

                        Button {
                          visible: row.modelData.state !== "stopped"
                          text: strings.t("app.stop")
                          foreground: root.popupText
                          bordered: true
                          enabled: !actionProc.running
                          onClicked: root.requestConfirm(row.modelData.name, "stop", strings.t("app.stop"))
                        }
                      }

                      // Inline confirmation before running single-app restart/stop.
                      Rectangle {
                        id: confirmBox
                        readonly property int inset: Style.space(8)
                        visible: row.showingConfirm
                        width: parent.width
                        implicitHeight: confirmCol.implicitHeight + inset * 2
                        color: "transparent"
                        border.color: root.bad
                        radius: Style.cornerRadius

                        Column {
                          id: confirmCol
                          x: confirmBox.inset
                          y: confirmBox.inset
                          width: Math.max(1, confirmBox.width - confirmBox.inset * 2)
                          spacing: Style.space(6)

                          Text {
                            textFormat: Text.PlainText
                            width: parent.width
                            wrapMode: Text.Wrap
                            text: root.pendingConfirm ? root.fill(strings.t("app.confirmPrompt"), [root.pendingConfirm.command]) : ""
                            color: root.popupText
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
                              enabled: !actionProc.running
                              onClicked: root.pendingConfirm = null
                            }

                            Button {
                              id: confirmActionButton
                              text: strings.t("app.confirmRun")
                              foreground: root.popupText
                              bordered: true
                              focusable: false
                              enabled: !actionProc.running && root.pendingConfirm !== null
                              onClicked: root.runConfirmedAction()
                            }
                          }
                        }
                      }

                      Text {
                        textFormat: Text.PlainText
                        visible: actionProc.running && !root.logsLoading
                        width: parent.width
                        wrapMode: Text.Wrap
                        text: strings.t("app.working")
                        color: root.dim
                        font.family: root.ff
                        font.pixelSize: Style.font.caption
                      }

                      Text {
                        textFormat: Text.PlainText
                        visible: root.actionFeedback !== null && root.actionFeedback.app === row.modelData.name
                        width: parent.width
                        wrapMode: Text.Wrap
                        text: root.actionFeedback ? root.actionFeedback.message : ""
                        color: root.actionFeedback && root.actionFeedback.state === "ok" ? Commons.Color.accent : root.bad
                        font.family: root.ff
                        font.pixelSize: Style.font.caption
                      }

                      // Bounded plain-text log tail drawer.
                      Column {
                        visible: row.showingLogs
                        width: parent.width
                        spacing: Style.space(4)

                        Text {
                          textFormat: Text.PlainText
                          visible: root.logsLoading || root.logsError !== "" || root.logsLines.length === 0
                          width: parent.width
                          wrapMode: Text.Wrap
                          text: root.logsLoading ? strings.t("app.logsLoading")
                              : (root.logsError !== "" ? root.logsError : strings.t("app.logsEmpty"))
                          color: root.logsError !== "" ? root.bad : root.dim
                          font.family: root.ff
                          font.pixelSize: Style.font.caption
                        }

                        Flickable {
                          visible: !root.logsLoading && root.logsError === "" && root.logsLines.length > 0
                          width: parent.width
                          height: Math.min(logView.implicitHeight + Style.space(4), Style.space(180))
                          contentWidth: width
                          contentHeight: logView.implicitHeight
                          clip: true
                          boundsBehavior: Flickable.StopAtBounds

                          TextEdit {
                            id: logView
                            textFormat: TextEdit.PlainText
                            width: parent.width
                            readOnly: true
                            selectByMouse: true
                            wrapMode: TextEdit.WrapAnywhere
                            text: root.logsLines.join("\n")
                            color: root.popupText
                            selectionColor: Commons.Color.accent
                            font.family: root.ff
                            font.pixelSize: Style.font.caption
                            Keys.onEscapePressed: root.close()
                          }
                        }

                        Button {
                          visible: !root.logsLoading
                          text: strings.t("app.refreshLogs")
                          foreground: root.popupText
                          bordered: true
                          enabled: !actionProc.running
                          onClicked: root.fetchLogs(row.modelData.name)
                        }
                      }
                    }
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
              text: visible ? root.fill(strings.t("import.stopLater"), [root.importResult.stop_line]) : ""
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
                  text: root.preview ? root.fill(strings.t("import.consent"), [root.preview.dir]) : ""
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
                  text: root.preview ? root.fill(strings.t("import.stopLater"), ["oxidepm stop @" + root.preview.tag]) : ""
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
