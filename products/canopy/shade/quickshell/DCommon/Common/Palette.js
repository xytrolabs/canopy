.pragma library
.import "Hct.js" as Hct

// A wallpaper can hand back a palette with no range in it. matugen's tonal-spot
// scheme derives secondary and tertiary from the source hue, and for a saturated
// red the two land on the same colour - so every indicator that leans on
// secondary, tertiary or error draws the same dot. The title bar's three buttons
// are the clearest case: close is error, maximize is secondary, minimize is
// tertiary, and two of them were literally the same value.
//
// These thresholds are what "the same" means here: two roles are distinct when
// they differ in hue or in tone by enough to see side by side. A role that
// collides is moved, never dropped, and the primary the user picked is never
// touched.
//
// The move is a hue rotation, not a tone step: stepping the tone pushes a role
// toward white and it loses the chroma that made it a colour at all. Material's
// own tonal-spot scheme derives tertiary from a +60 degree rotation of the source
// hue, so a collapsed palette falls back to exactly what the scheme would have
// produced had the wallpaper carried more than one hue.
var MIN_HUE_DELTA = 10;
var MIN_TONE_DELTA = 10;
var TERTIARY_SHIFT = 60;
var ERROR_SHIFT = -40;
var MAX_ATTEMPTS = 6;

function hueDelta(a, b) {
    const d = Math.abs(a - b) % 360;
    return d > 180 ? 360 - d : d;
}

function distinct(a, b) {
    return hueDelta(a.hue, b.hue) >= MIN_HUE_DELTA || Math.abs(a.tone - b.tone) >= MIN_TONE_DELTA;
}

function collidesWith(role, taken) {
    return taken.some(other => !distinct(role, other));
}

function rotate(hct, degrees) {
    return {
        "hue": (hct.hue + degrees + 360) % 360,
        "chroma": hct.chroma,
        "tone": hct.tone
    };
}

function toColor(hct) {
    return Hct.fromHct(hct.hue, hct.chroma, hct.tone);
}

// Move a role until it clears everything already taken, by rotating its hue. The
// chroma and tone the scheme chose are kept, so the role stays as saturated as it
// was: a collapsed palette gains a colour instead of losing one.
function separateRole(role, taken, rotation) {
    let candidate = role;
    for (let attempt = 0; attempt < MAX_ATTEMPTS && collidesWith(candidate, taken); attempt++)
        candidate = rotate(candidate, rotation);
    return candidate;
}

// Returns the three roles that can collide, repaired. `primary` is the anchor and
// is never moved: it is the wallpaper's own colour and the one the user picked.
function separate(roles) {
    const primary = Hct.toHct(Qt.color(roles.primary));
    const taken = [primary];

    const secondary = separateRole(Hct.toHct(Qt.color(roles.secondary || roles.primary)), taken, TERTIARY_SHIFT);
    taken.push(secondary);

    const tertiary = separateRole(Hct.toHct(Qt.color(roles.tertiary || roles.secondary || roles.primary)), taken, TERTIARY_SHIFT);
    taken.push(tertiary);

    const error = separateRole(Hct.toHct(Qt.color(roles.error || "#F2B8B5")), taken, ERROR_SHIFT);

    return {
        "secondary": toColor(secondary),
        "tertiary": toColor(tertiary),
        "error": toColor(error)
    };
}
