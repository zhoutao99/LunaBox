import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lunabox/src/biometric/windows_hello_envelope.dart';
import 'package:lunabox/src/core/vault_controller.dart';
import 'package:lunabox/src/ui/auth/unlock_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

const _password = 'correct horse battery staple';

void main() {
  testWidgets(
    'unlock screen offers Windows PIN alongside the master password',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final controller = VaultController();
      await tester.runAsync(() async {
        await controller.initialize();
        if (controller.status == VaultStatus.welcome) {
          await controller.createVault(_password);
        } else if (controller.status == VaultStatus.locked) {
          await controller.unlock(_password);
        }
      });

      final envelope = WindowsHelloEnvelope(
        vaultId: controller.snapshot!.vaultId,
        protectedDeviceKey: 'test-protected-device-key',
        wrappedVaultKey: <String, dynamic>{
          'nonce': 'AAAA',
          'ciphertext': 'BBBB',
        },
      );
      final file = File(
        p.join(p.dirname(controller.vaultPath!), 'windows_hello.json'),
      );
      final legacyPinFile = File(
        p.join(p.dirname(controller.vaultPath!), 'pin_unlock.json'),
      );
      await tester.runAsync(() async {
        await file.writeAsString(jsonEncode(envelope.toJson()), flush: true);
        await legacyPinFile.writeAsString('{"version":1}', flush: true);
        await controller.lock();
      });

      final restarted = VaultController();
      await tester.runAsync(restarted.initialize);
      expect(restarted.status, VaultStatus.locked);
      expect(restarted.windowsHelloEnabled, isTrue);
      expect(await tester.runAsync(legacyPinFile.exists), isFalse);

      await tester.pumpWidget(
        MaterialApp(home: UnlockScreen(controller: restarted)),
      );
      await tester.pump();
      expect(find.text('使用 Windows PIN 解锁'), findsOneWidget);
      expect(find.text('或使用主密码'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);

      await tester.runAsync(restarted.lock);
    },
    skip:
        !Platform.isWindows ||
        Platform.environment['LUNABOX_APPDATA'] == null ||
        Platform.environment['LUNABOX_APPDATA']!.isEmpty,
  );
}
