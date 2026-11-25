import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// The wallpaper part of the inspector: the display's current wallpaper, and
// the editor that trims, scales and rotates a chosen picture. Choosing opens
// the desktop's file dialog; the copies are shaped here and land in Omarchy's
// wallpaper folder, where the desktop's own switcher finds them.
Rectangle {
    id: panel
    objectName: "wallpaperPanel"

    property string displayName: ""
    property string currentPath: ""
    property var display: null // the selected record from Main's monitors model
    property color ink: "#e9ebed"
    property color muted: "#8f959c"
    property color faint: "#60666d"
    property color hairline: "#23272c"
    signal statusRequested(string message, bool warning)

    property string mode: "summary" // summary | edit
    property string chosenSource: ""
    property string chosenName: ""
    property string currentFit: "fill"
    property int currentRotate: -1

    readonly property bool hasWallpaper: currentPath.length > 0

    function openEdit(path, name, recipe) {
        chosenSource = path
        chosenName = name
        const known = recipe && recipe.source === path
        trim.x = known && recipe.cropX !== undefined ? recipe.cropX : 0
        trim.y = known && recipe.cropY !== undefined ? recipe.cropY : 0
        trim.width = known && recipe.cropW !== undefined ? recipe.cropW : 1
        trim.height = known && recipe.cropH !== undefined ? recipe.cropH : 1
        currentFit = known && recipe.fit ? recipe.fit : "fill"
        zoomSlider.value = known && recipe.zoom !== undefined ? recipe.zoom : 1
        currentRotate = known && recipe.rotate !== undefined ? recipe.rotate : -1
        mode = "edit"
        previewTimer.restart()
    }

    function openAdjust() {
        const recipe = wallpapers.recipeFor(displayName)
        if (!recipe || !recipe.source)
            return
        openEdit(recipe.source, recipe.source.split("/").pop(), recipe)
    }

    function commit() {
        if (chosenSource.length === 0 || !display)
            return
        wallpapers.apply({
            name: displayName,
            source: chosenSource,
            cropX: trim.x, cropY: trim.y, cropW: trim.width, cropH: trim.height,
            fit: currentFit,
            zoom: zoomSlider.value,
            rotation: currentRotate,
            transform: display.transformCode,
            width: display.pixelW,
            height: display.pixelH
        })
    }

    Connections {
        target: wallpapers
        function onWallpapersCopied(paths) {
            if (paths.length === 0)
                return
            // The copies live in Omarchy's wallpaper folder, where the
            // desktop's own switcher finds them too; shape the first one now.
            const first = paths[0].toString()
            panel.openEdit(first, first.split("/").pop())
            panel.statusRequested(qsTr("Copied into the wallpaper folder — the Super+Ctrl+Space switcher finds them too."),
                                  false)
        }
        function onNote(message, warning) {
            panel.statusRequested(message, warning)
        }
    }

    onDisplayNameChanged: mode = "summary"

    // The editor previews the composed result: the same recipe the Set button
    // will render, debounced so a dragged trim or zoom does not rerender per
    // pixel.
    property var previewSpec: null

    function computePreview() {
        if (mode !== "edit" || !display || chosenSource.length === 0) {
            previewSpec = null
            return
        }
        previewSpec = {
            source: chosenSource,
            cropX: trim.x, cropY: trim.y, cropW: trim.width, cropH: trim.height,
            fit: currentFit,
            zoom: zoomSlider.value,
            rotation: currentRotate,
            transform: display.transformCode,
            width: display.pixelW,
            height: display.pixelH
        }
    }

    Timer {
        id: previewTimer
        interval: 280
        onTriggered: panel.computePreview()
    }

    Connections {
        target: trim
        function onXChanged() { previewTimer.restart() }
        function onYChanged() { previewTimer.restart() }
        function onWidthChanged() { previewTimer.restart() }
        function onHeightChanged() { previewTimer.restart() }
    }

    color: "transparent"
    implicitHeight: mode === "summary" ? summaryColumn.implicitHeight
                                       : editColumn.implicitHeight

    // ---- Summary -----------------------------------------------------------

    ColumnLayout {
        id: summaryColumn
        visible: panel.mode === "summary"
        width: parent.width
        spacing: 7

        RowLayout {
            Layout.fillWidth: true
            spacing: 6
            Text {
                text: qsTr("Wallpaper")
                color: panel.faint
                font.pixelSize: 12
            }
            Item { Layout.fillWidth: true }
            Text {
                text: wallpapers.busy ? qsTr("Rendering…") : ""
                color: panel.faint
                font.pixelSize: 11
            }
        }

        Rectangle {
            Layout.fillWidth: true
            height: 104
            radius: Math.min(8, theme.radius)
            clip: true
            color: "#0d0f12"
            border.width: 1
            border.color: panel.hairline

            Image {
                anchors.fill: parent
                visible: panel.currentPath.length > 0
                source: panel.currentPath.length > 0 ? "file://" + panel.currentPath : ""
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                cache: false
            }
            Text {
                anchors.centerIn: parent
                visible: panel.currentPath.length === 0
                text: qsTr("Theme background")
                color: panel.faint
                font.pixelSize: 12
            }
        }

        Text {
            Layout.fillWidth: true
            visible: panel.hasWallpaper
            text: qsTr("This display shows its own wallpaper.")
            color: panel.faint
            font.pixelSize: 10
            wrapMode: Text.WordWrap
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            ActionButton {
                label: qsTr("Choose…")
                enabled: !wallpapers.busy
                onClicked: wallpapers.chooseWallpapers()
            }
            ActionButton {
                label: qsTr("Adjust…")
                enabled: panel.hasWallpaper && !wallpapers.busy
                onClicked: panel.openAdjust()
            }
            ActionButton {
                label: qsTr("Clear")
                enabled: panel.hasWallpaper && !wallpapers.busy
                onClicked: wallpapers.clear(panel.displayName)
            }
        }
    }

    // ---- Edit: trim, scale, rotate -----------------------------------------

    ColumnLayout {
        id: editColumn
        visible: panel.mode === "edit"
        width: parent.width
        spacing: 7

        RowLayout {
            Layout.fillWidth: true
            spacing: 6
            Text {
                text: panel.chosenName
                color: panel.ink
                font.pixelSize: 14
                font.weight: Font.DemiBold
                Layout.fillWidth: true
                elide: Text.ElideRight
            }
            Text {
                text: qsTr("Back")
                color: panel.muted
                font.pixelSize: 12

                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -4
                    cursorShape: Qt.PointingHandCursor
                    onClicked: panel.mode = "summary"
                }
            }
        }

        // The source picture with the trim rectangle over it. Drag inside the
        // rectangle to move it, drag its lower-right corner to resize it.
        Rectangle {
            id: stage
            Layout.fillWidth: true
            Layout.preferredHeight: 170
            clip: true
            radius: Math.min(6, theme.radius)
            color: "#0d0f12"
            border.width: 1
            border.color: panel.hairline

            Image {
                id: stageImage
                anchors.fill: parent
                source: "file://" + panel.chosenSource
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                cache: false
                sourceSize.height: 760

                // Where the picture actually sits inside the stage, so the
                // trim rectangle can be mapped to fractions of the image.
                readonly property real fitScale: implicitWidth > 0 && implicitHeight > 0
                    ? Math.min(stage.width / implicitWidth, stage.height / implicitHeight) : 0
                readonly property real shownW: implicitWidth * fitScale
                readonly property real shownH: implicitHeight * fitScale
                readonly property real offsetX: (stage.width - shownW) / 2
                readonly property real offsetY: (stage.height - shownH) / 2
                readonly property bool mapped: status === Image.Ready && fitScale > 0

                // The dimmed surround: four shades so the kept part reads
                // clearly against the rest.
                Item {
                    x: stageImage.offsetX
                    y: stageImage.offsetY
                    width: stageImage.shownW
                    height: stageImage.shownH
                    visible: stageImage.mapped

                    Rectangle {
                        x: 0; y: 0
                        width: parent.width
                        height: trim.y * parent.height
                        color: "#0a0b0d"
                        opacity: 0.72
                    }
                    Rectangle {
                        x: 0
                        y: (trim.y + trim.height) * parent.height
                        width: parent.width
                        height: (1 - trim.y - trim.height) * parent.height
                        color: "#0a0b0d"
                        opacity: 0.72
                    }
                    Rectangle {
                        x: 0
                        y: trim.y * parent.height
                        width: trim.x * parent.width
                        height: trim.height * parent.height
                        color: "#0a0b0d"
                        opacity: 0.72
                    }
                    Rectangle {
                        x: (trim.x + trim.width) * parent.width
                        y: trim.y * parent.height
                        width: (1 - trim.x - trim.width) * parent.width
                        height: trim.height * parent.height
                        color: "#0a0b0d"
                        opacity: 0.72
                    }

                    Rectangle {
                        x: trim.x * parent.width
                        y: trim.y * parent.height
                        width: trim.width * parent.width
                        height: trim.height * parent.height
                        color: "transparent"
                        border.width: 2
                        border.color: theme.accent

                        Rectangle {
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            width: 12
                            height: 12
                            color: theme.accent
                            radius: 2
                        }
                    }
                }
            }

            MouseArea {
                id: trimMouse
                anchors.fill: parent
                cursorShape: trimMouse.moving || trimMouse.sizing ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                property bool moving: false
                property bool sizing: false
                property real startX: 0
                property real startY: 0
                property real baseX: 0
                property real baseY: 0
                property real baseW: 0
                property real baseH: 0

                function point(mouse) {
                    return {
                        x: (mouse.x - stageImage.offsetX) / Math.max(1, stageImage.shownW),
                        y: (mouse.y - stageImage.offsetY) / Math.max(1, stageImage.shownH)
                    }
                }

                onPressed: function(mouse) {
                    var p = point(mouse)
                    trimMouse.sizing = p.x >= trim.x + trim.width - 0.12
                                        && p.y >= trim.y + trim.height - 0.12
                    trimMouse.moving = !trimMouse.sizing && p.x >= trim.x && p.x <= trim.x + trim.width
                                        && p.y >= trim.y && p.y <= trim.y + trim.height
                    trimMouse.startX = p.x
                    trimMouse.startY = p.y
                    trimMouse.baseX = trim.x; trimMouse.baseY = trim.y
                    trimMouse.baseW = trim.width; trimMouse.baseH = trim.height
                }
                onPositionChanged: function(mouse) {
                    if (!trimMouse.moving && !trimMouse.sizing)
                        return
                    var p = point(mouse)
                    if (trimMouse.moving) {
                        trim.x = Math.max(0, Math.min(1 - trimMouse.baseW, trimMouse.baseX + (p.x - trimMouse.startX)))
                        trim.y = Math.max(0, Math.min(1 - trimMouse.baseH, trimMouse.baseY + (p.y - trimMouse.startY)))
                    } else {
                        trim.width = Math.max(0.08, Math.min(1 - trim.x, trimMouse.baseW + (p.x - trimMouse.startX)))
                        trim.height = Math.max(0.08, Math.min(1 - trim.y, trimMouse.baseH + (p.y - trimMouse.startY)))
                    }
                }
                onReleased: { trimMouse.moving = false; trimMouse.sizing = false }
                onCanceled: { trimMouse.moving = false; trimMouse.sizing = false }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 6
            Text {
                text: qsTr("Trim")
                color: panel.faint
                font.pixelSize: 12
            }
            Item { Layout.fillWidth: true }
            Text {
                text: qsTr("Reset")
                color: panel.muted
                font.pixelSize: 12

                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -4
                    cursorShape: Qt.PointingHandCursor
                    onClicked: { trim.x = 0; trim.y = 0; trim.width = 1; trim.height = 1 }
                }
            }
        }

        // What the display will actually show, composed live from the trim,
        // scaling, zoom and rotation above — the same renderer the real
        // wallpaper uses.
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 4

            Text {
                text: qsTr("On the display")
                color: panel.faint
                font.pixelSize: 12
            }
            Item {
                Layout.fillWidth: true
                Layout.preferredHeight: {
                    if (!panel.display || panel.display.pixelW <= 0)
                        return 96
                    var ratio = panel.display.pixelH / panel.display.pixelW
                    var width = Math.min(parent.width, 320)
                    var height = Math.min(140, width * ratio)
                    return Math.max(40, height)
                }

                Rectangle {
                    id: previewFrame
                    property real scale: panel.display && panel.display.pixelW > 0
                                         ? Math.min(parent.width / panel.display.pixelW,
                                                    140 / panel.display.pixelH, 1) : 0
                    width: panel.display ? panel.display.pixelW * scale : 0
                    height: panel.display ? panel.display.pixelH * scale : 0
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.verticalCenter: parent.verticalCenter
                    radius: Math.min(5, theme.radius)
                    clip: true
                    color: "#0a0b0d"
                    border.width: 1
                    border.color: panel.hairline

                    Image {
                        anchors.fill: parent
                        source: panel.previewSpec
                                ? "image://wallpaper-preview/" + Qt.btoa(unescape(encodeURIComponent(JSON.stringify(panel.previewSpec))))
                                : ""
                        fillMode: Image.Stretch
                        asynchronous: true
                        cache: false
                        sourceSize.width: width
                        sourceSize.height: height
                    }
                    Text {
                        anchors.centerIn: parent
                        visible: wallpapers.busy
                        text: qsTr("Rendering…")
                        color: panel.muted
                        font.pixelSize: 11
                    }
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 4
            Text { text: qsTr("Scaling"); color: panel.faint; font.pixelSize: 12 }
            RowLayout {
                Layout.fillWidth: true
                spacing: 5

                Repeater {
                    model: [
                        { text: qsTr("Fill"), value: "fill" },
                        { text: qsTr("Fit"), value: "fit" },
                        { text: qsTr("Stretch"), value: "stretch" }
                    ]

                    delegate: ActionButton {
                        compact: true
                        required property var modelData
                        readonly property bool active: panel.currentFit === modelData.value
                        label: modelData.text
                        primary: active
                        onClicked: {
                            panel.currentFit = modelData.value
                            previewTimer.restart()
                        }
                    }
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 4
            Text { text: qsTr("Rotate"); color: panel.faint; font.pixelSize: 12 }
            RowLayout {
                Layout.fillWidth: true
                spacing: 4

                Repeater {
                    model: [
                        { text: qsTr("Auto"), value: -1 },
                        { text: qsTr("0°"), value: 0 },
                        { text: qsTr("90°"), value: 90 },
                        { text: qsTr("180°"), value: 180 },
                        { text: qsTr("270°"), value: 270 }
                    ]

                    delegate: ActionButton {
                        compact: true
                        required property var modelData
                        readonly property bool active: panel.currentRotate === modelData.value
                        label: modelData.text
                        primary: active
                        onClicked: {
                            panel.currentRotate = modelData.value
                            previewTimer.restart()
                        }
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 6
            Text {
                text: qsTr("Zoom")
                color: panel.faint
                font.pixelSize: 12
            }
            SlimSlider {
                id: zoomSlider
                Layout.fillWidth: true
                from: 1
                to: 3
                stepSize: 0.05
                enabled: panel.currentFit === "fill"
                opacity: enabled ? 1 : 0.4
                onMoved: previewTimer.restart()
            }
            Text {
                text: Math.round(zoomSlider.value * 100) + "%"
                color: panel.muted
                font.pixelSize: 12
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            ActionButton {
                label: wallpapers.busy ? qsTr("Rendering…") : qsTr("Set wallpaper")
                primary: true
                enabled: !wallpapers.busy
                onClicked: panel.commit()
            }
            ActionButton {
                label: qsTr("Cancel")
                onClicked: panel.mode = "summary"
            }
        }
    }

    // The trim rectangle lives in fractions of the picture.
    QtObject {
        id: trim
        property real x: 0
        property real y: 0
        property real width: 1
        property real height: 1
    }
}
