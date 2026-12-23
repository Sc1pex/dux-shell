import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.Common
import qs.Services

// GNOME-style overview for Hyprland: search on top, a workspace strip,
// and the current workspace with its windows spread out. Opens instantly, no animations.
Scope {
    id: root

    property bool overviewOpen: false

    readonly property color backdrop: Theme.background
    readonly property color desktop: "#000000"
    readonly property color field: Theme.surfaceContainerHigh
    readonly property color foreground: Theme.surfaceText
    readonly property color accent: Theme.primary
    readonly property color dimmed: Theme.surfaceVariantText

    // Window to focus once the overview is gone
    property string pendingWindow: ""

    function close() {
        overviewOpen = false;
    }

    // Hyprland ignores focus requests while the overview holds the keyboard, and goes back to the
    // previous window when it closes. So wait until it has closed.
    function closeAndFocus(address) {
        pendingWindow = address;
        close();
        focusFallback.restart();
    }

    function focusPending() {
        focusFallback.stop();
        if (!pendingWindow)
            return;
        HyprlandService.focusWindow(pendingWindow);
        pendingWindow = "";
    }

    Connections {
        target: Hyprland

        function onRawEvent(event) {
            if (event.name === "closelayer" && event.data === "dms:spread-overview")
                root.focusPending();
        }
    }

    Timer {
        id: focusFallback
        interval: 300
        onTriggered: root.focusPending()
    }

    function refresh() {
        Hyprland.refreshToplevels();
        Hyprland.refreshWorkspaces();
        Hyprland.refreshMonitors();
    }

    onOverviewOpenChanged: {
        if (!overviewOpen)
            return;
        pendingWindow = "";
        refresh();
    }

    Binding {
        target: HyprlandService
        property: "inOverview"
        value: root.overviewOpen
    }

    LazyLoader {
        active: root.overviewOpen

        Variants {
            model: ShellLayout.realScreens

            PanelWindow {
                id: panel

                required property var modelData
                readonly property HyprlandMonitor monitor: Hyprland.monitorFor(screen)
                readonly property bool isFocusedMonitor: !Hyprland.focusedMonitor || Hyprland.focusedMonitor.id === monitor?.id
                readonly property int currentWorkspace: monitor?.activeWorkspace?.id ?? 1
                // Each screen shows only its own workspaces
                readonly property var workspaceIds: {
                    const ids = Hyprland.workspaces.values.filter(ws => ws.id > 0 && ws.monitor?.name === monitor?.name).map(ws => ws.id);
                    if (!ids.includes(currentWorkspace))
                        ids.push(currentWorkspace);
                    return ids.sort((a, b) => a - b);
                }
                readonly property int currentIndex: workspaceIds.indexOf(currentWorkspace)
                readonly property bool searching: searchInput.text.trim() !== ""
                property int selected: 0

                readonly property var results: {
                    const query = searchInput.text.trim();
                    if (!query)
                        return [];
                    const apps = AppSearchService.searchApplications(query).slice(0, 6).map(app => ({
                                "kind": "app",
                                "name": app.name,
                                "icon": Paths.getAppIcon(app.id ?? "", app) || Quickshell.iconPath("application-x-executable", true),
                                "app": app
                            }));
                    const actions = AppSearchService.getBuiltInLauncherItems("dms_power", query).concat(AppSearchService.getBuiltInLauncherItems("dms_settings_search", query)).slice(0, 5).map(item => ({
                                "kind": "action",
                                "name": item.name,
                                "detail": item.source || item.comment || "",
                                "item": item
                            }));
                    return apps.concat(actions);
                }
                readonly property var appResults: results.filter(r => r.kind === "app")
                readonly property var actionResults: results.filter(r => r.kind === "action")

                function switchBy(step) {
                    const target = workspaceIds[currentIndex + step];
                    if (target !== undefined)
                        HyprlandService.focusWorkspace(target);
                }

                function activate(result) {
                    if (!result)
                        return;
                    root.close();
                    if (result.kind === "app") {
                        SessionService.launchDesktopEntry(result.app);
                        AppUsageHistoryData.addAppUsage(result.app);
                        return;
                    }
                    AppSearchService.executeBuiltInLauncherItem(result.item);
                }

                screen: modelData
                color: root.backdrop
                exclusionMode: ExclusionMode.Ignore
                WlrLayershell.namespace: "dms:spread-overview"
                // The bar sits on the overlay layer, so it stays above this.
                WlrLayershell.layer: WlrLayer.Top
                WlrLayershell.keyboardFocus: isFocusedMonitor ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

                anchors {
                    top: true
                    bottom: true
                    left: true
                    right: true
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: root.close()
                    onWheel: wheel => panel.switchBy(wheel.angleDelta.y > 0 ? -1 : 1)
                }

                Rectangle {
                    id: searchField

                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 52
                    width: Math.min(360, parent.width * 0.4)
                    height: 36
                    radius: height / 2
                    color: root.field

                    TextInput {
                        id: searchInput

                        anchors.fill: parent
                        anchors.leftMargin: 18
                        anchors.rightMargin: 18
                        verticalAlignment: TextInput.AlignVCenter
                        color: root.foreground
                        font.family: Theme.fontFamily
                        font.pixelSize: 15
                        clip: true
                        focus: true

                        onTextChanged: panel.selected = 0

                        Keys.onPressed: event => {
                            switch (event.key) {
                            case Qt.Key_Escape:
                                if (panel.searching)
                                    text = "";
                                else
                                    root.close();
                                break;
                            case Qt.Key_Return:
                            case Qt.Key_Enter:
                                if (panel.searching)
                                    panel.activate(panel.results[panel.selected]);
                                else
                                    root.close();
                                break;
                            case Qt.Key_Left:
                            case Qt.Key_Up:
                                if (panel.searching)
                                    panel.selected = Math.max(0, panel.selected - 1);
                                else
                                    panel.switchBy(-1);
                                break;
                            case Qt.Key_Right:
                            case Qt.Key_Down:
                            case Qt.Key_Tab:
                                if (panel.searching)
                                    panel.selected = Math.min(panel.results.length - 1, panel.selected + 1);
                                else
                                    panel.switchBy(1);
                                break;
                            default:
                                return;
                            }
                            event.accepted = true;
                        }
                    }

                    Text {
                        anchors.fill: searchInput
                        verticalAlignment: Text.AlignVCenter
                        visible: searchInput.text === ""
                        text: I18n.tr("Type to search")
                        color: root.dimmed
                        font: searchInput.font
                    }
                }

                // Search results
                Column {
                    visible: panel.searching
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.top: searchField.bottom
                    anchors.topMargin: 36
                    spacing: 28

                    Row {
                        anchors.horizontalCenter: parent.horizontalCenter
                        spacing: 12

                        Repeater {
                            model: panel.appResults

                            Rectangle {
                                id: appTile

                                required property var modelData
                                required property int index

                                width: 132
                                height: 132
                                radius: 14
                                color: panel.selected === index || appMouse.containsMouse ? root.field : "transparent"

                                Image {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    y: 14
                                    width: 72
                                    height: 72
                                    sourceSize: Qt.size(144, 144)
                                    source: appTile.modelData.icon
                                }

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    anchors.bottom: parent.bottom
                                    anchors.bottomMargin: 14
                                    width: parent.width - 16
                                    horizontalAlignment: Text.AlignHCenter
                                    elide: Text.ElideRight
                                    text: appTile.modelData.name
                                    color: root.foreground
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 13
                                }

                                MouseArea {
                                    id: appMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: panel.activate(appTile.modelData)
                                }
                            }
                        }
                    }

                    Column {
                        anchors.horizontalCenter: parent.horizontalCenter
                        spacing: 2

                        Repeater {
                            model: panel.actionResults

                            Rectangle {
                                id: actionRow

                                required property var modelData
                                required property int index

                                width: Math.min(620, panel.width * 0.6)
                                height: 44
                                radius: 10
                                color: panel.selected === panel.appResults.length + index || actionMouse.containsMouse ? root.field : "transparent"

                                Text {
                                    anchors.left: parent.left
                                    anchors.leftMargin: 16
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: actionRow.modelData.name
                                    color: root.foreground
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 14
                                }

                                Text {
                                    anchors.right: parent.right
                                    anchors.rightMargin: 16
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: actionRow.modelData.detail
                                    color: root.dimmed
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 13
                                }

                                MouseArea {
                                    id: actionMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: panel.activate(actionRow.modelData)
                                }
                            }
                        }
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        visible: panel.results.length === 0
                        text: I18n.tr("No results")
                        color: root.dimmed
                        font.family: Theme.fontFamily
                        font.pixelSize: 15
                    }
                }

                // Workspace strip
                Row {
                    id: strip

                    visible: !panel.searching
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.top: searchField.bottom
                    anchors.topMargin: 14
                    spacing: 6

                    Repeater {
                        model: ScriptModel {
                            values: panel.workspaceIds
                        }

                        Rectangle {
                            id: thumb

                            required property int modelData
                            readonly property int workspaceId: modelData

                            width: Math.round(panel.width * 0.05)
                            height: Math.round(width * panel.height / panel.width)
                            radius: 4
                            color: root.desktop
                            border.width: workspaceId === panel.currentWorkspace ? 2 : 0
                            border.color: root.accent

                            SpreadWindows {
                                anchors.fill: parent
                                anchors.margins: 3
                                accent: root.accent
                                workspaceId: thumb.workspaceId
                                gap: 2
                                showIcons: false
                                interactive: false
                                fallbackSize: Qt.size(panel.width, panel.height)
                            }

                            MouseArea {
                                anchors.fill: parent
                                onClicked: {
                                    if (thumb.workspaceId === panel.currentWorkspace)
                                        root.close();
                                    else
                                        HyprlandService.focusWorkspace(thumb.workspaceId);
                                }
                            }
                        }
                    }
                }

                // Current workspace, with its neighbours peeking in at the sides
                Item {
                    id: stage

                    visible: !panel.searching
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: strip.bottom
                    anchors.topMargin: 18
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 28
                    clip: true

                    readonly property real cardWidth: Math.min(width * 0.8, height * panel.width / panel.height)
                    readonly property real cardGap: width * 0.045

                    Repeater {
                        model: [-1, 0, 1]

                        Rectangle {
                            id: card

                            required property int modelData
                            readonly property int workspaceId: panel.workspaceIds[panel.currentIndex + modelData] ?? -1

                            visible: workspaceId > 0
                            width: stage.cardWidth
                            height: stage.height
                            x: (stage.width - width) / 2 + modelData * (width + stage.cardGap)
                            radius: 12
                            color: root.desktop

                            MouseArea {
                                anchors.fill: parent
                                onClicked: {
                                    if (card.modelData === 0)
                                        root.close();
                                    else
                                        HyprlandService.focusWorkspace(card.workspaceId);
                                }
                            }

                            SpreadWindows {
                                anchors.fill: parent
                                anchors.margins: 28
                                accent: root.accent
                                workspaceId: card.workspaceId
                                gap: 24
                                showIcons: true
                                interactive: card.modelData === 0
                                onPicked: address => root.closeAndFocus(address)
                                fallbackSize: Qt.size(panel.width, panel.height)
                            }
                        }
                    }
                }
            }
        }
    }
}
