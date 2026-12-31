import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lunabox/src/core/vault_controller.dart';
import 'package:lunabox/src/ui/theme.dart';
import 'package:lunabox/src/ui/vault/vault_home.dart';

void main() {
  testWidgets(
    'tapping a parent category folds and unfolds its whole subtree',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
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
        final child = controller.snapshot!.categories.last;
        await controller.addCategory('后端', parentId: child.id);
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
      expect(find.text('项目'), findsOneWidget);
      expect(find.text('后端'), findsOneWidget);

      final rootRow = find.byKey(ValueKey<String>('sidebar-category-$rootId'));
      await tester.tap(rootRow);
      await tester.pumpAndSettle();
      expect(controller.isCategoryCollapsed(rootId), isTrue);
      expect(find.text('项目'), findsNothing);
      expect(find.text('后端'), findsNothing);

      await tester.tap(rootRow);
      await tester.pumpAndSettle();
      expect(find.text('项目'), findsOneWidget);
      expect(find.text('后端'), findsOneWidget);

      await tester.runAsync(controller.lock);
    },
    skip:
        Platform.environment['LUNABOX_APPDATA'] == null ||
        Platform.environment['LUNABOX_APPDATA']!.isEmpty,
  );
}
