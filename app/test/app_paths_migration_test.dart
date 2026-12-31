import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lunabox/src/core/vault_controller.dart';
import 'package:path/path.dart' as p;

void main() {
  test('migrates legacy PWB Vault directory and file names', () async {
    if (!Platform.isWindows) return;
    final base =
        Platform.environment['LUNABOX_APPDATA'] ??
        Platform.environment['PWB_APPDATA'];
    if (base == null || base.isEmpty) {
      fail('LUNABOX_APPDATA or PWB_APPDATA must be set for this test.');
    }
    final legacy = Directory(p.join(base, 'PWB Vault'));
    await legacy.create(recursive: true);
    await File(p.join(legacy.path, 'vault.pwb')).writeAsBytes(<int>[1, 2, 3]);
    await File(p.join(legacy.path, 'vault.pwb.pre-restore'))
        .writeAsBytes(<int>[4, 5]);
    await File(p.join(legacy.path, 'webdav.json')).writeAsString('{}');

    final controller = VaultController();
    await controller.initialize();

    final current = Directory(p.join(base, 'LunaBox'));
    expect(await File(p.join(current.path, 'lunabox.pwb')).exists(), isTrue);
    expect(await File(p.join(current.path, 'vault.pwb')).exists(), isFalse);
    expect(
      await File(p.join(current.path, 'lunabox.pwb.pre-restore')).exists(),
      isTrue,
    );
    expect(await File(p.join(current.path, 'webdav.json')).exists(), isTrue);
    expect(controller.vaultPath, p.join(current.path, 'lunabox.pwb'));
    expect(controller.status, VaultStatus.locked);
  });
}
