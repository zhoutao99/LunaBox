import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lunabox/src/core/appearance.dart';
import 'package:lunabox/src/core/vault_controller.dart';
import 'package:lunabox/src/ui/app.dart';
import 'package:lunabox/src/ui/auth/welcome_screen.dart';

void main() {
  testWidgets('theme mode and accent update without restarting', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = VaultController();
    await tester.runAsync(controller.initialize);
    await tester.pumpWidget(LunaBoxApp(controller: controller));
    await tester.pump();

    final welcome = find.byType(WelcomeScreen);
    expect(welcome, findsOneWidget);
    expect(Theme.of(tester.element(welcome)).brightness, Brightness.light);

    await tester.runAsync(() => controller.setThemeMode(AppThemeMode.dark));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final darkTheme = Theme.of(tester.element(welcome));
    expect(darkTheme.brightness, Brightness.dark);
    final darkPrimary = darkTheme.colorScheme.primary;

    await tester.runAsync(() => controller.setAccentId('rose'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final roseTheme = Theme.of(tester.element(welcome));
    expect(roseTheme.colorScheme.primary, isNot(darkPrimary));
  });
}
