import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:lunabox/src/backup/webdav_client.dart';
import 'package:lunabox/src/backup/webdav_config_store.dart';
import 'package:lunabox/src/core/vault_controller.dart';
import 'package:lunabox/src/ui/auth/cloud_restore_page.dart';
import 'package:lunabox/src/ui/theme.dart';

void main() {
  testWidgets('locked cloud restore does not reveal saved WebDAV config', (
    tester,
  ) async {
    if (!Platform.isWindows) return;
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = VaultController();
    await tester.runAsync(() async {
      await controller.initialize();
      await controller.createVault('correct horse battery staple');
      await controller.lock();
      final support = p.dirname(controller.vaultPath!);
      final protected = await controller.protectSecret('webdav-secret');
      await WebDavConfigStore.save(
        support,
        WebDavConfig(
          serverUrl: 'https://dav.example.test/dav/',
          username: 'saved-user',
          password: 'webdav-secret',
          directory: 'SavedDirectory',
        ),
        protectedPassword: protected,
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: buildPwbTheme(Brightness.light),
        home: CloudRestorePage(controller: controller),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final fields = tester
        .widgetList<TextField>(find.byType(TextField))
        .toList();
    expect(fields.length, 4);
    expect(fields[0].controller!.text, isEmpty);
    expect(fields[1].controller!.text, isEmpty);
    expect(fields[2].controller!.text, isEmpty);
    expect(fields[3].controller!.text, isEmpty);
    expect(find.text('https://dav.example.test/dav/'), findsNothing);
    expect(find.text('saved-user'), findsNothing);
  });
}
