import 'package:flutter_test/flutter_test.dart';
import 'package:lunabox/src/core/appearance.dart';
import 'package:lunabox/src/core/vault_controller.dart';

void main() {
  test('theme mode and accent persist locally', () async {
    final controller = VaultController();
    await controller.initialize();
    await controller.setThemeMode(AppThemeMode.dark);
    await controller.setAccentId('ocean');

    final reopened = VaultController();
    await reopened.initialize();
    expect(reopened.themeMode, AppThemeMode.dark);
    expect(reopened.accentId, 'ocean');
  });
}
