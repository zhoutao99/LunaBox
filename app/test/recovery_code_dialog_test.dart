import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lunabox/src/ui/auth/recovery_code_dialog.dart';
import 'package:lunabox/src/ui/clipboard_utils.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('recovery code dialog offers an inline copy button', (
    tester,
  ) async {
    String? clipboardText;
    final copied = <String>[];
    var failNextCopy = true;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          final arguments = call.arguments as Map<dynamic, dynamic>;
          clipboardText = arguments['text'] as String?;
          if (failNextCopy && clipboardText == 'ABCD-EFGH') {
            failNextCopy = false;
            throw PlatformException(
              code: 'clipboard_error',
              message: 'clipboard is busy',
            );
          }
          if (clipboardText != null) copied.add(clipboardText!);
          return null;
        }
        if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': clipboardText};
        }
        return null;
      },
    );
    addTearDown(() async {
      await ClipboardVault.clearNow();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => showRecoveryCodeDialog(context, 'ABCD-EFGH'),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.text('ABCD-EFGH'), findsOneWidget);
    expect(find.byTooltip('复制恢复密钥'), findsOneWidget);
    expect(find.text('复制恢复密钥'), findsOneWidget);

    await tester.tap(find.byTooltip('复制恢复密钥'));
    await tester.pump();
    for (
      var attempt = 0;
      attempt < 5 && !copied.contains('ABCD-EFGH');
      attempt++
    ) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(copied, contains('ABCD-EFGH'));
    expect(clipboardText, 'ABCD-EFGH');
    await ClipboardVault.clearNow();
    await tester.pump();
  });
}
