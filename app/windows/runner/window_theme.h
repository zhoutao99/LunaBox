#ifndef RUNNER_WINDOW_THEME_H_
#define RUNNER_WINDOW_THEME_H_

#include <windows.h>

#include <cstdint>

// Applies the app's light/dark colors to the native Windows title bar and
// regenerates the lock icon using the current theme accent color.
void ApplyPwbWindowTheme(HWND hwnd,
                         bool dark,
                         std::uint32_t caption_argb,
                         std::uint32_t text_argb,
                         std::uint32_t accent_argb,
                         std::uint32_t on_accent_argb,
                         std::uint32_t star_argb,
                         std::uint32_t border_argb);

#endif  // RUNNER_WINDOW_THEME_H_
