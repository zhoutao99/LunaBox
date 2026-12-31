import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/vault_api.dart';
import '../core/vault_controller.dart';
import 'sync_naming.dart';
import 'sync_state.dart';
import 'webdav_client.dart';
import 'webdav_config_store.dart';

/// Quasi-real-time sync over WebDAV.
///
/// The cloud stays a dumb store of encrypted snapshots. This manager only
/// sends one PROPFIND per check, skips downloads when no unseen sync snapshot
/// exists, and uploads only when local data changed. Automatic checks default
/// to five minutes and can be disabled to protect small WebDAV request quotas.
class VaultSyncManager extends ChangeNotifier {
  VaultSyncManager(this._controller);

  final VaultController _controller;

  static const Duration _pushDebounce = Duration(seconds: 5);
  static const Duration _foregroundThrottle = Duration(seconds: 30);
  static const int _cleanupThreshold = 30;
  static const int _retainedSnapshots = 20;

  VaultSyncState? _state;
  bool _loaded = false;
  bool _hasConfig = false;
  bool _directoryReady = false;
  String? _configKey;
  bool _syncing = false;
  bool _pendingSync = false;
  Timer? _periodicTimer;
  Timer? _pushTimer;
  DateTime? _backoffUntil;
  DateTime? _lastAutoAttempt;
  int _failureCount = 0;
  int _localChangeGeneration = 0;
  String? _lastError;
  String? _lastMessage;
  Future<void> _persistQueue = Future<void>.value();

  bool get loaded => _loaded;
  bool get busy => _syncing;
  bool get autoSync => _state?.autoSync ?? true;
  int get intervalSeconds =>
      _state?.intervalSeconds ?? defaultSyncIntervalSeconds;
  int? get lastSyncAt => _state?.lastSyncAt;
  String? get lastError => _lastError;
  String? get lastMessage => _lastMessage;
  bool get hasConfig => _hasConfig;
  bool get dirty => _state?.dirty ?? false;
  String? get lastUploaded => _state?.lastUploaded;
  bool get forceUploadPending => _state?.forceUpload ?? false;

  String? get _supportDirectory {
    final vaultPath = _controller.vaultPath;
    if (vaultPath == null) return null;
    return p.dirname(vaultPath);
  }

  Future<void> load() async {
    if (_loaded) return;
    final directory = _supportDirectory;
    if (directory != null) {
      _state = await VaultSyncStateStore.load(directory);
    }
    await _refreshConfigAvailability();
    _loaded = true;
    notifyListeners();
  }

  VaultSyncState? _ensureStateForCurrentVault() {
    final vaultId = _controller.snapshot?.vaultId;
    if (vaultId == null) return _state;
    final existing = _state;
    if (existing != null && existing.vaultId == vaultId) {
      return existing;
    }
    final fresh = VaultSyncState(
      vaultId: vaultId,
      autoSync: existing?.autoSync ?? true,
      intervalSeconds: existing?.intervalSeconds ?? defaultSyncIntervalSeconds,
      dirty: true,
    );
    _state = fresh;
    unawaited(_persist());
    return fresh;
  }

  Future<void> _persist() async {
    final state = _state;
    final directory = _supportDirectory;
    if (state == null || directory == null) return;
    final snapshot = VaultSyncState.fromJson(state.toJson());
    _persistQueue = _persistQueue.then((_) async {
      try {
        await VaultSyncStateStore.save(directory, snapshot);
      } catch (_) {
        // Sync bookkeeping is best effort; the vault itself is already saved.
      }
    });
    await _persistQueue;
  }

  Future<void> _refreshConfigAvailability() async {
    final directory = _supportDirectory;
    if (directory == null) {
      _hasConfig = false;
      return;
    }
    try {
      final config = await WebDavConfigStore.load(directory);
      final protectedPassword = await WebDavConfigStore.readProtectedPassword(
        directory,
      );
      _hasConfig =
          config.serverUrl.trim().isNotEmpty &&
          protectedPassword != null &&
          protectedPassword.isNotEmpty;
    } catch (_) {
      _hasConfig = false;
    }
  }

  Future<WebDavConfig?> _loadConfig() async {
    final directory = _supportDirectory;
    if (directory == null) return null;
    final base = await WebDavConfigStore.load(directory);
    if (base.serverUrl.trim().isEmpty) return null;
    final protectedPassword = await WebDavConfigStore.readProtectedPassword(
      directory,
    );
    if (protectedPassword == null || protectedPassword.isEmpty) return null;
    final password = await _controller.unprotectSecret(protectedPassword);
    if (password == null || password.isEmpty) return null;
    return WebDavConfig(
      serverUrl: base.serverUrl.trim(),
      username: base.username.trim(),
      password: password,
      directory: base.directory.trim().isEmpty
          ? 'PasswordVault'
          : base.directory.trim(),
    );
  }

  void _restartTimer() {
    _periodicTimer?.cancel();
    _periodicTimer = null;
    final state = _state;
    if (!_loaded ||
        !_hasConfig ||
        state == null ||
        !state.autoSync ||
        state.intervalSeconds <= 0 ||
        !_controller.isUnlocked) {
      return;
    }
    _periodicTimer = Timer.periodic(
      Duration(seconds: state.intervalSeconds),
      (_) => unawaited(_runSync(reason: 'timer')),
    );
  }

  void onUnlocked() {
    unawaited(_handleUnlocked());
  }

  Future<void> _handleUnlocked() async {
    if (!_loaded) await load();
    final state = _ensureStateForCurrentVault();
    await _refreshConfigAvailability();
    _restartTimer();
    notifyListeners();
    if (state == null || !state.autoSync || !_hasConfig) return;
    await _runSync(reason: 'unlock', force: true);
  }

  void onLocked() {
    _periodicTimer?.cancel();
    _periodicTimer = null;
    _pushTimer?.cancel();
    _pushTimer = null;
    _pendingSync = false;
  }

  void onAppResumed() {
    if (!_controller.isUnlocked) return;
    final state = _ensureStateForCurrentVault();
    if (state == null || !state.autoSync || !_hasConfig) return;
    final now = DateTime.now();
    if (_lastAutoAttempt != null &&
        now.difference(_lastAutoAttempt!) < _foregroundThrottle) {
      return;
    }
    unawaited(_runSync(reason: 'resume'));
  }

  void onLocalChanged() {
    _localChangeGeneration += 1;
    final state = _ensureStateForCurrentVault();
    if (state == null) return;
    if (!state.dirty) {
      state.dirty = true;
      unawaited(_persist());
    }
    notifyListeners();
    _pushTimer?.cancel();
    _pushTimer = null;
    if (!_controller.isUnlocked || !_hasConfig || !state.autoSync) {
      return;
    }
    _pushTimer = Timer(_pushDebounce, () {
      unawaited(_runSync(reason: 'local-change', force: true));
    });
  }

  /// Called after the local master-password wrapper changed. The payload may
  /// be identical to the cloud copy, so force one upload to publish the new
  /// header. The flag survives failures and offline periods.
  void onPasswordChanged() {
    unawaited(_handlePasswordChanged());
  }

  Future<void> _handlePasswordChanged() async {
    if (!_loaded) await load();
    final state = _ensureStateForCurrentVault();
    if (state == null) return;
    state.dirty = true;
    state.forceUpload = true;
    await _persist();
    notifyListeners();
    await _refreshConfigAvailability();
    if (_controller.isUnlocked && _hasConfig && state.autoSync) {
      await _runSync(reason: 'password-changed', force: true);
    }
  }

  void onConfigChanged({bool syncNow = true}) {
    _directoryReady = false;
    _configKey = null;
    unawaited(_handleConfigChanged(syncNow));
  }

  Future<void> _handleConfigChanged(bool syncNow) async {
    if (!_loaded) await load();
    final state = _ensureStateForCurrentVault();
    await _refreshConfigAvailability();
    _restartTimer();
    notifyListeners();
    if (syncNow &&
        state != null &&
        state.autoSync &&
        _hasConfig &&
        _controller.isUnlocked) {
      await _runSync(reason: 'config', force: true);
    }
  }

  /// Called after a full restore. The restored vault becomes the new source of
  /// truth and is uploaded once without pulling older remote snapshots first.
  void onRestored(String vaultId) {
    unawaited(_handleRestored(vaultId));
  }

  Future<void> _handleRestored(String vaultId) async {
    if (!_loaded) await load();
    _pushTimer?.cancel();
    _pushTimer = null;
    final previous = _state;
    final sameVault = previous != null && previous.vaultId == vaultId;
    _state = VaultSyncState(
      vaultId: vaultId,
      autoSync: previous?.autoSync ?? true,
      intervalSeconds: previous?.intervalSeconds ?? defaultSyncIntervalSeconds,
      seenRemote: sameVault ? previous.seenRemote : <String>{},
      lastSyncAt: sameVault ? previous.lastSyncAt : null,
      lastUploaded: sameVault ? previous.lastUploaded : null,
      dirty: true,
      rebasePending: true,
    );
    _lastError = null;
    _lastMessage = '已恢复本机密码库，等待上传同步快照。';
    await _persist();
    await _refreshConfigAvailability();
    _restartTimer();
    notifyListeners();
    final state = _state;
    if (state != null &&
        state.autoSync &&
        _hasConfig &&
        _controller.isUnlocked) {
      await _runSync(reason: 'restore', force: true);
    }
  }

  Future<void> setAutoSync(bool value) async {
    if (!_loaded) await load();
    final state = _ensureStateForCurrentVault();
    if (state == null) return;
    state.autoSync = value;
    if (!value) {
      _pushTimer?.cancel();
      _pushTimer = null;
      _pendingSync = false;
    }
    await _persist();
    _restartTimer();
    notifyListeners();
    if (value && _hasConfig && _controller.isUnlocked && state.dirty) {
      unawaited(_runSync(reason: 'auto-enabled', force: true));
    }
  }

  Future<void> setIntervalSeconds(int value) async {
    if (!syncIntervalOptions.contains(value)) return;
    if (!_loaded) await load();
    final state = _ensureStateForCurrentVault();
    if (state == null) return;
    state.intervalSeconds = value;
    await _persist();
    _restartTimer();
    notifyListeners();
  }

  Future<void> syncNowManual() async {
    if (!_loaded) await load();
    _lastError = null;
    _failureCount = 0;
    _backoffUntil = null;
    await _runSync(reason: 'manual', force: true, ignoreAuto: true);
    _restartTimer();
  }

  bool _isCurrentSession(int sessionId) =>
      _controller.isUnlocked && _controller.sessionId == sessionId;

  String _syncPrefix(String vaultId) {
    return syncSnapshotPrefixForVault(vaultId);
  }

  Duration _backoffDuration() {
    final minutes = switch (_failureCount) {
      <= 1 => 1,
      2 => 5,
      _ => 15,
    };
    return Duration(minutes: minutes);
  }

  int _nowUnix() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  String _describeError(Object error) {
    if (error is WebDavException) return error.toString();
    if (error is VaultApiException) {
      if (error.code == 'invalid_input' &&
          error.message.contains('vault id mismatch')) {
        return '云端快照属于其他密码库，已跳过。';
      }
      return error.message;
    }
    return error.toString();
  }

  Future<void> _runSync({
    required String reason,
    bool force = false,
    bool ignoreAuto = false,
  }) async {
    if (!_controller.isUnlocked) return;
    final sessionId = _controller.sessionId;
    if (sessionId == null) return;
    if (!_loaded) await load();
    final state = _ensureStateForCurrentVault();
    if (state == null) return;
    if (!ignoreAuto && !state.autoSync) return;
    if (_syncing) {
      if (force) _pendingSync = true;
      return;
    }
    if (!force &&
        _backoffUntil != null &&
        DateTime.now().isBefore(_backoffUntil!)) {
      return;
    }
    _syncing = true;
    _lastAutoAttempt = DateTime.now();
    _lastError = null;
    notifyListeners();
    try {
      await _refreshConfigAvailability();
      if (!_hasConfig) {
        if (reason == 'manual') {
          _lastError = '请先填写并保存 WebDAV 配置。';
        }
        _restartTimer();
        return;
      }
      final config = await _loadConfig();
      if (config == null) {
        _lastError = 'WebDAV 密码需要重新输入并保存。';
        return;
      }
      final client = WebDavClient(config);
      final configKey =
          '${config.serverUrl}|${config.directory}|${config.username}';
      if (_configKey != configKey) {
        _configKey = configKey;
        _directoryReady = false;
      }
      if (state.rebasePending) {
        // Treat snapshots that already existed at restore time as the old
        // baseline so they cannot immediately undo an intentional rollback.
        try {
          final existing = await client.listBackups(
            ensureParent: !_directoryReady,
          );
          _directoryReady = true;
          final prefix = _syncPrefix(state.vaultId);
          for (final backup in existing) {
            if (backup.name.startsWith(prefix)) {
              state.seenRemote.add(backup.name);
            }
          }
          await _persist();
        } on WebDavException catch (error) {
          if (error.statusCode != 404) rethrow;
          await client.ensureDirectory();
          _directoryReady = true;
          final existing = await client.listBackups(ensureParent: false);
          final prefix = _syncPrefix(state.vaultId);
          for (final backup in existing) {
            if (backup.name.startsWith(prefix)) {
              state.seenRemote.add(backup.name);
            }
          }
          await _persist();
        }
        await _uploadCurrent(
          client,
          state,
          ensureDirectory: !_directoryReady,
          sessionId: sessionId,
        );
      } else {
        await _runFullSync(
          client,
          state,
          sessionId: sessionId,
          verifyLatestSeen: reason == 'manual',
        );
      }
      _failureCount = 0;
      _backoffUntil = null;
      notifyListeners();
    } catch (error) {
      _failureCount += 1;
      _lastError = _describeError(error);
      _backoffUntil = DateTime.now().add(_backoffDuration());
      await _persist();
      notifyListeners();
    } finally {
      _syncing = false;
      notifyListeners();
      if (_pendingSync) {
        _pendingSync = false;
        unawaited(_runSync(reason: 'queued', force: true));
      }
    }
  }

  Future<void> _runFullSync(
    WebDavClient client,
    VaultSyncState state, {
    required int sessionId,
    required bool verifyLatestSeen,
  }) async {
    List<WebDavBackup> backups;
    try {
      backups = await client.listBackups(ensureParent: !_directoryReady);
      _directoryReady = true;
    } on WebDavException catch (error) {
      if (error.statusCode != 404) rethrow;
      await client.ensureDirectory();
      _directoryReady = true;
      backups = await client.listBackups(ensureParent: false);
    }
    if (!_isCurrentSession(sessionId)) return;

    final prefix = _syncPrefix(state.vaultId);
    final syncFiles = backups
        .where(
          (backup) =>
              backup.name.startsWith(prefix) &&
              backup.name.toLowerCase().endsWith('.pwb'),
        )
        .toList();
    syncFiles.sort((a, b) {
      final aTime = a.modified?.toUtc().millisecondsSinceEpoch ?? 0;
      final bTime = b.modified?.toUtc().millisecondsSinceEpoch ?? 0;
      final byTime = aTime.compareTo(bTime);
      return byTime != 0 ? byTime : a.name.compareTo(b.name);
    });
    final unseen = syncFiles
        .where((backup) => !state.seenRemote.contains(backup.name))
        .toList();
    if (syncFiles.isEmpty) {
      await _ensureFirstUploadBelongsToCurrentLibrary(
        client,
        state,
        backups,
        sessionId,
      );
      if (!_isCurrentSession(sessionId)) return;
    }

    var mergedSnapshots = 0;
    var localNewerAny = false;
    final wasDirty = state.dirty;
    var added = 0;
    var updated = 0;
    var deleted = 0;
    var conflicts = 0;
    _lastError = null;

    void applyReport(Map<String, dynamic> report) {
      final changed = report['changed'] as bool? ?? false;
      localNewerAny =
          localNewerAny || (report['local_newer'] as bool? ?? false);
      if (changed) state.dirty = true;
      added +=
          (report['items_added'] as int? ?? 0) +
          (report['categories_added'] as int? ?? 0);
      updated +=
          (report['items_updated'] as int? ?? 0) +
          (report['categories_updated'] as int? ?? 0);
      deleted +=
          (report['items_deleted'] as int? ?? 0) +
          (report['categories_deleted'] as int? ?? 0);
      conflicts += report['conflicts'] as int? ?? 0;
    }

    for (final backup in unseen) {
      final report = await _mergeRemoteSnapshot(
        client,
        backup.name,
        state,
        sessionId,
      );
      if (!_isCurrentSession(sessionId)) return;
      if (report == null) continue;
      applyReport(report);
      mergedSnapshots += 1;
    }
    // A manual sync also verifies against the newest already-seen snapshot.
    // This catches local changes that were never marked dirty (for example an
    // older client or a missing sync-state file) and uploads them when the
    // local data is still newer than the cloud copy.
    if (verifyLatestSeen && unseen.isEmpty && syncFiles.isNotEmpty) {
      final report = await _mergeRemoteSnapshot(
        client,
        syncFiles.last.name,
        state,
        sessionId,
      );
      if (!_isCurrentSession(sessionId)) return;
      if (report != null) applyReport(report);
    }
    if (!_isCurrentSession(sessionId)) return;

    // Pull and merge first. Upload only when the merged local state still
    // contains something the remote snapshot does not. When no remote snapshot
    // was compared, a pending local change still needs to be uploaded.
    final comparedRemote =
        unseen.isNotEmpty || (verifyLatestSeen && syncFiles.isNotEmpty);
    final needUpload =
        state.rebasePending ||
        state.forceUpload ||
        syncFiles.isEmpty ||
        localNewerAny ||
        (!comparedRemote && wasDirty);
    if (needUpload) {
      state.dirty = true;
      await _uploadCurrent(
        client,
        state,
        ensureDirectory: !_directoryReady,
        sessionId: sessionId,
      );
    } else {
      state.dirty = false;
    }
    if (mergedSnapshots == 0 && !needUpload && _lastError == null) {
      _lastMessage = '已是最新';
    } else if (mergedSnapshots > 0) {
      final parts = <String>[
        '已合并 $mergedSnapshots 个同步快照',
        if (added > 0) '新增 $added',
        if (updated > 0) '更新 $updated',
        if (deleted > 0) '删除 $deleted',
        if (conflicts > 0) '冲突副本 $conflicts',
      ];
      _lastMessage = parts.join('，');
      if (needUpload) _lastMessage = '$_lastMessage，已上传本机更改';
    } else if (needUpload) {
      _lastMessage = '已上传本机更改';
    }
    state.lastSyncAt = _nowUnix();
    await _persist();
    await _cleanupSyncSnapshots(client, state, syncFiles);
  }

  /// A cloud directory represents one user-visible password library. Before
  /// this library's first upload, make sure the directory does not already
  /// hold a different library. Otherwise an independently created local
  /// library would silently start a second lineage in the same directory.
  Future<void> _ensureFirstUploadBelongsToCurrentLibrary(
    WebDavClient client,
    VaultSyncState state,
    List<WebDavBackup> listed,
    int sessionId,
  ) async {
    if (listed.any(
      (backup) => isForeignSyncSnapshot(backup.name, state.vaultId),
    )) {
      throw VaultApiException(
        'cloud_library_conflict',
        '云端目录已属于另一个密码库，本机没有上传。请改用单独的 WebDAV 目录；'
            '如果想使用那个密码库，请在新设备上通过“从云端恢复已有密码库”加入后再同步。',
      );
    }

    final manualBackups =
        listed
            .where(
              (backup) =>
                  !isSyncSnapshotName(backup.name) &&
                  backup.name.toLowerCase().endsWith('.pwb'),
            )
            .toList()
          ..sort((a, b) {
            final aTime = a.modified?.toUtc().millisecondsSinceEpoch ?? 0;
            final bTime = b.modified?.toUtc().millisecondsSinceEpoch ?? 0;
            final byTime = bTime.compareTo(aTime);
            return byTime != 0 ? byTime : b.name.compareTo(a.name);
          });
    if (manualBackups.isEmpty) return;

    final bytes = await client.downloadBackup(manualBackups.first.name);
    if (!_isCurrentSession(sessionId)) return;
    String vaultId;
    try {
      vaultId = await _controller.inspectVaultIdBytes(bytes);
    } catch (_) {
      throw VaultApiException(
        'cloud_library_unverified',
        '无法确认云端目录中的备份是否属于本机密码库，本机没有上传。'
            '请改用单独的 WebDAV 目录，或检查该备份是否完整。',
      );
    }
    if (vaultId != state.vaultId) {
      throw VaultApiException(
        'cloud_library_conflict',
        '云端目录已属于另一个密码库，本机没有上传。请改用单独的 WebDAV 目录；'
            '如果想使用那个密码库，请在新设备上通过“从云端恢复已有密码库”加入后再同步。',
      );
    }
  }

  Future<Map<String, dynamic>?> _mergeRemoteSnapshot(
    WebDavClient client,
    String name,
    VaultSyncState state,
    int sessionId,
  ) async {
    if (!_isCurrentSession(sessionId)) return null;
    final bytes = await client.downloadBackup(name);
    if (!_isCurrentSession(sessionId)) return null;
    try {
      final result = await _controller.mergeRemoteVaultBytes(bytes);
      state.seenRemote.add(name);
      await _persist();
      return result['report'] as Map<String, dynamic>? ?? <String, dynamic>{};
    } on VaultApiException catch (error) {
      if (error.code == 'unsupported_payload' ||
          error.code == 'session_not_found' ||
          error.code == 'native_unavailable') {
        rethrow;
      }
      // A corrupt or foreign snapshot will not become valid by retrying;
      // remember it to avoid wasting the request quota on every poll.
      state.seenRemote.add(name);
      _lastError = _describeError(error);
      await _persist();
      return null;
    }
  }

  Future<void> _uploadCurrent(
    WebDavClient client,
    VaultSyncState state, {
    required bool ensureDirectory,
    required int sessionId,
  }) async {
    if (!_isCurrentSession(sessionId)) return;
    final bytes = await _controller.currentVaultBytes();
    final generation = _localChangeGeneration;
    if (!_isCurrentSession(sessionId)) return;
    final name =
        '${_syncPrefix(state.vaultId)}${DateTime.now().microsecondsSinceEpoch}.pwb';
    try {
      await client.uploadBackup(name, bytes, ensureParent: ensureDirectory);
    } on WebDavException catch (error) {
      if (error.statusCode != 404 || ensureDirectory) rethrow;
      _directoryReady = false;
      await client.ensureDirectory();
      _directoryReady = true;
      await client.uploadBackup(name, bytes, ensureParent: false);
    }
    _directoryReady = true;
    state.seenRemote.add(name);
    state.lastUploaded = name;
    state.dirty = _localChangeGeneration != generation;
    state.rebasePending = false;
    state.forceUpload = false;
    state.lastSyncAt = _nowUnix();
    _lastMessage = '已上传本机更改';
    await _persist();
  }

  Future<void> _cleanupSyncSnapshots(
    WebDavClient client,
    VaultSyncState state,
    List<WebDavBackup> listed,
  ) async {
    final prefix = _syncPrefix(state.vaultId);
    final names = <String>{
      for (final backup in listed)
        if (backup.name.startsWith(prefix)) backup.name,
      if (state.lastUploaded != null && state.lastUploaded!.startsWith(prefix))
        state.lastUploaded!,
    };
    if (names.length <= _cleanupThreshold) return;
    int timestampOf(String name) {
      if (!name.startsWith(prefix) || !name.endsWith('.pwb')) return 0;
      final raw = name.substring(prefix.length, name.length - 4);
      return int.tryParse(raw) ?? 0;
    }

    final sorted = names.toList()
      ..sort((a, b) {
        final byTime = timestampOf(a).compareTo(timestampOf(b));
        return byTime != 0 ? byTime : a.compareTo(b);
      });
    final removeCount = sorted.length - _retainedSnapshots;
    for (final name in sorted.take(removeCount)) {
      try {
        await client.deleteSyncSnapshot(name);
        state.seenRemote.remove(name);
      } catch (_) {
        break;
      }
    }
    await _persist();
  }

  @override
  void dispose() {
    _periodicTimer?.cancel();
    _pushTimer?.cancel();
    super.dispose();
  }
}
