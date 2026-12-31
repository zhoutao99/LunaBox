enum AppThemeMode { system, light, dark }

class AppAccentPreset {
  const AppAccentPreset({
    required this.id,
    required this.name,
    required this.colorValue,
  });

  final String id;
  final String name;
  final int colorValue;
}

const String brandAccentId = 'lunabox';
const String defaultAccentId = brandAccentId;

const List<AppAccentPreset> accentPresets = <AppAccentPreset>[
  AppAccentPreset(id: brandAccentId, name: '月光宝盒', colorValue: 0xFFD4AF37),
  AppAccentPreset(id: 'teal', name: '松石青', colorValue: 0xFF2A6F63),
  AppAccentPreset(id: 'ocean', name: '深海蓝', colorValue: 0xFF315E7B),
  AppAccentPreset(id: 'amber', name: '琥珀棕', colorValue: 0xFF9B5D2D),
  AppAccentPreset(id: 'plum', name: '暮光紫', colorValue: 0xFF6A4E86),
  AppAccentPreset(id: 'berry', name: '莓果红', colorValue: 0xFF9A4057),
  AppAccentPreset(id: 'sky', name: '晴空蓝', colorValue: 0xFF2F80ED),
  AppAccentPreset(id: 'mint', name: '薄荷绿', colorValue: 0xFF10B981),
  AppAccentPreset(id: 'lemon', name: '柠檬黄', colorValue: 0xFFF2C200),
  AppAccentPreset(id: 'coral', name: '珊瑚橙', colorValue: 0xFFFF6B4A),
  AppAccentPreset(id: 'violet', name: '亮紫', colorValue: 0xFF8B5CF6),
  AppAccentPreset(id: 'rose', name: '玫瑰粉', colorValue: 0xFFEC4899),
];

AppAccentPreset accentPresetById(String id) {
  for (final preset in accentPresets) {
    if (preset.id == id) return preset;
  }
  return accentPresets.first;
}

AppThemeMode appThemeModeFromName(String? name) {
  return switch (name) {
    'light' => AppThemeMode.light,
    'dark' => AppThemeMode.dark,
    _ => AppThemeMode.system,
  };
}

String appThemeModeName(AppThemeMode mode) {
  return switch (mode) {
    AppThemeMode.system => 'system',
    AppThemeMode.light => 'light',
    AppThemeMode.dark => 'dark',
  };
}
