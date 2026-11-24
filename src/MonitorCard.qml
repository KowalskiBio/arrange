import QtQuick

// One display as it sits on the canvas: a scaled, dark screen with its port,
// model and pixel size. Everything is set by the canvas; the card itself does
// not handle input, so the canvas can own the drag.
Item {
    id: card

    property string name: ""
    property string modelName: ""
    property string make: ""
    property string wallpaperPath: ""
    property real logicalW: 1920
    property real logicalH: 1080
    property real pixelW: 1920
    property real pixelH: 1080
    property real screenScale: 1
    property int transformCode: 0
    property bool focused: false
    property bool selected: false
    property bool dragged: false
    property bool hovered: false
    property real zoom: 0.2

    width: Math.max(20, logicalW * zoom)
    height: Math.max(20, logicalH * zoom)

    readonly property int straightDegrees: transformCode * 90
    readonly property bool portrait: transformCode % 2 === 1
    readonly property int corner: Math.min(10, theme.radius)
    readonly property bool compact: width < 150 || height < 110
    readonly property string scaleText: (screenScale % 1 === 0)
                                        ? screenScale.toFixed(0) + "×"
                                        : screenScale.toFixed(2).replace(/0+$/, "").replace(/\.$/, "") + "×"
    readonly property string detail: pixelW + " × " + pixelH + " · " + scaleText
                                     + (straightDegrees > 0 ? " · " + straightDegrees + "°" : "")

    // Soft halo while this display is the one being moved or was picked.
    Rectangle {
        anchors.fill: parent
        anchors.margins: -6
        radius: card.corner + 6
        color: "transparent"
        border.width: 2
        border.color: theme.accent
        opacity: card.selected || card.dragged ? 0.45 : 0
        Behavior on opacity { NumberAnimation { duration: 110 } }
    }

    Rectangle {
        id: screen
        anchors.fill: parent
        radius: card.corner
        clip: true
        border.width: card.selected || card.dragged ? 2 : 1
        border.color: card.selected || card.dragged
                      ? theme.accent
                      : card.hovered ? "#4a515a" : "#363c43"
        gradient: Gradient {
            GradientStop { position: 0.0; color: "#252b32" }
            GradientStop { position: 1.0; color: "#111417" }
        }

        // This display's own wallpaper, dimmed so the labels stay readable.
        // The picture is the rendered file the desktop actually shows.
        Image {
            anchors.fill: parent
            visible: card.wallpaperPath.length > 0
            source: card.wallpaperPath.length > 0 ? "file://" + card.wallpaperPath : ""
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: true
            opacity: 0.9
        }

        Rectangle {
            anchors.fill: parent
            visible: card.wallpaperPath.length > 0
            radius: screen.radius
            color: "#0c0d0f"
            opacity: 0.42
        }

        // A tint of the desktop accent so the screens feel part of the theme.
        Rectangle {
            anchors.fill: parent
            radius: screen.radius
            color: theme.accent
            opacity: 0.11
        }

        // A soft reflection across the top, so the screen is not a flat slab.
        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: parent.height * 0.55
            radius: screen.radius
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0.055) }
                GradientStop { position: 1.0; color: "transparent" }
            }
        }

        Column {
            anchors.centerIn: parent
            width: Math.max(20, parent.width - 22)
            spacing: 3

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: card.name
                color: "#f0f2f4"
                font.pixelSize: Math.max(11, Math.min(19, card.width / 10))
                font.weight: Font.DemiBold
                elide: Text.ElideMiddle
            }

            Text {
                visible: !card.compact && card.height > 140
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: card.modelName.length > 0 ? card.modelName : card.make
                color: "#a9afb6"
                font.pixelSize: 12
                elide: Text.ElideRight
            }
        }

        Row {
            visible: card.focused && card.width > 90
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.margins: 8
            spacing: 5

            Rectangle {
                width: 6
                height: 6
                radius: 3
                color: theme.accent
                anchors.verticalCenter: parent.verticalCenter
            }
            Text {
                visible: !card.compact
                text: qsTr("Focused")
                color: "#c0c6cc"
                font.pixelSize: 10
            }
        }

        Text {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: 9
            horizontalAlignment: Text.AlignHCenter
            text: card.detail
            color: "#9aa1a8"
            font.pixelSize: card.compact ? 9 : 11
            elide: Text.ElideRight
        }
    }
}
