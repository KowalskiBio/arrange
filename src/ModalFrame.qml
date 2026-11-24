import QtQuick
import QtQuick.Layouts

// A dimmed, centred panel. Children go into the panel's ColumnLayout, so each
// one can carry its own Layout.* properties.
Item {
    id: frame

    property bool shown: false
    property int preferredWidth: 400
    signal dismissed()

    default property alias content: column.data

    anchors.fill: parent
    z: 110
    visible: opacity > 0
    opacity: shown ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: 110 } }

    Rectangle {
        anchors.fill: parent
        color: "#000000"
        opacity: 0.58
    }

    MouseArea {
        anchors.fill: parent
        onClicked: frame.dismissed()
    }

    Rectangle {
        id: panel
        width: Math.min(frame.preferredWidth, frame.width - 48)
        height: column.implicitHeight + 46
        anchors.centerIn: parent
        radius: theme.radius
        color: "#17191c"
        border.width: 1
        border.color: "#2e3339"

        MouseArea { anchors.fill: parent }

        ColumnLayout {
            id: column
            width: panel.width - 44
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            anchors.topMargin: 23
            spacing: 10
        }
    }
}
