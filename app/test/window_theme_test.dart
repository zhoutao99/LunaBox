import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lunabox/src/core/window_theme.dart';
import 'package:lunabox/src/ui/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('window theme bridge sends caption and accent colors', () async {
    if (!Platform.isWindows) return;
    WindowThemeService.resetForTest();
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('pwb/window'), (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(
        const MethodChannel('pwb/window'),
        null,
      );
    });

    final theme = buildPwbTheme(Brightness.dark, accentId: 'rose');
    await WindowThemeService.apply(theme);

    expect(calls, hasLength(1));
    final arguments = calls.single.arguments as Map<dynamic, dynamic>;
    expect(arguments['dark'], true);
    expect(
      arguments['caption'],
      WindowThemeService.captionColor(theme).toARGB32(),
    );
    expect(arguments['accent'], theme.colorScheme.primary.toARGB32());
    expect(arguments['onAccent'], theme.colorScheme.onPrimary.toARGB32());
    expect(arguments['star'], theme.colorScheme.tertiary.toARGB32());
  });
}
