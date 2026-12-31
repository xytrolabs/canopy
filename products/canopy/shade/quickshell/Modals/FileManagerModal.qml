import QtQuick
import qs.Common
import qs.DCommon.Common
import qs.DCommon.FileBrowser
import qs.DCommon.Widgets
import qs.Services
import qs.Widgets

// A file manager window: the same browser the pickers use, without a picker's
// job. Double-click opens a folder in place and hands a file to the desktop's
// default application; the context menus rename, trash and copy paths.
//
// It is a floating window rather than a layer surface so it behaves like every
// other application window: it can be moved, maximised, and it appears in the
// taskbar and the window switcher.
DFloatingWindow {
    id: root

    readonly property var log: Log.scoped("FileManager")
    readonly property string bucket: "manager"

    property string viewMode: "list"
    property string sortKey: "name"
    property bool sortDescending: false
    property int gridZoom: FileBrowserMetrics.defaultGridZoom
    property int listZoom: FileBrowserMetrics.defaultListZoom
    property bool showSidebar: true
    property bool showHidden: false
    property bool previewOpen: true
    property real previewWidth: FileBrowserMetrics.previewPaneWidth
    property string _error: ""
    property string _rememberedPath: ""
    property bool _restoring: false

    function show(path) {
        visible = true;
        if (path && path !== "")
            Qt.callLater(() => browser.navigate(path));
    }

    function hide() {
        visible = false;
    }

    function toggle() {
        if (visible)
            hide();
        else
            show();
    }

    objectName: "fileManagerModal"
    title: browser.path !== "" ? FilePaths.baseName(browser.path) || browser.path : I18n.tr("Files")
    minimumSize: Qt.size(Math.min(640, Screen.width), Math.min(420, Screen.height))
    implicitWidth: Math.min(1180, Screen.width)
    implicitHeight: heightWithin(780, 100)
    visible: false

    onClosed: hide()

    onVisibleChanged: {
        if (!visible)
            return;
        _restore();
        Qt.callLater(() => browser.focusBody());
    }

    function _restore() {
        const saved = FileBrowserSettings.load(bucket);
        _restoring = true;
        viewMode = saved.viewMode || "list";
        sortKey = saved.sortKey;
        sortDescending = saved.sortDesc;
        gridZoom = saved.gridZoom;
        listZoom = saved.listZoom;
        showSidebar = saved.showSidebar;
        showHidden = saved.showHidden ?? false;
        _error = "";
        _rememberedPath = "";
        _restoring = false;
        if (browser.path === "")
            browser.navigate(saved.lastPath || browser.homePath);
    }

    function _persist(patch) {
        if (_restoring)
            return;
        FileBrowserSettings.save(bucket, patch);
    }

    function _rememberPath() {
        if (browser.path === "" || browser.path === _rememberedPath)
            return;
        _rememberedPath = browser.path;
        _persist({
            "lastPath": browser.path
        });
    }

    function setViewMode(value) {
        viewMode = value;
        _persist({
            "viewMode": value
        });
    }

    function setSort(key, descending) {
        sortKey = key;
        sortDescending = descending;
        _persist({
            "sortKey": key,
            "sortDesc": descending
        });
    }

    function setZoom(forMode, level) {
        if (forMode === "grid") {
            gridZoom = level;
            _persist({
                "gridZoom": level
            });
            return;
        }
        listZoom = level;
        _persist({
            "listZoom": level
        });
    }

    function setShowSidebar(value) {
        showSidebar = value;
        _persist({
            "showSidebar": value
        });
    }

    function setShowHidden(value) {
        showHidden = value;
        _persist({
            "showHidden": value
        });
    }

    function activate(entry) {
        _error = "";
        if (!entry)
            return;
        if (entry.isDir) {
            browser.navigate(entry.path);
            return;
        }
        SessionService.openPath(entry.path);
    }

    function createFolder(name) {
        const target = FilePaths.join(browser.path, name.trim());
        newFolderDialog.opened = false;
        browser.focusBody();
        FilesService.mkdir(target, result => {
            if (result.error) {
                root._error = FileFormat.operationError(result.code, result.error);
                return;
            }
            browser.navigate(result.path || target);
        });
    }

    function renameItem(target, name) {
        FilesService.rename(target, name, result => {
            if (!result.error)
                return;
            root._error = FileFormat.operationError(result.code, result.error);
        });
    }

    function trashItems(paths) {
        FilesService.trash(paths, result => {
            const failed = result.failed ?? [];
            if (result.error || failed.length > 0)
                root._error = FileFormat.operationError(result.code ?? failed[0]?.code ?? "", result.error ?? failed[0]?.error ?? "");
        });
    }

    Keys.onPressed: event => {
        const control = (event.modifiers & Qt.ControlModifier) !== 0;
        const alt = (event.modifiers & Qt.AltModifier) !== 0;
        switch (event.key) {
        case Qt.Key_Escape:
            hide();
            break;
        case Qt.Key_Return:
        case Qt.Key_Enter:
            {
                if (!browser.body.activeFocus)
                    return;
                const entry = browser.currentEntry;
                if (entry && browser.selection.count === 1 && browser.selection.contains(entry.path))
                    activate(entry);
                break;
            }
        case Qt.Key_L:
            if (!control)
                return;
            browser.editPath();
            break;
        case Qt.Key_H:
            if (!control)
                return;
            setShowHidden(!showHidden);
            break;
        case Qt.Key_Left:
            if (!alt)
                return;
            browser.back();
            break;
        case Qt.Key_Right:
            if (!alt)
                return;
            browser.forward();
            break;
        case Qt.Key_Up:
            if (!alt)
                return;
            browser.up();
            break;
        case Qt.Key_F2:
            {
                const entry = browser.currentEntry;
                if (!entry || FilesService.capabilities.rename !== true)
                    return;
                browser.beginRename(entry.path);
                break;
            }
        case Qt.Key_Delete:
            {
                const entry = browser.currentEntry;
                if (!entry || FilesService.capabilities.trash !== true)
                    return;
                trashItems(browser.selection.contains(entry.path) ? browser.selection.paths.slice() : [entry.path]);
                break;
            }
        default:
            return;
        }
        event.accepted = true;
    }

    Component.onDestruction: _rememberPath()

    Connections {
        target: browser

        function onPathChanged() {
            root._error = "";
            root._rememberPath();
        }
    }

    Column {
        anchors.fill: parent
        spacing: 0

        DWindowHeader {
            id: titleBar

            width: parent.width
            controls: windowControls
            title: root.title
            onCloseRequested: root.hide()
        }

        Item {
            width: parent.width
            height: parent.height - titleBar.height

            FileBrowserView {
                id: browser

                anchors.fill: parent
                anchors.margins: FileBrowserMetrics.contentMargin
                backend: FilesService
                showSidebar: root.showSidebar
                sidebarBreakpoint: Style.smallBreakpoint + FileBrowserMetrics.sidebarWidth
                showHidden: root.showHidden
                sortKey: root.sortKey
                sortDescending: root.sortDescending
                viewMode: root.viewMode
                gridZoom: root.gridZoom
                listZoom: root.listZoom
                listColumns: ["size", "modified"]
                multiSelect: true
                dragEnabled: true
                dropEnabled: false
                previewDrawer: true
                previewOpen: root.previewOpen
                previewWidth: root.previewWidth
                paneColor: Style.isFloatingWindow(root) ? Style.floatingWindowNestedSurface : Style.nestedSurface
                chipColor: Style.chipSurfaceNested
                onActivateRequested: entry => root.activate(entry)
                onFocusRequested: browser.focusBody()
                onSortRequested: key => root.setSort(key, key === root.sortKey ? !root.sortDescending : false)
                onZoomRequested: (forMode, level) => root.setZoom(forMode, level)
                onRenameRequested: (target, name) => root.renameItem(target, name)
                onPreviewToggleRequested: root.previewOpen = !root.previewOpen
                onPreviewResized: width => root.previewWidth = width
                onItemMenuRequested: (index, pointX, pointY) => {
                    const entry = browser.body.entryAt(index);
                    if (!entry)
                        return;
                    itemMenu.entry = entry;
                    itemMenu.openAt(pointX, pointY);
                }
                onBackgroundMenuRequested: (pointX, pointY) => backgroundMenu.openAt(pointX, pointY)

                ToolbarButton {
                    iconName: "menu"
                    tooltipText: I18n.tr("Quick Access", "file browser sidebar section header")
                    onClicked: root.setShowSidebar(!root.showSidebar)
                }

                ToolbarButton {
                    visible: FilesService.capabilities.mkdir === true
                    iconName: "create_new_folder"
                    tooltipText: I18n.tr("New folder", "file browser toolbar button creating a folder")
                    onClicked: newFolderDialog.show()
                }

                ToolbarButton {
                    checkable: true
                    checked: root.showHidden
                    iconName: root.showHidden ? "visibility" : "visibility_off"
                    tooltipText: I18n.tr("Show hidden files", "file browser toolbar toggle")
                    onClicked: root.setShowHidden(!root.showHidden)
                }

                ToolbarButton {
                    iconName: root.viewMode === "grid" ? "view_list" : "grid_view"
                    tooltipText: root.viewMode === "grid" ? I18n.tr("List view", "file browser toolbar button switching to the list") : I18n.tr("Grid view", "file browser toolbar button switching to the grid")
                    onClicked: root.setViewMode(root.viewMode === "grid" ? "list" : "grid")
                }

                FileSortButton {
                    sortKey: root.sortKey
                    descending: root.sortDescending
                    onSortKeySelected: key => root.setSort(key, root.sortDescending)
                    onDirectionToggled: root.setSort(root.sortKey, !root.sortDescending)
                }
            }

            StyledText {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: FileBrowserMetrics.contentMargin
                visible: root._error !== ""
                text: root._error
                color: Style.error
                font.pixelSize: Style.fontSizeSmall
                elide: Text.ElideRight
            }
        }
    }

    component ToolbarButton: DIconButton {
        width: FileBrowserMetrics.controlSize
        buttonSize: FileBrowserMetrics.controlSize
        iconSize: Style.iconSizeMedium
        variant: "tonal"
        containerColor: checked ? Style.primary : Style.chipSurface
        contentColor: checked ? Style.onPrimary : Style.surfaceText
    }

    FileMenu {
        id: itemMenu

        property var entry: null

        anchorItem: root

        FileMenuItem {
            visible: itemMenu.entry?.isDir === true
            iconName: "folder_open"
            text: I18n.tr("Open", "file browser open button")
            onClicked: {
                itemMenu.close();
                browser.navigate(itemMenu.entry.path);
            }
        }

        FileMenuItem {
            visible: itemMenu.entry?.isDir !== true
            iconName: "open_in_new"
            text: I18n.tr("Open", "file browser open button")
            onClicked: {
                itemMenu.close();
                SessionService.openPath(itemMenu.entry.path);
            }
        }

        FileMenuItem {
            visible: FilesService.capabilities.rename === true
            iconName: "edit"
            text: I18n.tr("Rename", "file browser item context menu action")
            onClicked: {
                itemMenu.close();
                browser.beginRename(itemMenu.entry.path);
            }
        }

        FileMenuItem {
            visible: FilesService.capabilities.trash === true
            iconName: "delete"
            text: I18n.tr("Move to Trash", "file browser item context menu action")
            onClicked: {
                itemMenu.close();
                const target = itemMenu.entry.path;
                root.trashItems(browser.selection.contains(target) ? browser.selection.paths.slice() : [target]);
            }
        }

        FileMenuItem {
            iconName: "content_copy"
            text: I18n.tr("Copy path", "file browser item context menu action")
            onClicked: {
                itemMenu.close();
                Paths.copyPathToClipboard(itemMenu.entry.path);
            }
        }
    }

    FileMenu {
        id: backgroundMenu

        anchorItem: root

        FileMenuItem {
            visible: FilesService.capabilities.mkdir === true
            iconName: "create_new_folder"
            text: I18n.tr("New folder", "file browser toolbar button creating a folder")
            onClicked: {
                backgroundMenu.close();
                newFolderDialog.show();
            }
        }

        FileMenuItem {
            iconName: "content_copy"
            text: I18n.tr("Copy path", "file browser item context menu action")
            onClicked: {
                backgroundMenu.close();
                Paths.copyPathToClipboard(browser.path);
            }
        }
    }

    DDialog {
        id: newFolderDialog

        function show() {
            folderName.text = "";
            opened = true;
            folderName.forceActiveFocus();
        }

        anchors.fill: parent
        embedded: false
        opened: false
        title: I18n.tr("New folder", "file browser toolbar button creating a folder")
        acceptEnabled: FileFormat.validName(folderName.text)
        onAccepted: root.createFolder(folderName.text)
        onRejected: {
            opened = false;
            browser.focusBody();
        }

        DTextField {
            id: folderName

            width: parent.width
            outlined: true
            labelText: I18n.tr("Folder name", "label of the name field in the new folder dialog")
            onAccepted: {
                if (newFolderDialog.acceptEnabled)
                    root.createFolder(text);
            }
        }

        actions: [
            DButton {
                text: I18n.tr("Cancel", "file browser overwrite dialog cancel button")
                variant: "text"
                onClicked: newFolderDialog.rejected()
            },
            DButton {
                enabled: newFolderDialog.acceptEnabled
                text: I18n.tr("Create", "confirm button of the new folder dialog")
                onClicked: newFolderDialog.accepted()
            }
        ]
    }

    FloatingWindowControls {
        id: windowControls
        targetWindow: root
    }
}
