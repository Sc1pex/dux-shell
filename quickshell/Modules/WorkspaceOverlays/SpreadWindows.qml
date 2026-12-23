import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Common
import qs.Services

// Live previews of one workspace's windows, laid out so none of them overlap.
Item {
    id: root

    required property color accent
    required property int workspaceId
    required property real gap
    required property bool showIcons
    required property bool interactive
    required property size fallbackSize
    property string selectedAddress: ""

    signal picked(string address)

    readonly property var windows: windowsOf(workspaceId)
    readonly property var cells: spread(windows.map(w => {
        const size = w.lastIpcObject?.size;
        return size?.[0] > 0 && size?.[1] > 0 ? Qt.size(size[0], size[1]) : fallbackSize;
    }), width, height, gap)

    function windowsOf(workspaceId) {
        const workspace = Hyprland.workspaces.values.find(ws => ws.id === workspaceId);
        return workspace ? [...workspace.toplevels.values] : [];
    }

    function windowClass(toplevel) {
        return toplevel?.lastIpcObject?.class ?? toplevel?.wayland?.appId ?? "";
    }

    function windowIcon(toplevel) {
        const appId = windowClass(toplevel);
        const entry = appId ? DesktopEntries.heuristicLookup(Paths.moddedAppId(appId)) : null;
        return Paths.getAppIcon(appId, entry) || Quickshell.iconPath("application-x-executable", true);
    }

    // Try every row count and keep the one that shows the windows largest.
    function spread(sizes, width, height, gap) {
        const count = sizes.length;
        let best = null;
        for (let rowCount = 1; rowCount <= count; rowCount++) {
            const perRow = Math.ceil(count / rowCount);
            const rows = [];
            for (let i = 0; i < count; i += perRow)
                rows.push(sizes.slice(i, i + perRow));

            const tallest = rows.map(row => Math.max(...row.map(s => s.height)));
            let scale = (height - gap * (rows.length - 1)) / tallest.reduce((a, b) => a + b, 0);
            for (const row of rows)
                scale = Math.min(scale, (width - gap * (row.length - 1)) / row.reduce((sum, s) => sum + s.width, 0));
            scale = Math.min(scale, 1);
            if (!best || scale > best.scale)
                best = {
                    "scale": scale,
                    "rows": rows,
                    "tallest": tallest
                };
        }
        if (!best)
            return [];

        const cells = [];
        const usedHeight = best.tallest.reduce((a, b) => a + b, 0) * best.scale + gap * (best.rows.length - 1);
        let y = (height - usedHeight) / 2;
        best.rows.forEach((row, index) => {
            const usedWidth = row.reduce((sum, s) => sum + s.width, 0) * best.scale + gap * (row.length - 1);
            const rowHeight = best.tallest[index] * best.scale;
            let x = (width - usedWidth) / 2;
            for (const s of row) {
                const w = s.width * best.scale;
                const h = s.height * best.scale;
                cells.push(Qt.rect(x, y + (rowHeight - h) / 2, w, h));
                x += w + gap;
            }
            y += rowHeight + gap;
        });
        return cells;
    }

    Repeater {
        model: ScriptModel {
            values: root.windows
        }

        Item {
            id: tile

            required property var modelData
            required property int index
            readonly property rect cell: root.cells[index] ?? Qt.rect(0, 0, 0, 0)

            x: cell.x
            y: cell.y
            width: cell.width
            height: cell.height

            ScreencopyView {
                anchors.fill: parent
                captureSource: tile.modelData.wayland
                live: true
            }

            Rectangle {
                anchors.fill: parent
                visible: mouse.containsMouse || (root.selectedAddress !== "" && root.selectedAddress === tile.modelData.address)
                color: "transparent"
                border.width: 3
                border.color: root.accent
            }

            Image {
                visible: root.showIcons
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.verticalCenter: parent.bottom
                anchors.verticalCenterOffset: -8
                width: 48
                height: 48
                sourceSize: Qt.size(96, 96)
                source: root.showIcons ? root.windowIcon(tile.modelData) : ""
            }

            MouseArea {
                id: mouse

                anchors.fill: parent
                enabled: root.interactive
                hoverEnabled: root.interactive
                acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                onClicked: event => {
                    if (event.button === Qt.MiddleButton) {
                        HyprlandService.closeWindow(tile.modelData.address);
                        return;
                    }
                    root.picked(tile.modelData.address);
                }
            }
        }
    }
}
