import QtQuick
import QtQuick.Controls

// A compact dropdown for settings that do not deserve a whole control style.
// Options are [{ text, value, ... }], and the selected option is passed back
// whole so callers can read extra fields such as a mode's width and height.
Item {
    id: picker

    property var options: []
    property int currentIndex: -1
    property int maximumPopupHeight: 320
    signal picked(var option)

    implicitWidth: 140
    implicitHeight: 34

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
            anchors.leftMargin: 12
            anchors.right: chevron.left
            anchors.rightMargin: 6
            anchors.verticalCenter: parent.verticalCenter
            text: picker.current ? picker.current.text : ""
            color: picker.enabled ? "#dfe3e7" : "#6b7178"
            font.pixelSize: 13
            elide: Text.ElideRight
        }

        Text {
            id: chevron
            anchors.right: parent.right
            anchors.rightMargin: 9
            anchors.verticalCenter: parent.verticalCenter
            text: "▾"
            color: picker.enabled ? "#8b9299" : "#565c63"
            font.pixelSize: 13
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
        // Parented to the overlay: a popup parented inside a scrolled list
        // opens at content coordinates that don't match what the user sees,
        // and its clicks land nowhere.
        parent: Overlay.overlay
        // An explicit short transition guarantees `opened` flips true even
        // when the style's own transition never completes, which otherwise
        // makes every press count as "outside".
        enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 60 } }
        exit: Transition { NumberAnimation { property: "opacity"; to: 0; duration: 60 } }
        width: Math.max(picker.width, 250)
        padding: 4
        modal: true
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
                height: 32
                radius: 5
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
                    font.pixelSize: 12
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
        const overlay = Overlay.overlay
        popup.width = Math.max(width, 250)
        popup.height = Math.min(maximumPopupHeight, options.length * 32 + 10)
        const origin = mapToItem(overlay, 0, 0)
        // Centered under the button, kept inside the window; opens above the
        // button when there is room, otherwise below it.
        popup.x = Math.max(4, Math.min(origin.x - (popup.width - width) / 2,
                                       overlay.width - popup.width - 4))
        const above = origin.y - popup.height - 6
        if (above >= 4) {
            popup.y = above
        } else {
            popup.y = Math.min(origin.y + height + 6, overlay.height - popup.height - 6)
        }
        popup.open()
    }
}
