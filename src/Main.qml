import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

ApplicationWindow {
    id: win

    width: 1140
    height: 800
    minimumWidth: 900
    minimumHeight: 620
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
    property int revision: 0
    property bool reloadPending: false

    property bool helpVisible: false
    property bool saveDialogVisible: false
    property bool deleteDialogVisible: false
    property bool confirmProfileVisible: false
    property bool quitPromptVisible: false
    property bool allowQuit: false
    property string saveName: ""
    property string deleteTarget: ""
    property string pendingProfile: ""
    property string wallpaperNote: ""
    property var wallpaperSpec: null // the recipe last sent to be rendered

    readonly property bool dialogVisible: saveDialogVisible || deleteDialogVisible
                                          || confirmProfileVisible || quitPromptVisible

    readonly property int pad: Math.max(22, Math.min(72, Math.min(canvas.width, canvas.height) * 0.16))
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

    readonly property var selectedDisplay: {
        var tick = revision
        var index = findIndex(selectedName)
        return index >= 0 ? monitors.get(index) : null
    }

    readonly property int selectedBrightness: {
        var tick = revision
        var display = selectedDisplay
        return display ? display.brightness : -1
    }

    readonly property int warmthPercent: Math.max(0, Math.min(100,
        Math.round((6500 - backend.temperature) / 40)))

    readonly property bool saveNameExists: {
        var name = saveName.trim()
        var list = backend.profiles
        for (var i = 0; i < list.length; ++i)
            if (list[i].name === name && name.length > 0)
                return true
        return false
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
            var recipe = wallpapers.recipeFor(display.name)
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
                brightness: display.brightness,
                baseX: display.logicalX,
                baseY: display.logicalY,
                baseLogicalW: display.logicalW,
                baseLogicalH: display.logicalH,
                basePixelW: display.pixelW,
                basePixelH: display.pixelH,
                baseRefresh: display.refresh,
                baseMode: display.mode,
                baseScale: display.scale,
                baseTransform: display.transform,
                wallpaper: wallpapers.currentFor(display.name) || wallpapers.themeBackground(),
                wallpaperOverride: wallpapers.currentFor(display.name) || "",
                wpSource: recipe.source || "",
                wpCropX: recipe.cropX !== undefined ? recipe.cropX : 0,
                wpCropY: recipe.cropY !== undefined ? recipe.cropY : 0,
                wpCropW: recipe.cropW !== undefined ? recipe.cropW : 1,
                wpCropH: recipe.cropH !== undefined ? recipe.cropH : 1,
                wpFit: recipe.fit || "fill",
                wpZoom: recipe.zoom !== undefined ? recipe.zoom : 1,
                wpRotate: recipe.rotate !== undefined ? recipe.rotate : -1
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
            if (display.logicalX !== display.baseX || display.logicalY !== display.baseY
                || display.mode !== display.baseMode
                || Math.abs(display.screenScale - display.baseScale) > 0.001
                || display.transformCode !== display.baseTransform) {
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

    // Fit every display into the canvas with a margin, and keep that view
    // steady while a display is being dragged.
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
        zoom = Math.max(0.02, Math.min(0.8, fit * 0.78))
        viewX = (canvas.width - contentW * zoom) / 2 - minX * zoom
        viewY = (canvas.height - contentH * zoom) / 2 - minY * zoom
    }

    // ---- Drag and drop ---------------------------------------------------

    function monitorAt(px, py) {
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
    // when it is close. The guide line is drawn where the edges meet.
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

    // ---- Display settings ------------------------------------------------

    function restageSize(index) {
        if (index < 0)
            return
        var display = monitors.get(index)
        var rotated = display.transformCode % 2 === 1
        var width = rotated ? display.pixelH : display.pixelW
        var height = rotated ? display.pixelW : display.pixelH
        monitors.setProperty(index, "logicalW", Math.max(1, Math.round(width / display.screenScale)))
        monitors.setProperty(index, "logicalH", Math.max(1, Math.round(height / display.screenScale)))
    }

    function setModeForSelected(option) {
        if (!option)
            return
        var index = findIndex(selectedName)
        if (index < 0)
            return
        monitors.setProperty(index, "mode", option.mode)
        monitors.setProperty(index, "pixelW", option.width)
        monitors.setProperty(index, "pixelH", option.height)
        monitors.setProperty(index, "refresh", option.refresh)
        var display = monitors.get(index)
        monitors.setProperty(index, "screenScale",
                             cleanScale(display.screenScale, option.width, option.height))
        restageSize(index)
        recalcView()
        refreshDirty()
    }

    function setScaleForSelected(option) {
        if (!option)
            return
        var index = findIndex(selectedName)
        if (index < 0)
            return
        var display = monitors.get(index)
        monitors.setProperty(index, "screenScale",
                             cleanScale(option.value, display.pixelW, display.pixelH))
        restageSize(index)
        recalcView()
        refreshDirty()
    }

    function setRotationForSelected(option) {
        if (!option)
            return
        var index = findIndex(selectedName)
        if (index < 0)
            return
        monitors.setProperty(index, "transformCode", option.value)
        restageSize(index)
        recalcView()
        refreshDirty()
    }

    function numberText(value) {
        var rounded = Math.round(value)
        if (Math.abs(value - rounded) < 0.005)
            return rounded.toString()
        return value.toFixed(2).replace(/0+$/, "").replace(/\.$/, "")
    }

    function gcd(a, b) {
        a = Math.round(a)
        b = Math.round(b)
        while (b) {
            var remainder = a % b
            a = b
            b = remainder
        }
        return a
    }

    // Hyprland only takes scales that divide the mode into whole logical
    // pixels, in 1/120 steps. Round up to the next clean value the way
    // Omarchy's monitor panel does, so 1.5× on a 1440p screen becomes 1.6×
    // in the picker instead of silently changing after Apply.
    function cleanScale(scale, width, height) {
        var requested = Number(scale)
        var modeWidth = Number(width)
        var modeHeight = Number(height)
        if (!isFinite(requested) || !isFinite(modeWidth) || !isFinite(modeHeight)
            || requested <= 0 || modeWidth <= 0 || modeHeight <= 0)
            return requested

        var divisor = gcd(modeWidth * 120, modeHeight * 120)
        var units = Math.round(requested * 120)
        if (units > divisor)
            units = divisor
        while (divisor % units !== 0)
            units++
        return Math.round((units / 120) * 100) / 100
    }

    function scaleText(value) {
        return numberText(value) + "×"
    }

    function modeOptions(name) {
        var result = []
        var modes = modesFor(name)
        for (var i = 0; i < modes.length; ++i) {
            var mode = modes[i]
            result.push({
                text: mode.width + " × " + mode.height + " · " + numberText(mode.refresh) + " Hz",
                value: mode.mode,
                mode: mode.mode,
                width: mode.width,
                height: mode.height,
                refresh: mode.refresh
            })
        }
        return result
    }

    // The resolved mode list comes from the backend rather than the ListModel:
    // ListModel turns a role that is a list into a nested model, which loses the
    // plain array the picker needs.
    function modesFor(name) {
        var list = backend.displays
        for (var i = 0; i < list.length; ++i)
            if (list[i].name === name)
                return list[i].modes
        return []
    }

    function scaleOptions(display) {
        var result = []
        if (!display)
            return result

        var presets = [1, 1.25, 1.5, 1.6, 2, 3, 4]
        var seen = {}

        function add(value) {
            var effective = cleanScale(value, display.pixelW, display.pixelH)
            var key = String(effective)
            if (seen[key])
                return
            seen[key] = true
            result.push({ text: scaleText(effective), value: effective })
        }

        for (var i = 0; i < presets.length; ++i)
            add(presets[i])
        add(display.screenScale)
        result.sort(function (a, b) { return a.value - b.value })
        return result
    }

    function rotationOptions() {
        return [
            { text: qsTr("Landscape"), value: 0 },
            { text: qsTr("Portrait 90°"), value: 1 },
            { text: qsTr("Upside down"), value: 2 },
            { text: qsTr("Portrait 270°"), value: 3 }
        ]
    }

    function indexOfMode(modes, mode) {
        if (!modes)
            return -1
        for (var i = 0; i < modes.length; ++i)
            if (modes[i].mode === mode)
                return i
        return -1
    }

    function indexOfValue(options, value) {
        for (var i = 0; i < options.length; ++i)
            if (Math.abs(options[i].value - value) < 0.001)
                return i
        return -1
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

    function currentLayout() {
        var layout = []
        for (var i = 0; i < monitors.count; ++i) {
            var display = monitors.get(i)
            var entry = {
                "name": display.name,
                "x": display.logicalX,
                "y": display.logicalY,
                "mode": display.mode,
                "scale": display.screenScale,
                "transform": display.transformCode,
                "brightness": display.brightness
            }
            if (display.wpSource.length > 0) {
                entry.wallpaper = {
                    "source": display.wpSource,
                    "cropX": display.wpCropX, "cropY": display.wpCropY,
                    "cropW": display.wpCropW, "cropH": display.wpCropH,
                    "fit": display.wpFit, "zoom": display.wpZoom,
                    "rotate": display.wpRotate
                }
            }
            layout.push(entry)
        }
        return layout
    }

    function applyLayout() {
        if (!dirty || dragging)
            return
        backend.apply(currentLayout())
    }

    function revertLayout() {
        if (!dirty)
            return
        for (var i = 0; i < monitors.count; ++i) {
            monitors.setProperty(i, "logicalX", monitors.get(i).baseX)
            monitors.setProperty(i, "logicalY", monitors.get(i).baseY)
            monitors.setProperty(i, "logicalW", monitors.get(i).baseLogicalW)
            monitors.setProperty(i, "logicalH", monitors.get(i).baseLogicalH)
            monitors.setProperty(i, "pixelW", monitors.get(i).basePixelW)
            monitors.setProperty(i, "pixelH", monitors.get(i).basePixelH)
            monitors.setProperty(i, "refresh", monitors.get(i).baseRefresh)
            monitors.setProperty(i, "mode", monitors.get(i).baseMode)
            monitors.setProperty(i, "screenScale", monitors.get(i).baseScale)
            monitors.setProperty(i, "transformCode", monitors.get(i).baseTransform)
        }
        recalcView()
        refreshDirty()
    }

    function requestProfile(name) {
        if (dirty) {
            pendingProfile = name
            confirmProfileVisible = true
            return
        }
        doApplyProfile(name)
    }

    function doApplyProfile(name) {
        confirmProfileVisible = false
        pendingProfile = ""
        if (!backend.applyProfile(name))
            return
        // A profile also carries each display's wallpaper recipe; render and
        // apply those that name a display that is still connected.
        var profiles = backend.profiles
        for (var i = 0; i < profiles.length; ++i) {
            if (profiles[i].name !== name)
                continue
            var displays = profiles[i].displays || []
            for (var j = 0; j < displays.length; ++j) {
                var entry = displays[j]
                var recipe = entry.wallpaper
                if (!recipe || !recipe.source)
                    continue
                var live = null
                var list = backend.displays
                for (var k = 0; k < list.length; ++k)
                    if (list[k].name === entry.name) { live = list[k]; break }
                if (!live)
                    continue
                recipe.name = entry.name
                recipe.transform = live.transform
                recipe.width = live.pixelW
                recipe.height = live.pixelH
                wallpapers.apply(recipe)
            }
            break
        }
    }

    function profileSummary(profile) {
        var lines = []
        var displays = profile.displays || []
        for (var i = 0; i < displays.length; ++i) {
            var display = displays[i]
            lines.push(display.name + " · " + (display.mode || "").split("@")[0]
                       + " · " + scaleText(display.scale))
        }
        lines.push(profile.temperature >= 6500
                   ? qsTr("No warmth")
                   : qsTr("%1 K warmth").arg(profile.temperature))
        return lines.join("\n")
    }

    function openSaveDialog() {
        if (monitors.count === 0)
            return
        saveName = backend.activeProfile
        saveInput.text = saveName
        saveDialogVisible = true
        saveInput.forceActiveFocus()
        saveInput.selectAll()
    }

    function saveCurrentProfile() {
        var name = saveName.trim()
        if (name.length === 0)
            return
        if (backend.saveProfile(name, currentLayout(), backend.temperature))
            saveDialogVisible = false
    }

    function requestDelete(name) {
        deleteTarget = name
        deleteDialogVisible = true
    }

    function confirmDelete() {
        backend.deleteProfile(deleteTarget)
        deleteDialogVisible = false
    }

    function requestQuit() {
        if (dirty)
            quitPromptVisible = true
        else
            Qt.quit()
    }

    function handleEscape() {
        if (quitPromptVisible)
            quitPromptVisible = false
        else if (confirmProfileVisible) {
            confirmProfileVisible = false
            pendingProfile = ""
        } else if (deleteDialogVisible)
            deleteDialogVisible = false
        else if (saveDialogVisible)
            saveDialogVisible = false
        else if (helpVisible)
            helpVisible = false
        else if (dragging)
            endDrag(true)
        else
            selectedName = ""
    }

    readonly property string statusLine: {
        if (backend.error.length > 0)
            return backend.error
        if (wallpaperNote.length > 0)
            return wallpaperNote
        if (dirty)
            return qsTr("Unapplied changes — Space applies them")
        if (backend.status.length > 0)
            return backend.status
        return qsTr("Positions are live")
    }

    readonly property color statusDot: backend.error.length > 0 ? "#d3705f"
                                     : wallpaperNote.length > 0 ? theme.accent
                                     : dirty ? theme.accent
                                     : backend.warning ? "#d6a45c" : "#7fa87c"

    readonly property string readoutText: {
        var tick = revision
        var index = findIndex(selectedName)
        if (index < 0)
            return ""
        var display = monitors.get(index)
        return display.name + "   x " + display.logicalX + "   y " + display.logicalY
               + "   " + scaleText(display.screenScale)
    }

    onClosing: function(close) {
        if (!allowQuit && dirty) {
            close.accepted = false
            quitPromptVisible = true
        }
    }

    Connections {
        target: backend

        function onDisplaysChanged() {
            win.loadDisplays()
        }

        function onBrightnessChanged(name, percent) {
            var index = win.findIndex(name)
            if (index >= 0) {
                monitors.setProperty(index, "brightness", percent)
                win.revision = win.revision + 1
            }
        }
    }

    // A finished wallpaper render lands in the model row it belongs to, so
    // the card and the profile capture agree with the desktop.
    Connections {
        target: wallpapers

        function onApplied(display, path, error) {
            var index = win.findIndex(display)
            if (index >= 0) {
                monitors.setProperty(index, "wallpaper",
                                     path || wallpapers.themeBackground())
                monitors.setProperty(index, "wallpaperOverride", path || "")
                var recipe = wallpapers.recipeFor(display)
                if (path.length > 0) {
                    monitors.setProperty(index, "wpSource", recipe.source || "")
                    monitors.setProperty(index, "wpCropX", recipe.cropX !== undefined ? recipe.cropX : 0)
                    monitors.setProperty(index, "wpCropY", recipe.cropY !== undefined ? recipe.cropY : 0)
                    monitors.setProperty(index, "wpCropW", recipe.cropW !== undefined ? recipe.cropW : 1)
                    monitors.setProperty(index, "wpCropH", recipe.cropH !== undefined ? recipe.cropH : 1)
                    monitors.setProperty(index, "wpFit", recipe.fit || "fill")
                    monitors.setProperty(index, "wpZoom", recipe.zoom !== undefined ? recipe.zoom : 1)
                    monitors.setProperty(index, "wpRotate", recipe.rotate !== undefined ? recipe.rotate : -1)
                }
            }
            wallpaperNote = error.length > 0 ? error
                            : path.length > 0 ? qsTr("Wallpaper applied to %1.").arg(display)
                            : qsTr("%1 shows the theme background again.").arg(display)
            wallpaperTimer.restart()
        }

        function onNote(message, warning) {
            wallpaperNote = message
            wallpaperTimer.restart()
        }
    }

    Timer {
        id: wallpaperTimer
        interval: 6000
        onTriggered: win.wallpaperNote = ""
    }

    Component.onCompleted: loadDisplays()

    // A settings window with a canvas and an inspector needs room. Hyprland's
    // scrolling layout can hand it a column too narrow for both, so ask it to
    // float and size the window once at startup.
    Timer {
        interval: 750
        running: true
        repeat: false
        onTriggered: backend.prepareWindow()
    }
    Timer {
        interval: 1600
        running: true
        repeat: false
        onTriggered: backend.prepareWindow()
    }

    Shortcut { sequence: "?"; context: Qt.ApplicationShortcut; enabled: !win.dialogVisible
        onActivated: win.helpVisible = !win.helpVisible }
    Shortcut { sequence: "Escape"; context: Qt.ApplicationShortcut
        onActivated: win.handleEscape() }
    Shortcut { sequence: "Space"; context: Qt.ApplicationShortcut
        enabled: !win.dialogVisible && !win.helpVisible
        onActivated: win.applyLayout() }
    Shortcut { sequence: "r"; context: Qt.ApplicationShortcut
        enabled: !win.dialogVisible && !win.helpVisible
        onActivated: win.revertLayout() }
    Shortcut { sequence: "q"; context: Qt.ApplicationShortcut
        enabled: !win.dialogVisible && !win.helpVisible
        onActivated: win.requestQuit() }
    Shortcut { sequence: "Ctrl+S"; context: Qt.ApplicationShortcut
        enabled: !win.dialogVisible && !win.helpVisible
        onActivated: win.openSaveDialog() }

    Shortcut { sequence: "Left"; context: Qt.ApplicationShortcut
        enabled: !win.dialogVisible && !win.helpVisible
        onActivated: win.nudge(-1, 0) }
    Shortcut { sequence: "Right"; context: Qt.ApplicationShortcut
        enabled: !win.dialogVisible && !win.helpVisible
        onActivated: win.nudge(1, 0) }
    Shortcut { sequence: "Up"; context: Qt.ApplicationShortcut
        enabled: !win.dialogVisible && !win.helpVisible
        onActivated: win.nudge(0, -1) }
    Shortcut { sequence: "Down"; context: Qt.ApplicationShortcut
        enabled: !win.dialogVisible && !win.helpVisible
        onActivated: win.nudge(0, 1) }
    Shortcut { sequence: "Shift+Left"; context: Qt.ApplicationShortcut
        enabled: !win.dialogVisible && !win.helpVisible
        onActivated: win.nudge(-10, 0) }
    Shortcut { sequence: "Shift+Right"; context: Qt.ApplicationShortcut
        enabled: !win.dialogVisible && !win.helpVisible
        onActivated: win.nudge(10, 0) }
    Shortcut { sequence: "Shift+Up"; context: Qt.ApplicationShortcut
        enabled: !win.dialogVisible && !win.helpVisible
        onActivated: win.nudge(0, -10) }
    Shortcut { sequence: "Shift+Down"; context: Qt.ApplicationShortcut
        enabled: !win.dialogVisible && !win.helpVisible
        onActivated: win.nudge(0, 10) }

    Shortcut { sequence: "1"; context: Qt.ApplicationShortcut
        enabled: !win.dialogVisible && !win.helpVisible
        onActivated: win.selectByNumber(1) }
    Shortcut { sequence: "2"; context: Qt.ApplicationShortcut
        enabled: !win.dialogVisible && !win.helpVisible
        onActivated: win.selectByNumber(2) }
    Shortcut { sequence: "3"; context: Qt.ApplicationShortcut
        enabled: !win.dialogVisible && !win.helpVisible
        onActivated: win.selectByNumber(3) }
    Shortcut { sequence: "4"; context: Qt.ApplicationShortcut
        enabled: !win.dialogVisible && !win.helpVisible
        onActivated: win.selectByNumber(4) }
    Shortcut { sequence: "5"; context: Qt.ApplicationShortcut
        enabled: !win.dialogVisible && !win.helpVisible
        onActivated: win.selectByNumber(5) }
    Shortcut { sequence: "6"; context: Qt.ApplicationShortcut
        enabled: !win.dialogVisible && !win.helpVisible
        onActivated: win.selectByNumber(6) }
    Shortcut { sequence: "7"; context: Qt.ApplicationShortcut
        enabled: !win.dialogVisible && !win.helpVisible
        onActivated: win.selectByNumber(7) }
    Shortcut { sequence: "8"; context: Qt.ApplicationShortcut
        enabled: !win.dialogVisible && !win.helpVisible
        onActivated: win.selectByNumber(8) }
    Shortcut { sequence: "9"; context: Qt.ApplicationShortcut
        enabled: !win.dialogVisible && !win.helpVisible
        onActivated: win.selectByNumber(9) }

    // ---- Window ----------------------------------------------------------

    Item {
        anchors.fill: parent
        LayoutMirroring.enabled: Qt.application.layoutDirection === Qt.RightToLeft
        LayoutMirroring.childrenInherit: true

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 20
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                ColumnLayout {
                    spacing: 3
                    Text {
                        text: qsTr("Arrange displays")
                        color: win.ink
                        font.pixelSize: 25
                        font.weight: Font.DemiBold
                    }
                    Text {
                        text: monitors.count > 1
                              ? qsTr("Drag, scale, save as a profile.")
                              : qsTr("Connect a second display to arrange it next to this one.")
                        color: win.muted
                        font.pixelSize: 14
                        Layout.maximumWidth: Math.max(120, win.width - 720)
                        elide: Text.ElideRight
                    }
                }

                Item { Layout.fillWidth: true }

                // Profiles, save, and the two layout actions share the header
                // row so the whole upper part of the window is one line.
                RowLayout {
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 8

                    Text {
                        text: qsTr("PROFILES")
                        color: win.faint
                        font.pixelSize: 10
                        font.letterSpacing: 1.3
                        font.weight: Font.DemiBold
                        Layout.rightMargin: 2
                    }

                    Repeater {
                        model: backend.profiles

                        delegate: ProfileChip {
                            profileName: modelData.name
                            summary: win.profileSummary(modelData)
                            active: backend.activeProfile === modelData.name
                            onActivated: win.requestProfile(modelData.name)
                            onRemoveRequested: win.requestDelete(modelData.name)
                        }
                    }

                    Text {
                        visible: backend.profiles.length === 0
                        text: qsTr("No profiles yet")
                        color: win.faint
                        font.pixelSize: 12
                    }

                    ActionButton {
                        compact: true
                        label: qsTr("Save profile")
                        enabled: monitors.count > 0
                        onClicked: win.openSaveDialog()
                    }
                }

                Rectangle {
                    Layout.preferredWidth: 1
                    Layout.preferredHeight: 22
                    Layout.leftMargin: 2
                    Layout.rightMargin: 2
                    color: win.hairline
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

            // ---- Canvas and inspector ------------------------------------

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 12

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
                        wallpaperPath: model.wallpaper || ""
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

                Rectangle {
                    visible: monitors.count > 1 && !win.touching
                    anchors.top: parent.top
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.topMargin: 12
                    width: hintRow.implicitWidth + 28
                    height: 30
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
                            width: 6
                            height: 6
                            radius: 3
                            color: "#d6a45c"
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        Text {
                            text: qsTr("Displays do not touch — the pointer cannot cross yet")
                            color: "#cdbfa9"
                            font.pixelSize: 12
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
                        font.pixelSize: 19
                        font.weight: Font.DemiBold
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: backend.error.length > 0
                              ? backend.error
                              : qsTr("Connect a display and reopen Arrange.")
                        color: win.muted
                        font.pixelSize: 13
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

                // ---- Selected display ------------------------------------

                Rectangle {
                    id: inspector
                    visible: monitors.count > 0 && win.selectedDisplay !== null
                    Layout.preferredWidth: 300
                    Layout.fillHeight: true
                    radius: theme.radius
                    color: "#101215"
                    border.width: 1
                    border.color: win.hairline

                    Flickable {
                        anchors.fill: parent
                        anchors.margins: 14
                        contentHeight: inspectorColumn.implicitHeight
                        contentWidth: width
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                        ColumnLayout {
                            id: inspectorColumn
                            width: parent.width
                            spacing: 7

                            Text {
                                text: win.selectedDisplay ? win.selectedDisplay.name : ""
                                color: win.ink
                                font.pixelSize: 18
                                font.weight: Font.DemiBold
                            }
                            Text {
                                Layout.fillWidth: true
                                text: win.selectedDisplay
                                      ? (win.selectedDisplay.modelName.length > 0
                                         ? win.selectedDisplay.modelName
                                         : win.selectedDisplay.make)
                                      : ""
                                color: win.faint
                                font.pixelSize: 12
                                elide: Text.ElideRight
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.topMargin: 3
                                Layout.bottomMargin: 2
                                height: 1
                                color: win.hairline
                            }

                            Text {
                                text: qsTr("Resolution")
                                color: win.faint
                                font.pixelSize: 12
                            }
                            Picker {
                                Layout.fillWidth: true
                                options: win.selectedDisplay ? win.modeOptions(win.selectedName) : []
                                currentIndex: win.selectedDisplay
                                              ? win.indexOfMode(win.modesFor(win.selectedName),
                                                                win.selectedDisplay.mode)
                                              : -1
                                onPicked: function(option) { win.setModeForSelected(option) }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 4

                                    Text {
                                        text: qsTr("Scale")
                                        color: win.faint
                                        font.pixelSize: 12
                                    }
                                    Picker {
                                        Layout.fillWidth: true
                                        options: win.selectedDisplay
                                                 ? win.scaleOptions(win.selectedDisplay) : []
                                        currentIndex: win.selectedDisplay
                                                      ? win.indexOfValue(
                                                            win.scaleOptions(win.selectedDisplay),
                                                            win.selectedDisplay.screenScale)
                                                      : -1
                                        onPicked: function(option) { win.setScaleForSelected(option) }
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 4

                                    Text {
                                        text: qsTr("Rotate")
                                        color: win.faint
                                        font.pixelSize: 12
                                    }
                                    Picker {
                                        Layout.fillWidth: true
                                        options: win.rotationOptions()
                                        currentIndex: win.selectedDisplay
                                                      ? win.indexOfValue(win.rotationOptions(),
                                                                         win.selectedDisplay.transformCode)
                                                      : -1
                                        onPicked: function(option) { win.setRotationForSelected(option) }
                                    }
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.topMargin: 3
                                height: 1
                                color: win.hairline
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6

                                Text {
                                    text: qsTr("Brightness")
                                    color: win.faint
                                    font.pixelSize: 12
                                }
                                Item { Layout.fillWidth: true }
                                Text {
                                    text: win.selectedBrightness >= 0
                                          ? Math.round(brightnessSlider.value) + "%"
                                          : qsTr("Unavailable")
                                    color: win.selectedBrightness >= 0 ? win.ink : win.faint
                                    font.pixelSize: 12
                                }
                            }
                            SlimSlider {
                                id: brightnessSlider
                                Layout.fillWidth: true
                                from: 0
                                to: 100
                                stepSize: 1
                                enabled: win.selectedBrightness >= 0
                                onMoved: {
                                    var index = win.findIndex(win.selectedName)
                                    if (index < 0)
                                        return
                                    var percent = Math.round(value)
                                    monitors.setProperty(index, "brightness", percent)
                                    win.revision = win.revision + 1
                                    backend.setBrightness(win.selectedName, percent)
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                Layout.topMargin: 2
                                spacing: 6

                                Text {
                                    text: qsTr("Warmth")
                                    color: win.faint
                                    font.pixelSize: 12
                                }
                                Item { Layout.fillWidth: true }
                                Text {
                                    text: backend.temperature >= 6500
                                          ? qsTr("Off")
                                          : backend.temperature + " K"
                                    color: win.ink
                                    font.pixelSize: 12
                                }
                            }
                            SlimSlider {
                                id: warmthSlider
                                Layout.fillWidth: true
                                from: 0
                                to: 100
                                stepSize: 1
                                onMoved: backend.setTemperature(Math.round(6500 - value * 40))
                            }
                            Text {
                                Layout.fillWidth: true
                                text: qsTr("Warmth applies to all displays")
                                color: win.faint
                                font.pixelSize: 10
                                wrapMode: Text.WordWrap
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.topMargin: 2
                                height: 1
                                color: win.hairline
                            }

                            WallpaperPanel {
                                Layout.fillWidth: true
                                displayName: win.selectedName
                                currentPath: win.selectedDisplay
                                             ? (win.selectedDisplay.wallpaperOverride || "") : ""
                                display: win.selectedDisplay
                                ink: win.ink
                                muted: win.muted
                                faint: win.faint
                                hairline: win.hairline
                                onStatusRequested: function(message, warning) {
                                    win.wallpaperNote = message
                                    wallpaperTimer.restart()
                                }
                            }
                        }
                    }

                    Binding {
                        target: brightnessSlider
                        property: "value"
                        value: win.selectedBrightness >= 0 ? win.selectedBrightness : 0
                        when: !brightnessSlider.pressed
                    }
                    Binding {
                        target: warmthSlider
                        property: "value"
                        value: win.warmthPercent
                        when: !warmthSlider.pressed
                    }
                }
            }

            // ---- Footer --------------------------------------------------

            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Rectangle {
                    width: 36
                    height: 22
                    radius: 11
                    color: win.snapEnabled ? theme.accent : "#282c31"
                    border.width: win.snapEnabled ? 0 : 1
                    border.color: "#3a4047"

                    Rectangle {
                        width: 15
                        height: 15
                        radius: 7.5
                        y: (parent.height - height) / 2
                        x: win.snapEnabled ? parent.width - width - 3.5 : 3.5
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
                    font.pixelSize: 13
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
                        font.pixelSize: 12
                        elide: Text.ElideRight
                    }
                }

                Text {
                    visible: win.readoutText !== "" && win.width > 900
                    text: win.readoutText
                    color: win.faint
                    font.pixelSize: 12
                    font.family: "monospace"
                }

                Text {
                    text: qsTr("? shortcuts")
                    color: win.faint
                    font.pixelSize: 12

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

    // ---- Overlays --------------------------------------------------------

    HelpOverlay {
        shown: win.helpVisible
        onClosed: win.helpVisible = false
    }

    ModalFrame {
        shown: win.saveDialogVisible
        preferredWidth: 480
        onDismissed: win.saveDialogVisible = false

        Text {
            text: qsTr("Save profile")
            color: win.ink
            font.pixelSize: 20
            font.weight: Font.DemiBold
        }
        Text {
            Layout.fillWidth: true
            text: qsTr("Saves the position, mode, scaling, brightness and warmth of every display.")
            color: win.muted
            font.pixelSize: 13
            wrapMode: Text.WordWrap
        }

        Rectangle {
            Layout.fillWidth: true
            height: 42
            radius: Math.min(6, theme.radius)
            color: "#0f1215"
            border.width: 1
            border.color: saveInput.activeFocus ? theme.accent : "#2f353c"

            TextInput {
                id: saveInput
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                verticalAlignment: TextInput.AlignVCenter
                color: win.ink
                font.pixelSize: 15
                selectionColor: theme.accent
                selectedTextColor: theme.accentForeground
                clip: true
                focus: win.saveDialogVisible
                onTextChanged: win.saveName = text
                onAccepted: win.saveCurrentProfile()

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: saveInput.text.length === 0
                    text: qsTr("e.g. Work, Gaming")
                    color: win.faint
                    font.pixelSize: 14
                }
            }
        }

        Text {
            Layout.fillWidth: true
            visible: win.saveNameExists
            text: qsTr("This replaces the saved profile with that name.")
            color: "#d6a45c"
            font.pixelSize: 12
            wrapMode: Text.WordWrap
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 4
            spacing: 10

            Item { Layout.fillWidth: true }
            ActionButton {
                label: qsTr("Cancel")
                onClicked: win.saveDialogVisible = false
            }
            ActionButton {
                label: win.saveNameExists ? qsTr("Replace") : qsTr("Save")
                primary: true
                enabled: win.saveName.trim().length > 0
                onClicked: win.saveCurrentProfile()
            }
        }
    }

    ModalFrame {
        shown: win.deleteDialogVisible
        preferredWidth: 440
        onDismissed: win.deleteDialogVisible = false

        Text {
            text: qsTr("Delete profile?")
            color: win.ink
            font.pixelSize: 20
            font.weight: Font.DemiBold
        }
        Text {
            Layout.fillWidth: true
            text: qsTr("“%1” will be removed. The displays stay where they are.").arg(win.deleteTarget)
            color: win.muted
            font.pixelSize: 13
            wrapMode: Text.WordWrap
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 4
            spacing: 10

            Item { Layout.fillWidth: true }
            ActionButton {
                label: qsTr("Cancel")
                onClicked: win.deleteDialogVisible = false
            }
            ActionButton {
                label: qsTr("Delete")
                danger: true
                onClicked: win.confirmDelete()
            }
        }
    }

    ModalFrame {
        shown: win.confirmProfileVisible
        preferredWidth: 460
        onDismissed: {
            win.confirmProfileVisible = false
            win.pendingProfile = ""
        }

        Text {
            text: qsTr("Apply “%1”?").arg(win.pendingProfile)
            color: win.ink
            font.pixelSize: 20
            font.weight: Font.DemiBold
        }
        Text {
            Layout.fillWidth: true
            text: qsTr("The displays will change to the saved arrangement, scaling and brightness. Your unapplied changes will be lost.")
            color: win.muted
            font.pixelSize: 13
            wrapMode: Text.WordWrap
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 4
            spacing: 10

            Item { Layout.fillWidth: true }
            ActionButton {
                label: qsTr("Keep editing")
                onClicked: {
                    win.confirmProfileVisible = false
                    win.pendingProfile = ""
                }
            }
            ActionButton {
                label: qsTr("Apply")
                primary: true
                onClicked: win.doApplyProfile(win.pendingProfile)
            }
        }
    }

    ModalFrame {
        shown: win.quitPromptVisible
        preferredWidth: 440
        onDismissed: win.quitPromptVisible = false

        Text {
            text: qsTr("Quit without applying?")
            color: win.ink
            font.pixelSize: 20
            font.weight: Font.DemiBold
        }
        Text {
            Layout.fillWidth: true
            text: qsTr("The displays stay where Hyprland has them now. Your new arrangement is not saved.")
            color: win.muted
            font.pixelSize: 13
            wrapMode: Text.WordWrap
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 4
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
