#pragma once

#include <optional>

struct fx_corner_radii;
struct wlr_box;
struct wlr_scene_buffer;
struct wlr_scene_blur;
struct wlr_scene_tree;
struct wlr_surface;

namespace mahogany {

  struct SurfaceBlurOptions {
    float ignoreAlpha = 0.0F;
    std::optional<bool> enabled;
    std::optional<bool> optimized;
  };

  // True when the surface's opaque region does not cover surfaceBox, given in surface-local coordinates.
  bool surfaceTransparent(wlr_surface* surface, const wlr_box& surfaceBox);

  // Owns the desired-state logic for one SceneFX backdrop-blur node. The node is created on
  // demand by update() and released as soon as the surface no longer needs a blur, because a
  // blur node holds a full-resolution render target per pass and a window can stay opaque,
  // minimised or clipped for the rest of the session. Scene-tree teardown also frees it.
  class SurfaceBlur {
  public:
    // Creates/updates/disables the node to match config and surface state. nodeBox: content box in `parent` coordinates
    // (position + size of the node). surfaceBox: content box in surface-local coordinates (opaque-region test).
    // clipBox: optional visible subset in `parent` coordinates; nullptr = full nodeBox. surfaceOpacity: opacity applied
    // to the surface buffers, used only to decide whether an opaque client reveals the blur. maskSource: optional scene
    // buffer to use instead of finding the surface's regular scene buffer.
    void update(
        wlr_scene_tree* parent, wlr_surface* surface, const wlr_box& nodeBox, const wlr_box& surfaceBox,
        fx_corner_radii corners, const wlr_box* clipBox = nullptr, const SurfaceBlurOptions& options = {},
        float surfaceOpacity = 1.0F, wlr_scene_buffer* maskSource = nullptr
    );
    // Opacity of the blur effect itself. Keep this independent from surface
    // opacity so compositor opacity matches equivalent client alpha.
    void setAlpha(float alpha);
    // Forces a live blur of everything below, overriding the optimized option, for a surface drawn over scene
    // content the cached background blur lacks.
    void setLive(bool live);
    // Releases the node (unmap path); update() recreates it if blur is needed again.
    void hide();

  private:
    wlr_scene_blur* m_node = nullptr;
    bool m_masked = false;
    bool m_optimized = false;
    bool m_live = false;
    float m_alpha = 1.0F;
  };

} // namespace mahogany
