import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A bar widget for the two things that are per-monitor and worth reaching
// without opening Arrange: DDC brightness and the night-light warmth.
Panel {
  id: root

  moduleName: "kowalski.arrange"
  ipcTarget: "kowalski.arrange"

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  property var monitors: []
  property real warmthPercent: 0
  property int warmth: 6500
  property bool loading: false
  property string errorText: ""
  property var pendingCommands: []

  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property string helper: String(Qt.resolvedUrl("screens.sh")).replace(/^file:\/\//, "")

  function refresh() {
    if (statusProc.running)
      return
    loading = true
    statusProc.running = true
  }

  function applyStatus(text) {
    try {
      var data = JSON.parse(text)
      monitors = data.monitors || []
      warmth = Number(data.warmth) || 6500
      warmthPercent = Math.max(0, Math.min(100, (6500 - warmth) / 40))
      errorText = ""
    } catch (e) {
      errorText = "Could not read the displays."
    }
    loading = false
  }

  function commitBrightness(index, value) {
    var list = monitors.slice()
    if (!list[index])
      return
    var percent = Math.max(0, Math.min(100, Math.round(value)))
    list[index] = Object.assign({}, list[index], { brightness: percent })
    monitors = list
    enqueue(["bash", helper, "brightness", list[index].name, String(percent)])
  }

  function commitWarmth(value) {
    var kelvin = Math.round((6500 - Math.max(0, Math.min(100, value)) * 40) / 100) * 100
    kelvin = Math.max(2500, Math.min(6500, kelvin))
    if (kelvin >= 6400)
      kelvin = 6500
    warmth = kelvin
    warmthPercent = (6500 - kelvin) / 40
    enqueue(["bash", helper, "warmth", String(kelvin)])
  }

  function enqueue(command) {
    if (actionProc.running) {
      pendingCommands.push(command)
      return
    }
    actionProc.command = command
    actionProc.running = true
  }

  function runNext() {
    if (actionProc.running || pendingCommands.length === 0)
      return
    actionProc.command = pendingCommands.shift()
    actionProc.running = true
  }

  onOpenedChanged: {
    if (!opened)
      return
    refresh()
    Qt.callLater(function() {
      if (panel.loadedContent)
        panel.loadedContent.forceActiveFocus()
    })
  }

  Process {
    id: statusProc
    command: ["bash", root.helper, "status"]
    running: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyStatus(text)
    }
    onExited: root.loading = false
  }

  Process {
    id: actionProc
    command: []
    running: false
    stdout: StdioCollector { waitForEnd: true }
    onExited: root.runNext()
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "☀"
    tooltipText: "Brightness and warmth"
    onPressed: function(buttonCode) {
      if (buttonCode === Qt.RightButton)
        root.refresh()
      else
        root.toggle()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(390))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(600))

    content: PanelKeyCatcher {
      id: catcher
      implicitHeight: column.implicitHeight
      anchors.fill: parent
      onCloseRequested: root.close()

      Column {
        id: column
        width: parent.width
        spacing: Style.space(14)

        PanelHero {
          width: parent.width
          title: "Screens"
          meta: root.loading ? "Reading displays…" : "Brightness and warmth"
          iconComponent: Component {
            Text {
              text: "☀"
              font.family: root.fontFamily
              font.pixelSize: Style.font.display
              color: root.foreground
            }
          }
        }

        Text {
          visible: root.errorText !== ""
          width: parent.width
          text: root.errorText
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          wrapMode: Text.WordWrap
        }

        Repeater {
          model: root.monitors

          delegate: Column {
            required property var modelData
            required property int index

            width: column.width
            spacing: Style.space(6)

            RowLayout {
              width: parent.width
              spacing: Style.space(8)

              Text {
                text: modelData.name
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                font.bold: true
              }
              Text {
                text: modelData.model || ""
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                elide: Text.ElideRight
                Layout.fillWidth: true
              }
              Text {
                text: modelData.brightness === null || modelData.brightness === undefined
                      ? "Unavailable"
                      : Math.round(brightnessSlider.liveValue) + "%"
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
              }
            }

            PanelSlider {
              id: brightnessSlider
              width: parent.width
              minimum: 0
              maximum: 100
              step: 1
              integer: true
              enabled: modelData.brightness !== null && modelData.brightness !== undefined
              value: enabled ? modelData.brightness : 0
              onReleased: function(value) { root.commitBrightness(index, value) }
            }
          }
        }

        PanelSeparator { width: parent.width }

        RowLayout {
          width: parent.width
          spacing: Style.space(8)

          Text {
            text: "Warmth"
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            font.bold: true
          }
          Item { Layout.fillWidth: true }
          Text {
            text: warmthSlider.liveValue < 0.5
                  ? "Off"
                  : Math.round(6500 - warmthSlider.liveValue * 40) + " K"
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
          }
        }

        PanelSlider {
          id: warmthSlider
          width: parent.width
          minimum: 0
          maximum: 100
          step: 1
          value: root.warmthPercent
          onMoved: function(value) { root.warmthPercent = value }
          onReleased: function(value) { root.commitWarmth(value) }
        }

        Text {
          width: parent.width
          text: "Warmth applies to all displays"
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
        }
      }
    }
  }
}
