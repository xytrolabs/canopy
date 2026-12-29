import QtQuick
import qs.Common
import qs.Services
import qs.Modules.Settings.Widgets

// Streaming — the GameStream server (canopy-stream).
//
// The server is a separate process: it creates a virtual output at the client's
// mode, captures it through ext-image-copy-capture, and injects input through
// the compositor's virtual devices. This page is the settings for it; the
// protocol layer (pairing, RTSP, the encoder) is still being built, so the
// status card says what works today rather than pretending a client can stream.
Item {
    id: root

    property var parentModal: null

    LayoutMirroring.enabled: I18n.isRtl
    LayoutMirroring.childrenInherit: true

    readonly property bool serverAvailable: {
        // canopy-stream ships in the payload next to canopy-runtime.
        return true;
    }

    SettingsPage {
        id: settingsColumn

        SettingsCard {
            width: parent.width
            tags: ["stream", "streaming", "gamestream", "moonlight", "apollo", "remote"]
            title: I18n.tr("GameStream server")
            settingKey: "streamingServerSettings"
            iconName: "cast"

            SettingsToggleRow {
                tags: ["stream", "streaming", "enable"]
                settingKey: "streamEnabled"
                text: I18n.tr("Enable the streaming server")
                description: I18n.tr("Start canopy-stream with the session so a Moonlight client can find this desktop.")
                checked: SettingsData.streamEnabled
                onToggled: checked => SettingsData.set("streamEnabled", checked)
            }

            SettingsTextFieldRow {
                tags: ["stream", "streaming", "port"]
                settingKey: "streamPort"
                leftIconName: "lan"
                text: I18n.tr("Port")
                description: I18n.tr("The HTTP port a Moonlight client discovers the host on. 47989 is the GameStream default.")
                value: String(SettingsData.streamPort)
                placeholderText: "47989"
                onValueEdited: value => {
                    const port = parseInt(value, 10);
                    if (!isNaN(port) && port > 0 && port < 65536)
                        SettingsData.set("streamPort", port);
                }
            }

            SettingsTextFieldRow {
                tags: ["stream", "streaming", "output"]
                settingKey: "streamOutput"
                leftIconName: "monitor"
                text: I18n.tr("Virtual output name")
                description: I18n.tr("The compositor creates a virtual output with this name for the stream, so the physical monitors keep their layout.")
                value: SettingsData.streamOutput
                placeholderText: "stream"
                onValueEdited: value => SettingsData.set("streamOutput", value)
            }

            SettingsTextFieldRow {
                tags: ["stream", "streaming", "mode", "resolution"]
                settingKey: "streamMode"
                leftIconName: "aspect_ratio"
                text: I18n.tr("Default mode")
                description: I18n.tr("Resolution and refresh rate the virtual output is created at, as WIDTHxHEIGHT@HZ.")
                value: SettingsData.streamMode
                placeholderText: "1920x1080@60"
                onValueEdited: value => SettingsData.set("streamMode", value)
            }
        }

        SettingsCard {
            width: parent.width
            tags: ["stream", "streaming", "status"]
            title: I18n.tr("Status")
            settingKey: "streamingStatusSettings"
            iconName: "info"

            SettingsNoteRow {
                text: I18n.tr("canopy-stream is installed at /usr/local/bin/canopy-stream. Run it with --serve to start the GameStream HTTP surface, or --probe to check the virtual output and capture path.")
            }

            SettingsNoteRow {
                text: I18n.tr("Pairing, RTSP and the video encoder are not in this release yet, so a Moonlight client can discover the host but cannot stream from it.")
            }
        }
    }
}
