#pragma once

#include "scene/ssd_frame_geometry.h"

#include <array>

struct wlr_buffer;

namespace mahogany {
  // Rasterizes geometric button strokes into a transparent square at the requested device resolution.
  // `maximized` swaps the maximize square for a restore glyph, which is what the button does next.
  [[nodiscard]] wlr_buffer* renderTitleBarIcon(
      TitleBarButton button, int pixels, const std::array<float, 4>& color, bool maximized = false
  );
} // namespace mahogany
