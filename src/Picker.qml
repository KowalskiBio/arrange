import QtQuick
import QtQuick.Controls

// A compact dropdown for settings that do not deserve a whole control style.
// Options are [{ text, value, ... }], and the selected option is passed back
// whole so callers can read extra fields such as a mode's width and height.
Item {
    id: picker

    property var options: []
    property int currentIndex: -1
    property int maximumPopupHeight: 280
    signal picked(var option)

    implicitWidth: 140
    implicitHeight: 28

    readonly property var current: (currentIndex >= 0 && currentIndex < options.length)
                                   ? options[currentIndex] : null
    readonly property color accentColor: theme.accent

    Rectangle {
        id: button
        anchors.fill: parent
        radius: Math.min(6, theme.radius)
        color: !picker.enabled ? "#16191d" : hover.hovered ? "#252a31" : "#1b1f24"
        border.width: 1
        border.color: hover.hovered && picker.enabled ? "#3a424b" : "#2b3138"

        Behavior on color { ColorAnimation { duration: 90 } }

        Text {
            anchors.left: parent.left
            anchors.leftMargin: 10
            anchors.right: chevron.left
            anchors.rightMargin: 6
            anchors.verticalCenter: parent.verticalCenter
            text: picker.current ? picker.current.text : ""
            color: picker.enabled ? "#dfe3e7" : "#6b7178"
            font.pixelSize: 11
            elide: Text.ElideRight
        }

        Text {
            id: chevron
            anchors.right: parent.right
            anchors.rightMargin: 9
            anchors.verticalCenter: parent.verticalCenter
            text: "▾"
            color: picker.enabled ? "#8b9299" : "#565c63"
            font.pixelSize: 11
        }

        HoverHandler { id: hover; enabled: picker.enabled }

        MouseArea {
            anchors.fill: parent
            enabled: picker.enabled
            cursorShape: Qt.PointingHandCursor
            onClicked: picker.openPopup()
        }
    }

    Popup {
        id: popup
        parent: picker
        width: Math.max(picker.width, 220)
        padding: 4
        modal: false
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

        background: Rectangle {
            radius: Math.min(8, theme.radius)
            color: "#15181c"
            border.width: 1
            border.color: "#32383f"
        }

        contentItem: ListView {
            id: list
            clip: true
            model: picker.options
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            delegate: Rectangle {
                required property var modelData
                required property int index

                width: list.width
                height: 27
                radius: 4
                color: index === picker.currentIndex ? "#262c34"
                       : itemHover.hovered ? "#20252b" : "transparent"

                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 8
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: modelData.text
                    color: index === picker.currentIndex ? "#eef1f4" : "#c4cacf"
                    font.pixelSize: 11
                    elide: Text.ElideRight
                }

                HoverHandler { id: itemHover }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        picker.picked(modelData)
                        popup.close()
                    }
                }
            }
        }
    }

    function openPopup() {
        if (options.length === 0)
            return
        popup.width = Math.max(width, 220)
        popup.height = Math.min(maximumPopupHeight, options.length * 27 + 10)
        popup.x = Math.min(0, width - popup.width)
        const above = mapToItem(null, 0, 0).y
        popup.height = Math.min(popup.height, Math.max(70, above - 12))
        popup.y = -popup.height - 4
        popup.open()
    }
}
