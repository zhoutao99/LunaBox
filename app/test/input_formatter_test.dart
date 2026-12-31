import 'package:flutter_test/flutter_test.dart';
import 'package:lunabox/src/core/vault_controller.dart';
import 'package:lunabox/src/ui/auth/change_master_password_dialog.dart';
import 'package:lunabox/src/ui/auth/create_vault_page.dart';
import 'package:lunabox/src/ui/auth/set_new_password_dialog.dart';
import 'package:lunabox/src/ui/auth/unlock_screen.dart';
import 'package:lunabox/src/ui/input_formatters.dart';
import 'package:lunabox/src/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

String _filtered(String text) {
  final value = TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
  );
  return asciiMasterPasswordFormatter
      .formatEditUpdate(const TextEditingValue(), value)
      .text;
}

String _fieldText(WidgetTester tester, int index) {
  return tester
      .widget<TextField>(find.byType(TextField).at(index))
      .controller!
      .text;
}

Widget _testApp(Widget home) {
  return MaterialApp(theme: buildPwbTheme(Brightness.light), home: home);
}

void main() {
  test('formatter removes Chinese, non-ASCII text, and full-width forms', () {
    expect(_filtered('中文Passw0rd!'), 'Passw0rd!');
    expect(_filtered('Pass，word。'), 'Password');
    expect(_filtered('ＡＢＣ１２３'), '');
    expect(_filtered('a𠀀b'), 'ab');
    expect(_filtered('Café€👋'), 'Caf');
    expect(_filtered('abc 123'), 'abc123');
  });

  test('formatter keeps English letters, digits, and English symbols', () {
    const allowed = 'Correct-Horse_Battery!42@#\$%^&*()_+-=[]{};:,.<>/?|~`';
    expect(_filtered(allowed), allowed);
  });

  testWidgets('create vault rejects Chinese in both master password fields', (
    tester,
  ) async {
    final controller = VaultController();
    await tester.pumpWidget(_testApp(CreateVaultPage(controller: controller)));
    expect(find.byType(TextField), findsNWidgets(2));

    await tester.enterText(find.byType(TextField).at(0), '中文ＡＢＣPassw0rd!');
    expect(_fieldText(tester, 0), 'Passw0rd!');

    await tester.enterText(find.byType(TextField).at(1), '中文ＡＢＣPassw0rd!');
    expect(_fieldText(tester, 1), 'Passw0rd!');
  });

  testWidgets('set-new-password dialog rejects Chinese in both fields', (
    tester,
  ) async {
    final controller = VaultController();
    await tester.pumpWidget(
      _testApp(
        Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                key: const ValueKey<String>('open-set-password'),
                onPressed: () async {
                  await showSetNewPasswordDialog(context, controller);
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey<String>('open-set-password')));
    await tester.pumpAndSettle();
    expect(find.text('设置新的主密码'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(2));

    await tester.enterText(find.byType(TextField).at(0), '新Pass12345678中文');
    expect(_fieldText(tester, 0), 'Pass12345678');
    await tester.enterText(find.byType(TextField).at(1), '新Pass12345678中文');
    expect(_fieldText(tester, 1), 'Pass12345678');
  });

  testWidgets('change-password dialog only filters the new password fields', (
    tester,
  ) async {
    final controller = VaultController();
    await tester.pumpWidget(
      _testApp(
        Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                key: const ValueKey<String>('open-change-password'),
                onPressed: () async {
                  await showChangeMasterPasswordDialog(context, controller);
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('open-change-password')),
    );
    await tester.pumpAndSettle();
    expect(find.text('修改主密码'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(3));

    // Verifying an existing master password must still accept legacy Chinese.
    await tester.enterText(find.byType(TextField).at(0), '旧主密码中文OldPassword');
    expect(_fieldText(tester, 0), '旧主密码中文OldPassword');

    await tester.enterText(find.byType(TextField).at(1), '新Pass12345678中文');
    expect(_fieldText(tester, 1), 'Pass12345678');
    await tester.enterText(find.byType(TextField).at(2), '新Pass12345678中文');
    expect(_fieldText(tester, 2), 'Pass12345678');
  });

  testWidgets('unlock still accepts a legacy Chinese master password', (
    tester,
  ) async {
    final controller = VaultController();
    await tester.pumpWidget(_testApp(UnlockScreen(controller: controller)));
    await tester.pump();
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), '旧主密码中文OldPassword');
    expect(_fieldText(tester, 0), '旧主密码中文OldPassword');
  });
}
