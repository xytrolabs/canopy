pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Common
import qs.DCommon.Widgets

// The system journal, in the System Monitor window.
//
// journalctl is the only reader: it is what every distribution ships, it needs no
// daemon of ours, and it already knows how to scope to a boot. The lines are read
// once per refresh and filtered in the shell, so typing in the search field does
// not spawn a process per keystroke.
Item {
    id: root

    readonly property var log: Log.scoped("LogsView")

    // "boot" is this boot, "previous" the one before, "all" the whole journal.
    property string scope: "boot"
    property string searchText: ""
    property bool loading: false
    property string error: ""
    property var lines: []
    property var filtered: []
    property bool journalAvailable: true

    function scrollToTop() {
        list.positionViewAtBeginning();
    }

    function refresh() {
        if (logProc.running)
            return;
        loading = true;
        error = "";
        logProc.running = true;
    }

    function setScope(value) {
        if (scope === value)
            return;
        scope = value;
        refresh();
    }

    function _applyFilter() {
        const needle = searchText.trim().toLowerCase();
        if (needle === "") {
            filtered = lines;
            return;
        }
        const out = [];
        for (let i = 0; i < lines.length; i++) {
            if (lines[i].toLowerCase().includes(needle))
                out.push(lines[i]);
        }
        filtered = out;
    }

    onSearchTextChanged: _applyFilter()
    onLinesChanged: _applyFilter()
    onVisibleChanged: {
        if (visible && lines.length === 0 && !loading)
            refresh();
    }

    Component.onCompleted: {
        if (visible)
            refresh();
    }

    readonly property string command: {
        const args = ["journalctl", "--no-pager", "-o", "short-iso", "-n", "400"];
        if (scope === "boot")
            args.push("-b");
        else if (scope === "previous")
            args.push("-b", "-1");
        return args.join(" ");
    }

    Process {
        id: logProc
        command: ["sh", "-c", root.command + " 2>&1"]

        stdout: StdioCollector {
            onStreamFinished: {
                const text = (this.text || "").replace(/\r/g, "");
                const rows = text.split("\n").filter(line => line.trim() !== "");
                // journalctl's own failure text is the first line when it cannot
                // read the journal; showing it as a log line would read as data.
                if (rows.length > 0 && (rows[0].startsWith("No journal files") || rows[0].startsWith("Failed to") || rows[0].startsWith("Hint:"))) {
                    root.error = rows.join("\n");
                    root.lines = [];
                    root.loading = false;
                    return;
                }
                root.lines = rows;
                root.loading = false;
            }
        }

        onExited: exitCode => {
            root.loading = false;
            if (exitCode !== 0 && root.lines.length === 0 && root.error === "")
                root.error = I18n.tr("journalctl exited with %1", "log viewer error, %1 is an exit code").arg(exitCode);
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: Theme.spacingM

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spacingM

            DSearchField {
                id: searchField
                Layout.fillWidth: true
                Layout.maximumWidth: Theme.fontSizeMedium * 30
                placeholderText: I18n.tr("Filter log lines...", "log viewer search placeholder")
                text: root.searchText
                onTextChanged: root.searchText = text
                ignoreUpDownKeys: true
            }

            Repeater {
                model: [
                    {
                        "value": "boot",
                        "label": I18n.tr("This boot", "log viewer scope option")
                    },
                    {
                        "value": "previous",
                        "label": I18n.tr("Previous boot", "log viewer scope option")
                    },
                    {
                        "value": "all",
                        "label": I18n.tr("All", "log viewer scope option")
                    }
                ]

                delegate: DButton {
                    required property var modelData
                    readonly property bool selected: root.scope === modelData.value
                    text: modelData.label
                    variant: selected ? "tonal" : "text"
                    onClicked: root.setScope(modelData.value)
                }
            }

            DIconButton {
                iconName: "refresh"
                tooltipText: I18n.tr("Refresh", "log viewer refresh button")
                enabled: !root.loading
                onClicked: root.refresh()
            }
        }

        StyledText {
            Layout.fillWidth: true
            visible: root.error !== ""
            text: root.error
            color: Theme.error
            font.pixelSize: Theme.fontSizeSmall
            wrapMode: Text.Wrap
        }

        StyledText {
            Layout.fillWidth: true
            visible: root.loading && root.lines.length === 0
            text: I18n.tr("Reading the journal...", "log viewer loading message")
            color: Theme.surfaceVariantText
            font.pixelSize: Theme.fontSizeSmall
        }

        StyledText {
            Layout.fillWidth: true
            visible: !root.loading && root.error === "" && root.filtered.length === 0
            text: root.searchText.trim() === "" ? I18n.tr("The journal is empty", "log viewer empty state") : I18n.tr("No line matches \"%1\"", "log viewer empty search state, %1 is the search text").arg(root.searchText.trim())
            color: Theme.surfaceVariantText
            font.pixelSize: Theme.fontSizeSmall
        }

        ListView {
            id: list
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            model: root.filtered
            spacing: 0
            boundsBehavior: Flickable.StopAtBounds

            ScrollBar.vertical: ScrollBar {
                policy: list.contentHeight > list.height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
            }

            delegate: Item {
                id: row

                required property string modelData
                required property int index

                width: list.width
                height: line.implicitHeight + Theme.spacingXS

                StyledText {
                    id: line
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: row.modelData
                    color: Theme.surfaceText
                    font.family: Theme.monoFontFamily
                    font.pixelSize: Theme.fontSizeSmall
                    wrapMode: Text.WrapAnywhere
                    textFormat: Text.PlainText
                }
            }
        }
    }
}
