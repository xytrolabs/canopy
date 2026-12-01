import QtQuick
import qs.Common

DFloatingWindow {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopyFloatingWindow", "DFloatingWindow", "qs.Widgets")
}
