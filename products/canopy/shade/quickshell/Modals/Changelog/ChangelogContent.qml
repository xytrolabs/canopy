pragma ComponentBehavior: Bound

import QtQuick
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import qs.Widgets
import qs.Modules.Settings.Widgets

// The welcome window. Everything on it comes from the release being run: the notes
// this build shipped for itself (release-notes.json), or the published release when
// there is no shipped entry. It used to be a fixed page of features from an older
// release, which is why it could not answer "did the thing I reported get fixed?" -
// the answer has to be the changelog for the version you just installed.
Column {
    id: root

    readonly property string docsUrl: Site.docs
    readonly property var release: ChangelogService.release
    readonly property bool hasRelease: release !== null && release !== undefined
    readonly property bool waiting: ChangelogService.notesLoaded && !hasRelease && ChangelogService.releasePending

    spacing: Theme.spacingL

    function host(url) {
        return String(url || "").replace(/^https?:\/\//, "").replace(/\/$/, "");
    }

    ReleaseHero {
        width: parent.width
    }

    SettingsCard {
        width: parent.width
        visible: root.hasRelease

        SettingsRow {
            paddingV: SettingsMetrics.heroPadding
            body: ReleaseNotesCard {
                width: parent.width
                release: root.release
            }
        }
    }

    // A build with no notes of its own - from git, or older than the notes file -
    // still says what it is, rather than showing an empty window.
    SettingsCard {
        width: parent.width
        visible: !root.hasRelease

        SettingsRow {
            iconName: root.waiting ? "hourglass_empty" : "info"
            title: root.waiting ? I18n.tr("Loading the release notes", "changelog empty state while the notes are read") : I18n.tr("No notes for this build", "changelog empty state title")
            subtitle: root.waiting ? I18n.tr("The update service has not answered yet.", "changelog empty state description") : I18n.tr("Canopy %1 has no published notes. The changelog for every release is on the website.", "changelog empty state description, %1 is a version").arg(ChangelogService.currentVersion || "—")
        }
    }

    SettingsCard {
        width: parent.width

        SettingsLinkRow {
            iconName: "menu_book"
            title: I18n.tr("Documentation")
            subtitle: root.host(root.docsUrl)
            url: root.docsUrl
        }

        SettingsLinkRow {
            iconName: "new_releases"
            title: I18n.tr("Every release")
            subtitle: root.host(Site.site)
            url: Site.site
        }
    }
}
