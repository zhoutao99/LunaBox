#include "window_theme.h"

#include <dwmapi.h>
#include <gdiplus.h>

#include <algorithm>
#include <cstdint>

namespace {

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif
#ifndef DWMWA_BORDER_COLOR
#define DWMWA_BORDER_COLOR 34
#endif
#ifndef DWMWA_CAPTION_COLOR
#define DWMWA_CAPTION_COLOR 35
#endif
#ifndef DWMWA_TEXT_COLOR
#define DWMWA_TEXT_COLOR 36
#endif

class GdiplusSession {
 public:
  GdiplusSession() {
    Gdiplus::GdiplusStartupInput input;
    if (Gdiplus::GdiplusStartup(&token_, &input, nullptr) != Gdiplus::Ok) {
      token_ = 0;
    }
  }

  ~GdiplusSession() {
    if (token_ != 0) {
      Gdiplus::GdiplusShutdown(token_);
    }
  }

 private:
  ULONG_PTR token_ = 0;
};

void EnsureGdiplus() {
  static GdiplusSession session;
  (void)session;
}

COLORREF ToColorRef(std::uint32_t argb) {
  return RGB((argb >> 16) & 0xFF, (argb >> 8) & 0xFF, argb & 0xFF);
}

void AddRoundedRect(Gdiplus::GraphicsPath* path,
                    const Gdiplus::RectF& rect,
                    float radius) {
  const float diameter = radius * 2.0f;
  path->AddArc(rect.X, rect.Y, diameter, diameter, 180.0f, 90.0f);
  path->AddArc(rect.X + rect.Width - diameter, rect.Y, diameter, diameter,
               270.0f, 90.0f);
  path->AddArc(rect.X + rect.Width - diameter,
               rect.Y + rect.Height - diameter, diameter, diameter, 0.0f,
               90.0f);
  path->AddArc(rect.X, rect.Y + rect.Height - diameter, diameter, diameter,
               90.0f, 90.0f);
  path->CloseFigure();
}

HICON CreateLunaIcon(int size,
                     std::uint32_t accent_argb,
                     std::uint32_t on_accent_argb,
                     std::uint32_t star_argb) {
  EnsureGdiplus();
  if (size <= 0) {
    return nullptr;
  }

  Gdiplus::Bitmap bitmap(static_cast<INT>(size), static_cast<INT>(size),
                         PixelFormat32bppARGB);
  Gdiplus::Graphics graphics(&bitmap);
  graphics.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
  graphics.SetPixelOffsetMode(Gdiplus::PixelOffsetModeHighQuality);
  graphics.Clear(Gdiplus::Color(0, 0, 0, 0));

  const float s = static_cast<float>(size);
  const Gdiplus::Color accent(accent_argb);
  const Gdiplus::Color on_accent(on_accent_argb);
  const Gdiplus::Color star(star_argb);
  Gdiplus::SolidBrush accent_brush(accent);
  Gdiplus::SolidBrush ink_brush(on_accent);
  Gdiplus::SolidBrush star_brush(star);

  Gdiplus::GraphicsPath background;
  AddRoundedRect(&background,
                 Gdiplus::RectF(s * 0.06f, s * 0.06f, s * 0.88f, s * 0.88f),
                 s * 0.24f);
  graphics.FillPath(&accent_brush, &background);

  // The crescent moon is carved out of the box with an overlapping
  // box-colored circle; both are clipped to the rounded box.
  graphics.SetClip(&background, Gdiplus::CombineModeReplace);
  graphics.FillEllipse(&ink_brush, s * 0.50f, s * 0.12f, s * 0.42f, s * 0.42f);
  graphics.FillEllipse(&accent_brush, s * 0.62f, s * 0.06f, s * 0.42f,
                       s * 0.42f);
  graphics.ResetClip();

  graphics.FillEllipse(&star_brush, s * 0.255f, s * 0.255f, s * 0.09f,
                       s * 0.09f);

  HICON icon = nullptr;
  if (bitmap.GetHICON(&icon) != Gdiplus::Ok) {
    return nullptr;
  }
  return icon;
}

}  // namespace

void ApplyPwbWindowTheme(HWND hwnd,
                         bool dark,
                         std::uint32_t caption_argb,
                         std::uint32_t text_argb,
                         std::uint32_t accent_argb,
                         std::uint32_t on_accent_argb,
                         std::uint32_t star_argb,
                         std::uint32_t border_argb) {
  if (hwnd == nullptr) {
    return;
  }

  const BOOL use_dark = dark ? TRUE : FALSE;
  DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, &use_dark,
                        sizeof(use_dark));

  const COLORREF caption = ToColorRef(caption_argb);
  const COLORREF text = ToColorRef(text_argb);
  const COLORREF border = ToColorRef(border_argb);
  DwmSetWindowAttribute(hwnd, DWMWA_CAPTION_COLOR, &caption, sizeof(caption));
  DwmSetWindowAttribute(hwnd, DWMWA_TEXT_COLOR, &text, sizeof(text));
  DwmSetWindowAttribute(hwnd, DWMWA_BORDER_COLOR, &border, sizeof(border));

  static HICON small_icon = nullptr;
  static HICON big_icon = nullptr;
  static std::uint32_t last_accent = 0;
  static std::uint32_t last_on_accent = 0;
  static std::uint32_t last_star = 0;
  if (small_icon == nullptr || big_icon == nullptr ||
      last_accent != accent_argb || last_on_accent != on_accent_argb ||
      last_star != star_argb) {
    HICON new_small = CreateLunaIcon(32, accent_argb, on_accent_argb, star_argb);
    HICON new_big = CreateLunaIcon(64, accent_argb, on_accent_argb, star_argb);
    if (new_small != nullptr && new_big != nullptr) {
      SendMessageW(hwnd, WM_SETICON, ICON_SMALL,
                   reinterpret_cast<LPARAM>(new_small));
      SendMessageW(hwnd, WM_SETICON, ICON_BIG,
                   reinterpret_cast<LPARAM>(new_big));
      if (small_icon != nullptr) {
        DestroyIcon(small_icon);
      }
      if (big_icon != nullptr) {
        DestroyIcon(big_icon);
      }
      small_icon = new_small;
      big_icon = new_big;
      last_accent = accent_argb;
      last_on_accent = on_accent_argb;
      last_star = star_argb;
    } else {
      if (new_small != nullptr) {
        DestroyIcon(new_small);
      }
      if (new_big != nullptr) {
        DestroyIcon(new_big);
      }
    }
  }

  RedrawWindow(hwnd, nullptr, nullptr,
               RDW_FRAME | RDW_INVALIDATE | RDW_NOERASE);
}
