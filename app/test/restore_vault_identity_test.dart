import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lunabox/src/core/vault_api.dart';
import 'package:lunabox/src/core/vault_controller.dart';
import 'package:lunabox/src/ui/auth/restore_page.dart';
import 'package:lunabox/src/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

const _password = 'correct horse battery staple';

void main() {
  testWidgets(
    'restoring another password library is warned and replaces the local file',
    (tester) async {
      if (!Platform.isWindows) return;
      tester.view.physicalSize = const Size(1080, 1920);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = VaultController();
      addTearDown(controller.lock);
      late Uint8List otherBytes;
      late String otherVaultId;
      late Uint8List originalBytes;
      await tester.runAsync(() async {
        await controller.initialize();
        await controller.createVault(_password);
        originalBytes = await controller.currentVaultBytes();
        final api = await VaultApi.create();
        final other = await api.call(<String, Object?>{
          'op': 'create_vault',
          'password': _password,
        });
        otherBytes = base64Decode(other['bytes'] as String);
        otherVaultId = other['vault_id'] as String;
        await api.call(<String, Object?>{
          'op': 'lock',
          'session_id': other['session_id'],
        });
      });
      final originalVaultId = controller.snapshot!.vaultId;
      expect(originalVaultId, isNot(otherVaultId));

      await tester.pumpWidget(
        MaterialApp(
          theme: buildPwbTheme(Brightness.light),
          home: RestorePage(
            controller: controller,
            initialName: 'other-library.pwb',
            initialBytes: otherBytes,
          ),
        ),
      );
      final warning = find.text('这份备份属于另一个密码库');
      for (
        var attempt = 0;
        attempt < 150 && warning.evaluate().isEmpty;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(warning, findsOneWidget);
      expect(find.text('替换并解锁'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, _password);
      await tester.ensureVisible(find.text('替换并解锁'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('替换并解锁'));
      await tester.pumpAndSettle();
      expect(find.text('替换为另一个密码库？'), findsOneWidget);

      await tester.tap(find.text('仍然替换'));
      await tester.pump();
      for (
        var attempt = 0;
        attempt < 150 && controller.snapshot?.vaultId != otherVaultId;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(controller.snapshot!.vaultId, otherVaultId);

      final preRestore = File('${controller.vaultPath}.pre-restore');
      expect(preRestore.existsSync(), isTrue);
      expect(preRestore.readAsBytesSync(), originalBytes);

      // The current file is the restored copy, not a merge of both libraries.
      final restoredBytes = await tester.runAsync(controller.currentVaultBytes);
      expect(restoredBytes, otherBytes);
    },
    skip:
        Platform.environment['LUNABOX_APPDATA'] == null ||
        Platform.environment['LUNABOX_APPDATA']!.isEmpty,
  );
}
