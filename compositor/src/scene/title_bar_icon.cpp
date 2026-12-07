#include "scene/title_bar_icon.h"

#include "scene/cairo_buffer.h"

#include <algorithm>
#include <cairo.h>

namespace mahogany {
  wlr_buffer* renderTitleBarIcon(
      TitleBarButton button, int pixels, const std::array<float, 4>& color, bool maximized
  ) {
    pixels = std::max(1, pixels);
    cairo_surface_t* surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, pixels, pixels);
    cairo_t* cr = cairo_create(surface);
    cairo_scale(cr, pixels, pixels);
    cairo_set_source_rgba(cr, color[0], color[1], color[2], color[3]);
    cairo_set_line_width(cr, 1.0 / 12.0);
    cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND);
    cairo_set_line_join(cr, CAIRO_LINE_JOIN_ROUND);
    switch (button) {
    case TitleBarButton::Close:
      cairo_move_to(cr, 0.25, 0.25);
      cairo_line_to(cr, 0.75, 0.75);
      cairo_move_to(cr, 0.75, 0.25);
      cairo_line_to(cr, 0.25, 0.75);
      break;
    case TitleBarButton::Maximize:
      if (maximized) {
        // Restore: two offset squares, the back one clipped to its visible corner.
        cairo_rectangle(cr, 0.22, 0.34, 0.44, 0.44);
        cairo_move_to(cr, 0.34, 0.34);
        cairo_line_to(cr, 0.34, 0.22);
        cairo_line_to(cr, 0.78, 0.22);
        cairo_line_to(cr, 0.78, 0.66);
        cairo_line_to(cr, 0.66, 0.66);
      } else {
        cairo_rectangle(cr, 0.26, 0.26, 0.48, 0.48);
      }
      break;
    case TitleBarButton::Minimize:
      cairo_move_to(cr, 0.25, 0.7);
      cairo_line_to(cr, 0.75, 0.7);
      break;
    }
    cairo_stroke(cr);
    cairo_destroy(cr);
    return createCairoBuffer(surface);
  }
} // namespace mahogany
