import QtQuick
import qs.Common
import qs.Modules.DDash.Overview as New

New.MediaOverviewCard {
    id: shim
    Component.onCompleted: Deprecation.module(shim, "MediaOverviewCard", "qs.Modules.CanopyDash.Overview", "qs.Modules.DDash.Overview")
}
