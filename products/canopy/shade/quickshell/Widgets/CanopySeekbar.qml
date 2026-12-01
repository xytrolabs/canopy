import QtQuick
import qs.Common

DSeekbar {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopySeekbar", "DSeekbar", "qs.Widgets")
}
