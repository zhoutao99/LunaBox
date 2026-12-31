import 'webdav_client.dart';

/// The short vault-id prefix used by automatic sync snapshots. This identity is
/// intentionally an implementation detail; users only see one password
/// library and should not need to manage multiple vault lineages.
String syncSnapshotPrefixForVault(String vaultId) {
  final compact = vaultId.replaceAll('-', '');
  final short = compact.length >= 8 ? compact.substring(0, 8) : compact;
  return 'sync-$short-';
}

bool isSyncSnapshotForVault(String name, String vaultId) {
  return name.startsWith(syncSnapshotPrefixForVault(vaultId)) &&
      name.toLowerCase().endsWith('.pwb');
}

/// Sync snapshots from a different password library in the same directory.
/// They are never merged into the current library.
bool isForeignSyncSnapshot(String name, String vaultId) {
  return isSyncSnapshotName(name) &&
      !name.startsWith(syncSnapshotPrefixForVault(vaultId));
}
