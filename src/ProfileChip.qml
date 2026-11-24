import QtQuick
import QtQuick.Controls

// One saved arrangement. Clicking applies it; the small × asks before deleting.
Rectangle {
    id: chip

    property string profileName: ""
    property string summary: ""
    property bool active: false
    signal activated()
    signal removeRequested()

    readonly property color accentColor: theme.accent

    implicitHeight: 32
    implicitWidth: row.implicitWidth + 24
    radius: Math.min(6, theme.radius)
    color: active ? Qt.rgba(accentColor.r, accentColor.g, accentColor.b, 0.16)
                  : hover.hovered ? "#20252a" : "#181b1f"
    border.width: 1
    border.color: active ? Qt.rgba(accentColor.r, accentColor.g, accentColor.b, 0.6)
                         : "#2a3036"

    Behavior on color { ColorAnimation { duration: 90 } }

    Row {
        id: row
        z: 2
        anchors.centerIn: parent
        spacing: 6

        Rectangle {
            width: 6
            height: 6
            radius: 3
            color: theme.accent
            visible: chip.active
            anchors.verticalCenter: parent.verticalCenter
        }

        Text {
            text: chip.profileName
            color: chip.active ? "#eef1f4" : "#c6ccd2"
            font.pixelSize: 12
            font.weight: Font.DemiBold
        }

        Item {
            width: 15
            height: 18
            anchors.verticalCenter: parent.verticalCenter
            opacity: hover.hovered ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 100 } }

            Text {
                anchors.centerIn: parent
                text: "×"
                color: removeHover.hovered ? "#e5a49a" : "#7f868d"
                font.pixelSize: 16
            }

            HoverHandler { id: removeHover }

            MouseArea {
                anchors.fill: parent
                anchors.margins: -3
                cursorShape: Qt.PointingHandCursor
                onClicked: chip.removeRequested()
            }
        }
    }

    HoverHandler { id: hover }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: chip.activated()
    }

    ToolTip.visible: hover.hovered && chip.summary.length > 0
    ToolTip.delay: 600
    ToolTip.text: chip.summary
}
