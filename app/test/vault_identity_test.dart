import 'package:flutter_test/flutter_test.dart';
import 'package:lunabox/src/core/vault_api.dart';

const _password = 'correct horse battery staple';

void main() {
  test('inspect reads identity and merge rejects another vault', () async {
    final api = await VaultApi.create();
    final a = await api.call(<String, Object?>{
      'op': 'create_vault',
      'password': _password,
    });
    final b = await api.call(<String, Object?>{
      'op': 'create_vault',
      'password': _password,
    });

    final inspected = await api.call(<String, Object?>{
      'op': 'inspect_vault',
      'bytes': b['bytes'],
    });
    expect(inspected['vault_id'], b['vault_id']);
    expect(inspected['vault_id'], isNot(a['vault_id']));
    expect(inspected.containsKey('items'), isFalse);

    await expectLater(
      api.call(<String, Object?>{
        'op': 'merge_snapshot',
        'session_id': a['session_id'],
        'bytes': b['bytes'],
      }),
      throwsA(
        isA<VaultApiException>()
            .having((error) => error.code, 'code', 'invalid_input')
            .having(
              (error) => error.message,
              'message',
              contains('vault id mismatch'),
            ),
      ),
    );

    await api.call(<String, Object?>{
      'op': 'lock',
      'session_id': a['session_id'],
    });
    await api.call(<String, Object?>{
      'op': 'lock',
      'session_id': b['session_id'],
    });
  });
}
