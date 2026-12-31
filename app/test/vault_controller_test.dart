import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:lunabox/src/core/models.dart';
import 'package:lunabox/src/core/vault_controller.dart';

const _password = 'correct horse battery staple';
const _newPassword = 'another long master password';

void main() {
  test('controller covers local CRUD, backup, recovery and restore', () async {
    final controller = VaultController();
    await controller.initialize();
    expect(controller.status, VaultStatus.welcome);
    expect(controller.isUnlocked, isFalse);
    expect(controller.biometricEnabled, isFalse);

    final recoveryCode = await controller.createVault(_password);
    expect(controller.status, VaultStatus.unlocked);
    expect(recoveryCode.replaceAll('-', '').length, 52);

    await controller.addCategory('工作');
    final category = controller.snapshot!.categories.single;
    await controller.addItem(
      ItemDraft(
        categoryId: category.id,
        title: 'GitHub',
        username: 'alice',
        password: 'secret',
        url: 'https://github.com',
        notes: 'note',
        tags: <String>['dev'],
      ),
    );
    expect(controller.snapshot!.items.single.title, 'GitHub');
    expect(controller.snapshot!.items.single.categoryId, category.id);

    final supportDirectory = p.dirname(controller.vaultPath!);
    final backupPath = p.join(supportDirectory, 'before-reset.pwb');
    await controller.exportBackupTo(backupPath);
    final backupBytes = await File(backupPath).readAsBytes();
    final localBytes = await controller.currentVaultBytes();
    expect(backupBytes, localBytes);

    await controller.lock();
    expect(controller.status, VaultStatus.locked);
    await controller.unlockWithRecoveryCode(recoveryCode);
    await controller.setMasterPassword(_newPassword);

    await controller.lock();
    await expectLater(controller.unlock(_password), throwsA(anything));
    await controller.unlock(_newPassword);
    expect(controller.snapshot!.items.single.username, 'alice');

    // The old backup remains restorable with the old password.
    await controller.lock();
    await controller.restoreBackupBytes(
      bytes: backupBytes,
      password: _password,
    );
    expect(controller.snapshot!.items.single.password, 'secret');

    await controller.deleteItem(controller.snapshot!.items.single.id);
    expect(controller.snapshot!.items, isEmpty);
  });
}
