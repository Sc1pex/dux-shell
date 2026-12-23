pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Common
import qs.DCommon.Widgets
import qs.Modules.WorkspaceOverlays
import qs.Services

// Screenshots and recordings the way GNOME does them: one panel to pick an area, a screen or a window, as a
// picture or a video. The screens are frozen while choosing. dux-capture does the actual work.
Scope {
    id: root

    property bool active: false
    property string mode: "area" // area, screen, window
    property bool video: false
    property bool pointer: false
    property bool sound: false
    property bool microphone: false

    // What is selected. The area is in the screen's own coordinates and is remembered.
    property string screenName: ""
    property rect area: Qt.rect(0, 0, 0, 0)
    property string windowAddress: ""
    property bool dragging: false

    property int frozen: 0
    readonly property string frozenDir: Quickshell.env("XDG_RUNTIME_DIR") + "/dux-capture/shot-" + frozen

    readonly property bool recording: recorder.running
    property var recordingRect: null // on the whole desktop
    property string recordingScreen: ""
    property int seconds: 0
    property bool hint: false

    readonly property color accent: Theme.primary
    readonly property color red: Theme.error

    function open(asVideo) {
        if (active || freezer.running) {
            video = video || asVideo;
            return;
        }
        video = asVideo;
        frozen++;
        windowAddress = "";
        const names = Quickshell.screens.map(s => s.name);
        if (!names.includes(screenName)) {
            screenName = Hyprland.focusedMonitor?.name ?? names[0];
            area = Qt.rect(0, 0, 0, 0);
        }
        if (mode === "screen")
            screenName = Hyprland.focusedMonitor?.name ?? screenName;
        Hyprland.refreshToplevels();
        Hyprland.refreshMonitors();
        freezer.command = ["dux-capture", "freeze", frozenDir, ...names];
        freezer.running = true;
    }

    function close() {
        active = false;
        dragging = false;
    }

    function stop() {
        if (recorder.running)
            recorder.signal(2);
    }

    function monitorOf(name) {
        return Hyprland.monitors.values.find(m => m.name === name) ?? null;
    }

    function capture(action) {
        const screen = Quickshell.screens.find(s => s.name === screenName);
        if (!screen)
            return;
        const window = mode === "window" ? Hyprland.toplevels.values.find(t => t.address === windowAddress) : null;
        if (mode === "window" && !window)
            return;
        close();
        if (video) {
            record(screen, window);
            return;
        }
        if (window) {
            Quickshell.execDetached(["dux-capture", "shot", "window:" + window.lastIpcObject.stableId, "-", action]);
            return;
        }
        const scale = monitorOf(screenName)?.scale ?? 1;
        const crop = mode === "screen" ? "-" : [area.x, area.y, area.width, area.height].map(v => Math.round(v * scale)).join(",");
        Quickshell.execDetached(["dux-capture", "shot", frozenDir + "/" + screenName + "-" + (pointer ? "on" : "off") + ".ppm", crop, action]);
    }

    function record(screen, window) {
        let rect = null;
        if (mode === "area")
            rect = Qt.rect(screen.x + area.x, screen.y + area.y, area.width, area.height);
        if (window) {
            HyprlandService.focusWindow(window.address);
            const o = window.lastIpcObject;
            const left = Math.max(o.at[0], screen.x), top = Math.max(o.at[1], screen.y);
            rect = Qt.rect(left, top, Math.min(o.at[0] + o.size[0], screen.x + screen.width) - left, Math.min(o.at[1] + o.size[1], screen.y + screen.height) - top);
        }
        if (rect) {
            // video needs even pixel counts, on scaled screens too
            rect = Qt.rect(Math.round(rect.x), Math.round(rect.y), Math.floor(rect.width / 4) * 4, Math.floor(rect.height / 4) * 4);
            if (rect.width >= screen.width && rect.height >= screen.height)
                rect = null;
        }
        recordingScreen = screen.name;
        recordingRect = rect ?? Qt.rect(screen.x, screen.y, screen.width, screen.height);
        const onOff = value => value ? "on" : "off";
        recorder.command = ["dux-capture", "record", screen.name, rect ? `${rect.x},${rect.y} ${rect.width}x${rect.height}` : "-", onOff(pointer), onOff(sound), onOff(microphone)];
        // Nowhere to show the stop button outside the picture: say how to stop first, then record
        hint = !pill.place;
        startTimer.interval = hint ? 1600 : 250;
        startTimer.restart();
    }

    Process {
        id: freezer
        onExited: root.active = true
    }

    Process {
        id: recorder
        onRunningChanged: root.seconds = 0
    }

    Timer {
        id: startTimer
        onTriggered: {
            if (!root.hint) {
                recorder.running = true;
                return;
            }
            // give the hint a moment to disappear
            root.hint = false;
            interval = 250;
            restart();
        }
    }

    Timer {
        interval: 1000
        repeat: true
        running: root.recording
        onTriggered: root.seconds++
    }

    IpcHandler {
        target: "capture"

        // Print: opens the panel, closes it, or stops a recording
        function toggle(): string {
            if (root.recording) {
                root.stop();
                return "RECORDING_STOPPED";
            }
            if (root.active) {
                root.close();
                return "CAPTURE_CLOSED";
            }
            root.open(false);
            return "CAPTURE_OPENED";
        }

        function video(): string {
            if (root.recording) {
                root.stop();
                return "RECORDING_STOPPED";
            }
            root.open(true);
            return "CAPTURE_OPENED";
        }

        function stop(): string {
            root.stop();
            return "RECORDING_STOPPED";
        }

        function status(): string {
            return root.recording ? "recording" : root.active ? "open" : "idle";
        }
    }

    component PanelButton: Rectangle {
        id: button

        property string icon
        property string label: ""
        property bool checked: false
        property color tint: root.accent
        signal clicked

        width: label ? 92 : 44
        height: label ? 68 : 44
        radius: 12
        color: checked ? Theme.withAlpha(tint, 0.25) : buttonMouse.containsMouse ? Theme.surfaceContainerHighest : "transparent"

        Column {
            anchors.centerIn: parent
            spacing: 4

            DIcon {
                anchors.horizontalCenter: parent.horizontalCenter
                name: button.icon
                size: button.label ? 26 : 22
                color: button.checked ? button.tint : Theme.surfaceText
            }

            StyledText {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: button.label !== ""
                text: button.label
                font.pixelSize: 13
                color: button.checked ? button.tint : Theme.surfaceText
            }
        }

        MouseArea {
            id: buttonMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: button.clicked()
        }
    }

    LazyLoader {
        active: root.active

        Variants {
            model: Quickshell.screens

            PanelWindow {
                id: panel

                required property var modelData
                readonly property bool here: root.screenName === modelData.name
                readonly property bool hasControls: (Hyprland.focusedMonitor?.name ?? root.screenName) === modelData.name
                readonly property real pixelScale: root.monitorOf(modelData.name)?.scale ?? 1

                screen: modelData
                color: "black"
                exclusionMode: ExclusionMode.Ignore
                WlrLayershell.namespace: "dms:capture"
                WlrLayershell.layer: WlrLayer.Overlay
                WlrLayershell.keyboardFocus: hasControls ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

                anchors {
                    top: true
                    bottom: true
                    left: true
                    right: true
                }

                Component.onCompleted: {
                    // The first time: the middle of the screen
                    if (here && (root.area.width < 1 || root.area.x + root.area.width > modelData.width || root.area.y + root.area.height > modelData.height))
                        root.area = Qt.rect(Math.round(modelData.width / 4), Math.round(modelData.height / 4), Math.round(modelData.width / 2), Math.round(modelData.height / 2));
                }

                Image {
                    anchors.fill: parent
                    visible: root.mode !== "window"
                    cache: false
                    source: "file://" + root.frozenDir + "/" + panel.modelData.name + "-" + (root.pointer ? "on" : "off") + ".ppm"
                }

                Item {
                    id: keys

                    anchors.fill: parent
                    focus: true
                    Keys.onPressed: event => {
                        const ctrl = event.modifiers & Qt.ControlModifier;
                        switch (event.key) {
                        case Qt.Key_Escape:
                            root.close();
                            break;
                        case Qt.Key_Return:
                        case Qt.Key_Enter:
                        case Qt.Key_Space:
                            root.capture("save");
                            break;
                        case Qt.Key_C:
                            if (ctrl)
                                root.capture("copy");
                            else
                                root.mode = "screen";
                            break;
                        case Qt.Key_S:
                            root.mode = "area";
                            break;
                        case Qt.Key_W:
                            root.mode = "window";
                            break;
                        case Qt.Key_V:
                            root.video = !root.video;
                            break;
                        case Qt.Key_P:
                            root.pointer = !root.pointer;
                            break;
                        case Qt.Key_D:
                            if (!root.video)
                                root.capture("draw");
                            break;
                        default:
                            return;
                        }
                        event.accepted = true;
                    }
                }

                // Area -------------------------------------------------------------
                Item {
                    id: areaView

                    readonly property rect r: panel.here ? root.area : Qt.rect(0, 0, 0, 0)

                    anchors.fill: parent
                    visible: root.mode === "area"

                    component Shade: Rectangle {
                        color: "#99000000"
                    }
                    Shade {
                        width: parent.width
                        height: areaView.r.y
                    }
                    Shade {
                        y: areaView.r.y + areaView.r.height
                        width: parent.width
                        height: parent.height - y
                    }
                    Shade {
                        y: areaView.r.y
                        width: areaView.r.x
                        height: areaView.r.height
                    }
                    Shade {
                        x: areaView.r.x + areaView.r.width
                        y: areaView.r.y
                        width: parent.width - x
                        height: areaView.r.height
                    }

                    Rectangle {
                        visible: panel.here
                        x: areaView.r.x - 2
                        y: areaView.r.y - 2
                        width: areaView.r.width + 4
                        height: areaView.r.height + 4
                        color: "transparent"
                        border.width: 2
                        border.color: root.video ? root.red : root.accent
                    }

                    Repeater {
                        model: panel.here ? [[0, 0], [0.5, 0], [1, 0], [0, 0.5], [1, 0.5], [0, 1], [0.5, 1], [1, 1]] : []

                        Rectangle {
                            required property var modelData
                            width: 14
                            height: 14
                            radius: 7
                            x: areaView.r.x + areaView.r.width * modelData[0] - 7
                            y: areaView.r.y + areaView.r.height * modelData[1] - 7
                            color: root.video ? root.red : root.accent
                            border.width: 2
                            border.color: "white"
                        }
                    }

                    Rectangle {
                        visible: panel.here && root.dragging
                        x: Math.max(8, Math.min(parent.width - width - 8, areaView.r.x + (areaView.r.width - width) / 2))
                        y: areaView.r.y > 44 ? areaView.r.y - 38 : areaView.r.y + 12
                        width: sizeText.implicitWidth + 20
                        height: 28
                        radius: 14
                        color: Theme.surfaceContainerHigh

                        StyledText {
                            id: sizeText
                            anchors.centerIn: parent
                            text: Math.round(areaView.r.width * panel.pixelScale) + " × " + Math.round(areaView.r.height * panel.pixelScale)
                            font.pixelSize: 13
                            color: Theme.surfaceText
                        }
                    }

                    MouseArea {
                        id: areaMouse

                        property point from
                        property rect before
                        property var grip: null // [horizontal, vertical]: -1 left/top edge, 1 right/bottom edge, 0 neither

                        // which edge or corner is under the pointer; [0, 0] is inside, null is outside
                        function gripAt(x, y) {
                            const r = areaView.r;
                            if (!panel.here || r.width < 1)
                                return null;
                            const near = 14;
                            if (x < r.x - near || x > r.x + r.width + near || y < r.y - near || y > r.y + r.height + near)
                                return null;
                            const h = Math.abs(x - r.x) <= near ? -1 : Math.abs(x - r.x - r.width) <= near ? 1 : 0;
                            const v = Math.abs(y - r.y) <= near ? -1 : Math.abs(y - r.y - r.height) <= near ? 1 : 0;
                            return [h, v];
                        }

                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: {
                            const g = pressed ? grip : gripAt(mouseX, mouseY);
                            if (!g)
                                return Qt.CrossCursor;
                            if (g[0] === 0 && g[1] === 0)
                                return pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor;
                            if (g[0] === 0)
                                return Qt.SizeVerCursor;
                            if (g[1] === 0)
                                return Qt.SizeHorCursor;
                            return g[0] === g[1] ? Qt.SizeFDiagCursor : Qt.SizeBDiagCursor;
                        }

                        onPressed: mouse => {
                            grip = gripAt(mouse.x, mouse.y);
                            from = Qt.point(mouse.x, mouse.y);
                            before = root.area;
                        }
                        onPositionChanged: mouse => {
                            if (!pressed)
                                return;
                            const dx = mouse.x - from.x, dy = mouse.y - from.y;
                            if (!root.dragging && Math.abs(dx) + Math.abs(dy) < 4)
                                return;
                            root.dragging = true;
                            root.screenName = panel.modelData.name;
                            if (grip && grip[0] === 0 && grip[1] === 0) {
                                root.area = Qt.rect(Math.max(0, Math.min(width - before.width, before.x + dx)), Math.max(0, Math.min(height - before.height, before.y + dy)), before.width, before.height);
                                return;
                            }
                            let x1, y1, x2, y2;
                            if (grip) {
                                x1 = before.x + (grip[0] === -1 ? dx : 0);
                                x2 = before.x + before.width + (grip[0] === 1 ? dx : 0);
                                y1 = before.y + (grip[1] === -1 ? dy : 0);
                                y2 = before.y + before.height + (grip[1] === 1 ? dy : 0);
                            } else {
                                x1 = from.x;
                                y1 = from.y;
                                x2 = mouse.x;
                                y2 = mouse.y;
                            }
                            const clamp = (v, max) => Math.round(Math.max(0, Math.min(max, v)));
                            const left = clamp(Math.min(x1, x2), width), top = clamp(Math.min(y1, y2), height);
                            root.area = Qt.rect(left, top, Math.max(8, clamp(Math.max(x1, x2), width) - left), Math.max(8, clamp(Math.max(y1, y2), height) - top));
                        }
                        onReleased: root.dragging = false
                        onDoubleClicked: mouse => {
                            if (grip && grip[0] === 0 && grip[1] === 0)
                                root.capture("save");
                        }
                    }
                }

                // Screen -----------------------------------------------------------
                Rectangle {
                    anchors.fill: parent
                    visible: root.mode === "screen"
                    color: panel.here ? "transparent" : "#99000000"
                    border.width: panel.here ? 4 : 0
                    border.color: root.video ? root.red : root.accent

                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.screenName = panel.modelData.name
                        onDoubleClicked: root.capture("save")
                    }
                }

                // Window -----------------------------------------------------------
                Rectangle {
                    anchors.fill: parent
                    visible: root.mode === "window"
                    color: Theme.background

                    StyledText {
                        anchors.centerIn: parent
                        visible: tiles.windows.length === 0
                        text: "No windows on this workspace"
                        color: Theme.surfaceVariantText
                        font.pixelSize: 16
                    }

                    SpreadWindows {
                        id: tiles

                        anchors.fill: parent
                        anchors.margins: 48
                        anchors.bottomMargin: 200
                        accent: root.video ? root.red : root.accent
                        workspaceId: root.monitorOf(panel.modelData.name)?.activeWorkspace?.id ?? -1
                        gap: 36
                        showIcons: true
                        interactive: true
                        selectedAddress: root.windowAddress
                        fallbackSize: Qt.size(panel.width, panel.height)
                        onPicked: address => {
                            root.screenName = panel.modelData.name;
                            if (root.windowAddress === address)
                                root.capture("save");
                            else
                                root.windowAddress = address;
                        }
                    }
                }

                // Controls ---------------------------------------------------------
                Rectangle {
                    visible: panel.hasControls && !root.dragging
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 28
                    width: controls.width + 36
                    height: controls.height + 28
                    radius: 24
                    color: Theme.surfaceContainerHigh

                    // clicks between the buttons must not start a new area
                    MouseArea {
                        anchors.fill: parent
                    }

                    Column {
                        id: controls

                        anchors.centerIn: parent
                        spacing: 12

                        Row {
                            anchors.horizontalCenter: parent.horizontalCenter
                            spacing: 6

                            PanelButton {
                                icon: "crop_free"
                                label: "Area"
                                checked: root.mode === "area"
                                onClicked: root.mode = "area"
                            }
                            PanelButton {
                                icon: "monitor"
                                label: "Screen"
                                checked: root.mode === "screen"
                                onClicked: root.mode = "screen"
                            }
                            PanelButton {
                                icon: "web_asset"
                                label: "Window"
                                checked: root.mode === "window"
                                onClicked: root.mode = "window"
                            }
                        }

                        Item {
                            width: 420
                            height: 56

                            Row {
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 4

                                PanelButton {
                                    icon: "photo_camera"
                                    checked: !root.video
                                    onClicked: root.video = false
                                }
                                PanelButton {
                                    icon: "videocam"
                                    checked: root.video
                                    tint: root.red
                                    onClicked: root.video = true
                                }
                            }

                            Rectangle {
                                readonly property bool ready: root.mode !== "window" || root.windowAddress !== ""

                                anchors.centerIn: parent
                                width: 56
                                height: 56
                                radius: 28
                                color: "transparent"
                                border.width: 3
                                border.color: Theme.surfaceText
                                opacity: ready ? 1 : 0.4

                                Rectangle {
                                    anchors.centerIn: parent
                                    width: shutter.containsMouse ? 42 : 40
                                    height: width
                                    radius: width / 2
                                    color: root.video ? root.red : Theme.surfaceText
                                }

                                MouseArea {
                                    id: shutter
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.capture("save")
                                }
                            }

                            Row {
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 4

                                PanelButton {
                                    visible: !root.video
                                    icon: "draw"
                                    onClicked: root.capture("draw")
                                }
                                PanelButton {
                                    visible: root.video
                                    icon: root.sound ? "volume_up" : "volume_off"
                                    checked: root.sound
                                    onClicked: root.sound = !root.sound
                                }
                                PanelButton {
                                    visible: root.video
                                    icon: root.microphone ? "mic" : "mic_off"
                                    checked: root.microphone
                                    onClicked: root.microphone = !root.microphone
                                }
                                PanelButton {
                                    icon: "arrow_selector_tool"
                                    checked: root.pointer
                                    onClicked: root.pointer = !root.pointer
                                }
                            }
                        }
                    }
                }

                PanelButton {
                    visible: panel.hasControls && !root.dragging
                    anchors.top: parent.top
                    anchors.right: parent.right
                    anchors.margins: 16
                    icon: "close"
                    color: Theme.surfaceContainerHigh
                    onClicked: root.close()
                }
            }
        }
    }

    // The stop button while recording, somewhere the recording doesn't see it
    PanelWindow {
        id: pill

        readonly property int margin: 12
        readonly property var place: {
            const r = root.recordingRect;
            if (!r)
                return null;
            const own = Quickshell.screens.filter(s => s.name === root.recordingScreen);
            const others = Quickshell.screens.filter(s => s.name !== root.recordingScreen);
            for (const s of own.concat(others)) {
                for (const [right, bottom] of [[true, false], [false, false], [true, true], [false, true]]) {
                    const x = right ? s.x + s.width - implicitWidth - margin : s.x + margin;
                    const y = bottom ? s.y + s.height - implicitHeight - margin : s.y + margin;
                    if (x >= r.x + r.width || x + implicitWidth <= r.x || y >= r.y + r.height || y + implicitHeight <= r.y)
                        return {
                            "screen": s,
                            "right": right,
                            "bottom": bottom
                        };
                }
            }
            return null;
        }

        visible: root.hint || (root.recording && (place !== null || HyprlandService.inOverview))
        screen: place?.screen ?? Quickshell.screens.find(s => s.name === root.recordingScreen) ?? Quickshell.screens[0]
        implicitWidth: root.hint ? 300 : 130
        implicitHeight: 40
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "dms:recording"
        WlrLayershell.layer: WlrLayer.Overlay

        anchors {
            top: !(pill.place?.bottom ?? false)
            bottom: pill.place?.bottom ?? false
            left: !(pill.place?.right ?? true)
            right: pill.place?.right ?? true
        }
        margins {
            top: pill.margin
            bottom: pill.margin
            left: pill.margin
            right: pill.margin
        }

        Rectangle {
            anchors.fill: parent
            radius: height / 2
            color: pillMouse.containsMouse ? Theme.surfaceContainerHighest : Theme.surfaceContainerHigh

            Row {
                anchors.centerIn: parent
                spacing: 10

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 14
                    height: 14
                    radius: root.hint ? 7 : 3
                    color: root.red
                }

                StyledText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.hint ? "Recording starts. Print stops it" : Math.floor(root.seconds / 60) + ":" + String(root.seconds % 60).padStart(2, "0")
                    font.pixelSize: 15
                    color: Theme.surfaceText
                }
            }

            MouseArea {
                id: pillMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.stop()
            }
        }
    }

    // Without changes on the screen the recorder gets no new pictures, and a quiet ending would be missing.
    // One nearly invisible pixel changes every second.
    PanelWindow {
        visible: root.recording
        screen: Quickshell.screens.find(s => s.name === root.recordingScreen) ?? Quickshell.screens[0]
        implicitWidth: 1
        implicitHeight: 1
        color: root.seconds % 2 ? "#02000000" : "#01000000"
        exclusionMode: ExclusionMode.Ignore
        mask: Region {}
        WlrLayershell.namespace: "dms:recording-tick"
        WlrLayershell.layer: WlrLayer.Overlay
        anchors {
            top: true
            left: true
        }
    }
}
