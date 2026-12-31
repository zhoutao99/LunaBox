import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lunabox/src/core/vault_controller.dart';
import 'package:lunabox/src/ui/backup/backup_page.dart';
import 'package:lunabox/src/ui/theme.dart';

void main() {
  testWidgets(
    'android backup page keeps actions on one row and places WebDAV feedback near buttons',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = VaultController();
      await tester.runAsync(() async {
        await controller.initialize();
        await controller.createVault('correct horse battery staple');
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildPwbTheme(Brightness.light),
          home: BackupPage(controller: controller, useMobileLayout: true),
        ),
      );
      for (
        var attempt = 0;
        attempt < 100 && find.text('WebDAV 云同步与备份').evaluate().isEmpty;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(find.text('WebDAV 云同步与备份'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('lock-policy-balanced')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<ChoiceChip>(
              find.byKey(const ValueKey<String>('lock-policy-balanced')),
            )
            .selected,
        isTrue,
      );
      expect(
        find.byKey(const ValueKey<String>('lock-policy-strict')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('lock-timeout-1800')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<ChoiceChip>(
              find.byKey(const ValueKey<String>('lock-timeout-1800')),
            )
            .selected,
        isTrue,
      );

      // Local backup actions stay on the same row on a narrow Android screen.
      final exportButton = find.text('导出到本地');
      final importButton = find.text('从本地备份恢复');
      expect(
        tester.getCenter(exportButton).dy,
        closeTo(tester.getCenter(importButton).dy, 1),
      );

      // Accent presets form an even grid instead of ragged chips.
      final firstAccent = find.byKey(const ValueKey<String>('accent-lunabox'));
      final secondAccent = find.byKey(const ValueKey<String>('accent-teal'));
      final thirdAccent = find.byKey(const ValueKey<String>('accent-ocean'));
      final fourthAccent = find.byKey(const ValueKey<String>('accent-amber'));
      expect(firstAccent, findsOneWidget);
      expect(
        tester.getCenter(firstAccent).dy,
        closeTo(tester.getCenter(secondAccent).dy, 1),
      );
      expect(
        tester.getCenter(secondAccent).dy,
        closeTo(tester.getCenter(thirdAccent).dy, 1),
      );
      expect(
        tester.getCenter(fourthAccent).dy,
        greaterThan(tester.getCenter(thirdAccent).dy),
      );

      // The two WebDAV config actions share one row; refresh keeps its own spot.
      final saveButton = find.text('保存配置');
      final testButton = find.text('测试连接');
      final refreshButton = find.text('刷新列表');
      expect(
        tester.getCenter(saveButton).dy,
        closeTo(tester.getCenter(testButton).dy, 1),
      );
      expect(refreshButton, findsOneWidget);
      expect(find.text('创建云端备份'), findsNothing);
      expect(find.byKey(const ValueKey<String>('sync-now')), findsOneWidget);

      // The WebDAV heading has a help button that opens the built-in guide.
      final webDavHelp = find.byKey(
        const ValueKey<String>('webdav-help-button'),
      );
      expect(webDavHelp, findsOneWidget);
      await tester.ensureVisible(webDavHelp);
      await tester.pumpAndSettle();
      await tester.tap(webDavHelp);
      await tester.pumpAndSettle();
      expect(find.text('WebDAV 备份教程'), findsOneWidget);
      expect(find.text('自动同步说明'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey<String>('webdav-help-close')));
      await tester.pumpAndSettle();
      expect(find.text('WebDAV 备份教程'), findsNothing);

      // A WebDAV result banner appears above the buttons and below the
      // remote-directory field, not at the top of the whole page.
      await tester.ensureVisible(saveButton);
      await tester.pumpAndSettle();
      await tester.tap(saveButton);
      final savedMessage = find.textContaining('WebDAV 配置已保存');
      for (
        var attempt = 0;
        attempt < 100 && savedMessage.evaluate().isEmpty;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(savedMessage, findsOneWidget);
      expect(
        tester.getTopLeft(savedMessage).dy,
        greaterThan(tester.getTopLeft(find.text('远程目录')).dy),
      );
      expect(
        tester.getTopLeft(savedMessage).dy,
        lessThan(tester.getCenter(saveButton).dy),
      );
      expect(
        tester.getTopLeft(savedMessage).dy,
        greaterThan(tester.getTopLeft(find.text('本地备份')).dy),
      );

      await tester.runAsync(controller.lock);
    },
    skip:
        Platform.environment['LUNABOX_APPDATA'] == null ||
        Platform.environment['LUNABOX_APPDATA']!.isEmpty,
  );

  testWidgets(
    'desktop backup page keeps WebDAV feedback inside the WebDAV section',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = VaultController();
      await tester.runAsync(() async {
        await controller.initialize();
        await controller.createVault('correct horse battery staple');
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildPwbTheme(Brightness.light),
          home: BackupPage(controller: controller, useMobileLayout: false),
        ),
      );
      for (
        var attempt = 0;
        attempt < 100 && find.text('WebDAV 云同步与备份').evaluate().isEmpty;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(find.text('WebDAV 云同步与备份'), findsOneWidget);
      expect(find.text('自动锁定'), findsOneWidget);
      expect(find.text('Windows PIN 快速解锁'), findsOneWidget);

      final saveButton = find.text('保存配置');
      await tester.ensureVisible(saveButton);
      await tester.pumpAndSettle();
      await tester.tap(saveButton);
      final savedMessage = find.textContaining('WebDAV 配置已保存');
      for (
        var attempt = 0;
        attempt < 100 && savedMessage.evaluate().isEmpty;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(savedMessage, findsOneWidget);
      expect(
        tester.getTopLeft(savedMessage).dy,
        greaterThan(tester.getTopLeft(find.text('本地备份')).dy),
      );
      expect(
        tester.getTopLeft(savedMessage).dy,
        greaterThan(tester.getTopLeft(find.text('远程目录')).dy),
      );
      expect(
        tester.getTopLeft(savedMessage).dy,
        lessThan(tester.getTopLeft(saveButton).dy),
      );

      await tester.runAsync(controller.lock);
    },
    skip:
        Platform.environment['LUNABOX_APPDATA'] == null ||
        Platform.environment['LUNABOX_APPDATA']!.isEmpty,
  );
}
