import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lunabox/src/core/vault_controller.dart';
import 'package:lunabox/src/ui/auth/unlock_screen.dart';
import 'package:material_ui/material_ui.dart';

class _FakeBiometricController extends VaultController {
  int unlockCalls = 0;

  @override
  bool get biometricEnabled => true;

  @override
  bool get biometricAvailable => true;

  @override
  Future<void> unlockWithBiometric() async {
    unlockCalls++;
    throw PlatformException(code: 'cancelled', message: 'test cancel');
  }
}

void main() {
  testWidgets(
    'Android automatically opens the biometric prompt and re-arms after backgrounding',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final controller = _FakeBiometricController();
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        controller.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(home: UnlockScreen(controller: controller)),
      );
      await tester.pump();
      expect(controller.unlockCalls, 1);
      expect(find.text('已取消指纹验证。'), findsNothing);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(controller.unlockCalls, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(controller.unlockCalls, 2);
    },
  );

  testWidgets('Windows does not auto-open the Android fingerprint prompt', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final controller = _FakeBiometricController();
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      controller.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(home: UnlockScreen(controller: controller)),
    );
    await tester.pump();
    expect(controller.unlockCalls, 0);
  });
}
