import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lunabox/src/core/lock_policy.dart';
import 'package:lunabox/src/core/vault_controller.dart';

const _password = 'correct horse battery staple';

void main() {
  test('lock settings default to balanced 30 minutes and persist', () async {
    final directory = await Directory.systemTemp.createTemp(
      'lunabox-lock-settings-',
    );
    addTearDown(() => directory.delete(recursive: true));

    final defaults = await LockSettingsStore.load(directory.path);
    expect(defaults.policy, LockPolicy.balanced);
    expect(defaults.balancedTimeoutSeconds, 1800);

    await LockSettingsStore.save(
      directory.path,
      const LockSettings(
        policy: LockPolicy.strict,
        balancedTimeoutSeconds: 300,
      ),
    );
    final loaded = await LockSettingsStore.load(directory.path);
    expect(loaded.policy, LockPolicy.strict);
    expect(loaded.balancedTimeoutSeconds, 300);
  });

  testWidgets(
    'balanced waits for its timeout, strict locks immediately, convenience stays unlocked',
    (tester) async {
      final controller = VaultController();
      await tester.runAsync(() async {
        await controller.initialize();
        await controller.createVault(_password);
        expect(controller.lockPolicy, LockPolicy.balanced);
        expect(controller.balancedLockTimeoutSeconds, 1800);
        await controller.setBalancedLockTimeoutSeconds(60);
      });
      expect(controller.isUnlocked, isTrue);

      controller.onAppBackgrounded();
      await tester.pump(const Duration(seconds: 30));
      expect(controller.isUnlocked, isTrue);
      controller.onAppResumed();
      await tester.pump(const Duration(minutes: 2));
      expect(controller.isUnlocked, isTrue);

      controller.onAppBackgrounded();
      await tester.pump(const Duration(seconds: 59));
      expect(controller.isUnlocked, isTrue);
      await tester.pump(const Duration(seconds: 2));
      expect(controller.isUnlocked, isFalse);

      await tester.runAsync(() async {
        await controller.unlock(_password);
        await controller.setLockPolicy(LockPolicy.strict);
      });
      controller.onAppBackgrounded();
      await tester.pump();
      expect(controller.isUnlocked, isFalse);

      if (Platform.isWindows) {
        await tester.runAsync(() => controller.unlock(_password));
        controller.onAppInactive();
        await tester.pump();
        expect(controller.isUnlocked, isFalse);
      }

      await tester.runAsync(() async {
        await controller.unlock(_password);
        await controller.setLockPolicy(LockPolicy.convenience);
      });
      controller.onAppBackgrounded();
      await tester.pump(const Duration(hours: 2));
      expect(controller.isUnlocked, isTrue);

      await tester.runAsync(controller.lock);
    },
    skip:
        Platform.environment['LUNABOX_APPDATA'] == null ||
        Platform.environment['LUNABOX_APPDATA']!.isEmpty,
  );
}
