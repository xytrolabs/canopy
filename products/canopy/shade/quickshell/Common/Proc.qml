pragma Singleton

import Quickshell
import qs.DCommon.Common as DCommon

Singleton {
    readonly property int noTimeout: DCommon.Proc.noTimeout
    readonly property string canopyBin: DCommon.Proc.canopyBin

    function runCommand(id, command, callback, debounceMs, timeoutMs, owner) {
        DCommon.Proc.runCommand(id, command, callback, debounceMs, timeoutMs, owner);
    }

    function release(id) {
        DCommon.Proc.release(id);
    }
}
