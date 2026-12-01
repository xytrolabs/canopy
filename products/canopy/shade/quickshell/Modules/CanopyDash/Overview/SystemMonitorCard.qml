import QtQuick
import qs.Common
import qs.Modules.DDash.Overview as New

New.SystemMonitorCard {
    id: shim
    Component.onCompleted: Deprecation.module(shim, "SystemMonitorCard", "qs.Modules.CanopyDash.Overview", "qs.Modules.DDash.Overview")
}
