#pragma once

#include "config/config.h"

#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <wayland-server-core.h>
#include <xkbcommon/xkbcommon.h>

struct wlr_input_device;
struct wlr_input_method_keyboard_grab_v2;
struct wlr_keyboard;
struct wlr_keyboard_key_event;

namespace mahogany {

  class Server;

  class Keyboard {
  public:
    Keyboard(Server& server, wlr_input_device* device);
    ~Keyboard();

    Keyboard(const Keyboard&) = delete;
    Keyboard& operator=(const Keyboard&) = delete;

    wlr_keyboard* wlr() const { return m_keyboard; }
    // Virtual keyboards own their keymap and groups; compositor configuration
    // and layout synchronization must not replace or rotate them.
    bool virtualDevice() const { return m_virtual; }
    void applyConfig();
    // Lock the next XKB group, wrapping at the end. False when this physical
    // keyboard has fewer than two layouts.
    bool cycleLayout();
    // Adopt the source keyboard's effective layout when this keymap contains
    // the same named layout, without selecting this keyboard on the seat.
    void syncLayoutFrom(const Keyboard& source);
    // Select a named layout on this physical keyboard without making it the
    // seat's active input device. False when the keymap lacks that layout.
    bool setLayoutByName(std::string_view name);
    // Keycodes whose press a compositor bind consumed, so neither half of the
    // event reaches clients. A focus enter must exclude them: the client never
    // saw the press and will never see the release.
    const std::unordered_set<uint32_t>& consumedKeycodes() const { return m_consumedKeycodes; }
    // Modifiers a sticky-keys tap is holding for the next key. Folded into the
    // seat-wide mask so a chord typed one key at a time still matches a bind.
    uint32_t stickyLatched() const { return m_stickyLatched; }
    // Forget consumed keys whose release will never arrive, for example after a
    // VT switch. Otherwise the stale entry swallows a later, unrelated release.
    void forgetConsumedKeycodes() { m_consumedKeycodes.clear(); }
    void prepareInputCapture(bool ending);

  private:
    static void onModifiers(wl_listener* listener, void* data);
    static void onKey(wl_listener* listener, void* data);
    static void onDestroy(wl_listener* listener, void* data);

    void handleModifiers();
    void handleKey(void* data);
    void handleDestroy();
    void setLayout(xkb_layout_index_t group);
    // Report a real effective-group transition. Initial setup, config reloads,
    // and compositor-driven synchronization update the tracked index directly.
    void notifyLayoutIfChanged();
    // The input-method grab for this keyboard, or null when none applies. Always null while locked, so an IME cannot
    // keylog the lock screen.
    wlr_input_method_keyboard_grab_v2* activeInputMethodGrab() const;
    void armRepeat(const Keybind& bind, uint32_t keycode);
    void cancelRepeat();
    static int onRepeatTimer(void* data);
    // Accessibility filters. Returns true when the event was swallowed and must
    // not reach a bind or a client.
    bool accessibilityFilter(
        wlr_keyboard_key_event* event, bool modifierOnly, const xkb_keysym_t* syms, int nsyms
    );
    void sendStickyModifiers();
    static int onSlowKeyTimer(void* data);

    Server* m_server = nullptr;
    wlr_keyboard* m_keyboard = nullptr;
    bool m_virtual = false;
    std::string m_deviceName;
    bool m_syncingLayout = false;
    xkb_layout_index_t m_lastNotifiedLayout = XKB_LAYOUT_INVALID;

    wl_listener m_modifiers{};
    wl_listener m_key{};
    wl_listener m_destroy{};

    wl_event_source* m_repeatTimer = nullptr;
    Keybind m_repeatBind{};
    uint32_t m_repeatKeycode = 0;
    int m_repeatIntervalMs = 0;
    bool m_repeatArmed = false;
    // Keycodes whose press a keybind consumed, so the release is withheld from the focused client too.
    std::unordered_set<uint32_t> m_consumedKeycodes;

    // Sticky keys: a modifier tapped on its own stays latched for the next key.
    uint32_t m_stickyLatched = 0;
    uint32_t m_stickyPending = 0;
    uint32_t m_stickyPendingKeycode = 0;
    bool m_stickyPendingValid = false;
    bool m_stickyClearAfterKey = false;
    // Bounce keys: the last accepted press of each keycode, and the keycodes
    // whose release belongs to a swallowed bounce.
    std::unordered_map<uint32_t, uint32_t> m_lastPressTime;
    std::unordered_set<uint32_t> m_bouncedKeycodes;
    // Slow keys: a press held back until it has been held for the delay.
    wl_event_source* m_slowKeyTimer = nullptr;
    uint32_t m_slowKeycode = 0;
    uint32_t m_slowTimeMsec = 0;
    bool m_slowPending = false;
    bool m_slowReplay = false;
  };

} // namespace mahogany
