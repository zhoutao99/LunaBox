import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lunabox/src/backup/sync_state.dart';
import 'package:path/path.dart' as p;

void main() {
  test('sync state defaults to a five minute check and roundtrips', () async {
    final legacy = VaultSyncState.fromJson(<String, dynamic>{
      'vault_id': 'vault-1',
      'seen_remote': <String>['sync-abc-1.pwb'],
    });
    expect(legacy.autoSync, isTrue);
    expect(legacy.intervalSeconds, 300);
    expect(legacy.dirty, isFalse);

    final directory = await Directory.systemTemp.createTemp('lunabox-sync-');
    addTearDown(() => directory.delete(recursive: true));
    final saved = VaultSyncState(
      vaultId: 'vault-1',
      autoSync: false,
      intervalSeconds: 900,
      seenRemote: <String>{'sync-abc-1.pwb', 'sync-abc-2.pwb'},
      lastSyncAt: 123,
      lastUploaded: 'sync-abc-2.pwb',
      dirty: true,
      rebasePending: true,
      forceUpload: true,
    );
    await VaultSyncStateStore.save(directory.path, saved);
    final loaded = await VaultSyncStateStore.load(directory.path);
    expect(loaded, isNotNull);
    expect(loaded!.vaultId, 'vault-1');
    expect(loaded.autoSync, isFalse);
    expect(loaded.intervalSeconds, 900);
    expect(loaded.seenRemote, <String>{'sync-abc-1.pwb', 'sync-abc-2.pwb'});
    expect(loaded.lastSyncAt, 123);
    expect(loaded.lastUploaded, 'sync-abc-2.pwb');
    expect(loaded.dirty, isTrue);
    expect(loaded.rebasePending, isTrue);
    expect(loaded.forceUpload, isTrue);
    expect(
      File(p.join(directory.path, 'webdav_sync.json')).existsSync(),
      isTrue,
    );
  });
}
