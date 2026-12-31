import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lunabox/src/core/vault_controller.dart';
import 'package:lunabox/src/ui/theme.dart';
import 'package:lunabox/src/ui/vault/vault_home.dart';

void main() {
  testWidgets(
    'drawer chevron folds a parent without closing the drawer',
    (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = VaultController();
      late String rootId;
      await tester.runAsync(() async {
        await controller.initialize();
        await controller.createVault('correct horse battery staple');
        await controller.addCategory('工作');
        final root = controller.snapshot!.categories.single;
        rootId = root.id;
        await controller.addCategory('项目', parentId: root.id);
      });

      await tester.pumpWidget(
        AnimatedBuilder(
          animation: controller,
          builder: (context, _) => MaterialApp(
            theme: buildPwbTheme(Brightness.light),
            home: VaultHome(controller: controller),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byIcon(Icons.menu));
      await tester.pumpAndSettle();
      expect(find.text('项目'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.chevron_right_rounded));
      await tester.pumpAndSettle();
      expect(controller.isCategoryCollapsed(rootId), isTrue);
      // The drawer stays open, but the child is hidden.
      expect(find.text('全部'), findsOneWidget);
      expect(find.text('项目'), findsNothing);

      await tester.runAsync(controller.lock);
    },
    skip:
        Platform.environment['LUNABOX_APPDATA'] == null ||
        Platform.environment['LUNABOX_APPDATA']!.isEmpty,
  );
}
