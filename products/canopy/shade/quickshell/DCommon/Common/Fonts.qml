pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell

Singleton {
    // Canopy's own typefaces, loaded from the shell's own asset tree.
    //
    // These were shipped in the repository's assets/fonts/ and installed system
    // wide, but the shell never loaded them: it asked for Google Sans Flex, Fira
    // Code and DM Serif Display, which are DMS's fonts. So the desktop looked
    // like DMS even on a machine where the Canopy fonts were installed, because
    // the shell's own text never used them.
    //
    // Three roles, three faces:
    //   sans     Inter          body text, labels, menus
    //   display  Space Grotesk  headings, the clock, the launcher title
    //   mono     JetBrains Mono numerals, timers, percentages, code
    //
    // Space Grotesk is a display face: its tight apertures and wide caps are
    // designed for short strings at size. Using it for body text - which is what
    // this file did before - makes every menu label look cramped.
    readonly property string sans: interFont.name || "Inter"
    readonly property string mono: jetBrainsMonoFont.name || "JetBrains Mono"
    readonly property string icons: materialSymbolsFont.name || "Material Symbols Rounded"
    readonly property string nerd: firaCodeFont.name || "FiraCode Nerd Font"
    readonly property string display: spaceGroteskFont.name || "Space Grotesk"
    readonly property string notable: notableFont.name || "Notable"
    readonly property string gochiHand: gochiHandFont.name || "Gochi Hand"
    readonly property var bundledFamilies: [display, notable, gochiHand]
    readonly property string system: Qt.application.font.family
    readonly property string systemMono: "monospace"

    function widestDigit(font) {
        metrics.font = font;
        let widest = "0";
        let widestAdvance = 0;
        for (const digit of "0123456789") {
            const advance = metrics.advanceWidth(digit);
            if (advance <= widestAdvance)
                continue;
            widestAdvance = advance;
            widest = digit;
        }
        return widest;
    }

    // QTextLayout adds the last glyph's ink overhang past its cached integer advance (qtextlayout.cpp negativeRightBearing)
    function textWidth(font, text) {
        if (text === "")
            return 0;
        metrics.font = font;
        const last = text.slice(-1);
        const trailing = /\d/.test(last) ? "0123456789" : last;
        let overhang = 0;
        for (const glyph of trailing) {
            const box = metrics.boundingRect(glyph);
            overhang = Math.max(overhang, box.x + box.width - Math.round(metrics.advanceWidth(glyph)));
        }
        return metrics.advanceWidth(text) + overhang;
    }

    function selectableFamilies(defaultFamily) {
        const bundled = bundledFamilies.filter(f => f !== defaultFamily);
        const installed = Qt.fontFamilies().filter(f => !f.startsWith(".") && f !== defaultFamily && !bundled.includes(f));
        installed.sort();
        return bundled.concat(installed);
    }

    FontMetrics {
        id: metrics
    }

    // Inter is the body face. The three weights the shell uses are loaded
    // explicitly: Qt picks the nearest loaded weight, and loading only Regular
    // makes every bold label render as synthesised (smeared) bold.
    FontLoader {
        id: interFont
        source: Qt.resolvedUrl("../assets/fonts/canopy/Inter-Regular.ttf")
    }

    Instantiator {
        model: ["Medium", "SemiBold"]
        delegate: FontLoader {
            required property string modelData
            source: Qt.resolvedUrl(`../assets/fonts/canopy/Inter-${modelData}.ttf`)
        }
    }

    FontLoader {
        id: spaceGroteskFont
        source: Qt.resolvedUrl("../assets/fonts/canopy/SpaceGrotesk-Regular.ttf")
    }

    Instantiator {
        model: ["Medium", "SemiBold", "Bold"]
        delegate: FontLoader {
            required property string modelData
            source: Qt.resolvedUrl(`../assets/fonts/canopy/SpaceGrotesk-${modelData}.ttf`)
        }
    }

    FontLoader {
        id: jetBrainsMonoFont
        source: Qt.resolvedUrl("../assets/fonts/canopy/JetBrainsMono-Regular.ttf")
    }

    FontLoader {
        id: jetBrainsMonoMediumFont
        source: Qt.resolvedUrl("../assets/fonts/canopy/JetBrainsMono-Medium.ttf")
    }

    FontLoader {
        id: firaCodeFont
        source: Qt.resolvedUrl("../assets/fonts/nerd-fonts/FiraCodeNerdFont-Regular.ttf")
    }

    FontLoader {
        id: notableFont
        source: Qt.resolvedUrl("../assets/fonts/notable/Notable-Regular.ttf")
    }

    FontLoader {
        id: gochiHandFont
        source: Qt.resolvedUrl("../assets/fonts/gochi-hand/GochiHand-Regular.ttf")
    }

    FontLoader {
        id: materialSymbolsFont
        source: Qt.resolvedUrl("../assets/fonts/material-design-icons/variablefont/MaterialSymbolsRounded[FILL,GRAD,opsz,wght].ttf")
    }
}
