import QtQuick
import Quickshell
import Quickshell.Wayland

PanelWindow {
    color: Qt.rgba(0, 0, 0, 0.7)
    mask: Region {}

    WlrLayershell.namespace: "dms:dim"
    WlrLayershell.layer: WlrLayershell.Overlay
    WlrLayershell.exclusiveZone: -1
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    anchors {
        left: true
        right: true
        top: true
        bottom: true
    }
}
