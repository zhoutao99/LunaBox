import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lunabox/src/core/vault_controller.dart';
import 'package:lunabox/src/ui/backup/backup_page.dart';
import 'package:lunabox/src/ui/theme.dart';

void main() {
  testWidgets('backup page exposes a clear change-master-password dialog', (
    tester,
  ) async {
    final controller = VaultController();
    await tester.runAsync(() async {
      await controller.initialize();
      await controller.createVault('correct horse battery staple');
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: buildPwbTheme(Brightness.light),
        home: BackupPage(controller: controller, useMobileLayout: true),
      ),
    );
    final button = find.byKey(const ValueKey<String>('change-master-password'));
    for (
      var attempt = 0;
      attempt < 100 && button.evaluate().isEmpty;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();

    expect(find.text('当前主密码'), findsOneWidget);
    expect(find.text('新主密码'), findsOneWidget);
    expect(find.text('确认新主密码'), findsOneWidget);
    expect(find.textContaining('只修改本机的解锁主密码'), findsOneWidget);
    expect(find.textContaining('仍然需要旧主密码或恢复密钥'), findsOneWidget);
    expect(find.text('确认修改'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, '当前主密码'),
      'correct horse battery staple',
    );
    await tester.enterText(
      find.widgetWithText(TextField, '新主密码'),
      'another long master password',
    );
    await tester.enterText(
      find.widgetWithText(TextField, '确认新主密码'),
      'another long master password',
    );
    await tester.tap(find.text('确认修改'));
    final success = find.textContaining('主密码已修改');
    for (
      var attempt = 0;
      attempt < 100 && success.evaluate().isEmpty;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(success, findsOneWidget);
    expect(
      tester.getTopLeft(find.text('主密码')).dy,
      greaterThan(tester.getTopLeft(success).dy),
    );
    await tester.runAsync(controller.lock);
  });
}
