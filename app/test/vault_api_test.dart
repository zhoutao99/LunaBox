import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:lunabox/src/core/vault_api.dart';

const _password = 'correct horse battery staple';

void main() {
  test('Dart FFI bridge shares sessions across isolates', () async {
    final api = await VaultApi.create();
    final directory = Directory(
      p.join('build', 'ffi-test-${DateTime.now().microsecondsSinceEpoch}'),
    );
    await directory.create(recursive: true);
    final vaultPath = p.join(directory.path, 'lunabox.pwb');

    final created = await api.call(<String, Object?>{
      'op': 'create_vault',
      'password': _password,
    });
    final sessionId = created['session_id'] as int;
    final recoveryCode = created['recovery_code'] as String;
    expect(recoveryCode.replaceAll('-', '').length, 52);

    await api.call(<String, Object?>{
      'op': 'save_file',
      'session_id': sessionId,
      'path': vaultPath,
    });
    final savedBytes = await File(vaultPath).readAsBytes();
    expect(savedBytes.length, greaterThan(100));

    final unlocked = await api.call(<String, Object?>{
      'op': 'unlock',
      'password': _password,
      'bytes': base64Encode(savedBytes),
    });
    final unlockedSession = unlocked['session_id'] as int;
    expect((unlocked['snapshot'] as Map<String, dynamic>)['items'], isEmpty);

    await api.call(<String, Object?>{
      'op': 'add_item',
      'session_id': unlockedSession,
      'item': <String, Object?>{
        'category_id': null,
        'type': 'login',
        'title': 'GitHub',
        'username': 'alice',
        'password': 'secret',
        'url': 'https://github.com',
        'notes': '',
        'tags': <String>[],
        'favorite': false,
      },
    });

    final exported = await api.call(<String, Object?>{
      'op': 'to_bytes',
      'session_id': unlockedSession,
    });
    final finalUnlocked = await api.call(<String, Object?>{
      'op': 'unlock',
      'password': _password,
      'bytes': exported['bytes'],
    });
    final snapshot = finalUnlocked['snapshot'] as Map<String, dynamic>;
    expect((snapshot['items'] as List<dynamic>).length, 1);
    expect((snapshot['items'] as List<dynamic>).first['title'], 'GitHub');

    await api.call(<String, Object?>{'op': 'lock', 'session_id': sessionId});
    await api.call(<String, Object?>{
      'op': 'lock',
      'session_id': unlockedSession,
    });
    await api.call(<String, Object?>{
      'op': 'lock',
      'session_id': finalUnlocked['session_id'],
    });
    await directory.delete(recursive: true);
  });
}
