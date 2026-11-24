import QtQuick

// A flat, themed button: the app has three of them, so it does not need the
// whole control style. Item.enabled is the button's enabled state.
Rectangle {
    id: button

    property string label: ""
    property bool primary: false
    property bool compact: false
    property bool danger: false
    signal clicked()

    implicitWidth: caption.implicitWidth + (compact ? 20 : 30)
    implicitHeight: compact ? 28 : 34
    radius: Math.min(8, theme.radius)
    color: !enabled ? "#191c20"
                    : danger ? (hover.hovered ? "#4a2a26" : "#3a2321")
                    : primary ? (hover.hovered ? Qt.lighter(theme.accent, 1.12) : theme.accent)
                              : (hover.hovered ? "#2d3136" : "#22262a")
    border.width: primary && enabled && !danger ? 0 : 1
    border.color: !enabled ? "#262b30" : danger ? "#5b3733" : "#343941"

    Behavior on color { ColorAnimation { duration: 90 } }

    Text {
        id: caption
        anchors.centerIn: parent
        text: button.label
        color: !button.enabled ? "#5f666d"
                              : button.danger ? "#e6a79f"
                              : button.primary ? theme.accentForeground : "#e7e9eb"
        font.pixelSize: button.compact ? 11 : 12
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
