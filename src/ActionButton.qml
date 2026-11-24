import QtQuick

// A flat, themed button: the app has three of them, so it does not need the
// whole control style. Item.enabled is the button's enabled state.
Rectangle {
    id: button

    property string label: ""
    property bool primary: false
    signal clicked()

    implicitWidth: caption.implicitWidth + 30
    implicitHeight: 34
    radius: Math.min(8, theme.radius)
    color: !enabled ? "#191c20"
                    : primary ? (hover.hovered ? Qt.lighter(theme.accent, 1.12) : theme.accent)
                              : (hover.hovered ? "#2d3136" : "#22262a")
    border.width: primary && enabled ? 0 : 1
    border.color: !enabled ? "#262b30" : "#343941"

    Behavior on color { ColorAnimation { duration: 90 } }

    Text {
        id: caption
        anchors.centerIn: parent
        text: button.label
        color: !button.enabled ? "#5f666d"
                              : button.primary ? theme.accentForeground : "#e7e9eb"
        font.pixelSize: 12
        font.weight: Font.DemiBold
    }

    HoverHandler {
        id: hover
        enabled: button.enabled
    }

    MouseArea {
        anchors.fill: parent
        enabled: button.enabled
        cursorShape: Qt.PointingHandCursor
        onClicked: button.clicked()
    }
}
