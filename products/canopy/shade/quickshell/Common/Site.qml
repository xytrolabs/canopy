pragma Singleton

import Quickshell

Singleton {
    readonly property string domain: "duxlabs.dev"
    // This project's own pages. The interface was rebranded but every link kept
    // pointing at the upstream project's site, which has no Canopy pages: the
    // greeter's "Configure Keybinds" button opened a 404 on its first click. Any
    // link the shell offers has to resolve to something that exists.
    readonly property string repo: "https://github.com/xytrolabs/canopy"
    readonly property string site: "https://xytro.site/canopy"
    readonly property string web: "https://" + domain
    // Documentation is Canopy's own page on the Xytro site. Every link the desktop
    // offers has to resolve to something that exists, and none of them name anyone
    // else's product.
    readonly property string docs: site + "/docs"
    readonly property string api: "https://api.duxlabs.dev"
    // The registry this desktop actually ships and reads. The About page used to send
    // people to the upstream project's plugin site, which is not where Canopy's plugins
    // come from - the browser reads the registry in this repository (a snapshot of it
    // rides along in the payload). Nothing in the shell fetches a plugin list from here,
    // so this is a link, not a dependency.
    readonly property string plugins: repo + "/tree/main/products/canopy/plugins-registry"
    readonly property string wallpaperCreator: "https://wallpaper." + domain
}
