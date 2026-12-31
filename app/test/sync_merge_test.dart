import 'package:flutter_test/flutter_test.dart';
import 'package:lunabox/src/core/vault_api.dart';

const _password = 'correct horse battery staple';

void main() {
  test('merge_snapshot unions two devices and is idempotent', () async {
    final api = await VaultApi.create();
    final created = await api.call(<String, Object?>{
      'op': 'create_vault',
      'password': _password,
    });
    final sessionA = created['session_id'] as int;
    final baseBytes = created['bytes'] as String;
    final unlocked = await api.call(<String, Object?>{
      'op': 'unlock',
      'password': _password,
      'bytes': baseBytes,
    });
    final sessionB = unlocked['session_id'] as int;

    await api.call(<String, Object?>{
      'op': 'add_item',
      'session_id': sessionA,
      'item': <String, Object?>{
        'category_id': null,
        'title': 'Only A',
        'username': 'a',
        'password': 'secret-a',
        'url': '',
        'notes': '',
        'tags': <String>[],
        'favorite': false,
      },
    });
    await api.call(<String, Object?>{
      'op': 'add_item',
      'session_id': sessionB,
      'item': <String, Object?>{
        'category_id': null,
        'title': 'Only B',
        'username': 'b',
        'password': 'secret-b',
        'url': '',
        'notes': '',
        'tags': <String>[],
        'favorite': false,
      },
    });
    final bBytes =
        (await api.call(<String, Object?>{
              'op': 'to_bytes',
              'session_id': sessionB,
            }))['bytes']
            as String;

    final merged = await api.call(<String, Object?>{
      'op': 'merge_snapshot',
      'session_id': sessionA,
      'bytes': bBytes,
    });
    final report = merged['report'] as Map<String, dynamic>;
    final snapshot = merged['snapshot'] as Map<String, dynamic>;
    expect(report['changed'], isTrue);
    expect(report['local_newer'], isTrue);
    expect((snapshot['items'] as List<dynamic>).length, 2);
    expect((report['items_added'] as int), 1);

    final again = await api.call(<String, Object?>{
      'op': 'merge_snapshot',
      'session_id': sessionA,
      'bytes': bBytes,
    });
    expect((again['report'] as Map<String, dynamic>)['changed'], isFalse);
    expect((again['report'] as Map<String, dynamic>)['local_newer'], isTrue);

    await api.call(<String, Object?>{'op': 'lock', 'session_id': sessionA});
    await api.call(<String, Object?>{'op': 'lock', 'session_id': sessionB});
  });
}
