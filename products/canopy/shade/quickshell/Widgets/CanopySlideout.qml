import QtQuick
import qs.Common

DSlideout {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopySlideout", "DSlideout", "qs.Widgets")
}
