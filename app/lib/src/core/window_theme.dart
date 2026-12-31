import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Sends the effective app theme to the Windows runner so the native title bar
/// and window/taskbar icon match the in-app palette.
class WindowThemeService {
  static const MethodChannel _channel = MethodChannel('pwb/window');
  static String? _lastPayload;

  @visibleForTesting
  static void resetForTest() {
    _lastPayload = null;
  }

  /// Native title bar caption color: the app background with a subtle tint of
  /// the current accent, so light/dark and accent changes are both reflected.
  static Color captionColor(ThemeData theme) {
    final isDark = theme.brightness == Brightness.dark;
    return Color.lerp(
      theme.scaffoldBackgroundColor,
      theme.colorScheme.primary,
      isDark ? 0.12 : 0.06,
    )!;
  }

  static Future<void> apply(ThemeData theme) async {
    if (!Platform.isWindows) return;
    final isDark = theme.brightness == Brightness.dark;
    final caption = captionColor(theme);
    final text = theme.colorScheme.onSurface;
    final accent = theme.colorScheme.primary;
    final onAccent = theme.colorScheme.onPrimary;
    final star = theme.colorScheme.tertiary;
    final border = theme.colorScheme.outlineVariant;
    final payload =
        '${isDark ? 1 : 0}:${caption.toARGB32()}:${text.toARGB32()}:'
        '${accent.toARGB32()}:${onAccent.toARGB32()}:${star.toARGB32()}:'
        '${border.toARGB32()}';
    if (payload == _lastPayload) return;
    _lastPayload = payload;
    try {
      await _channel.invokeMethod<void>('setWindowTheme', <String, Object>{
        'dark': isDark,
        'caption': caption.toARGB32(),
        'text': text.toARGB32(),
        'accent': accent.toARGB32(),
        'onAccent': onAccent.toARGB32(),
        'star': star.toARGB32(),
        'border': border.toARGB32(),
      });
    } catch (_) {
      // Allows a retry after a transient channel failure.
      _lastPayload = null;
    }
  }
}
