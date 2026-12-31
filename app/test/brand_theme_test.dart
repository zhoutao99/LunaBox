import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lunabox/src/ui/theme.dart';

void main() {
  test('LunaBox brand theme uses the brand guide palette', () {
    final dark = buildPwbTheme(Brightness.dark);
    expect(dark.scaffoldBackgroundColor, brandNight);
    expect(dark.colorScheme.primary, brandGold);
    expect(dark.colorScheme.onPrimary, brandNight);
    expect(dark.colorScheme.secondary, brandViolet);
    expect(dark.colorScheme.onSurface, brandMoon);
    expect(dark.colorScheme.error, brandCrimson);

    final light = buildPwbTheme(Brightness.light);
    expect(light.scaffoldBackgroundColor, brandMoon);
    expect(light.colorScheme.primary, brandNight);
    expect(light.colorScheme.tertiary, brandGold);
    expect(light.colorScheme.secondary, brandViolet);
  });
}
