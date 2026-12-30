#!/bin/sh
# canopy-announce — post a release to the project's Discord channel.
#
#   sh scripts/canopy-announce.sh                 # announce ./VERSION
#   sh scripts/canopy-announce.sh --version V
#   sh scripts/canopy-announce.sh --dry-run       # print the payload, post nothing
#
# The webhook URL is a credential: anyone who has it can post to the channel. It is
# therefore never kept in the repository, and never in the shell's config directory
# either - `canopy backup create` archives all of ~/.config/canopy, so a secret kept
# there travels into every backup the user takes. It lives in the state directory,
# which is not backed up and not synced. It comes from, in order:
#
#   1. CANOPY_DISCORD_WEBHOOK
#   2. $XDG_STATE_HOME/canopy/discord-webhook   (or ~/.local/state/canopy/discord-webhook)
#   3. $XDG_CONFIG_HOME/canopy/discord-webhook  (the old location, read only)
#
# That file is written 0600 and is covered by .gitignore. `--set-webhook <url>` stores
# it there so the URL never has to be typed into a shell history or a commit.
set -eu

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/canopy"
SECRET_FILE="$STATE_DIR/discord-webhook"
LEGACY_SECRET_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/canopy/discord-webhook"

say() { printf '%s\n' "$*"; }
die() { printf 'canopy-announce: %s\n' "$*" >&2; exit 1; }

VERSION=""
DRY_RUN=0
while [ $# -gt 0 ]; do
    case "$1" in
        --version) VERSION="$2"; shift 2 ;;
        --dry-run|-n) DRY_RUN=1; shift ;;
        --set-webhook)
            [ -n "${2:-}" ] || die "--set-webhook needs a URL"
            mkdir -p "$STATE_DIR"
            umask 077
            printf '%s\n' "$2" > "$SECRET_FILE"
            chmod 600 "$SECRET_FILE"
            # A copy left in the config directory by an older release would keep
            # travelling into backups, so remove it once the new one is written.
            if [ -f "$LEGACY_SECRET_FILE" ]; then
                rm -f "$LEGACY_SECRET_FILE"
                say "removed the old copy at $LEGACY_SECRET_FILE"
            fi
            say "stored the webhook at $SECRET_FILE (0600)"
            exit 0 ;;
        *) die "unknown argument: $1" ;;
    esac
done

webhook() {
    if [ -n "${CANOPY_DISCORD_WEBHOOK:-}" ]; then
        printf '%s\n' "$CANOPY_DISCORD_WEBHOOK"
        return 0
    fi
    if [ -f "$SECRET_FILE" ]; then
        tr -d ' \t\r\n' < "$SECRET_FILE"
        return 0
    fi
    # The old location, read but never written: a machine that stored the webhook
    # before it moved keeps working, and the next --set-webhook migrates it.
    if [ -f "$LEGACY_SECRET_FILE" ]; then
        tr -d ' \t\r\n' < "$LEGACY_SECRET_FILE"
        return 0
    fi
    return 1
}

[ -n "$VERSION" ] || VERSION="$(tr -d ' \t\r\n' < "$PROJECT_DIR/VERSION")"
VERSION="${VERSION#v}"
[ -n "$VERSION" ] || die "no version: pass --version or write it to VERSION"

# The notes this build ships, so the announcement says what the release says.
NOTES="$PROJECT_DIR/products/canopy/shade/quickshell/release-notes.json"
[ -f "$NOTES" ] || die "no $NOTES"

# Build the message. python3 is what the release tooling already uses; the JSON has to
# be escaped properly or Discord rejects the whole post.
payload="$(python3 - "$NOTES" "$VERSION" <<'PY'
import json, sys

notes_path, version = sys.argv[1], sys.argv[2]
entries = json.load(open(notes_path, encoding="utf-8"))
entry = next((e for e in entries if e.get("version") == version), None)
# An experimental build is named <core>-expN. Its notes may be filed under the
# core version, so fall back to that rather than announcing an empty message.
core = version.split("-", 1)[0]
if entry is None and core != version:
    entry = next((e for e in entries if e.get("version") == core), None)
if entry is None:
    entry = {"version": version, "summary": "", "highlights": [], "codename": ""}

experimental = "-" in version

title = "Canopy %s" % version
if entry.get("codename"):
    title += ' "%s"' % entry["codename"]
if experimental:
    title += " (experimental)"

lines = [entry.get("summary", "").strip(), ""]
for h in entry.get("highlights", []):
    lines.append("- " + h.strip())
lines.append("")
lines.append("Release: https://github.com/xytrolabs/canopy/releases/tag/v%s" % version)
if experimental:
    # An experimental build is a GitHub prerelease: canopy-update skips it unless
    # the experimental channel is on, so saying "canopy-update apply" alone would
    # send people to the stable release instead.
    lines.append("Experimental build: turn on Settings -> Software updates -> Experimental builds, then `canopy-update apply`, or run the `.run` on the release page.")
else:
    lines.append("Install or upgrade: `canopy-update apply`, or the `.run` on the release page.")
body = "\n".join(l for l in lines if l is not None).strip()

# Discord caps a message at 2000 characters; trim the highlights rather than let it
# 400 on us. The release page has the full text.
def compose(text):
    return json.dumps({
        "username": "Canopy",
        "content": text,
    })

text = "**%s**\n\n%s" % (title, body)
if len(text) > 1900:
    cut = text[:1880].rsplit("\n", 1)[0]
    text = cut + "\n\n… full notes on the release page."
sys.stdout.write(compose(text))
PY
)"

[ -n "$payload" ] || die "could not compose the announcement"

if [ "$DRY_RUN" -eq 1 ]; then
    say "$payload"
    exit 0
fi

url="$(webhook)" || die "no webhook: set CANOPY_DISCORD_WEBHOOK or run --set-webhook <url>"

command -v curl >/dev/null 2>&1 || die "curl is required"

# 204 means accepted. Anything else carries a JSON body with the reason, which is worth
# printing - a wrong webhook URL, a rate limit, or a message Discord refused.
code="$(
    printf '%s' "$payload" \
        | curl -sS -o /tmp/canopy-announce.$$ -w '%{http_code}' \
            -H 'Content-Type: application/json' -X POST "$url" --data-binary @- \
    || echo 000
)"
case "$code" in
    200|204)
        say "posted Canopy $VERSION to Discord"
        rm -f "/tmp/canopy-announce.$$"
        ;;
    *)
        say "Discord answered $code:" >&2
        cat "/tmp/canopy-announce.$$" >&2 2>/dev/null || true
        rm -f "/tmp/canopy-announce.$$"
        exit 1
        ;;
esac
