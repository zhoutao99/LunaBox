import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lunabox/src/core/models.dart';
import 'package:lunabox/src/core/vault_controller.dart';
import 'package:lunabox/src/ui/theme.dart';
import 'package:lunabox/src/ui/vault/vault_home.dart';

void main() {
  testWidgets(
    'android home uses tabs, cards, sign list, swipe and the tab menu',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = VaultController();
      late String boxId;
      late String gridId;
      late String otherBoxId;
      late String itemId;
      await tester.runAsync(() async {
        await controller.initialize();
        await controller.createVault('correct horse battery staple');
        await controller.addCategory('星辰科技');
        boxId = controller.snapshot!.categories.single.id;
        await controller.addCategory('官网改版', parentId: boxId);
        gridId = controller.snapshot!.categories.last.id;
        await controller.addCategory('云端实验室');
        otherBoxId = controller.snapshot!.categories.last.id;
        await controller.addItem(
          ItemDraft(
            categoryId: gridId,
            title: 'GitHub',
            username: 'alice',
            password: 'secret',
          ),
        );
        itemId = controller.snapshot!.items.single.id;
      });
      final sortedBoxIds = controller.snapshot!
          .categoriesInTreeOrder()
          .where((category) => category.parentId == null)
          .map((category) => category.id)
          .toList(growable: false);

      await tester.pumpWidget(
        AnimatedBuilder(
          animation: controller,
          builder: (context, _) => MaterialApp(
            theme: buildPwbTheme(Brightness.light),
            home: VaultHome(controller: controller, useMobileLayout: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Search sits above the 宝盒 tab strip.
      final searchFinder = find.byKey(const ValueKey<String>('mobile-search'));
      expect(searchFinder, findsOneWidget);
      expect(
        tester.getCenter(searchFinder).dy,
        lessThan(
          tester
              .getCenter(
                find.byKey(const ValueKey<String>('mobile-tab-__all__')),
              )
              .dy,
        ),
      );

      // Level 1 tabs for 宝盒, plus 全部/未分类.
      expect(
        find.byKey(const ValueKey<String>('mobile-tab-__all__')),
        findsOneWidget,
      );
      expect(find.byKey(ValueKey<String>('mobile-tab-$boxId')), findsOneWidget);
      expect(
        find.byKey(ValueKey<String>('mobile-tab-$otherBoxId')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('mobile-tab-__none__')),
        findsOneWidget,
      );
      expect(find.textContaining('公司'), findsNothing);
      expect(find.textContaining('项目'), findsNothing);

      // The add action opens the 宝盒 dialog.
      await tester.tap(find.byKey(const ValueKey<String>('mobile-add-box')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('新建宝盒'),
        ),
        findsOneWidget,
      );
      expect(find.text('宝盒名称'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      // The 三-lines button lists every tab and puts 管理 at the bottom.
      await tester.tap(find.byKey(const ValueKey<String>('mobile-tabs-menu')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('mobile-tabs-sheet')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('mobile-menu-tab-__all__')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey<String>('mobile-menu-tab-$boxId')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey<String>('mobile-menu-tab-$otherBoxId')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('mobile-menu-tab-__none__')),
        findsOneWidget,
      );
      final manageItem = find.byKey(
        const ValueKey<String>('mobile-menu-manage'),
      );
      expect(manageItem, findsOneWidget);
      expect(
        tester.getCenter(manageItem).dy,
        greaterThan(
          tester
              .getCenter(
                find.byKey(const ValueKey<String>('mobile-menu-tab-__none__')),
              )
              .dy,
        ),
      );
      await tester.tap(
        find.byKey(ValueKey<String>('mobile-menu-tab-$otherBoxId')),
      );
      await tester.pumpAndSettle();
      expect(find.text('格（0）'), findsOneWidget);
      expect(find.text('还没有格'), findsOneWidget);

      // Switching to a 宝盒 tab shows its level-2 格 cards.
      await tester.tap(find.byKey(ValueKey<String>('mobile-tab-$boxId')));
      await tester.pumpAndSettle();
      expect(find.text('格（1）'), findsOneWidget);
      expect(
        find.byKey(ValueKey<String>('mobile-grid-$gridId')),
        findsOneWidget,
      );
      expect(find.text('官网改版'), findsOneWidget);
      expect(find.text('GitHub'), findsNothing);

      // The level-2 add action opens the 格 dialog.
      await tester.tap(find.byKey(ValueKey<String>('mobile-add-grid-$boxId')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('新建格'),
        ),
        findsOneWidget,
      );
      expect(find.text('格名称'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      // 管理 is reachable from the same menu.
      await tester.tap(find.byKey(const ValueKey<String>('mobile-tabs-menu')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('mobile-menu-manage')),
      );
      await tester.pumpAndSettle();
      expect(find.text('管理宝盒与格'), findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();

      // Level 3 is the 签 list for the selected 格.
      await tester.tap(find.byKey(ValueKey<String>('mobile-grid-$gridId')));
      await tester.pumpAndSettle();
      expect(find.text('签'), findsOneWidget);
      expect(
        find.byKey(ValueKey<String>('mobile-item-$itemId')),
        findsOneWidget,
      );
      expect(find.text('GitHub'), findsOneWidget);

      // Creating a 签 uses the Android wording in the editor.
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byType(Dialog), matching: find.text('新建签')),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();

      // Opening a 签 uses the Android wording in the detail title.
      await tester.tap(find.byKey(ValueKey<String>('mobile-item-$itemId')));
      await tester.pumpAndSettle();
      expect(find.text('签详情'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Back returns from the 签 list to the 格 cards of the current 宝盒.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('格（1）'), findsOneWidget);
      expect(
        find.byKey(ValueKey<String>('mobile-grid-$gridId')),
        findsOneWidget,
      );

      // Swiping left/right switches to the next/previous tab.
      await tester.tap(
        find.byKey(const ValueKey<String>('mobile-tab-__all__')),
      );
      await tester.pumpAndSettle();
      expect(find.text('全部签'), findsOneWidget);

      // Tab pages are real PageView pages, so swiping slides between them.
      final swipeArea = find.byKey(const ValueKey<String>('mobile-tab-swipe'));
      final pageController = tester.widget<PageView>(swipeArea).controller!;
      final pageBefore = pageController.page!;
      await tester.drag(swipeArea, const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(pageController.page, closeTo(pageBefore + 1, 0.01));
      final firstBoxId = sortedBoxIds.first;
      expect(find.text(firstBoxId == boxId ? '格（1）' : '格（0）'), findsOneWidget);

      await tester.drag(swipeArea, const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(pageController.page, closeTo(pageBefore, 0.01));
      expect(find.text('全部签'), findsOneWidget);

      // Switching 宝盒 tabs shows another blank 格 card page.
      await tester.tap(find.byKey(ValueKey<String>('mobile-tab-$otherBoxId')));
      await tester.pumpAndSettle();
      expect(find.text('格（0）'), findsOneWidget);
      expect(find.text('还没有格'), findsOneWidget);

      // Utility tabs remain available: 未分类 and 全部.
      await tester.tap(
        find.byKey(const ValueKey<String>('mobile-tab-__none__')),
      );
      await tester.pumpAndSettle();
      expect(find.text('没有未分类的签'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('mobile-tab-__all__')),
      );
      await tester.pumpAndSettle();
      expect(find.text('全部签'), findsOneWidget);
      expect(
        find.byKey(ValueKey<String>('mobile-item-$itemId')),
        findsOneWidget,
      );

      // Search stays available and searches every 宝盒.
      await tester.enterText(searchFinder, 'GitHub');
      await tester.pumpAndSettle();
      expect(find.text('搜索结果'), findsOneWidget);
      expect(
        find.byKey(ValueKey<String>('mobile-item-$itemId')),
        findsOneWidget,
      );
      expect(find.text('星辰科技 / 官网改版'), findsOneWidget);

      // Back clears search first and returns to the current tab content.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('搜索结果'), findsNothing);
      expect(find.text('全部签'), findsOneWidget);

      expect(find.textContaining('条目'), findsNothing);
      expect(find.textContaining('项目'), findsNothing);
      expect(find.textContaining('公司'), findsNothing);

      await tester.runAsync(controller.lock);
    },
    skip:
        Platform.environment['LUNABOX_APPDATA'] == null ||
        Platform.environment['LUNABOX_APPDATA']!.isEmpty,
  );
}
