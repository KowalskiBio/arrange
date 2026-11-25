import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// The wallpaper part of the inspector: the display's current wallpaper, a
// browser over the wallpaper folders, and the editor that trims, scales and
// rotates a chosen picture. It takes over the panel while open and hands back
// when closed, so the picker opens on the right, where the inspector sits.
Rectangle {
    id: panel

    property string displayName: ""
    property string currentPath: ""
    property var display: null // the selected record from Main's monitors model
    property color ink: "#e9ebed"
    property color muted: "#8f959c"
    property color faint: "#60666d"
    property color hairline: "#23272c"
    signal statusRequested(string message, bool warning)

    property string mode: "summary" // summary | browse | edit
    property string chosenSource: ""
    property string chosenName: ""
    property string browseFolder: ""
    property int folderTick: 0

    readonly property bool hasWallpaper: currentPath.length > 0

    function openBrowse() {
        mode = "browse"
        if (browseFolder.length === 0 && wallpapers.folders.length > 0)
            browseFolder = wallpapers.folders[0].toString()
    }

    function openEdit(path, name) {
        chosenSource = path
        chosenName = name
        trim.x = 0; trim.y = 0; trim.width = 1; trim.height = 1
        fitPicker.currentIndex = 0
        zoomSlider.value = 1
        rotatePicker.currentIndex = 0
        mode = "edit"
    }

    function commit() {
        if (chosenSource.length === 0 || !display)
            return
        wallpapers.apply({
            name: displayName,
            source: chosenSource,
            cropX: trim.x, cropY: trim.y, cropW: trim.width, cropH: trim.height,
            fit: fitPicker.current.value,
            zoom: zoomSlider.value,
            rotation: rotatePicker.current.value,
            transform: display.transformCode,
            width: display.pixelW,
            height: display.pixelH
        })
    }

    Connections {
        target: wallpapers
        function onFoldersChanged() { panel.folderTick = panel.folderTick + 1 }
        function onFolderChosen(path) { panel.browseFolder = path }
        function onWallpapersCopied(paths) {
            if (paths.length > 0)
                panel.statusRequested(qsTr("Wallpapers copied into the theme folder."), false)
        }
        function onNote(message, warning) {
            panel.statusRequested(message, warning)
        }
    }

    onDisplayNameChanged: mode = "summary"

    color: "transparent"
    implicitHeight: mode === "summary" ? summaryColumn.implicitHeight
                     : mode === "browse" ? browseColumn.implicitHeight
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
                onClicked: panel.openBrowse()
            }
            ActionButton {
                label: qsTr("Clear")
                enabled: panel.hasWallpaper && !wallpapers.busy
                onClicked: wallpapers.clear(panel.displayName)
            }
        }
    }

    // ---- Browse ------------------------------------------------------------

    ColumnLayout {
        id: browseColumn
        visible: panel.mode === "browse"
        width: parent.width
        spacing: 7

        RowLayout {
            Layout.fillWidth: true
            spacing: 6
            Text {
                text: qsTr("Wallpapers")
                color: panel.ink
                font.pixelSize: 14
                font.weight: Font.DemiBold
            }
            Item { Layout.fillWidth: true }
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

        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Picker {
                id: folderPicker
                Layout.fillWidth: true
                property var tick: panel.folderTick
                options: {
                    var ignore = tick
                    var list = []
                    var folders = wallpapers.folders
                    for (var i = 0; i < folders.length; ++i) {
                        var path = folders[i].toString()
                        var parts = path.split("/")
                        list.push({ text: parts[parts.length - 1], value: path })
                    }
                    return list
                }
                currentIndex: {
                    var folders = wallpapers.folders
                    for (var i = 0; i < folders.length; ++i)
                        if (folders[i].toString() === panel.browseFolder)
                            return i
                    return -1
                }
                onPicked: function(option) { panel.browseFolder = option.value }
            }
            ActionButton {
                compact: true
                label: "+"
                onClicked: wallpapers.chooseWallpapers()
            }
            ActionButton {
                compact: true
                label: "–"
                enabled: panel.browseFolder.length > 0
                onClicked: wallpapers.removeFolder(panel.browseFolder)
            }
        }

        Text {
            Layout.fillWidth: true
            visible: folderPicker.options.length === 0
            text: qsTr("Add wallpapers with + to fill this list.")
            color: panel.faint
            font.pixelSize: 11
            wrapMode: Text.WordWrap
        }

        GridView {
            id: grid
            Layout.fillWidth: true
            Layout.preferredHeight: count > 0 ? Math.min(330, cellHeight * Math.min(3, Math.ceil(count / Math.max(1, width / cellWidth)))) : 0
            visible: count > 0
            clip: true
            cellWidth: Math.max(100, Math.floor((width + 8) / 2))
            cellHeight: Math.round(cellWidth * 9 / 16)
            model: {
                var ignore = panel.folderTick
                return panel.browseFolder.length > 0 ? wallpapers.scan(panel.browseFolder) : []
            }
            boundsBehavior: Flickable.StopAtBounds

            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            delegate: ItemDelegate {
                id: cell
                required property var modelData
                required property int index

                width: grid.cellWidth - 8
                height: grid.cellHeight - 8

                background: Rectangle {
                    radius: Math.min(6, theme.radius)
                    color: cell.hovered ? "#20252b" : "#14171b"
                    border.width: 1
                    border.color: cell.hovered ? "#3a424b" : panel.hairline
                }

                contentItem: Item {
                    clip: true
                    Image {
                        anchors.fill: parent
                        source: "file://" + cell.modelData.path
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        cache: false
                        sourceSize.width: 400
                    }
                    Rectangle {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: nameText.implicitHeight + 10
                        color: "#cc0c0d0f"
                        Text {
                            id: nameText
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.margins: 5
                            text: cell.modelData.name
                            color: panel.ink
                            font.pixelSize: 10
                            elide: Text.ElideRight
                        }
                    }
                }

                onClicked: panel.openEdit(cell.modelData.path, cell.modelData.name)
            }
        }

        Text {
            Layout.fillWidth: true
            visible: panel.browseFolder.length > 0 && grid.count === 0
            text: qsTr("No pictures in this folder yet.")
            color: panel.faint
            font.pixelSize: 11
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
                    onClicked: panel.mode = "browse"
                }
            }
        }

        // The source picture with the trim rectangle over it. Drag inside the
        // rectangle to move it, drag its lower-right corner to resize it.
        Rectangle {
            id: stage
            Layout.fillWidth: true
            Layout.preferredHeight: 190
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
                readonly property bool mapped: ready && fitScale > 0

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

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 4
                Text { text: qsTr("Scaling"); color: panel.faint; font.pixelSize: 12 }
                Picker {
                    id: fitPicker
                    Layout.fillWidth: true
                    options: [
                        { text: qsTr("Fill"), value: "fill" },
                        { text: qsTr("Fit"), value: "fit" },
                        { text: qsTr("Stretch"), value: "stretch" }
                    ]
                    currentIndex: 0
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 4
                Text { text: qsTr("Rotate"); color: panel.faint; font.pixelSize: 12 }
                Picker {
                    id: rotatePicker
                    Layout.fillWidth: true
                    options: [
                        { text: qsTr("Follow display"), value: -1 },
                        { text: qsTr("0°"), value: 0 },
                        { text: qsTr("90°"), value: 90 },
                        { text: qsTr("180°"), value: 180 },
                        { text: qsTr("270°"), value: 270 }
                    ]
                    currentIndex: 0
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
                enabled: fitPicker.current && fitPicker.current.value === "fill"
                opacity: enabled ? 1 : 0.4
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
                onClicked: panel.mode = "browse"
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
