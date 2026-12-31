import 'package:material_ui/material_ui.dart';

import '../core/appearance.dart';

const Color brandNight = Color(0xFF0B1026);
const Color brandMoon = Color(0xFFF4F6F8);
const Color brandGold = Color(0xFFD4AF37);
const Color brandViolet = Color(0xFF6C5CE7);
const Color brandCrimson = Color(0xFFFF7675);

ThemeData buildPwbTheme(
  Brightness brightness, {
  String accentId = defaultAccentId,
}) {
  final isDark = brightness == Brightness.dark;
  final isBrand = accentId == brandAccentId;
  final accent = accentPresetById(accentId);
  final scheme = isBrand
      ? _brandScheme(brightness)
      : ColorScheme.fromSeed(
          seedColor: Color(accent.colorValue),
          brightness: brightness,
          dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
        );
  final background = isBrand
      ? (isDark ? brandNight : brandMoon)
      : (isDark ? const Color(0xFF0C1211) : const Color(0xFFF3F1EA));
  final fieldFill = isBrand
      ? (isDark
            ? const Color(0xFF161E42)
            : Colors.white.withValues(alpha: 0.88))
      : (isDark
            ? const Color(0xFF18211F)
            : Colors.white.withValues(alpha: 0.84));

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: background,
    fontFamilyFallback: const <String>[
      'Microsoft YaHei UI',
      'Segoe UI',
      'Noto Sans SC',
      'Noto Sans CJK SC',
    ],
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: fieldFill,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: isBrand ? 0.7 : 0.55),
        ),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: scheme.primary, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: scheme.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: scheme.error, width: 1.5),
      ),
      hintStyle: TextStyle(
        color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
      ),
      labelStyle: TextStyle(color: scheme.onSurfaceVariant),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: isBrand ? brandGold : null,
        foregroundColor: isBrand ? brandNight : null,
        disabledBackgroundColor: isBrand
            ? brandGold.withValues(alpha: 0.32)
            : null,
        disabledForegroundColor: isBrand
            ? brandNight.withValues(alpha: 0.55)
            : null,
        minimumSize: const Size(0, 50),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 50),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        side: BorderSide(color: scheme.outlineVariant),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant.withValues(alpha: isBrand ? 0.65 : 0.45),
      thickness: 1,
    ),
  );
}

ColorScheme _brandScheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final base = ColorScheme.fromSeed(
    seedColor: brandGold,
    brightness: brightness,
    dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
  );
  if (isDark) {
    return base.copyWith(
      primary: brandGold,
      onPrimary: brandNight,
      primaryContainer: const Color(0xFF3D3214),
      onPrimaryContainer: const Color(0xFFF8E7B0),
      secondary: brandViolet,
      onSecondary: brandMoon,
      secondaryContainer: const Color(0xFF2C2362),
      onSecondaryContainer: const Color(0xFFEDE9FF),
      tertiary: brandMoon,
      onTertiary: brandNight,
      tertiaryContainer: const Color(0xFF2E365C),
      onTertiaryContainer: brandMoon,
      error: brandCrimson,
      onError: const Color(0xFF3B0A0A),
      errorContainer: const Color(0xFF5A1F22),
      onErrorContainer: const Color(0xFFFFDAD9),
      surface: brandNight,
      onSurface: brandMoon,
      onSurfaceVariant: const Color(0xFFAEB8D9),
      outline: const Color(0xFF4C5986),
      outlineVariant: const Color(0xFF2C355A),
      surfaceDim: const Color(0xFF080D1E),
      surfaceBright: const Color(0xFF27335F),
      surfaceContainerLowest: const Color(0xFF070B1B),
      surfaceContainerLow: const Color(0xFF0E1531),
      surfaceContainer: const Color(0xFF121A38),
      surfaceContainerHigh: const Color(0xFF192246),
      surfaceContainerHighest: const Color(0xFF202B54),
      shadow: Colors.black,
      scrim: Colors.black,
    );
  }
  return base.copyWith(
    primary: brandNight,
    onPrimary: brandMoon,
    primaryContainer: const Color(0xFFDCE4F5),
    onPrimaryContainer: brandNight,
    secondary: brandViolet,
    onSecondary: Colors.white,
    secondaryContainer: const Color(0xFFE8E4FF),
    onSecondaryContainer: const Color(0xFF1E1755),
    tertiary: brandGold,
    onTertiary: brandNight,
    tertiaryContainer: const Color(0xFFF4E8C3),
    onTertiaryContainer: const Color(0xFF3A2A00),
    error: const Color(0xFFB3262E),
    onError: Colors.white,
    errorContainer: const Color(0xFFFFE0DF),
    onErrorContainer: const Color(0xFF3B090D),
    surface: brandMoon,
    onSurface: brandNight,
    onSurfaceVariant: const Color(0xFF4D5678),
    outline: const Color(0xFF6B7694),
    outlineVariant: const Color(0xFFCCD4E3),
    surfaceDim: const Color(0xFFDDE2EC),
    surfaceBright: const Color(0xFFFFFFFF),
    surfaceContainerLowest: Colors.white,
    surfaceContainerLow: const Color(0xFFEEF1F7),
    surfaceContainer: Colors.white,
    surfaceContainerHigh: const Color(0xFFE8EDF6),
    surfaceContainerHighest: const Color(0xFFE0E6F1),
    shadow: brandNight,
    scrim: brandNight,
  );
}
