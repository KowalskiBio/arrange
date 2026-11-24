import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// The keyboard and settings reference, over the whole window. Clicking the
// scrim, pressing Escape or pressing ? again closes it.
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
        width: Math.min(500, overlay.width - 56)
        height: Math.min(overlay.height - 40, content.implicitHeight + 48)
        anchors.centerIn: parent
        radius: theme.radius
        color: "#17191c"
        border.width: 1
        border.color: "#2e3339"

        MouseArea { anchors.fill: parent }

        Flickable {
            id: flick
            anchors.fill: parent
            anchors.margins: 26
            contentHeight: content.implicitHeight
            contentWidth: width
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            ColumnLayout {
                id: content
                width: flick.width
                spacing: 10

                Text {
                    text: qsTr("Keyboard and settings")
                    color: "#eff1f3"
                    font.pixelSize: 22
                    font.weight: Font.DemiBold
                    Layout.bottomMargin: 2
                }

                Repeater {
                    model: [
                        [qsTr("Drag"), qsTr("Move a display; its edges snap to the others")],
                        [qsTr("Arrows / Shift"), qsTr("Nudge the selected display by 1 px, or 10 px")],
                        [qsTr("1 – 9"), qsTr("Select a display")],
                        [qsTr("Resolution, scale, rotate"), qsTr("Change the selected display, then apply")],
                        [qsTr("Brightness"), qsTr("DDC brightness of the selected display, applied at once")],
                        [qsTr("Warmth"), qsTr("Night-light temperature for all displays")],
                        [qsTr("Ctrl + S"), qsTr("Save the current setup as a profile")],
                        [qsTr("Space"), qsTr("Apply the layout")],
                        [qsTr("R"), qsTr("Revert to the live layout")],
                        [qsTr("Escape"), qsTr("Cancel a drag or close a dialog")],
                        [qsTr("Q"), qsTr("Quit")]
                    ]

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 20

                        Text {
                            text: modelData[0]
                            color: theme.accent
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            Layout.preferredWidth: 155
                            wrapMode: Text.WordWrap
                        }
                        Text {
                            text: modelData[1]
                            color: "#bcc2c8"
                            font.pixelSize: 13
                            wrapMode: Text.WordWrap
                            Layout.fillWidth: true
                        }
                    }
                }
            }
        }
    }
}
