import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lunabox/src/core/vault_controller.dart';
import 'package:lunabox/src/ui/theme.dart';
import 'package:lunabox/src/ui/vault/category_manager.dart';

void main() {
  testWidgets('category manager renders a three-level tree', (tester) async {
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = VaultController();
    await tester.runAsync(() async {
      await controller.initialize();
      await controller.createVault('correct horse battery staple');
      await controller.addCategory('工作');
      final root = controller.snapshot!.categories.single;
      await controller.addCategory('项目', parentId: root.id);
      final child = controller.snapshot!.categories.last;
      await controller.addCategory('后端', parentId: child.id);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: buildPwbTheme(Brightness.light),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  TextButton(
                    onPressed: () => showCategoryManager(context, controller),
                    child: const Text('open-categories'),
                  ),
                  TextButton(
                    onPressed: () => showCategoryManager(
                      context,
                      controller,
                      naming: const CategoryNaming.android(),
                    ),
                    child: const Text('open-android-categories'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-categories'));
    await tester.pumpAndSettle();

    expect(find.text('管理宝盒与格'), findsOneWidget);
    expect(find.text('新建宝盒'), findsOneWidget);
    expect(find.text('工作'), findsOneWidget);
    expect(find.text('项目'), findsOneWidget);
    expect(find.text('后端'), findsOneWidget);
    expect(find.text('最多支持三级目录；点击右侧的 + 添加下一级。'), findsOneWidget);
    await tester.tap(find.byTooltip('添加格'));
    await tester.pumpAndSettle();
    expect(find.text('在“工作”下新建格'), findsOneWidget);
    expect(find.text('格名称'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('open-android-categories'));
    await tester.pumpAndSettle();
    expect(find.text('管理宝盒与格'), findsOneWidget);
    expect(find.text('新建宝盒'), findsOneWidget);
    expect(find.text('最多支持三级目录；点击右侧的 + 添加下一级。'), findsOneWidget);
    await tester.tap(find.byTooltip('添加格'));
    await tester.pumpAndSettle();
    expect(find.text('在“工作”下新建格'), findsOneWidget);
    expect(find.text('格名称'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();

    await tester.runAsync(controller.lock);
  });
}
