import QtQuick
import qs.Common

DOSD {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopyOSD", "DOSD", "qs.Widgets")
}
