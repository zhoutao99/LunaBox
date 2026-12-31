import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lunabox/src/core/models.dart';
import 'package:lunabox/src/core/vault_controller.dart';

VaultSnapshot _treeSnapshot() {
  return const VaultSnapshot(
    vaultId: 'vault',
    createdAt: 0,
    updatedAt: 0,
    settings: VaultSettings(autoLockSeconds: 300, clipboardClearSeconds: 30),
    categories: <VaultCategory>[
      VaultCategory(
        id: 'root',
        name: '工作',
        sortOrder: 0,
        createdAt: 0,
        updatedAt: 0,
      ),
      VaultCategory(
        id: 'child',
        name: '项目',
        parentId: 'root',
        sortOrder: 0,
        createdAt: 0,
        updatedAt: 0,
      ),
      VaultCategory(
        id: 'grand',
        name: '后端',
        parentId: 'child',
        sortOrder: 0,
        createdAt: 0,
        updatedAt: 0,
      ),
      VaultCategory(
        id: 'other',
        name: '生活',
        sortOrder: 1,
        createdAt: 0,
        updatedAt: 0,
      ),
    ],
    items: <VaultItem>[],
  );
}

void main() {
  test('snapshot exposes child detection for collapsible trees', () {
    final snapshot = _treeSnapshot();
    expect(snapshot.categoryHasChildren('root'), isTrue);
    expect(snapshot.categoryHasChildren('grand'), isFalse);
    expect(snapshot.categoryHasChildren('non-existent'), isFalse);
    expect(snapshot.categoriesInTreeOrder().map((c) => c.name), <String>[
      '工作',
      '项目',
      '后端',
      '生活',
    ]);
  });

  test('collapsing an ancestor hides every descendant level', () {
    final snapshot = _treeSnapshot();
    expect(
      snapshot
          .categoriesVisibleWhenCollapsed(<String>{'root'})
          .map((c) => c.name),
      <String>['工作', '生活'],
    );
    expect(
      snapshot
          .categoriesVisibleWhenCollapsed(<String>{'child'})
          .map((c) => c.name),
      <String>['工作', '项目', '生活'],
    );
    expect(
      snapshot
          .categoriesVisibleWhenCollapsed(<String>{'root', 'child'})
          .map((c) => c.name),
      <String>['工作', '生活'],
    );
    expect(snapshot.categoriesVisibleWhenCollapsed(<String>{}).length, 4);
  });

  test('controller toggles and tracks collapsed categories', () async {
    final controller = VaultController();
    expect(controller.isCategoryCollapsed('root'), isFalse);

    await controller.toggleCategoryCollapsed('root');
    expect(controller.isCategoryCollapsed('root'), isTrue);
    expect(controller.collapsedCategoryIds, <String>{'root'});

    await controller.setCategoriesCollapsed(<String>[
      'root',
      'child',
    ], collapsed: true);
    expect(controller.collapsedCategoryIds, <String>{'root', 'child'});

    await controller.setCategoriesCollapsed(<String>['root'], collapsed: false);
    expect(controller.collapsedCategoryIds, <String>{'child'});

    await controller.toggleCategoryCollapsed('child');
    expect(controller.collapsedCategoryIds, isEmpty);
  });

  test(
    'collapsed categories persist across controller restarts',
    () async {
      final first = VaultController();
      await first.initialize();
      await first.setCategoriesCollapsed(<String>['root'], collapsed: true);

      final second = VaultController();
      await second.initialize();
      expect(second.isCategoryCollapsed('root'), isTrue);
    },
    skip: () {
      final isolated = Platform.environment['LUNABOX_APPDATA'];
      return isolated == null || isolated.isEmpty
          ? 'Set LUNABOX_APPDATA to isolate the preferences file'
          : false;
    }(),
  );
}
