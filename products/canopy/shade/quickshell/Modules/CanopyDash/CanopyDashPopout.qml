import QtQuick
import qs.Common
import qs.Modules.DDash as New

New.DDashPopout {
    id: shim
    Component.onCompleted: Deprecation.type(shim, "CanopyDashPopout", "DDashPopout", "qs.Modules.DDash")
}
