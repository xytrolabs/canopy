import QtQuick
import qs.Common
import qs.DCommon.Widgets as DCommon

DCommon.DNumberStepper {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopyNumberStepper", "DNumberStepper", "qs.DCommon.Widgets")
}
