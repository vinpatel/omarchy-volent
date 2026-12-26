import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

// The VOLENT icon in the Omarchy bar. It reads `volent status --json` (your
// account at app.volent.dev, and a volary on this computer) every 30 s and
// shows a count when something is waiting for your OK.
//   left click    the VOLENT menu (first time: hosted, or on this computer);
//                 when the last start on this computer failed ("needs
//                 attention"): fix it
//   middle click  the current volary's recent agent steps (signed in), or the
//                 console log of the volary on this computer
//   right click   open VOLENT in the browser; when this computer needs
//                 attention: get help (a prefilled GitHub issue you review)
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
  property string localState: "down"    // down | starting | up | attention
  property string localWhere: ""        // 127.0.0.1:port, or why it needs attention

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
      if (root.localState === "attention") root.inTerminal("report")
      else Util.execArgv([root.cli, "open"])
    } else if (buttonCode === Qt.MiddleButton) {
      if (root.signedIn) root.inTerminal("logs")
      else if (root.localState !== "down") root.inTerminal("logs --local -f")
    } else if (root.localState === "attention" && !root.signedIn) {
      root.inTerminal("doctor --fix --up")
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
        root.localWhere = (s.local && s.local.where) ? s.local.where : ""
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
    active: root.localState === "attention"
    tooltipText: root.localState === "attention" && !root.signedIn
        ? "VOLENT needs attention: " + root.localWhere + "\nClick: fix it  ·  Right-click: get help"
      : !root.signedIn && root.localState !== "down"
        ? "VOLENT is " + (root.localState === "up" ? "running" : "starting") + " on this computer\nClick: menu  ·  Middle-click: console log"
      : !root.signedIn
        ? "VOLENT: AI agents in a sealed workspace\nClick: get started (free on this computer; hosted from $29/month)"
      : !root.reachable
        ? "VOLENT: can't reach your account right now\nClick: menu  ·  Right-click: open VOLENT"
      : root.current === ""
        ? "VOLENT: no volary yet\nRight-click: open VOLENT to create one"
      : "VOLENT: " + root.current + " is " + (root.currentState || "unknown")
        + (root.waiting > 0 ? "\n" + root.waiting + " waiting for your OK" : "")
        + (root.localState === "attention" ? "\nThis computer needs attention (menu: fix it)" : "")
        + "\nClick: menu  ·  Middle-click: agent steps  ·  Right-click: open VOLENT"
    onPressed: function(buttonCode) {
      root.onButton(buttonCode)
      root.refresh()
    }
  }
}
