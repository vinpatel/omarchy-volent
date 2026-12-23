import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

// The VOLENT icon in the Omarchy bar. It reads `volent status --json` (your
// account at app.volent.dev) every 30 s and
// shows a count when something is waiting for your OK.
// It also shows a volary running on this computer (the no-account mode).
//   left click    the VOLENT menu (first time: hosted, or on this computer)
//   middle click  the current volary's recent agent steps
//   right click   open VOLENT in the browser
BarWidget {
  id: root
  moduleName: "volent"

  // The plugin's own CLI, next to this file.
  readonly property string cli: decodeURIComponent(
    Qt.resolvedUrl("bin/volent").toString().replace(/^file:\/\//, ""))
  property bool signedIn: false
  property bool reachable: true
  property string current: ""
  property string currentState: ""
  property int waiting: 0
  property string localState: "down"

  function refresh() {
    if (!statusProc.running) statusProc.running = true
  }

  function inTerminal(action) {
    Util.execArgv(["omarchy-launch-floating-terminal-with-presentation",
                   "'" + root.cli + "' " + action])
    fast.kick()
  }

  function onButton(buttonCode) {
    if (buttonCode === Qt.RightButton) {
      Util.execArgv([root.cli, "open"])
    } else if (buttonCode === Qt.MiddleButton) {
      if (root.signedIn) root.inTerminal("logs")
    } else {
      Util.execArgv([root.cli, "menu"])
      fast.kick()
    }
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Process {
    id: statusProc
    command: [root.cli, "status", "--json"]
    stdout: StdioCollector {
      onStreamFinished: {
        var s = null
        try { s = JSON.parse(text) } catch (e) { s = null }
        if (!s) { root.reachable = false; return }
        root.signedIn = s.signed_in === true
        root.reachable = !s.error
        root.waiting = typeof s.approvals_waiting === "number" ? s.approvals_waiting : 0
        root.current = s.current || ""
        root.currentState = ""
        root.localState = (s.local && s.local.state) ? s.local.state : "down"
        var vs = s.volaries || []
        for (var i = 0; i < vs.length; i++)
          if (vs[i].name === root.current) root.currentState = vs[i].state || ""
      }
    }
  }

  // After a click, check every 3 s for half a minute (a sign-in or a decision
  // shows at once); otherwise every 30 s.
  Timer {
    id: fast
    interval: 3000
    repeat: true
    property int ticks: 0
    onTriggered: { root.refresh(); if (--ticks <= 0) stop() }
    function kick() { ticks = 10; start() }
  }

  Timer {
    interval: 30000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.waiting > 0 ? "\uf132 " + root.waiting : "\uf132"
    slotSize: Style.bar.statusSlot
    fontSize: Style.font.caption
    dimmed: root.currentState !== "running" && root.localState !== "up"
    tooltipText: !root.signedIn && root.localState !== "down"
        ? "VOLENT is " + (root.localState === "up" ? "running" : "starting") + " on this computer\nClick: menu"
      : !root.signedIn
        ? "VOLENT: AI agents in a sealed workspace\nClick: get started (free)"
      : !root.reachable
        ? "VOLENT: can't reach your account right now\nClick: menu  ·  Right-click: open VOLENT"
      : root.current === ""
        ? "VOLENT: no volary yet\nRight-click: open VOLENT to create one"
      : "VOLENT: " + root.current + " is " + (root.currentState || "unknown")
        + (root.waiting > 0 ? "\n" + root.waiting + " waiting for your OK" : "")
        + "\nClick: menu  ·  Middle-click: agent steps  ·  Right-click: open VOLENT"
    onPressed: function(buttonCode) {
      root.onButton(buttonCode)
      root.refresh()
    }
  }
}
