import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

const int defaultSyncIntervalSeconds = 300;

/// Selectable automatic check intervals. Zero keeps the event triggers
/// (unlock, returning to the foreground and manual sync) but disables the
/// periodic list request.
const List<int> syncIntervalOptions = <int>[0, 60, 300, 900];

/// Local-only sync bookkeeping. It contains no vault plaintext or secrets; only
/// file names, timestamps and the vault id are stored here.
class VaultSyncState {
  VaultSyncState({
    required this.vaultId,
    this.autoSync = true,
    this.intervalSeconds = defaultSyncIntervalSeconds,
    Set<String>? seenRemote,
    this.lastSyncAt,
    this.lastUploaded,
    this.dirty = false,
    this.rebasePending = false,
    this.forceUpload = false,
  }) : seenRemote = seenRemote ?? <String>{};

  String vaultId;
  bool autoSync;
  int intervalSeconds;
  final Set<String> seenRemote;
  int? lastSyncAt;
  String? lastUploaded;
  bool dirty;

  /// After a restore the restored file is authoritative: upload it once
  /// without pulling older remote snapshots first.
  bool rebasePending;

  /// Set after a master-password change so the next sync uploads a fresh
  /// snapshot header even though the payload content did not change.
  bool forceUpload;

  Map<String, Object?> toJson() {
    final seen = seenRemote.toList()..sort();
    return <String, Object?>{
      'vault_id': vaultId,
      'auto_sync': autoSync,
      'interval_seconds': intervalSeconds,
      'seen_remote': seen,
      'last_sync_at': lastSyncAt,
      'last_uploaded': lastUploaded,
      'dirty': dirty,
      'rebase_pending': rebasePending,
      'force_upload': forceUpload,
    };
  }

  factory VaultSyncState.fromJson(Map<String, dynamic> json) {
    final rawInterval = json['interval_seconds'];
    final interval =
        rawInterval is int && syncIntervalOptions.contains(rawInterval)
        ? rawInterval
        : defaultSyncIntervalSeconds;
    return VaultSyncState(
      vaultId: json['vault_id'] as String? ?? '',
      autoSync: json['auto_sync'] as bool? ?? true,
      intervalSeconds: interval,
      seenRemote: <String>{
        for (final name in (json['seen_remote'] as List<dynamic>? ?? const []))
          if (name is String) name,
      },
      lastSyncAt: json['last_sync_at'] as int?,
      lastUploaded: json['last_uploaded'] as String?,
      dirty: json['dirty'] as bool? ?? false,
      rebasePending: json['rebase_pending'] as bool? ?? false,
      forceUpload: json['force_upload'] as bool? ?? false,
    );
  }
}

class VaultSyncStateStore {
  static File _file(String supportDirectory) =>
      File(p.join(supportDirectory, 'webdav_sync.json'));

  static Future<VaultSyncState?> load(String supportDirectory) async {
    final file = _file(supportDirectory);
    if (!await file.exists()) return null;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return null;
      final state = VaultSyncState.fromJson(decoded);
      return state.vaultId.isEmpty ? null : state;
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(
    String supportDirectory,
    VaultSyncState state,
  ) async {
    final file = _file(supportDirectory);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode(state.toJson()), flush: true);
    if (await file.exists()) {
      await file.delete();
    }
    await temp.rename(file.path);
  }
}
