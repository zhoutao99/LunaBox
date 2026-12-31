import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lunabox/src/core/models.dart';
import 'package:lunabox/src/core/vault_controller.dart';
import 'package:lunabox/src/ui/theme.dart';
import 'package:lunabox/src/ui/vault/vault_home.dart';

void main() {
  testWidgets('desktop vault home renders local items', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = VaultController();
    await tester.runAsync(() async {
      await controller.initialize();
      await controller.createVault('correct horse battery staple');
      await controller.addCategory('工作');
      await controller.addItem(
        ItemDraft(
          categoryId: controller.snapshot!.categories.single.id,
          title: 'GitHub',
          username: 'alice',
          password: 'secret',
          url: 'https://github.com',
          notes: '',
          tags: const <String>['dev'],
        ),
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: buildPwbTheme(Brightness.light),
        home: VaultHome(controller: controller),
      ),
    );
    await tester.pump();

    expect(find.text('全部签'), findsOneWidget);
    expect(find.text('GitHub'), findsOneWidget);
    expect(find.text('alice'), findsOneWidget);
    expect(find.text('备份与设置'), findsOneWidget);
    expect(find.text('宝盒'), findsOneWidget);
    expect(find.byTooltip('新建签'), findsOneWidget);
    expect(find.byTooltip('新建宝盒'), findsOneWidget);
    expect(find.byTooltip('管理宝盒与格'), findsOneWidget);

    await tester.runAsync(controller.lock);
  });
}
