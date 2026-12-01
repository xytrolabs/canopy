import QtQuick
import qs.Common

DModal {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopyModal", "DModal", "qs.Modals.Common")
}
