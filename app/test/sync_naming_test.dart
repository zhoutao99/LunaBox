import 'package:flutter_test/flutter_test.dart';
import 'package:lunabox/src/backup/sync_naming.dart';

void main() {
  test('sync snapshots are scoped to their own password library', () {
    const vaultA = 'aaaaaaaa-1111-2222-3333-444444444444';
    const vaultB = 'bbbbbbbb-1111-2222-3333-444444444444';
    final prefixA = syncSnapshotPrefixForVault(vaultA);
    expect(prefixA, 'sync-aaaaaaaa-');

    final aSnapshot = '${prefixA}1234567890.pwb';
    expect(isSyncSnapshotForVault(aSnapshot, vaultA), isTrue);
    expect(isSyncSnapshotForVault(aSnapshot, vaultB), isFalse);
    expect(isForeignSyncSnapshot(aSnapshot, vaultA), isFalse);
    expect(isForeignSyncSnapshot(aSnapshot, vaultB), isTrue);
    expect(
      isForeignSyncSnapshot('lunabox-20261229-101530.pwb', vaultB),
      isFalse,
    );
  });
}
