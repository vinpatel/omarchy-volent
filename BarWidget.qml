import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

// A small VOLENT indicator for the Omarchy bar. It only reads `volent status
// --bar`; starting and stopping happen in a terminal, where the image
// verification and the development-keys notice can be read.
//   left click    start a node, or show its status when one is running;
//                 when the last start failed ("needs attention"): fix it
//   right click   stop the running node; when none is running: get help
//                 (the troubleshooting guide and a prefilled GitHub issue to
//                 review in the browser; nothing is sent)
//   middle click  follow the node's console log
BarWidget {
  id: root
  moduleName: "volent"

  // The plugin's own CLI, next to this file.
  readonly property string cli: decodeURIComponent(
    Qt.resolvedUrl("bin/volent").toString().replace(/^file:\/\//, ""))
  property string nodeState: "down"     // down | starting | up | attention
  property string where: ""             // 127.0.0.1:port, or why it needs attention

  function refresh() {
    if (!statusProc.running) statusProc.running = true
  }

  function run(action) {
    Util.execArgv(["omarchy-launch-floating-terminal-with-presentation",
                   "'" + root.cli + "' " + action])
    fast.kick()
  }

  function onButton(buttonCode) {
    if (buttonCode === Qt.RightButton) {
      if (root.nodeState === "up" || root.nodeState === "starting") root.run("down")
      else Util.execArgv([root.cli, "report"])
    } else if (buttonCode === Qt.MiddleButton) {
      root.run("logs -f")
    } else if (root.nodeState === "attention") {
      root.run("doctor --fix --up")
    } else {
      root.run(root.nodeState === "down" ? "up" : "status")
    }
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Process {
    id: statusProc
    command: [root.cli, "status", "--bar"]
    stdout: StdioCollector {
      onStreamFinished: {
        var line = text.trim()
        var cut = line.indexOf(" ")
        var first = cut < 0 ? line : line.substring(0, cut)
        root.nodeState = first === "up" || first === "starting" || first === "attention" ? first : "down"
        root.where = cut < 0 ? "" : line.substring(cut + 1)
      }
    }
  }

  // After a click, check every 2 s for half a minute so the icon follows the
  // node as it starts or stops; otherwise every 10 s.
  Timer {
    id: fast
    interval: 2000
    repeat: true
    property int ticks: 0
    onTriggered: { root.refresh(); if (--ticks <= 0) stop() }
    function kick() { ticks = 15; start() }
  }

  Timer {
    interval: 10000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "\uf132"
    slotSize: Style.bar.statusSlot
    fontSize: Style.font.caption
    dimmed: root.nodeState === "down" || root.nodeState === "starting"
    active: root.nodeState === "attention"
    tooltipText: root.nodeState === "attention"
        ? "VOLENT needs attention: " + root.where + "\nClick: fix it  ·  Right-click: get help"
      : root.nodeState === "up"
        ? "VOLENT is running on " + root.where + "\nClick: status  ·  Right-click: stop  ·  Middle-click: log"
      : root.nodeState === "starting"
        ? "VOLENT is starting on " + root.where + "\nRight-click: stop  ·  Middle-click: log"
      : "VOLENT is not running\nClick: start a node  ·  Right-click: get help"
    onPressed: function(buttonCode) {
      root.onButton(buttonCode)
      root.refresh()
    }
  }
}
