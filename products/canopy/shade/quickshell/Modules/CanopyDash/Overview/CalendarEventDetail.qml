import QtQuick
import qs.Common
import qs.Modules.DDash.Overview as New

New.CalendarEventDetail {
    id: shim
    Component.onCompleted: Deprecation.module(shim, "CalendarEventDetail", "qs.Modules.CanopyDash.Overview", "qs.Modules.DDash.Overview")
}
