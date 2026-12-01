import QtQuick
import qs.Common

DBackdrop {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopyBackdrop", "DBackdrop", "qs.Widgets")
}
