import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

ApplicationWindow {
    id: win

    width: 1000
    height: 680
    minimumWidth: 720
    minimumHeight: 520
    visible: true
    title: qsTr("Arrange displays")
    color: "#0c0d0f"

    Material.theme: Material.Dark
    Material.accent: theme.accent
    Material.roundedScale: theme.radius

    property string selectedName: ""
    property bool snapEnabled: true
    property bool dragging: false
    property string dragName: ""
    property string hoverName: ""
    property int dragIndex: -1
    property real dragStartMouseX: 0
    property real dragStartMouseY: 0
    property real dragStartLogicalX: 0
    property real dragStartLogicalY: 0
    property real zoom: 0.2
    property real viewX: 0
    property real viewY: 0
    property real guideX: 0
    property real guideY: 0
    property bool guideXVisible: false
    property bool guideYVisible: false
    property bool dirty: false
    property bool touching: true
    property bool helpVisible: false
    property bool quitPromptVisible: false
    property bool allowQuit: false
    property bool reloadPending: false
    property int revision: 0

    readonly property int pad: 54
    readonly property color ink: "#e9ebed"
    readonly property color muted: "#8f959c"
    readonly property color faint: "#60666d"
    readonly property color hairline: "#23272c"

    ListModel { id: monitors }

    // ---- Model -----------------------------------------------------------

    function findIndex(name) {
        for (var i = 0; i < monitors.count; ++i)
            if (monitors.get(i).name === name)
                return i
        return -1
    }

    function loadDisplays() {
        if (dragging) {
            reloadPending = true
            return
        }

        var list = backend.displays
        monitors.clear()
        for (var i = 0; i < list.length; ++i) {
            var display = list[i]
            monitors.append({
                name: display.name,
                modelName: display.modelName,
                make: display.make,
                logicalX: display.logicalX,
                logicalY: display.logicalY,
                logicalW: display.logicalW,
                logicalH: display.logicalH,
                pixelW: display.pixelW,
                pixelH: display.pixelH,
                screenScale: display.scale,
                transformCode: display.transform,
                refresh: display.refresh,
                mode: display.mode,
                focused: display.focused,
                baseX: display.logicalX,
                baseY: display.logicalY
            })
        }

        if (selectedName === "" || findIndex(selectedName) < 0) {
            selectedName = ""
            for (var j = 0; j < monitors.count; ++j) {
                if (monitors.get(j).focused) {
                    selectedName = monitors.get(j).name
                    break
                }
            }
            if (selectedName === "" && monitors.count > 0)
                selectedName = monitors.get(0).name
        }

        recalcView()
        refreshDirty()
    }

    function refreshDirty() {
        var changed = false
        for (var i = 0; i < monitors.count; ++i) {
            var display = monitors.get(i)
            if (display.logicalX !== display.baseX || display.logicalY !== display.baseY) {
                changed = true
                break
            }
        }
        dirty = changed
        touching = monitorsTouch()
        revision = revision + 1
    }

    // Whether the pointer can walk from one display to another: two rectangles
    // share an edge (or overlap) when their spans meet on both axes.
    function monitorsTouch() {
        if (monitors.count < 2)
            return true
        for (var i = 0; i < monitors.count; ++i) {
            for (var j = i + 1; j < monitors.count; ++j) {
                var a = monitors.get(i)
                var b = monitors.get(j)
                var overlapX = Math.min(a.logicalX + a.logicalW, b.logicalX + b.logicalW)
                             - Math.max(a.logicalX, b.logicalX)
                var overlapY = Math.min(a.logicalY + a.logicalH, b.logicalY + b.logicalH)
                             - Math.max(a.logicalY, b.logicalY)
                var sideBySide = (a.logicalX + a.logicalW === b.logicalX
                                  || b.logicalX + b.logicalW === a.logicalX) && overlapY > 0
                var stacked = (a.logicalY + a.logicalH === b.logicalY
                               || b.logicalY + b.logicalH === a.logicalY) && overlapX > 0
                if (sideBySide || stacked || (overlapX > 0 && overlapY > 0))
                    return true
            }
        }
        return false
    }

    // Fit every display (and the gaps between them) into the canvas with a
    // margin, and keep that view steady while a display is being dragged.
    function recalcView() {
        if (monitors.count === 0 || canvas.width < 2 || canvas.height < 2) {
            zoom = 0.2
            viewX = canvas.width / 2
            viewY = canvas.height / 2
            return
        }

        var minX = 1e9, minY = 1e9, maxX = -1e9, maxY = -1e9
        for (var i = 0; i < monitors.count; ++i) {
            var display = monitors.get(i)
            minX = Math.min(minX, display.logicalX)
            minY = Math.min(minY, display.logicalY)
            maxX = Math.max(maxX, display.logicalX + display.logicalW)
            maxY = Math.max(maxY, display.logicalY + display.logicalH)
        }

        var contentW = Math.max(1, maxX - minX)
        var contentH = Math.max(1, maxY - minY)
        var availableW = Math.max(80, canvas.width - pad * 2)
        var availableH = Math.max(80, canvas.height - pad * 2)
        var fit = Math.min(availableW / contentW, availableH / contentH)
        zoom = Math.max(0.02, Math.min(0.8, fit))
        viewX = (canvas.width - contentW * zoom) / 2 - minX * zoom
        viewY = (canvas.height - contentH * zoom) / 2 - minY * zoom
    }

    // ---- Drag and drop ---------------------------------------------------

    function monitorAt(px, py) {
        // Topmost first: the dragged card is drawn above the rest.
        for (var i = monitors.count - 1; i >= 0; --i) {
            var display = monitors.get(i)
            var left = viewX + display.logicalX * zoom
            var top = viewY + display.logicalY * zoom
            if (px >= left && px <= left + display.logicalW * zoom
                && py >= top && py <= top + display.logicalH * zoom)
                return display
        }
        return null
    }

    function beginDrag(px, py) {
        var display = monitorAt(px, py)
        if (!display) {
            selectedName = ""
            return
        }
        select(display.name)
        dragIndex = findIndex(display.name)
        dragName = display.name
        dragStartMouseX = px
        dragStartMouseY = py
        dragStartLogicalX = display.logicalX
        dragStartLogicalY = display.logicalY
        dragging = true
        hoverName = ""
    }

    function updateDrag(px, py) {
        if (!dragging || dragIndex < 0)
            return
        var targetX = dragStartLogicalX + (px - dragStartMouseX) / zoom
        var targetY = dragStartLogicalY + (py - dragStartMouseY) / zoom

        if (snapEnabled) {
            var snapped = snapPosition(targetX, targetY)
            targetX = snapped.x
            targetY = snapped.y
        } else {
            guideXVisible = false
            guideYVisible = false
        }

        monitors.setProperty(dragIndex, "logicalX", Math.round(targetX))
        monitors.setProperty(dragIndex, "logicalY", Math.round(targetY))
        refreshDirty()
    }

    function endDrag(cancel) {
        if (!dragging)
            return
        if (cancel && dragIndex >= 0) {
            monitors.setProperty(dragIndex, "logicalX", Math.round(dragStartLogicalX))
            monitors.setProperty(dragIndex, "logicalY", Math.round(dragStartLogicalY))
        }
        dragging = false
        dragName = ""
        dragIndex = -1
        guideXVisible = false
        guideYVisible = false
        recalcView()
        refreshDirty()
        if (reloadPending) {
            reloadPending = false
            loadDisplays()
        }
    }

    // Aligns the dragged rectangle to an edge or the middle of another display
    // when it is close, the way screens snap together in macOS. The guide line
    // is drawn where the edges meet.
    function snapPosition(x, y) {
        if (dragIndex < 0)
            return { x: x, y: y }
        var dragged = monitors.get(dragIndex)
        var width = dragged.logicalW
        var height = dragged.logicalH
        var threshold = Math.min(9 / zoom, 48)
        var bestX = threshold + 1, valueX = x, guideXValue = 0
        var bestY = threshold + 1, valueY = y, guideYValue = 0

        for (var i = 0; i < monitors.count; ++i) {
            if (i === dragIndex)
                continue
            var other = monitors.get(i)

            var xCandidates = [
                { value: other.logicalX, guide: other.logicalX },
                { value: other.logicalX + other.logicalW - width, guide: other.logicalX + other.logicalW },
                { value: other.logicalX - width, guide: other.logicalX },
                { value: other.logicalX + other.logicalW, guide: other.logicalX + other.logicalW },
                { value: other.logicalX + (other.logicalW - width) / 2, guide: other.logicalX + other.logicalW / 2 }
            ]
            for (var a = 0; a < xCandidates.length; ++a) {
                var distanceX = Math.abs(xCandidates[a].value - x)
                if (distanceX < bestX) {
                    bestX = distanceX
                    valueX = xCandidates[a].value
                    guideXValue = xCandidates[a].guide
                }
            }

            var yCandidates = [
                { value: other.logicalY, guide: other.logicalY },
                { value: other.logicalY + other.logicalH - height, guide: other.logicalY + other.logicalH },
                { value: other.logicalY - height, guide: other.logicalY },
                { value: other.logicalY + other.logicalH, guide: other.logicalY + other.logicalH },
                { value: other.logicalY + (other.logicalH - height) / 2, guide: other.logicalY + other.logicalH / 2 }
            ]
            for (var b = 0; b < yCandidates.length; ++b) {
                var distanceY = Math.abs(yCandidates[b].value - y)
                if (distanceY < bestY) {
                    bestY = distanceY
                    valueY = yCandidates[b].value
                    guideYValue = yCandidates[b].guide
                }
            }
        }

        guideXVisible = bestX <= threshold
        guideYVisible = bestY <= threshold
        if (guideXVisible)
            guideX = guideXValue
        if (guideYVisible)
            guideY = guideYValue

        return { x: guideXVisible ? valueX : x, y: guideYVisible ? valueY : y }
    }

    // ---- Actions ---------------------------------------------------------

    function select(name) {
        selectedName = name
    }

    function selectByNumber(number) {
        var index = number - 1
        if (index >= 0 && index < monitors.count)
            select(monitors.get(index).name)
    }

    function nudge(dx, dy) {
        if (monitors.count === 0)
            return
        var index = findIndex(selectedName)
        if (index < 0) {
            index = 0
            select(monitors.get(0).name)
        }
        var display = monitors.get(index)
        monitors.setProperty(index, "logicalX", display.logicalX + dx)
        monitors.setProperty(index, "logicalY", display.logicalY + dy)
        refreshDirty()
    }

    function applyLayout() {
        if (!dirty || dragging)
            return
        var layout = []
        for (var i = 0; i < monitors.count; ++i) {
            var display = monitors.get(i)
            layout.push({ "name": display.name, "x": display.logicalX, "y": display.logicalY })
        }
        backend.apply(layout)
    }

    function revertLayout() {
        if (!dirty)
            return
        for (var i = 0; i < monitors.count; ++i) {
            monitors.setProperty(i, "logicalX", monitors.get(i).baseX)
            monitors.setProperty(i, "logicalY", monitors.get(i).baseY)
        }
        refreshDirty()
    }

    function requestQuit() {
        if (dirty)
            quitPromptVisible = true
        else
            Qt.quit()
    }

    readonly property string statusLine: {
        if (backend.error.length > 0)
            return backend.error
        if (dirty)
            return qsTr("Unapplied changes — Space applies them")
        if (backend.status.length > 0)
            return backend.status
        return qsTr("Positions are live")
    }

    readonly property color statusDot: backend.error.length > 0 ? "#d3705f"
                                     : dirty ? theme.accent
                                     : backend.warning ? "#d6a45c" : "#7fa87c"

    readonly property string readoutText: {
        var tick = revision
        var index = findIndex(selectedName)
        if (index < 0)
            return ""
        var display = monitors.get(index)
        return display.name + "   x " + display.logicalX + "   y " + display.logicalY
    }

    onClosing: function(close) {
        if (!allowQuit && dirty) {
            close.accepted = false
            quitPromptVisible = true
        }
    }

    Connections {
        target: backend
        function onDisplaysChanged() { win.loadDisplays() }
    }

    Component.onCompleted: loadDisplays()

    Shortcut { sequence: "?"; context: Qt.ApplicationShortcut
        onActivated: win.helpVisible = !win.helpVisible }
    Shortcut { sequence: "Escape"; context: Qt.ApplicationShortcut
        onActivated: {
            if (win.helpVisible)
                win.helpVisible = false
            else if (win.quitPromptVisible)
                win.quitPromptVisible = false
            else if (win.dragging)
                win.endDrag(true)
            else
                win.selectedName = ""
        } }
    Shortcut { sequence: "Space"; context: Qt.ApplicationShortcut; enabled: !win.helpVisible && !win.quitPromptVisible
        onActivated: win.applyLayout() }
    Shortcut { sequence: "r"; context: Qt.ApplicationShortcut; enabled: !win.helpVisible && !win.quitPromptVisible
        onActivated: win.revertLayout() }
    Shortcut { sequence: "q"; context: Qt.ApplicationShortcut; enabled: !win.helpVisible && !win.quitPromptVisible
        onActivated: win.requestQuit() }

    Shortcut { sequence: "Left"; context: Qt.ApplicationShortcut; enabled: !win.helpVisible && !win.quitPromptVisible
        onActivated: win.nudge(-1, 0) }
    Shortcut { sequence: "Right"; context: Qt.ApplicationShortcut; enabled: !win.helpVisible && !win.quitPromptVisible
        onActivated: win.nudge(1, 0) }
    Shortcut { sequence: "Up"; context: Qt.ApplicationShortcut; enabled: !win.helpVisible && !win.quitPromptVisible
        onActivated: win.nudge(0, -1) }
    Shortcut { sequence: "Down"; context: Qt.ApplicationShortcut; enabled: !win.helpVisible && !win.quitPromptVisible
        onActivated: win.nudge(0, 1) }
    Shortcut { sequence: "Shift+Left"; context: Qt.ApplicationShortcut; enabled: !win.helpVisible && !win.quitPromptVisible
        onActivated: win.nudge(-10, 0) }
    Shortcut { sequence: "Shift+Right"; context: Qt.ApplicationShortcut; enabled: !win.helpVisible && !win.quitPromptVisible
        onActivated: win.nudge(10, 0) }
    Shortcut { sequence: "Shift+Up"; context: Qt.ApplicationShortcut; enabled: !win.helpVisible && !win.quitPromptVisible
        onActivated: win.nudge(0, -10) }
    Shortcut { sequence: "Shift+Down"; context: Qt.ApplicationShortcut; enabled: !win.helpVisible && !win.quitPromptVisible
        onActivated: win.nudge(0, 10) }

    Shortcut { sequence: "1"; context: Qt.ApplicationShortcut; enabled: !win.helpVisible && !win.quitPromptVisible
        onActivated: win.selectByNumber(1) }
    Shortcut { sequence: "2"; context: Qt.ApplicationShortcut; enabled: !win.helpVisible && !win.quitPromptVisible
        onActivated: win.selectByNumber(2) }
    Shortcut { sequence: "3"; context: Qt.ApplicationShortcut; enabled: !win.helpVisible && !win.quitPromptVisible
        onActivated: win.selectByNumber(3) }
    Shortcut { sequence: "4"; context: Qt.ApplicationShortcut; enabled: !win.helpVisible && !win.quitPromptVisible
        onActivated: win.selectByNumber(4) }
    Shortcut { sequence: "5"; context: Qt.ApplicationShortcut; enabled: !win.helpVisible && !win.quitPromptVisible
        onActivated: win.selectByNumber(5) }
    Shortcut { sequence: "6"; context: Qt.ApplicationShortcut; enabled: !win.helpVisible && !win.quitPromptVisible
        onActivated: win.selectByNumber(6) }
    Shortcut { sequence: "7"; context: Qt.ApplicationShortcut; enabled: !win.helpVisible && !win.quitPromptVisible
        onActivated: win.selectByNumber(7) }
    Shortcut { sequence: "8"; context: Qt.ApplicationShortcut; enabled: !win.helpVisible && !win.quitPromptVisible
        onActivated: win.selectByNumber(8) }
    Shortcut { sequence: "9"; context: Qt.ApplicationShortcut; enabled: !win.helpVisible && !win.quitPromptVisible
        onActivated: win.selectByNumber(9) }

    // ---- Window ----------------------------------------------------------

    Item {
        anchors.fill: parent
        LayoutMirroring.enabled: Qt.application.layoutDirection === Qt.RightToLeft
        LayoutMirroring.childrenInherit: true

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 22
            spacing: 16

            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                ColumnLayout {
                    spacing: 3
                    Text {
                        text: qsTr("Arrange displays")
                        color: win.ink
                        font.pixelSize: 21
                        font.weight: Font.DemiBold
                    }
                    Text {
                        text: monitors.count > 1
                              ? qsTr("Drag a display until its edge meets another; Hyprland then lets the pointer cross.")
                              : qsTr("Connect a second display to arrange it next to this one.")
                        color: win.muted
                        font.pixelSize: 12
                        Layout.maximumWidth: win.width - 330
                        elide: Text.ElideRight
                    }
                }

                Item { Layout.fillWidth: true }

                Text {
                    text: qsTr("%n displays", "", monitors.count)
                    color: win.faint
                    font.pixelSize: 11
                    Layout.rightMargin: 6
                }

                ActionButton {
                    label: qsTr("Revert")
                    enabled: win.dirty
                    onClicked: win.revertLayout()
                }
                ActionButton {
                    label: qsTr("Apply")
                    primary: true
                    enabled: win.dirty
                    onClicked: win.applyLayout()
                }
            }

            Rectangle {
                id: canvas
                objectName: "canvas"
                Layout.fillWidth: true
                Layout.fillHeight: true
                color: "#0f1114"
                radius: theme.radius
                border.width: 1
                border.color: win.hairline
                clip: true

                onWidthChanged: if (width > 0) win.recalcView()
                onHeightChanged: if (height > 0) win.recalcView()

                // Dot grid, drawn once per size change.
                Canvas {
                    id: grid
                    anchors.fill: parent
                    onPaint: {
                        var context = getContext("2d")
                        context.reset()
                        context.fillStyle = "#ffffff"
                        context.globalAlpha = 0.055
                        var step = 26
                        for (var x = step; x < width; x += step) {
                            for (var y = step; y < height; y += step) {
                                context.beginPath()
                                context.arc(x, y, 1, 0, Math.PI * 2)
                                context.fill()
                            }
                        }
                    }
                    onWidthChanged: requestPaint()
                    onHeightChanged: requestPaint()
                    Connections {
                        target: theme
                        function onChanged() { grid.requestPaint() }
                    }
                }

                Repeater {
                    model: monitors
                    delegate: MonitorCard {
                        name: model.name
                        modelName: model.modelName
                        make: model.make
                        logicalW: model.logicalW
                        logicalH: model.logicalH
                        pixelW: model.pixelW
                        pixelH: model.pixelH
                        screenScale: model.screenScale
                        transformCode: model.transformCode
                        focused: model.focused
                        selected: win.selectedName === model.name
                        dragged: win.dragging && win.dragName === model.name
                        hovered: win.hoverName === model.name
                        zoom: win.zoom
                        x: win.viewX + model.logicalX * win.zoom
                        y: win.viewY + model.logicalY * win.zoom
                        z: dragged ? 3 : 1
                    }
                }

                // Alignment guides while dragging.
                Rectangle {
                    visible: win.guideXVisible
                    x: win.viewX + win.guideX * win.zoom
                    y: 0
                    width: 1
                    height: canvas.height
                    color: theme.accent
                    opacity: 0.65
                    z: 12
                }
                Rectangle {
                    visible: win.guideYVisible
                    y: win.viewY + win.guideY * win.zoom
                    x: 0
                    width: canvas.width
                    height: 1
                    color: theme.accent
                    opacity: 0.65
                    z: 12
                }

                // The one thing that stops the pointer from crossing: a gap.
                Rectangle {
                    visible: monitors.count > 1 && !win.touching
                    anchors.top: parent.top
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.topMargin: 12
                    width: hintRow.implicitWidth + 22
                    height: 26
                    radius: Math.min(6, theme.radius)
                    color: "#221d18"
                    border.width: 1
                    border.color: "#3f3427"
                    z: 14

                    Row {
                        id: hintRow
                        anchors.centerIn: parent
                        spacing: 7
                        Rectangle {
                            width: 5; height: 5; radius: 2.5
                            color: "#d6a45c"
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        Text {
                            text: qsTr("Displays do not touch — the pointer cannot cross yet")
                            color: "#cdbfa9"
                            font.pixelSize: 11
                        }
                    }
                }

                Column {
                    visible: monitors.count === 0
                    anchors.centerIn: parent
                    spacing: 6
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: backend.error.length > 0 ? qsTr("No display list") : qsTr("No displays")
                        color: win.ink
                        font.pixelSize: 16
                        font.weight: Font.DemiBold
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: backend.error.length > 0
                              ? backend.error
                              : qsTr("Connect a display and reopen Arrange.")
                        color: win.muted
                        font.pixelSize: 12
                    }
                }

                MouseArea {
                    id: dragArea
                    anchors.fill: parent
                    z: 50
                    acceptedButtons: Qt.LeftButton
                    hoverEnabled: true
                    cursorShape: win.dragging ? Qt.ClosedHandCursor
                                              : win.hoverName !== "" ? Qt.OpenHandCursor
                                                                     : Qt.ArrowCursor

                    onPressed: function(mouse) {
                        win.beginDrag(mouse.x, mouse.y)
                    }
                    onPositionChanged: function(mouse) {
                        if (win.dragging) {
                            win.updateDrag(mouse.x, mouse.y)
                        } else {
                            var display = win.monitorAt(mouse.x, mouse.y)
                            win.hoverName = display ? display.name : ""
                        }
                    }
                    onReleased: win.endDrag(false)
                    onCanceled: win.endDrag(true)
                    onExited: win.hoverName = ""
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Rectangle {
                    width: 30
                    height: 18
                    radius: 9
                    color: win.snapEnabled ? theme.accent : "#282c31"
                    border.width: win.snapEnabled ? 0 : 1
                    border.color: "#3a4047"

                    Rectangle {
                        width: 12
                        height: 12
                        radius: 6
                        y: 3
                        x: win.snapEnabled ? parent.width - width - 3 : 3
                        color: win.snapEnabled ? theme.accentForeground : "#9aa0a6"
                        Behavior on x { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.snapEnabled = !win.snapEnabled
                    }
                }

                Text {
                    text: qsTr("Snap to edges")
                    color: win.muted
                    font.pixelSize: 12
                }

                Rectangle {
                    width: 1
                    height: 15
                    color: win.hairline
                    Layout.leftMargin: 3
                    Layout.rightMargin: 3
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 7

                    Rectangle {
                        width: 6
                        height: 6
                        radius: 3
                        color: win.statusDot
                        Layout.alignment: Qt.AlignVCenter
                        Behavior on color { ColorAnimation { duration: 120 } }
                    }
                    Text {
                        Layout.fillWidth: true
                        text: win.statusLine
                        color: win.muted
                        font.pixelSize: 11
                        elide: Text.ElideRight
                    }
                }

                Text {
                    visible: win.readoutText !== "" && win.width > 860
                    text: win.readoutText
                    color: win.faint
                    font.pixelSize: 11
                    font.family: "monospace"
                }

                Text {
                    text: qsTr("? shortcuts")
                    color: win.faint
                    font.pixelSize: 11

                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -4
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.helpVisible = true
                    }
                }
            }
        }
    }

    HelpOverlay {
        shown: win.helpVisible
        onClosed: win.helpVisible = false
    }

    // ---- Quit with unapplied changes ------------------------------------

    Item {
        anchors.fill: parent
        z: 120
        visible: win.quitPromptVisible

        Rectangle {
            anchors.fill: parent
            color: "#000000"
            opacity: 0.55
        }
        MouseArea { anchors.fill: parent }

        Rectangle {
            width: Math.min(390, parent.width - 48)
            height: 176
            anchors.centerIn: parent
            radius: theme.radius
            color: "#17191c"
            border.width: 1
            border.color: "#2e3339"

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 22
                spacing: 8

                Text {
                    text: qsTr("Quit without applying?")
                    color: win.ink
                    font.pixelSize: 16
                    font.weight: Font.DemiBold
                }
                Text {
                    Layout.fillWidth: true
                    text: qsTr("The displays stay where Hyprland has them now. Your new arrangement is not saved.")
                    color: win.muted
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                }
                Item { Layout.fillHeight: true }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Item { Layout.fillWidth: true }
                    ActionButton {
                        label: qsTr("Keep editing")
                        onClicked: win.quitPromptVisible = false
                    }
                    ActionButton {
                        label: qsTr("Quit")
                        primary: true
                        onClicked: {
                            win.allowQuit = true
                            Qt.quit()
                        }
                    }
                }
            }
        }
    }
}
