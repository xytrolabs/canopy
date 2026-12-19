import QtQuick
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import qs.Widgets
import qs.Modules.Settings.Widgets

Item {
    id: root

    Ref {
        service: SystemUpdateService
        modules: ["releases"]
    }

    // The notes this build ships, which is what a Canopy release is. The published
    // feed is the *update service's* release history - it describes the upstream shell
    // this one forked, not Canopy - so it is only ever a fallback for a build that
    // shipped no notes of its own. It used to be consulted first, and then the settings
    // page for a Canopy release described somebody else's release.
    readonly property var localNotes: ChangelogService.notes ?? []
    readonly property bool haveLocalNotes: localNotes.length > 0
    readonly property var feedReleases: SystemUpdateService.releases?.releases ?? []
    readonly property var releases: haveLocalNotes ? localNotes : (ChangelogService.notesLoaded ? feedReleases : [])
    readonly property bool usingFeed: !haveLocalNotes && feedReleases.length > 0
    // The version somebody is running is the one they want to read about, not whatever
    // the newest entry happens to be.
    readonly property int runningIndex: {
        const version = ChangelogService.currentVersion;
        if (!version)
            return 0;
        const index = releases.findIndex(r => r?.version === version);
        return index >= 0 ? index : 0;
    }
    property int selectedIndex: runningIndex
    onRunningIndexChanged: selectedIndex = runningIndex
    readonly property var feedRelease: releases.length > selectedIndex ? releases[selectedIndex] : null
    readonly property var selectedRelease: feedRelease ?? ChangelogService.localRelease
    readonly property bool noNotes: ChangelogService.notesLoaded && releases.length === 0 && selectedRelease === null

    SettingsPage {
        SettingsCard {
            width: parent.width
            settingKey: "softwareUpdatesChangelog"
            tags: ["changelog", "release", "notes", "highlights"]

            // Reachable with an empty feed via search or `settings openWith`.
            SettingsRow {
                visible: root.noNotes
                iconName: "cloud_off"
                title: I18n.tr("Release notes are unavailable", "empty state title when no release notes are loaded")
                subtitle: I18n.tr("Release notes are also published with every release.", "release notes empty state description")

                DButton {
                    anchors.verticalCenter: parent.verticalCenter
                    text: I18n.tr("Retry")
                    iconName: "refresh"
                    busy: SystemUpdateService.isChecking
                    enabled: !SystemUpdateService.isChecking
                    backgroundColor: SettingsMetrics.controlSurface
                    textColor: Theme.surfaceText
                    onClicked: SystemUpdateService.loadReleases(true)
                }

                DButton {
                    anchors.verticalCenter: parent.verticalCenter
                    text: I18n.tr("View on GitHub", "link to the release on GitHub")
                    iconName: "open_in_new"
                    backgroundColor: SettingsMetrics.controlSurface
                    textColor: Theme.surfaceText
                    onClicked: Qt.openUrlExternally("https://github.com/xytrolabs/canopy/releases")
                }
            }

            SettingsRow {
                visible: root.releases.length > 1
                body: DFilterChips {
                    width: parent.width
                    model: root.releases.map(r => "v" + r.version)
                    currentIndex: root.selectedIndex
                    showCheck: false
                    showCounts: false
                    onSelectionChanged: index => root.selectedIndex = index
                }
            }

            SettingsRow {
                visible: root.feedRelease !== null
                paddingV: SettingsMetrics.heroPadding
                body: ReleaseNotesCard {
                    width: parent.width
                    release: root.feedRelease
                }
            }

            // Says where the text came from, so a build without notes of its own does
            // not read as if Canopy shipped somebody else's changelog.
            SettingsRow {
                visible: root.usingFeed
                iconName: "info"
                title: I18n.tr("Published by the update service", "changelog source note while the shipped notes are missing")
                subtitle: I18n.tr("This build shipped no notes for its own version, so these come from the release feed.", "changelog source note description")
            }

            // Nothing loaded from the feed, but this build does carry notes for the
            // version it is running: show them rather than hiding the card.
            SettingsRow {
                visible: root.feedRelease === null && root.selectedRelease !== null
                paddingV: SettingsMetrics.heroPadding
                body: ReleaseNotesCard {
                    width: parent.width
                    release: root.selectedRelease
                }
            }
        }
    }
}
