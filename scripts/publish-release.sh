#!/bin/sh
# publish-release.sh — put one built release everywhere it is published.
#
#   sh scripts/publish-release.sh --dry-run     # show what would be published
#   sh scripts/publish-release.sh               # tag, push, upload, mirror
#
# A release lives in three places, and they have to agree or the updater tells a
# different story depending on which one it happens to read:
#
#   GitHub Releases   github.com/<owner>/<repo>   canonical; what canopy-update reads
#                                                 first. Also the only place a 109 MB
#                                                 asset can live - git refuses any file
#                                                 over 100 MB, a release asset may be 2 GB.
#   project site      <site>/releases/            mirror; the .run is served from here
#                                                 too, so a GitHub outage is not an
#                                                 outage for the updater.
#   xpkg repository   xpkg.xytro.site             `canopy-update` and package managers.
#
# Steps that were done by hand are why the first 13 releases of this line reached the
# site and the xpkg index but never GitHub: the tag was never pushed, so the public
# release list stopped at 2026.11.22.1 while the updater's GitHub path pointed at a
# release that predated the work. One command, three destinations.
#
# Flags:
#   --version V   publish V instead of the contents of ./VERSION
#   --dry-run     print the commands, change nothing
#   --no-push     tag locally, do not push the tag or the branch
#   --skip-site   GitHub and xpkg only
#   --experimental  publish as a GitHub prerelease and leave the site mirror's
#                 "latest" pointers alone, so canopy-update does not offer it
set -eu

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SITE_DEFAULT="${HOME}/Desktop/XytroLabs/canopy-site"
SITE="${CANOPY_SITE_DIR:-$SITE_DEFAULT}"

say() { printf '%s\n' "$*"; }
die() { printf 'publish-release: %s\n' "$*" >&2; exit 1; }
run() {
    if [ "$DRY_RUN" -eq 1 ]; then
        printf '  would run: %s\n' "$*"
    else
        "$@"
    fi
}

VERSION=""
DRY_RUN=0
PUSH=1
WITH_SITE=1
EXPERIMENTAL=0
while [ $# -gt 0 ]; do
    case "$1" in
        --version) VERSION="$2"; shift 2 ;;
        --dry-run|-n) DRY_RUN=1; shift ;;
        --no-push) PUSH=0; shift ;;
        --skip-site) WITH_SITE=0; shift ;;
        --experimental) EXPERIMENTAL=1; shift ;;
        *) die "unknown argument: $1" ;;
    esac
done

[ -n "$VERSION" ] || VERSION="$(tr -d ' \t\r\n' < "$PROJECT_DIR/VERSION")"
VERSION="${VERSION#v}"
[ -n "$VERSION" ] || die "no version: pass --version or write it to VERSION"
TAG="v$VERSION"

# A -expN version is an experimental build by name. Publishing one without
# --experimental would make it a normal release, which canopy-update offers to
# everyone on the stable channel - the opposite of what the name promises.
case "$VERSION" in
    *-*) [ "$EXPERIMENTAL" -eq 1 ] || die "$VERSION is an experimental version: publish it with --experimental" ;;
esac

RUN="$PROJECT_DIR/dist/canopy-$VERSION.run"
[ -f "$RUN" ] || die "no $RUN - build it with: sh scripts/build-shade.sh"

# The payload's own VERSION, read out of the archive rather than trusted: a stamp that
# disagrees with the filename is how a release ends up installing a different version
# than the one it advertises.
offset="$(grep -abo '__CANOPY_PAYLOAD_BELOW__' "$RUN" | tail -1 | cut -d: -f1)"
[ -n "$offset" ] || die "$RUN has no payload marker"
built="$(tail -c +$((offset + 26)) "$RUN" | tar -xzO ./VERSION 2>/dev/null | tr -d ' \t\r\n' || true)"
[ "$built" = "$VERSION" ] || die "the payload reports '${built:-nothing}', not $VERSION"

# owner/name of the GitHub repository, from origin. `gh` alone is not enough: it
# resolves the fork *parent* here (the project this one forked), and a release created
# there is a release nobody asked for.
REPO="$(git -C "$PROJECT_DIR" remote get-url origin 2>/dev/null \
    | sed -e 's#^git@github.com:##' -e 's#^https://github.com/##' -e 's#\.git$##')"
case "$REPO" in
    */*) ;;
    *) die "cannot read owner/name from the origin remote" ;;
esac
[ "$DRY_RUN" -eq 1 ] || command -v gh >/dev/null 2>&1 || die "gh is required to publish a release"

say ">> $VERSION -> $REPO, ${SITE}, xpkg"

# ── checksum ------------------------------------------------------------------
# The name is part of the contract: canopy-update downloads SHA256SUMS beside the
# payload and refuses the download when the digest does not match.
run sh -c "cd '$PROJECT_DIR/dist' && sha256sum 'canopy-$VERSION.run' > SHA256SUMS"
say "   $(cat "$PROJECT_DIR/dist/SHA256SUMS")"

# ── tag + push ----------------------------------------------------------------
if git -C "$PROJECT_DIR" rev-parse -q --verify "refs/tags/$TAG" >/dev/null 2>&1; then
    say "   tag $TAG already exists"
else
    run git -C "$PROJECT_DIR" tag "$TAG" HEAD
fi
if [ "$PUSH" -eq 1 ]; then
    branch="$(git -C "$PROJECT_DIR" rev-parse --abbrev-ref HEAD)"
    # The branch first: a tag on a commit GitHub has never seen makes a release whose
    # source is not in the repository at all.
    run git -C "$PROJECT_DIR" push origin "$branch"
    run git -C "$PROJECT_DIR" push origin "$TAG"
fi

# ── GitHub release ------------------------------------------------------------
# Attached here, not committed: the .run is 109 MB and git's hard per-file limit is
# 100 MB. A release asset may be 2 GB, and this is what canopy-update fetches.
notes="$PROJECT_DIR/dist/RELEASE_NOTES.md"
if [ ! -f "$notes" ]; then
    say "   no dist/RELEASE_NOTES.md; the release body will be gh's default"
fi
assets="$RUN $PROJECT_DIR/dist/SHA256SUMS"
if [ -n "${XPKG:-}" ] && [ -f "$XPKG" ]; then
    assets="$assets $XPKG"
    say "   attaching $XPKG"
else
    # A previous `build-xpkg.sh` leaves the signed package in one of the repository
    # trees; both are checked, and only a package for this exact version counts.
    xpkg="$(ls -1 /run/media/raf/Z/xytro-repos/*/xpkg/packages/*/canopy-"$VERSION"-*.xpkg 2>/dev/null | head -1 || true)"
    if [ -n "$xpkg" ]; then
        assets="$assets $xpkg"
        say "   attaching $xpkg"
    fi
fi

if [ "$DRY_RUN" -eq 1 ]; then
    say "  would run: gh release create $TAG --repo $REPO --verify-tag --title ... $assets"
else
    if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
        gh release upload "$TAG" --repo "$REPO" --clobber $assets
        if [ "$EXPERIMENTAL" -eq 1 ]; then
            gh release edit "$TAG" --repo "$REPO" --prerelease
        fi
    else
        # An experimental build is a GitHub prerelease: it is published and
        # downloadable, but canopy-update skips it unless asked, so a build that
        # is still being worked on does not replace anyone's desktop.
        _pre=""
        [ "$EXPERIMENTAL" -eq 1 ] && _pre="--prerelease"
        if [ -f "$notes" ]; then
            gh release create "$TAG" --repo "$REPO" --verify-tag $_pre \
                --title "Canopy $VERSION" --notes-file "$notes" $assets
        else
            gh release create "$TAG" --repo "$REPO" --verify-tag $_pre \
                --title "Canopy $VERSION" --generate-notes $assets
        fi
    fi
fi

# ── site mirror ---------------------------------------------------------------
if [ "$WITH_SITE" -eq 1 ] && [ -d "$SITE/releases" ]; then
    run cp "$RUN" "$SITE/releases/"
    if [ "$EXPERIMENTAL" -eq 1 ]; then
        # The installer is mirrored so a direct link works, but the "latest"
        # pointers and the landing page are left alone: those are what
        # canopy-update and the download button read, and an experimental build
        # must not become the default.
        say "   experimental: latest pointers and index.html left at the stable release"
    else
    # Two files claim to be "latest" and both are served, so both are written:
    # README and the download link read <site>/canopy/latest, while canopy-update
    # reads <site>/canopy/releases/latest. Leaving one behind is how the mirror
    # answered 2026.12.34 for a release after 2026.12.35 was published.
    run sh -c "printf '%s\n' '$VERSION' > '$SITE/latest'"
    run sh -c "printf '%s\n' 'canopy-$VERSION.run' > '$SITE/releases/latest'"
    fi
    # Both checksum files, because they are two different files with two different
    # path conventions and only one of them was ever updated:
    #   <site>/SHA256SUMS            entries are "releases/canopy-X.run"
    #   <site>/releases/SHA256SUMS   entries are "canopy-X.run"
    # The second one is what install.sh and canopy-update fetch (REL_BASE is
    # <site>/releases), and it sat at 2026.12.34 for a dozen releases because this
    # script only ever appended to the first. Regenerate it from the installers
    # actually present rather than appending, so a missing file cannot leave a
    # digest for something that is not there.
    run sh -c "cd '$SITE/releases' && sha256sum *.run | sort -k2 > SHA256SUMS.new && mv SHA256SUMS.new SHA256SUMS"
    # Append, then keep one line per file: publishing the same version twice (a rebuild)
    # must not leave the mirror with two digests for one file.
    run sh -c "cd '$SITE' && sha256sum 'releases/canopy-$VERSION.run' >> SHA256SUMS && awk '!seen[\$2]++' SHA256SUMS | sort -k2 > SHA256SUMS.new && mv SHA256SUMS.new SHA256SUMS"
    # The landing page hardcodes the build number in six places (the pill, the
    # download link, the release row, the SHA-256 row, two shell snippets and the
    # footer). Nothing rewrote them, so the page kept offering the previous
    # installer after every release. Rewrite the version and the digest fragments
    # in place; the size is read from the file so it cannot drift either.
    if [ -f "$SITE/index.html" ]; then
        # The year is not fixed: the page said "Build 2026.x.y" for a year and
        # then "Build 2027.1.0", and a pattern anchored on 2026 matched nothing,
        # so the rewrite silently did nothing and the page kept offering the
        # previous installer.
        run sh -c "cd '$SITE' && v='$VERSION' && old=\$(grep -o 'Build [0-9][0-9]*\.[0-9]*\.[0-9]*' index.html | head -1 | sed 's/^Build //') && [ -n \"\$old\" ] && sed -i \"s/\$old/\$v/g\" index.html"
        run sh -c "cd '$SITE' && digest=\$(sha256sum 'releases/canopy-$VERSION.run' | cut -d' ' -f1) && sed -i \"s|<dd class=\\\"mono\\\">[0-9a-f]*…[0-9a-f]*</dd>|<dd class=\\\"mono\\\">\${digest%??????????????????????????}…\${digest#??????????????????????????}</dd>|\" index.html"
        run sh -c "cd '$SITE' && mb=\$(( (\$(stat -c%s 'releases/canopy-$VERSION.run') + 500000) / 1000000 )) && sed -i \"s|canopy-$VERSION.run · [0-9]* MB|canopy-$VERSION.run · \${mb} MB|\" index.html"
    fi
else
    say "   skipping the site mirror"
fi

# ── xpkg ----------------------------------------------------------------------
# The index is re-signed and uploaded by build-xpkg.sh; it is idempotent, and it prunes
# the superseded package from the repository it imports into.
say ""
say "   xpkg:  sh scripts/build-xpkg.sh --payload shade --index --upload"
say "          (the .xpkg is attached to the release above when one is already built)"

say ""
say ">> verify"
say "   gh release view $TAG --repo $REPO"
say "   CANOPY_UPDATE_SOURCE=github sh scripts/canopy-update check"
say "   sh scripts/canopy-update check"
