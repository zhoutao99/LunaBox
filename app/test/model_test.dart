import 'package:flutter_test/flutter_test.dart';
import 'package:lunabox/src/core/models.dart';

void main() {
  test('snapshot models parse native JSON', () {
    final snapshot = VaultSnapshot.fromJson(<String, dynamic>{
      'vault_id': 'vault-1',
      'created_at': 10,
      'updated_at': 20,
      'settings': <String, dynamic>{
        'auto_lock_seconds': 120,
        'clipboard_clear_seconds': 15,
      },
      'categories': <dynamic>[
        <String, dynamic>{
          'id': 'category-1',
          'name': '工作',
          'sort_order': 0,
          'created_at': 1,
          'updated_at': 2,
        },
      ],
      'items': <dynamic>[
        <String, dynamic>{
          'id': 'item-1',
          'category_id': 'category-1',
          'type': 'login',
          'title': 'GitHub',
          'username': 'alice',
          'password': 'secret',
          'url': 'https://github.com',
          'notes': '',
          'tags': <dynamic>['dev'],
          'favorite': true,
          'created_at': 1,
          'updated_at': 2,
        },
      ],
    });

    expect(snapshot.vaultId, 'vault-1');
    expect(snapshot.settings.clipboardClearSeconds, 15);
    expect(snapshot.categories.single.name, '工作');
    expect(snapshot.items.single.password, 'secret');
    expect(snapshot.categoryById('category-1')?.name, '工作');
  });

  test('item draft serializes to the native contract', () {
    final draft = ItemDraft(
      categoryId: 'category-1',
      title: 'GitHub',
      username: 'alice',
      password: 'secret',
      url: 'https://github.com',
      notes: 'note',
      tags: <String>['dev'],
      favorite: true,
    );
    final json = draft.toJson();
    expect(json['category_id'], 'category-1');
    expect(json['type'], 'login');
    expect(json['title'], 'GitHub');
    expect(json['password'], 'secret');
  });

  test('category hierarchy helpers handle three levels and legacy data', () {
    final snapshot = VaultSnapshot.fromJson(<String, dynamic>{
      'vault_id': 'vault-1',
      'categories': <dynamic>[
        <String, dynamic>{
          'id': 'work',
          'name': '工作',
          'sort_order': 0,
          'created_at': 1,
          'updated_at': 2,
        },
        <String, dynamic>{
          'id': 'project',
          'name': '项目',
          'parent_id': 'work',
          'sort_order': 0,
          'created_at': 1,
          'updated_at': 2,
        },
        <String, dynamic>{
          'id': 'backend',
          'name': '后端',
          'parent_id': 'project',
          'sort_order': 0,
          'created_at': 1,
          'updated_at': 2,
        },
      ],
    });

    expect(snapshot.categoryById('work')?.parentId, isNull);
    expect(snapshot.categoryDepth('work'), 1);
    expect(snapshot.categoryDepth('backend'), 3);
    expect(snapshot.categoryPath('backend'), '工作 / 项目 / 后端');
    expect(snapshot.categorySubtreeIds('work'), <String>{
      'work',
      'project',
      'backend',
    });
    expect(
      snapshot.categoriesInTreeOrder().map((category) => category.id).toList(),
      <String>['work', 'project', 'backend'],
    );
  });
}
