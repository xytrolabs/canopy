import QtQuick
import qs.Common

DFocusGrab {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopyFocusGrab", "DFocusGrab", "qs.Widgets")
}
