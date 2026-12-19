pragma Singleton
pragma ComponentBehavior: Bound

import QtCore
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services

// Welcome page, once per release.
//
// It has to fire on every update, or the window is a thing that happened once and
// never again: the marker used to be keyed on the release *line* (2026.12), so only
// the first update of a month ever showed it and every later release landed
// silently. The marker is per version now, so installing an update always produces
// exactly one welcome window for that version.
//
// Its contents come from release-notes.json, shipped beside this tree and written
// per release, with the published feed as a supplement. Reading it from disk means
// the window still says something specific when the update service is unavailable
// or the machine is offline - the case where "did my problem get fixed?" matters
// most.
Singleton {
    id: root

    // The full version the shell is running, without a leading v: 2026.12.19.
    readonly property string currentVersion: ShellVersionService.semverVersion.replace(/^v/, "").split("+")[0]
    // Just the release line, for headings that group point releases.
    readonly property string currentLine: {
        const m = currentVersion.match(/^\d+\.\d+/);
        return m ? m[0] : "";
    }
    readonly property bool changelogEnabled: true
    // A dotfile in the config dir, not session.json: the Nix home module can make session.json read-only
    readonly property string markerPath: currentVersion !== "" ? Paths.strip(StandardPaths.writableLocation(StandardPaths.ConfigLocation)) + "/canopy/.changelog-" + currentVersion : ""
    property bool markerChecked: false
    property bool markerSeen: false
    // The marker path is empty until the version probe answers, and a probe against
    // an empty path fails as "not found" - which read as "this version was never
    // seen" and opened the window on every start. Waiting for the version is what
    // makes the per-version marker mean anything.
    readonly property bool ready: FirstLaunchService.checkComplete && markerChecked && currentVersion !== ""

    property bool changelogDismissed: false
    // What the window shows: the shipped notes for this version, or the published
    // release when the feed has one and the shipped file does not.
    property var release: null
    property bool releasePending: false

    readonly property bool shouldShowChangelog: ready && changelogEnabled && !changelogDismissed && !FirstLaunchService.isFirstLaunch && !markerSeen

    signal changelogRequested
    signal changelogCompleted

    onReadyChanged: {
        if (ready && FirstLaunchService.isFirstLaunch)
            markSeen();
    }

    // The notes that shipped with this build. Loaded once; `notesLoaded` lets the
    // window wait for them instead of flashing an empty page.
    property var notes: []
    property bool notesLoaded: false
    readonly property string notesPath: Quickshell.shellDir + "/release-notes.json"

    function findNotes(version) {
        if (!version)
            return null;
        for (let i = 0; i < root.notes.length; i++) {
            if (root.notes[i]?.version === version)
                return root.notes[i];
        }
        return null;
    }

    // The notes for the running version, as a release object the notes card
    // understands. Null when this build did not ship an entry for itself.
    readonly property var localRelease: findNotes(currentVersion)

    FileView {
        id: notesFile
        path: root.notesPath
        printErrors: false
        watchChanges: false
        onLoaded: {
            try {
                const parsed = JSON.parse(text());
                root.notes = Array.isArray(parsed) ? parsed : [];
            } catch (e) {
                root.notes = [];
            }
            root.notesLoaded = true;
            root.adoptLocalRelease();
        }
        onLoadFailed: {
            root.notes = [];
            root.notesLoaded = true;
        }
    }

    // The shipped entry wins over the feed: it is written for exactly this build and
    // does not depend on the update service having a release published yet.
    function adoptLocalRelease() {
        if (root.changelogDismissed)
            return;
        if (root.localRelease !== null) {
            root.releasePending = false;
            root.release = root.localRelease;
            return;
        }
        root.loadRelease();
    }

    onShouldShowChangelogChanged: {
        if (!shouldShowChangelog)
            return;
        changelogRequested();
        if (root.release === null)
            adoptLocalRelease();
    }

    // The published release feed, used when this build has no shipped entry (a build
    // from git, or a version the notes file predates). Never blocks the window: the
    // daemon may not be up yet.
    function loadRelease() {
        if (!SystemUpdateService.sysupdateAvailable) {
            releasePending = true;
            return;
        }
        releasePending = false;
        CanopyService.sysupdateReleases(false, resp => {
            if (root.changelogDismissed || root.localRelease !== null)
                return;
            const list = resp?.result?.releases ?? [];
            root.release = list.find(r => r.version === root.currentVersion || (root.currentVersion !== "" && (r.version || "").startsWith(root.currentVersion + "."))) ?? null;
        });
    }

    readonly property bool sysupdateAvailable: SystemUpdateService.sysupdateAvailable
    onSysupdateAvailableChanged: {
        if (sysupdateAvailable && releasePending)
            loadRelease();
    }

    function dismissChangelog() {
        changelogDismissed = true;
        release = null;
        releasePending = false;
        markSeen();
        changelogCompleted();
    }

    // Open the notes for this version on demand, even after they were dismissed.
    // The window still only counts as "seen" when it is dismissed again, so asking
    // for it does not change whether the next start shows it.
    function showChangelog() {
        changelogDismissed = false;
        if (release === null)
            adoptLocalRelease();
        changelogRequested();
    }

    function markSeen() {
        if (markerSeen)
            return;
        markerSeen = true;
        marker.setText(currentVersion + "\n");
    }

    FileView {
        id: marker
        path: root.markerPath
        printErrors: false
        // The path is blank until the version probe answers; a check against a blank
        // path is not an answer, so re-check once it names a file.
        onPathChanged: {
            if (root.markerPath === "")
                return;
            root.markerChecked = false;
        }
        onLoaded: {
            if (root.markerPath === "")
                return;
            root.markerSeen = true;
            root.markerChecked = true;
        }
        onLoadFailed: error => {
            if (root.markerPath === "")
                return;
            root.markerSeen = error !== FileViewError.FileNotFound;
            root.markerChecked = true;
        }
    }
}
