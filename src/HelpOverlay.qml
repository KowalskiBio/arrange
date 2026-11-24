import QtQuick
import QtQuick.Layouts

// The keyboard reference, over the whole window. Clicking the scrim, pressing
// Escape or pressing ? again closes it.
Item {
    id: overlay

    property bool shown: false
    signal closed()

    anchors.fill: parent
    z: 100
    visible: opacity > 0
    opacity: shown ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: 110 } }

    Rectangle {
        anchors.fill: parent
        color: "#000000"
        opacity: 0.62
    }

    MouseArea {
        anchors.fill: parent
        onClicked: overlay.closed()
    }

    Rectangle {
        id: panel
        width: Math.min(430, overlay.width - 56)
        height: content.implicitHeight + 48
        anchors.centerIn: parent
        radius: theme.radius
        color: "#17191c"
        border.width: 1
        border.color: "#2e3339"

        ColumnLayout {
            id: content
            width: panel.width - 48
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            anchors.topMargin: 22
            spacing: 11

            Text {
                text: qsTr("Keyboard")
                color: "#eff1f3"
                font.pixelSize: 18
                font.weight: Font.DemiBold
                Layout.bottomMargin: 2
            }

            Repeater {
                model: [
                    [qsTr("Drag"), qsTr("Move a display; its edges snap to the others")],
                    [qsTr("Arrows"), qsTr("Nudge the selected display by 1 px")],
                    [qsTr("Shift + arrows"), qsTr("Nudge by 10 px")],
                    [qsTr("1 – 9"), qsTr("Select a display")],
                    [qsTr("Space"), qsTr("Apply the layout")],
                    [qsTr("R"), qsTr("Revert to the live layout")],
                    [qsTr("Escape"), qsTr("Cancel a drag or close this help")],
                    [qsTr("Q"), qsTr("Quit")],
                    [qsTr("?"), qsTr("Show or hide this help")]
                ]

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 18

                    Text {
                        text: modelData[0]
                        color: theme.accent
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        Layout.preferredWidth: 118
                    }
                    Text {
                        text: modelData[1]
                        color: "#bcc2c8"
                        font.pixelSize: 12
                        wrapMode: Text.WordWrap
                        Layout.fillWidth: true
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.topMargin: 4
                height: 1
                color: "#262b31"
            }

            Text {
                Layout.fillWidth: true
                text: qsTr("Positions are written to %1")
                      .arg(backend.configPath.length > 0
                           ? backend.configPath.replace(/^.*\/\.config\//, "~/.")
                           : qsTr("this session only"))
                color: "#7f868d"
                font.pixelSize: 10
                wrapMode: Text.WordWrap
            }
        }
    }
}
