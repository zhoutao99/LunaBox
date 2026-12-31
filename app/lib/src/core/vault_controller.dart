import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../backup/vault_sync_manager.dart';
import '../biometric/biometric_service.dart';
import '../biometric/windows_hello_envelope.dart';
import 'app_paths.dart';
import 'appearance.dart';
import 'lock_policy.dart';
import 'models.dart';
import 'secret_protector.dart';
import 'vault_api.dart';

enum VaultStatus { loading, welcome, locked, unlocked, error }

class VaultController extends ChangeNotifier {
  VaultController() {
    _syncManager = VaultSyncManager(this);
  }

  late final VaultSyncManager _syncManager;
  VaultApi? _api;
  VaultStatus _status = VaultStatus.loading;
  String? _vaultPath;
  int? _sessionId;
  VaultSnapshot? _snapshot;
  String? _errorMessage;
  bool _biometricAvailable = false;
  bool _biometricEnabled = false;
  BiometricEnvelope? _biometricEnvelope;
  bool _windowsHelloAvailable = false;
  bool _windowsHelloEnabled = false;
  String _windowsHelloStatus = 'unknown';
  WindowsHelloEnvelope? _windowsHelloEnvelope;
  AppThemeMode _themeMode = AppThemeMode.system;
  String _accentId = defaultAccentId;
  LockPolicy _lockPolicy = LockPolicy.balanced;
  int _balancedLockTimeoutSeconds = defaultBalancedLockTimeoutSeconds;
  Timer? _autoLockTimer;
  DateTime? _awayLockDeadline;
  int _autoLockSuppressionCount = 0;
  final Set<String> _collapsedCategoryIds = <String>{};

  VaultStatus get status => _status;
  String? get vaultPath => _vaultPath;
  int? get sessionId => _sessionId;
  VaultSnapshot? get snapshot => _snapshot;
  String? get errorMessage => _errorMessage;
  bool get isUnlocked => _status == VaultStatus.unlocked && _sessionId != null;
  bool get biometricAvailable => _biometricAvailable;
  bool get biometricEnabled => _biometricEnabled;
  bool get windowsHelloAvailable => _windowsHelloAvailable;
  bool get windowsHelloEnabled => _windowsHelloEnabled;
  String get windowsHelloStatus => _windowsHelloStatus;
  AppThemeMode get themeMode => _themeMode;
  String get accentId => _accentId;
  LockPolicy get lockPolicy => _lockPolicy;
  int get balancedLockTimeoutSeconds => _balancedLockTimeoutSeconds;
  VaultSyncManager get syncManager => _syncManager;

  /// Categories whose children are folded in the sidebar. Persisted in
  /// ui_settings.json so the category tree keeps its shape across restarts.
  Set<String> get collapsedCategoryIds =>
      Set<String>.unmodifiable(_collapsedCategoryIds);

  bool isCategoryCollapsed(String id) => _collapsedCategoryIds.contains(id);

  VaultApi get _client {
    final client = _api;
    if (client == null) {
      throw StateError('Vault API is not initialized.');
    }
    return client;
  }

  Future<void> initialize() async {
    _status = VaultStatus.loading;
    _errorMessage = null;
    notifyListeners();
    try {
      _api = await VaultApi.create();
      final directory = await AppPaths.supportDirectory();
      _vaultPath = p.join(directory, AppPaths.vaultFileName);
      await _syncManager.load();
      await _loadLockSettings();
      await _loadAppearance();
      _status = File(_vaultPath!).existsSync()
          ? VaultStatus.locked
          : VaultStatus.welcome;
      await _loadQuickUnlockState();
    } catch (error) {
      _status = VaultStatus.error;
      _errorMessage = error.toString();
    }
    notifyListeners();
  }

  Future<String> createVault(String password) async {
    await _clearBiometricEnrollment();
    await _clearWindowsHelloEnrollment();
    final created = await _client.call(<String, Object?>{
      'op': 'create_vault',
      'password': password,
    });
    final sessionId = created['session_id'] as int;
    final recoveryCode = created['recovery_code'] as String;
    try {
      await _client.call(<String, Object?>{
        'op': 'save_file',
        'session_id': sessionId,
        'path': _vaultPath!,
      });
      final snapshot = await _fetchSnapshot(sessionId);
      _sessionId = sessionId;
      _snapshot = snapshot;
      _pruneCollapsedCategories();
      _status = VaultStatus.unlocked;
      _cancelAutoLockTimer();
      notifyListeners();
      _syncManager.onUnlocked();
      return recoveryCode;
    } catch (_) {
      await _lockSession(sessionId);
      rethrow;
    }
  }

  Future<void> unlock(String password) async {
    final bytes = await File(_vaultPath!).readAsBytes();
    final result = await _client.call(<String, Object?>{
      'op': 'unlock',
      'password': password,
      'bytes': base64Encode(bytes),
    });
    _sessionId = result['session_id'] as int;
    _snapshot = VaultSnapshot.fromJson(
      result['snapshot'] as Map<String, dynamic>,
    );
    _pruneCollapsedCategories();
    _status = VaultStatus.unlocked;
    _cancelAutoLockTimer();
    notifyListeners();
    _syncManager.onUnlocked();
  }

  Future<void> unlockWithRecoveryCode(String recoveryCode) async {
    final bytes = await File(_vaultPath!).readAsBytes();
    final result = await _client.call(<String, Object?>{
      'op': 'unlock_recovery',
      'recovery_code': recoveryCode,
      'bytes': base64Encode(bytes),
    });
    _sessionId = result['session_id'] as int;
    _snapshot = VaultSnapshot.fromJson(
      result['snapshot'] as Map<String, dynamic>,
    );
    _pruneCollapsedCategories();
    _status = VaultStatus.unlocked;
    _cancelAutoLockTimer();
    notifyListeners();
    _syncManager.onUnlocked();
  }

  Future<String> protectSecret(String value) {
    return SecretProtector.protect(_client, value);
  }

  Future<String?> unprotectSecret(String protected) {
    return SecretProtector.unprotect(_client, protected);
  }

  Future<void> setThemeMode(AppThemeMode mode) async {
    if (_themeMode == mode) return;
    _themeMode = mode;
    notifyListeners();
    await _saveAppearance();
  }

  Future<void> setAccentId(String accentId) async {
    final normalized = accentPresetById(accentId).id;
    if (_accentId == normalized) return;
    _accentId = normalized;
    notifyListeners();
    await _saveAppearance();
  }

  Future<void> toggleCategoryCollapsed(String id) async {
    if (!_collapsedCategoryIds.remove(id)) {
      _collapsedCategoryIds.add(id);
    }
    notifyListeners();
    await _persistAppearanceBestEffort();
  }

  Future<void> setCategoriesCollapsed(
    Iterable<String> ids, {
    required bool collapsed,
  }) async {
    var changed = false;
    for (final id in ids) {
      changed =
          (collapsed
              ? _collapsedCategoryIds.add(id)
              : _collapsedCategoryIds.remove(id)) ||
          changed;
    }
    if (!changed) return;
    notifyListeners();
    await _persistAppearanceBestEffort();
  }

  /// Drop folded ids for categories that no longer exist (deleted, or a
  /// different vault restored) so stale entries do not linger in settings.
  void _pruneCollapsedCategories() {
    final snapshot = _snapshot;
    if (snapshot == null) return;
    final ids = {for (final category in snapshot.categories) category.id};
    _collapsedCategoryIds.removeWhere((id) => !ids.contains(id));
  }

  File? get _appearanceFile {
    final vaultPath = _vaultPath;
    if (vaultPath == null) return null;
    return File(p.join(p.dirname(vaultPath), 'ui_settings.json'));
  }

  Future<void> _loadAppearance() async {
    final file = _appearanceFile;
    if (file == null || !file.existsSync()) return;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return;
      _themeMode = appThemeModeFromName(decoded['theme_mode'] as String?);
      final savedAccent = decoded['accent'];
      if (savedAccent is String) {
        _accentId = accentPresetById(savedAccent).id;
      }
      final savedCollapsed = decoded['collapsed_categories'];
      if (savedCollapsed is List) {
        _collapsedCategoryIds
          ..clear()
          ..addAll(savedCollapsed.whereType<String>());
      }
    } catch (_) {
      // Corrupt or unreadable UI preferences fall back to the defaults.
    }
  }

  Future<void> _saveAppearance() async {
    final file = _appearanceFile;
    if (file == null) return;
    await file.writeAsString(
      jsonEncode(<String, Object?>{
        'theme_mode': appThemeModeName(_themeMode),
        'accent': _accentId,
        'collapsed_categories': _collapsedCategoryIds.toList()..sort(),
      }),
      flush: true,
    );
  }

  Future<void> _persistAppearanceBestEffort() async {
    try {
      await _saveAppearance();
    } catch (_) {
      // The folded state is a convenience; keep it in memory if the
      // preferences file cannot be written.
    }
  }

  Future<void> _loadLockSettings() async {
    final vaultPath = _vaultPath;
    if (vaultPath == null) return;
    final settings = await LockSettingsStore.load(p.dirname(vaultPath));
    _lockPolicy = settings.policy;
    _balancedLockTimeoutSeconds = settings.balancedTimeoutSeconds;
  }

  Future<void> setLockPolicy(LockPolicy policy) async {
    if (_lockPolicy == policy) return;
    _lockPolicy = policy;
    if (policy != LockPolicy.balanced) {
      _cancelAutoLockTimer();
    }
    notifyListeners();
    await _saveLockSettings();
  }

  Future<void> setBalancedLockTimeoutSeconds(int seconds) async {
    if (!lockTimeoutOptions.contains(seconds) ||
        _balancedLockTimeoutSeconds == seconds) {
      return;
    }
    _balancedLockTimeoutSeconds = seconds;
    notifyListeners();
    await _saveLockSettings();
  }

  Future<void> _saveLockSettings() async {
    final vaultPath = _vaultPath;
    if (vaultPath == null) return;
    await LockSettingsStore.save(
      p.dirname(vaultPath),
      LockSettings(
        policy: _lockPolicy,
        balancedTimeoutSeconds: _balancedLockTimeoutSeconds,
      ),
    );
  }

  Future<void> unlockWithBiometric() async {
    final envelope = _biometricEnvelope;
    if (envelope == null) {
      throw StateError('Biometric unlock is not enabled.');
    }
    try {
      final bytes = await File(_vaultPath!).readAsBytes();
      final deviceKey = await BiometricService.unlock(
        envelope.alias,
        envelope.deviceKeyIv,
        envelope.deviceKeyCiphertext,
      );
      final result = await _client.call(<String, Object?>{
        'op': 'biometric_unlock',
        'bytes': base64Encode(bytes),
        'device_key': base64Encode(deviceKey),
        'wrapped_vault_key': envelope.wrappedVaultKey,
      });
      _sessionId = result['session_id'] as int;
      _snapshot = VaultSnapshot.fromJson(
        result['snapshot'] as Map<String, dynamic>,
      );
      _pruneCollapsedCategories();
      _status = VaultStatus.unlocked;
      _cancelAutoLockTimer();
      notifyListeners();
      _syncManager.onUnlocked();
    } on PlatformException catch (error) {
      if (<String>{
        'key_invalidated',
        'biometric_key_missing',
        'biometric_crypto_failed',
        'biometric_enroll_failed',
      }.contains(error.code)) {
        await _clearBiometricEnrollment();
        notifyListeners();
      }
      rethrow;
    } on VaultApiException catch (error) {
      if (error.code == 'authentication_failed' ||
          error.code == 'invalid_format' ||
          error.code == 'invalid_input') {
        await _clearBiometricEnrollment();
        notifyListeners();
      }
      rethrow;
    }
  }

  Future<void> enableBiometric() async {
    if (!Platform.isAndroid || !_biometricAvailable) {
      throw StateError('Biometric unlock is unavailable on this device.');
    }
    if (!isUnlocked || _snapshot == null) {
      throw StateError('Vault is locked.');
    }
    final vaultId = _snapshot!.vaultId;
    final alias = 'pwb_biometric_$vaultId';
    final prepared = await _client.call(<String, Object?>{
      'op': 'biometric_prepare',
      'session_id': _requireSession(),
    });
    final deviceKey = Uint8List.fromList(
      base64Decode(prepared['device_key'] as String),
    );
    final wrappedVaultKey = Map<String, dynamic>.from(
      prepared['wrapped_vault_key'] as Map,
    );

    final oldAlias = _biometricEnvelope?.alias;
    final enrollment = await BiometricService.enroll(alias, deviceKey);
    final envelope = BiometricEnvelope(
      vaultId: vaultId,
      alias: alias,
      deviceKeyIv: enrollment.iv,
      deviceKeyCiphertext: enrollment.ciphertext,
      wrappedVaultKey: wrappedVaultKey,
    );
    try {
      await _saveBiometricEnvelope(envelope);
    } catch (_) {
      await BiometricService.delete(alias);
      rethrow;
    }
    if (oldAlias != null && oldAlias != alias) {
      await BiometricService.delete(oldAlias);
    }
    _biometricEnvelope = envelope;
    _biometricEnabled = true;
    notifyListeners();
  }

  Future<void> disableBiometric() async {
    await _clearBiometricEnrollment();
    notifyListeners();
  }

  Future<void> refreshWindowsHelloAvailability() async {
    if (!Platform.isWindows) {
      _windowsHelloAvailable = false;
      _windowsHelloStatus = 'unsupported';
      notifyListeners();
      return;
    }
    try {
      final result = await _client.call(<String, Object?>{
        'op': 'windows_hello_available',
      });
      _windowsHelloAvailable = result['available'] == true;
      _windowsHelloStatus = result['status'] as String? ?? 'error';
    } catch (_) {
      _windowsHelloAvailable = false;
      _windowsHelloStatus = 'error';
    }
    notifyListeners();
  }

  Future<void> unlockWithWindowsHello() async {
    final envelope = _windowsHelloEnvelope;
    if (envelope == null) {
      throw StateError('Windows PIN unlock is not enabled.');
    }
    await _verifyWindowsHello('解锁 LunaBox');
    String? protectedDeviceKey;
    try {
      protectedDeviceKey = await unprotectSecret(envelope.protectedDeviceKey);
    } catch (_) {
      protectedDeviceKey = null;
    }
    if (protectedDeviceKey == null || protectedDeviceKey.isEmpty) {
      await _clearWindowsHelloEnrollment();
      notifyListeners();
      throw PlatformException(
        code: 'windows_hello_key_invalidated',
        message: 'Windows PIN 密钥已失效，请使用主密码解锁后重新启用。',
      );
    }

    try {
      final deviceKey = Uint8List.fromList(base64Decode(protectedDeviceKey));
      if (deviceKey.length != 32) {
        throw const FormatException('Invalid Windows PIN device key.');
      }
      final bytes = await File(_vaultPath!).readAsBytes();
      final result = await _client.call(<String, Object?>{
        'op': 'biometric_unlock',
        'bytes': base64Encode(bytes),
        'device_key': base64Encode(deviceKey),
        'wrapped_vault_key': envelope.wrappedVaultKey,
      });
      _sessionId = result['session_id'] as int;
      _snapshot = VaultSnapshot.fromJson(
        result['snapshot'] as Map<String, dynamic>,
      );
      _pruneCollapsedCategories();
      _status = VaultStatus.unlocked;
      _cancelAutoLockTimer();
      notifyListeners();
      _syncManager.onUnlocked();
    } on FormatException {
      await _clearWindowsHelloEnrollment();
      notifyListeners();
      throw PlatformException(
        code: 'windows_hello_key_invalidated',
        message: 'Windows PIN 密钥已失效，请使用主密码解锁后重新启用。',
      );
    } on VaultApiException catch (error) {
      if (error.code == 'authentication_failed' ||
          error.code == 'invalid_format') {
        await _clearWindowsHelloEnrollment();
        notifyListeners();
      }
      rethrow;
    }
  }

  Future<void> enableWindowsHello() async {
    if (!Platform.isWindows) {
      throw PlatformException(
        code: 'windows_hello_unavailable',
        message: 'Windows PIN 快速解锁仅支持 Windows。',
      );
    }
    if (!isUnlocked || _snapshot == null) {
      throw StateError('Vault is locked.');
    }
    await refreshWindowsHelloAvailability();
    if (!_windowsHelloAvailable) {
      throw PlatformException(
        code: 'windows_hello_unavailable',
        message: '当前 Windows 用户未配置可用的 Windows Hello PIN，或 Windows Hello 不可用。',
      );
    }

    await _withAutoLockSuppressed(() async {
      await _verifyWindowsHello('启用 Windows PIN 快速解锁');
      final prepared = await _client.call(<String, Object?>{
        'op': 'biometric_prepare',
        'session_id': _requireSession(),
      });
      final deviceKey = base64Decode(prepared['device_key'] as String);
      final protectedDeviceKey = await protectSecret(base64Encode(deviceKey));
      final wrappedVaultKey = Map<String, dynamic>.from(
        prepared['wrapped_vault_key'] as Map,
      );
      final envelope = WindowsHelloEnvelope(
        vaultId: _snapshot!.vaultId,
        protectedDeviceKey: protectedDeviceKey,
        wrappedVaultKey: wrappedVaultKey,
      );
      await _saveWindowsHelloEnvelope(envelope);
      _windowsHelloEnvelope = envelope;
      _windowsHelloEnabled = true;
      notifyListeners();
    });
  }

  Future<void> disableWindowsHello() async {
    await _clearWindowsHelloEnrollment();
    notifyListeners();
  }

  Future<void> _verifyWindowsHello(String message) async {
    final result = await _client.call(<String, Object?>{
      'op': 'windows_hello_verify',
      'message': message,
    });
    if (result['verified'] == true) return;
    final status = result['status'] as String? ?? 'error';
    final code = switch (status) {
      'canceled' => 'windows_hello_cancelled',
      'device_not_present' ||
      'not_configured' ||
      'disabled_by_policy' => 'windows_hello_unavailable',
      'device_busy' => 'windows_hello_busy',
      'not_foreground' => 'windows_hello_not_foreground',
      'retries_exhausted' => 'windows_hello_locked_out',
      _ => 'windows_hello_failed',
    };
    throw PlatformException(code: code, message: 'Windows Hello 验证失败：$status');
  }

  Future<void> setMasterPassword(String newPassword) async {
    await _requireClient().call(<String, Object?>{
      'op': 'change_password',
      'session_id': _requireSession(),
      'new_password': newPassword,
    });
    await _saveCurrent();
    _syncManager.onPasswordChanged();
  }

  /// Normal in-app master-password change. The native core verifies the
  /// current password before re-wrapping the vault key.
  Future<void> changeMasterPassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    await _requireClient().call(<String, Object?>{
      'op': 'change_password',
      'session_id': _requireSession(),
      'current_password': currentPassword,
      'new_password': newPassword,
    });
    await _saveCurrent();
    _syncManager.onPasswordChanged();
  }

  Future<void> lock() async {
    _cancelAutoLockTimer();
    _syncManager.onLocked();
    final sessionId = _sessionId;
    _sessionId = null;
    _snapshot = null;
    _status = VaultStatus.locked;
    notifyListeners();
    if (sessionId != null) {
      try {
        await _client.call(<String, Object?>{
          'op': 'lock',
          'session_id': sessionId,
        });
      } catch (_) {
        // The UI is already locked; a stale native session is removed on exit.
      }
    }
  }

  Future<void> addItem(ItemDraft draft) async {
    await _requireClient().call(<String, Object?>{
      'op': 'add_item',
      'session_id': _requireSession(),
      'item': draft.toJson(),
    });
    await _refreshAndSave();
  }

  Future<void> updateItem(String id, ItemDraft draft) async {
    await _requireClient().call(<String, Object?>{
      'op': 'update_item',
      'session_id': _requireSession(),
      'id': id,
      'item': draft.toJson(),
    });
    await _refreshAndSave();
  }

  Future<void> deleteItem(String id) async {
    await _requireClient().call(<String, Object?>{
      'op': 'delete_item',
      'session_id': _requireSession(),
      'id': id,
    });
    await _refreshAndSave();
  }

  Future<void> addCategory(String name, {String? parentId}) async {
    final request = <String, Object?>{
      'op': 'add_category',
      'session_id': _requireSession(),
      'name': name,
    };
    if (parentId != null) request['parent_id'] = parentId;
    await _requireClient().call(request);
    await _refreshAndSave();
  }

  Future<void> updateCategory(String id, String name) async {
    await _requireClient().call(<String, Object?>{
      'op': 'update_category',
      'session_id': _requireSession(),
      'id': id,
      'name': name,
    });
    await _refreshAndSave();
  }

  Future<void> moveCategory(String id, {String? parentId}) async {
    await _requireClient().call(<String, Object?>{
      'op': 'move_category',
      'session_id': _requireSession(),
      'id': id,
      'parent_id': parentId,
    });
    await _refreshAndSave();
  }

  Future<void> deleteCategory(String id) async {
    await _requireClient().call(<String, Object?>{
      'op': 'delete_category',
      'session_id': _requireSession(),
      'id': id,
    });
    await _refreshAndSave();
  }

  Future<void> setSettings(VaultSettings settings) async {
    await _requireClient().call(<String, Object?>{
      'op': 'set_settings',
      'session_id': _requireSession(),
      'settings': <String, Object?>{
        'auto_lock_seconds': settings.autoLockSeconds,
        'clipboard_clear_seconds': settings.clipboardClearSeconds,
      },
    });
    await _refreshAndSave();
  }

  Future<String?> pickOpenFile({String? title}) async {
    return _withAutoLockSuppressed(() async {
      if (Platform.isAndroid) {
        return const MethodChannel('pwb/native')
            .invokeMethod<String>('pickOpenFile');
      }
      final result = await _client.call(<String, Object?>{
        'op': 'pick_open_file',
        'title': title ?? '选择 PWB 备份文件',
      }, runInIsolate: false);
      return result['path'] as String?;
    });
  }

  Future<String?> pickSaveFile(String suggestedName) async {
    return _withAutoLockSuppressed(() async {
      final result = await _client.call(<String, Object?>{
        'op': 'pick_save_file',
        'suggested_name': suggestedName,
      }, runInIsolate: false);
      return result['path'] as String?;
    });
  }

  Future<void> exportBackupTo(String destinationPath) async {
    final bytes = await File(_vaultPath!).readAsBytes();
    await _writeFile(destinationPath, bytes);
  }

  Future<Uint8List> currentVaultBytes() {
    return File(_vaultPath!).readAsBytes();
  }

  /// Reads the public container header without requiring a password. This is
  /// used to tell whether a selected backup belongs to the current password
  /// library before an intentionally destructive restore.
  Future<String> inspectVaultIdBytes(List<int> bytes) async {
    final result = await _client.call(<String, Object?>{
      'op': 'inspect_vault',
      'bytes': base64Encode(bytes),
    });
    return result['vault_id'] as String;
  }

  /// Returns the identity of the local password library, including while it is
  /// locked. A missing or unreadable local file is reported as unknown.
  Future<String?> currentLocalVaultId() async {
    final current = _snapshot;
    if (current != null) return current.vaultId;
    final path = _vaultPath;
    if (path == null) return null;
    final file = File(path);
    if (!await file.exists()) return null;
    try {
      return await inspectVaultIdBytes(await file.readAsBytes());
    } catch (_) {
      return null;
    }
  }

  Future<void> exportToPickedPath(String suggestedName) async {
    final path = await pickSaveFile(suggestedName);
    if (path == null) return;
    await exportBackupTo(path);
  }

  Future<bool> exportBackupInteractive(String suggestedName) async {
    return _withAutoLockSuppressed(() async {
      if (Platform.isAndroid) {
        final bytes = await File(_vaultPath!).readAsBytes();
        return await const MethodChannel('pwb/native').invokeMethod<bool>(
              'saveBackup',
              <String, Object?>{'name': suggestedName, 'bytes': bytes},
            ) ??
            false;
      }
      final path = await pickSaveFile(suggestedName);
      if (path == null) return false;
      await exportBackupTo(path);
      return true;
    });
  }

  Future<void> restoreBackupBytes({
    required List<int> bytes,
    String? password,
    String? recoveryCode,
  }) async {
    final encoded = base64Encode(bytes);
    final Map<String, dynamic> result;
    if (recoveryCode != null) {
      result = await _client.call(<String, Object?>{
        'op': 'unlock_recovery',
        'recovery_code': recoveryCode,
        'bytes': encoded,
      });
    } else {
      result = await _client.call(<String, Object?>{
        'op': 'unlock',
        'password': password ?? '',
        'bytes': encoded,
      });
    }
    final newSession = result['session_id'] as int;
    try {
      final currentFile = File(_vaultPath!);
      if (await currentFile.exists()) {
        final previous = await currentFile.readAsBytes();
        await _writeFile('${_vaultPath!}.pre-restore', previous);
      }
      await _writeFile(_vaultPath!, bytes);
    } catch (_) {
      await _lockSession(newSession);
      rethrow;
    }
    final oldSession = _sessionId;
    if (oldSession != null) {
      await _lockSession(oldSession);
    }
    await _clearBiometricEnrollment();
    await _clearWindowsHelloEnrollment();
    _sessionId = newSession;
    _snapshot = VaultSnapshot.fromJson(
      result['snapshot'] as Map<String, dynamic>,
    );
    _pruneCollapsedCategories();
    _status = VaultStatus.unlocked;
    notifyListeners();
    _syncManager.onRestored(_snapshot!.vaultId);
  }

  /// Merges an encrypted snapshot from another device into the unlocked local
  /// vault and saves the merged result. The local header and master password
  /// wrapper stay untouched.
  Future<Map<String, dynamic>> mergeRemoteVaultBytes(Uint8List bytes) async {
    final result = await _requireClient().call(<String, Object?>{
      'op': 'merge_snapshot',
      'session_id': _requireSession(),
      'bytes': base64Encode(bytes),
    });
    final report =
        result['report'] as Map<String, dynamic>? ?? <String, dynamic>{};
    if (report['changed'] == true) {
      await _saveCurrent();
      final snapshotJson = result['snapshot'];
      if (snapshotJson is Map<String, dynamic>) {
        _snapshot = VaultSnapshot.fromJson(snapshotJson);
      } else {
        _snapshot = await _fetchSnapshot(_requireSession());
      }
      _pruneCollapsedCategories();
      notifyListeners();
    }
    return result;
  }

  void onAppResumed() {
    final deadline = _awayLockDeadline;
    _cancelAutoLockTimer();
    if (Platform.isWindows && _api != null) {
      unawaited(refreshWindowsHelloAvailability());
    }
    if (isUnlocked && deadline != null && !DateTime.now().isBefore(deadline)) {
      unawaited(lock());
      return;
    }
    _syncManager.onAppResumed();
  }

  /// Windows reports focus loss as `inactive`. Android uses paused/hidden so
  /// system dialogs and its own biometric prompt do not lock the vault.
  void onAppInactive() {
    if (!Platform.isWindows) return;
    _handleAppAway();
  }

  void onAppBackgrounded() {
    _handleAppAway();
  }

  void _handleAppAway() {
    if (!isUnlocked || _autoLockSuppressionCount > 0) return;
    switch (_lockPolicy) {
      case LockPolicy.strict:
        _cancelAutoLockTimer();
        unawaited(lock());
        break;
      case LockPolicy.balanced:
        if (_autoLockTimer != null || _awayLockDeadline != null) return;
        final timeout = Duration(seconds: _balancedLockTimeoutSeconds);
        final deadline = DateTime.now().add(timeout);
        _awayLockDeadline = deadline;
        _autoLockTimer = Timer(timeout, () {
          _autoLockTimer = null;
          if (isUnlocked) {
            unawaited(lock());
          }
        });
        break;
      case LockPolicy.convenience:
        break;
    }
  }

  void _cancelAutoLockTimer() {
    _autoLockTimer?.cancel();
    _autoLockTimer = null;
    _awayLockDeadline = null;
  }

  Future<T> _withAutoLockSuppressed<T>(Future<T> Function() action) async {
    _autoLockSuppressionCount += 1;
    try {
      return await action();
    } finally {
      _autoLockSuppressionCount -= 1;
    }
  }

  @override
  void dispose() {
    _cancelAutoLockTimer();
    _syncManager.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    if (!isUnlocked) return;
    _snapshot = await _fetchSnapshot(_sessionId!);
    _pruneCollapsedCategories();
    notifyListeners();
  }

  Future<void> _refreshAndSave() async {
    await _saveCurrent();
    _snapshot = await _fetchSnapshot(_requireSession());
    _pruneCollapsedCategories();
    notifyListeners();
    _syncManager.onLocalChanged();
  }

  Future<void> _saveCurrent() async {
    await _requireClient().call(<String, Object?>{
      'op': 'save_file',
      'session_id': _requireSession(),
      'path': _vaultPath!,
    });
  }

  Future<VaultSnapshot> _fetchSnapshot(int sessionId) async {
    final result = await _requireClient().call(<String, Object?>{
      'op': 'snapshot',
      'session_id': sessionId,
    });
    return VaultSnapshot.fromJson(result);
  }

  Future<void> _writeFile(String path, List<int> bytes) async {
    await _requireClient().call(<String, Object?>{
      'op': 'write_file',
      'path': path,
      'bytes': base64Encode(bytes),
    });
  }

  Future<void> _lockSession(int sessionId) async {
    try {
      await _client.call(<String, Object?>{
        'op': 'lock',
        'session_id': sessionId,
      });
    } catch (_) {
      // Best effort only.
    }
  }

  String? get _biometricEnvelopePath {
    final vaultPath = _vaultPath;
    if (vaultPath == null) return null;
    return p.join(p.dirname(vaultPath), 'biometric.json');
  }

  Future<void> _loadQuickUnlockState() async {
    _biometricAvailable = false;
    _biometricEnabled = false;
    _biometricEnvelope = null;
    _windowsHelloAvailable = false;
    _windowsHelloEnabled = false;
    _windowsHelloStatus = 'unknown';
    _windowsHelloEnvelope = null;
    if (Platform.isAndroid) {
      _biometricAvailable = await BiometricService.isAvailable();
      final path = _biometricEnvelopePath;
      if (path == null) return;
      final file = File(path);
      if (!await file.exists()) return;
      try {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is! Map<String, dynamic>) return;
        final envelope = BiometricEnvelope.fromJson(decoded);
        if (await File(_vaultPath!).exists()) {
          _biometricEnvelope = envelope;
          _biometricEnabled = true;
        }
      } catch (_) {
        await file.delete();
      }
      return;
    }
    if (Platform.isWindows) {
      // Clean up the local-only app PIN envelope from earlier experimental
      // builds. Windows PIN unlock now uses Windows Hello instead.
      final legacyPinFile = File(
        p.join(p.dirname(_vaultPath!), 'pin_unlock.json'),
      );
      if (await legacyPinFile.exists()) {
        try {
          await legacyPinFile.delete();
        } catch (_) {
          // Best effort only.
        }
      }
      await refreshWindowsHelloAvailability();
      final path = _windowsHelloEnvelopePath;
      if (path == null) return;
      final file = File(path);
      if (!await file.exists()) return;
      try {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is! Map<String, dynamic>) return;
        final envelope = WindowsHelloEnvelope.fromJson(decoded);
        if (await File(_vaultPath!).exists()) {
          _windowsHelloEnvelope = envelope;
          _windowsHelloEnabled = true;
        } else {
          await file.delete();
        }
      } catch (_) {
        await file.delete();
      }
    }
  }

  Future<void> _saveBiometricEnvelope(BiometricEnvelope envelope) async {
    final path = _biometricEnvelopePath;
    if (path == null) throw StateError('Vault path is unavailable.');
    await File(path).writeAsString(jsonEncode(envelope.toJson()), flush: true);
  }

  String? get _windowsHelloEnvelopePath {
    final vaultPath = _vaultPath;
    if (vaultPath == null) return null;
    return p.join(p.dirname(vaultPath), 'windows_hello.json');
  }

  Future<void> _saveWindowsHelloEnvelope(WindowsHelloEnvelope envelope) async {
    final path = _windowsHelloEnvelopePath;
    if (path == null) throw StateError('Vault path is unavailable.');
    await File(path).writeAsString(jsonEncode(envelope.toJson()), flush: true);
  }

  Future<void> _clearWindowsHelloEnrollment() async {
    _windowsHelloEnvelope = null;
    _windowsHelloEnabled = false;
    final path = _windowsHelloEnvelopePath;
    if (path == null) return;
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<void> _clearBiometricEnrollment() async {
    final envelope = _biometricEnvelope;
    _biometricEnvelope = null;
    _biometricEnabled = false;
    final path = _biometricEnvelopePath;
    if (path != null) {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    }
    if (envelope != null) {
      await BiometricService.delete(envelope.alias);
    }
  }

  int _requireSession() {
    final session = _sessionId;
    if (session == null) {
      throw StateError('Vault is locked.');
    }
    return session;
  }

  VaultApi _requireClient() => _client;
}
