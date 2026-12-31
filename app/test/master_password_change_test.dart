import 'package:flutter_test/flutter_test.dart';
import 'package:lunabox/src/core/models.dart';
import 'package:lunabox/src/core/vault_controller.dart';

const _password = 'correct horse battery staple';
const _newPassword = 'another long master password';

void main() {
  test(
    'controller changes master password only after verifying current',
    () async {
      final controller = VaultController();
      await controller.initialize();
      await controller.createVault(_password);
      await controller.addItem(
        ItemDraft(title: 'GitHub', username: 'alice', password: 'secret'),
      );

      await expectLater(
        controller.changeMasterPassword(
          currentPassword: 'wrong current password',
          newPassword: _newPassword,
        ),
        throwsA(anything),
      );
      expect(controller.snapshot!.items.single.title, 'GitHub');

      await controller.changeMasterPassword(
        currentPassword: _password,
        newPassword: _newPassword,
      );
      expect(controller.syncManager.forceUploadPending, isTrue);
      await controller.lock();
      await expectLater(controller.unlock(_password), throwsA(anything));
      await controller.unlock(_newPassword);
      expect(controller.snapshot!.items.single.title, 'GitHub');
      expect(controller.snapshot!.items.single.password, 'secret');
      await controller.lock();
    },
  );
}
