import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';
import 'package:lunabox/src/core/vault_controller.dart';
import 'package:lunabox/src/ui/app.dart';
import 'package:lunabox/src/ui/clipboard_utils.dart';

const _password = 'correct horse battery staple';

void main() {
  testWidgets(
    'copying survives backgrounding and is cleared when the vault locks',
    (tester) async {
      String? clipboardText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            final arguments = call.arguments as Map<dynamic, dynamic>;
            clipboardText = arguments['text'] as String?;
            return null;
          }
          if (call.method == 'Clipboard.getData') {
            return clipboardText == null
                ? null
                : <String, dynamic>{'text': clipboardText};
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

      final controller = VaultController();
      await tester.runAsync(() async {
        await controller.initialize();
        if (controller.status == VaultStatus.welcome) {
          await controller.createVault(_password);
        } else if (controller.status == VaultStatus.locked) {
          await controller.unlock(_password);
        }
      });
      await tester.pumpWidget(LunaBoxApp(controller: controller));
      await tester.pump();

      final context = tester.element(find.byType(LunaBoxApp));
      await tester.runAsync(
        () => ClipboardVault.copy(context, 'sensitive-value'),
      );
      expect(clipboardText, 'sensitive-value');

      // Switching away to paste preserves the clipboard; the vault is still
      // unlocked in the default balanced policy.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump(const Duration(seconds: 1));
      expect(clipboardText, 'sensitive-value');
      expect(controller.isUnlocked, isTrue);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.runAsync(controller.lock);
      await tester.pump();
      expect(clipboardText, isEmpty);
    },
    skip:
        !Platform.isWindows ||
        Platform.environment['LUNABOX_APPDATA'] == null ||
        Platform.environment['LUNABOX_APPDATA']!.isEmpty,
  );
}
