import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../backup/webdav_client.dart';
import '../../backup/webdav_config_store.dart';
import '../../backup/sync_state.dart';
import '../../backup/sync_naming.dart';
import '../../core/appearance.dart';
import '../../core/lock_policy.dart';
import '../../core/vault_controller.dart';
import '../auth/change_master_password_dialog.dart';
import '../auth/restore_page.dart';
import '../format.dart';
import '../widgets.dart';
import 'webdav_help_dialog.dart';

class BackupPage extends StatefulWidget {
  const BackupPage({super.key, required this.controller, this.useMobileLayout});

  final VaultController controller;

  /// Defaults to [Platform.isAndroid]; tests can force the Android layout.
  final bool? useMobileLayout;

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  final _serverUrl = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _directory = TextEditingController();
  List<WebDavBackup> _remoteBackups = const <WebDavBackup>[];
  bool _loaded = false;
  bool _busy = false;
  bool _loadingList = false;
  bool _obscurePassword = true;
  String? _localError;
  String? _localMessage;
  String? _webDavError;
  String? _webDavMessage;
  String? _masterPasswordMessage;
  String? _lastSeenSyncStamp;
  bool _wasSyncing = false;

  bool get _mobile => widget.useMobileLayout ?? Platform.isAndroid;

  String get _supportDirectory => p.dirname(widget.controller.vaultPath!);

  @override
  void initState() {
    super.initState();
    final sync = widget.controller.syncManager;
    _lastSeenSyncStamp = '${sync.lastSyncAt}:${sync.lastUploaded}';
    _wasSyncing = sync.busy;
    sync.addListener(_handleSyncChanged);
    _loadConfig();
  }

  void _handleSyncChanged() {
    final sync = widget.controller.syncManager;
    final wasSyncing = _wasSyncing;
    final nowSyncing = sync.busy;
    _wasSyncing = nowSyncing;
    final stamp = '${sync.lastSyncAt}:${sync.lastUploaded}';
    final completed = wasSyncing && !nowSyncing;
    final changed = completed && stamp != _lastSeenSyncStamp;
    if (completed) _lastSeenSyncStamp = stamp;
    if (mounted) setState(() {});
    if (changed && mounted) {
      unawaited(_refreshList(announce: false));
    }
  }

  @override
  void dispose() {
    widget.controller.syncManager.removeListener(_handleSyncChanged);
    _serverUrl.dispose();
    _username.dispose();
    _password.dispose();
    _directory.dispose();
    super.dispose();
  }

  Future<void> _loadConfig() async {
    final config = await WebDavConfigStore.load(_supportDirectory);
    final protectedPassword = await WebDavConfigStore.readProtectedPassword(
      _supportDirectory,
    );
    String password = '';
    String? protectedPasswordError;
    if (protectedPassword != null) {
      try {
        password =
            await widget.controller.unprotectSecret(protectedPassword) ?? '';
      } catch (_) {
        protectedPasswordError = '已保存的 WebDAV 密码无法解密，请重新输入并保存。';
      }
    }
    if (!mounted) return;
    _serverUrl.text = config.serverUrl;
    _username.text = config.username;
    _password.text = password;
    _directory.text = config.directory;
    setState(() {
      _loaded = true;
      if (protectedPasswordError != null) {
        _webDavError = protectedPasswordError;
      }
    });
    if (config.serverUrl.isNotEmpty && password.isNotEmpty) {
      await _refreshList(announce: false);
    }
  }

  WebDavConfig _config() {
    return WebDavConfig(
      serverUrl: _serverUrl.text.trim(),
      username: _username.text.trim(),
      password: _password.text,
      directory: _directory.text.trim().isEmpty
          ? 'PasswordVault'
          : _directory.text.trim(),
    );
  }

  Future<void> _storeConfig() async {
    final config = _config();
    String? protectedPassword;
    if (config.password.isNotEmpty) {
      protectedPassword = await widget.controller.protectSecret(
        config.password,
      );
    }
    await WebDavConfigStore.save(
      _supportDirectory,
      config,
      protectedPassword: protectedPassword,
    );
  }

  Future<void> _saveConfig() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _localError = null;
      _localMessage = null;
      _webDavError = null;
      _webDavMessage = null;
    });
    try {
      await _storeConfig();
      widget.controller.syncManager.onConfigChanged();
      if (mounted) {
        setState(() {
          _busy = false;
          _webDavMessage = 'WebDAV 配置已保存。密码使用系统安全存储加密，不会明文写入配置文件。';
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _webDavError = _webDavErrorFrom(error);
        });
      }
    }
  }

  Future<void> _testConnection() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _localError = null;
      _localMessage = null;
      _webDavError = null;
      _webDavMessage = null;
    });
    try {
      final config = _config();
      await _storeConfig();
      widget.controller.syncManager.onConfigChanged(syncNow: false);
      final client = WebDavClient(config);
      await client.testConnection();
      final backups = await client.listBackups();
      if (!mounted) return;
      setState(() {
        _remoteBackups = backups;
        _webDavMessage = '连接成功，目录可用。';
        _busy = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _webDavError = _webDavErrorFrom(error);
          _busy = false;
        });
      }
    }
  }

  Future<void> _refreshList({bool announce = true}) async {
    if (_busy || _loadingList) return;
    setState(() {
      _loadingList = true;
      _localError = null;
      _webDavError = null;
      if (_mobile) _webDavMessage = null;
    });
    try {
      final client = WebDavClient(_config());
      final backups = await client.listBackups();
      if (!mounted) return;
      setState(() {
        _remoteBackups = backups;
        _loadingList = false;
        if (announce && _mobile) {
          _webDavMessage = '云端备份列表已刷新。';
        }
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _webDavError = _webDavErrorFrom(error);
          _loadingList = false;
        });
      }
    }
  }

  Future<void> _exportLocal() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _localError = null;
      _localMessage = null;
      _webDavError = null;
      _webDavMessage = null;
    });
    try {
      final saved = await widget.controller.exportBackupInteractive(
        backupFileName(),
      );
      if (!saved) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      if (!mounted) return;
      setState(() {
        _localMessage = '本地加密备份已保存。';
        _busy = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _localError = _webDavErrorFrom(error);
          _busy = false;
        });
      }
    }
  }

  Future<void> _importLocal() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RestorePage(controller: widget.controller),
      ),
    );
  }

  Future<void> _changeMasterPassword() async {
    final changed = await showChangeMasterPasswordDialog(
      context,
      widget.controller,
    );
    if (!mounted || !changed) return;
    final sync = widget.controller.syncManager;
    final willSync = sync.autoSync && sync.hasConfig;
    setState(() {
      _masterPasswordMessage = willSync
          ? '主密码已修改，已触发一次云端同步。旧本地备份、云端备份和已有同步快照仍需要旧主密码或恢复密钥；建议重新导出一份本地备份。'
          : '主密码已修改。自动同步已关闭或尚未配置 WebDAV；下次点击「立即同步」或开启自动同步时会补传一份新的云端快照。旧备份和已有同步快照仍需要旧主密码或恢复密钥；建议重新导出一份本地备份。';
    });
  }

  Future<void> _restoreRemote(WebDavBackup backup) async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('从云端恢复？'),
        content: Text(
          '将下载 ${backup.name} 并进入恢复流程。恢复会替换当前本机密码库，'
          '不是合并；下一步会检查它属于当前还是另一个密码库。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('下载并恢复'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      _busy = true;
      _localError = null;
      _localMessage = null;
      _webDavError = null;
      _webDavMessage = null;
    });
    try {
      final client = WebDavClient(_config());
      final bytes = await client.downloadBackup(backup.name);
      if (!mounted) return;
      setState(() => _busy = false);
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => RestorePage(
            controller: widget.controller,
            initialName: backup.name,
            initialBytes: bytes,
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        setState(() {
          _webDavError = _webDavErrorFrom(error);
          _busy = false;
        });
      }
    }
  }

  Future<void> _deleteRemote(WebDavBackup backup) async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除云端备份？'),
        content: Text(
          '将删除 ${backup.name}。删除前会重新在线查询云端列表，'
          '确认至少有 2 份备份且目标仍存在。至少保留 1 份云端备份。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      _busy = true;
      _localError = null;
      _localMessage = null;
      _webDavError = null;
      _webDavMessage = null;
    });
    try {
      final client = WebDavClient(_config());
      await client.deleteBackup(backup.name);
      final backups = await client.listBackups();
      if (!mounted) return;
      setState(() {
        _remoteBackups = backups;
        _busy = false;
        _webDavMessage = '已删除云端备份：${backup.name}';
      });
    } catch (error) {
      // The validation may have failed because the remote list changed. Pull
      // the latest online list before reporting the error.
      List<WebDavBackup>? latest;
      try {
        latest = await WebDavClient(_config()).listBackups();
      } catch (_) {
        latest = null;
      }
      if (!mounted) return;
      setState(() {
        if (latest != null) _remoteBackups = latest;
        _busy = false;
        _webDavError = _webDavErrorFrom(error);
      });
    }
  }

  String _webDavErrorFrom(Object error) {
    if (error is WebDavException) return error.toString();
    return friendlyError(error);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final mobile = _mobile;
    final topMessage = _localMessage;
    final topError = _localError;
    final currentVaultId = widget.controller.snapshot?.vaultId;
    final hasForeignSyncSnapshots =
        currentVaultId != null &&
        _remoteBackups.any(
          (backup) => isForeignSyncSnapshot(backup.name, currentVaultId),
        );
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('备份与设置'),
      ),
      body: AppBackground(
        child: SafeArea(
          top: false,
          child: !_loaded
              ? const Center(child: CircularProgressIndicator())
              : SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 6, 18, 32),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          if (topMessage != null) ...<Widget>[
                            _SuccessBanner(message: topMessage),
                            const SizedBox(height: 14),
                          ],
                          if (topError != null) ...<Widget>[
                            ErrorBanner(message: topError),
                            const SizedBox(height: 14),
                          ],
                          SectionCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                _SectionTitle(
                                  icon: Icons.folder_copy_outlined,
                                  title: '本地备份',
                                  subtitle:
                                      '导出的文件与 WebDAV 云端备份是同一个加密容器，可以互相恢复。',
                                ),
                                const SizedBox(height: 18),
                                if (mobile)
                                  _buildLocalActionRow(context)
                                else
                                  Wrap(
                                    spacing: 10,
                                    runSpacing: 10,
                                    children: <Widget>[
                                      FilledButton.tonalIcon(
                                        onPressed: _busy ? null : _exportLocal,
                                        icon: const Icon(
                                          Icons.download_rounded,
                                        ),
                                        label: const Text('导出到本地'),
                                      ),
                                      OutlinedButton.icon(
                                        onPressed: _busy ? null : _importLocal,
                                        icon: const Icon(
                                          Icons.upload_file_rounded,
                                        ),
                                        label: const Text('从本地备份恢复'),
                                      ),
                                    ],
                                  ),
                                const SizedBox(height: 16),
                                _InfoLine(
                                  icon: Icons.lock_outline_rounded,
                                  text: '备份文件始终是密文；不要把它改名或手工修改。',
                                ),
                                const SizedBox(height: 8),
                                _InfoLine(
                                  icon: Icons.history_rounded,
                                  text: '修改主密码后，旧备份仍需要旧主密码或恢复密钥。',
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                          SectionCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                if (_masterPasswordMessage != null) ...<Widget>[
                                  _SuccessBanner(
                                    message: _masterPasswordMessage!,
                                  ),
                                  const SizedBox(height: 14),
                                ],
                                const _SectionTitle(
                                  icon: Icons.password_rounded,
                                  title: '主密码',
                                  subtitle: '修改本机解锁主密码；恢复密钥保持不变。',
                                ),
                                const SizedBox(height: 14),
                                const _InfoLine(
                                  icon: Icons.info_outline_rounded,
                                  text: '只修改本机主密码，其他设备需要在各自设备上修改。旧备份和已有同步快照仍需要旧主密码或恢复密钥。',
                                ),
                                const SizedBox(height: 14),
                                FilledButton.tonalIcon(
                                  key: const ValueKey<String>(
                                    'change-master-password',
                                  ),
                                  onPressed: _busy
                                      ? null
                                      : _changeMasterPassword,
                                  icon: const Icon(Icons.password_rounded),
                                  label: const Text('修改主密码'),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                          _LockPolicySection(controller: widget.controller),
                          const SizedBox(height: 16),
                          _AppearanceSection(
                            controller: widget.controller,
                            mobileLayout: mobile,
                          ),
                          if (Platform.isAndroid) ...<Widget>[
                            const SizedBox(height: 16),
                            _BiometricSection(controller: widget.controller),
                          ],
                          if (Platform.isWindows && !mobile) ...<Widget>[
                            const SizedBox(height: 16),
                            _WindowsHelloSection(controller: widget.controller),
                          ],
                          const SizedBox(height: 16),
                          SectionCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                _SectionTitle(
                                  icon: Icons.cloud_outlined,
                                  title: 'WebDAV 云同步与备份',
                                  subtitle: '云端只保存密文快照；同步会在本机解密合并，云端看不到明文。请使用 HTTPS 和应用专用密码。',
                                  trailing: IconButton(
                                    key: const ValueKey<String>(
                                      'webdav-help-button',
                                    ),
                                    tooltip: 'WebDAV 配置帮助',
                                    onPressed: () =>
                                        showWebDavHelpDialog(context),
                                    icon: const Icon(
                                      Icons.help_outline_rounded,
                                      size: 20,
                                    ),
                                    color: scheme.onSurfaceVariant,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints.tightFor(
                                      width: 32,
                                      height: 32,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ),
                                const SizedBox(height: 18),
                                TextField(
                                  controller: _serverUrl,
                                  keyboardType: TextInputType.url,
                                  autocorrect: false,
                                  decoration: const InputDecoration(
                                    labelText: 'WebDAV 地址',
                                    hintText: 'https://dav.example.com/dav/',
                                    prefixIcon: Icon(Icons.link_rounded),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                LayoutBuilder(
                                  builder: (context, constraints) {
                                    if (constraints.maxWidth < 520) {
                                      return Column(
                                        children: <Widget>[
                                          _usernameField(),
                                          const SizedBox(height: 12),
                                          _passwordField(),
                                        ],
                                      );
                                    }
                                    return Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: <Widget>[
                                        Expanded(child: _usernameField()),
                                        const SizedBox(width: 12),
                                        Expanded(child: _passwordField()),
                                      ],
                                    );
                                  },
                                ),
                                const SizedBox(height: 12),
                                TextField(
                                  controller: _directory,
                                  autocorrect: false,
                                  decoration: const InputDecoration(
                                    labelText: '远程目录',
                                    hintText: 'PasswordVault',
                                    prefixIcon: Icon(Icons.folder_outlined),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'WebDAV 密码会使用 Windows DPAPI 或 Android Keystore 加密后保存在本机，不会明文写入配置文件。更换系统账户或清除设备密钥后需要重新输入。',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                    height: 1.45,
                                  ),
                                ),
                                if (_webDavMessage != null) ...<Widget>[
                                  const SizedBox(height: 12),
                                  _SuccessBanner(message: _webDavMessage!),
                                ],
                                if (_webDavError != null) ...<Widget>[
                                  const SizedBox(height: 12),
                                  ErrorBanner(message: _webDavError!),
                                ],
                                if (mobile) ...<Widget>[
                                  const SizedBox(height: 16),
                                  _buildWebDavActionRow(context),
                                  const SizedBox(height: 8),
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: _buildRefreshButton(),
                                  ),
                                ] else ...<Widget>[
                                  const SizedBox(height: 16),
                                  Wrap(
                                    spacing: 10,
                                    runSpacing: 10,
                                    children: <Widget>[
                                      FilledButton.tonalIcon(
                                        onPressed: _busy ? null : _saveConfig,
                                        icon: const Icon(Icons.save_outlined),
                                        label: const Text('保存配置'),
                                      ),
                                      OutlinedButton.icon(
                                        onPressed: _busy
                                            ? null
                                            : _testConnection,
                                        icon: const Icon(
                                          Icons.wifi_tethering_rounded,
                                        ),
                                        label: const Text('测试连接'),
                                      ),
                                      _buildRefreshButton(),
                                    ],
                                  ),
                                ],
                                const SizedBox(height: 18),
                                const Divider(),
                                const SizedBox(height: 14),
                                _buildSyncSection(context),
                                const SizedBox(height: 18),
                                const Divider(),
                                const SizedBox(height: 14),
                                Text(
                                  '云端备份与同步快照',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                if (_loadingList)
                                  const Padding(
                                    padding: EdgeInsets.all(16),
                                    child: Center(
                                      child: CircularProgressIndicator(),
                                    ),
                                  )
                                else if (_remoteBackups.isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 12,
                                    ),
                                    child: Text(
                                      '还没有读取到云端备份。配置凭据后点击“刷新列表”，或先执行一次同步。',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: scheme.onSurfaceVariant,
                                            height: 1.5,
                                          ),
                                    ),
                                  )
                                else
                                  Column(
                                    children: <Widget>[
                                      if (hasForeignSyncSnapshots)
                                        Container(
                                          margin: const EdgeInsets.only(
                                            bottom: 10,
                                          ),
                                          padding: const EdgeInsets.all(12),
                                          decoration: BoxDecoration(
                                            color: scheme.errorContainer
                                                .withValues(alpha: 0.45),
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                          child: Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: <Widget>[
                                              Icon(
                                                Icons.warning_amber_rounded,
                                                color: scheme.error,
                                                size: 20,
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: Text(
                                                  '云端目录中还有另一个密码库的同步快照。'
                                                  '本机只同步当前密码库，不会自动合并或清理另一份。',
                                                  style: theme
                                                      .textTheme
                                                      .bodySmall
                                                      ?.copyWith(
                                                        color: scheme
                                                            .onErrorContainer,
                                                        height: 1.45,
                                                      ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      for (final backup in _remoteBackups)
                                        _RemoteBackupRow(
                                          backup: backup,
                                          busy: _busy,
                                          canDelete: _remoteBackups.length >= 2,
                                          onRestore: () =>
                                              _restoreRemote(backup),
                                          onDelete: () => _deleteRemote(backup),
                                        ),
                                    ],
                                  ),
                                if (_remoteBackups.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text(
                                      '列表包含手动创建的云端备份和名称以 sync- 开头的自动同步快照，按时间倒序显示。时间按本机时区显示。至少保留 1 份云端备份；列表少于 2 条时不能删除，删除前会再次在线校验。',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: scheme.onSurfaceVariant,
                                            height: 1.45,
                                          ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                          SectionCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                _SectionTitle(
                                  icon: Icons.info_outline_rounded,
                                  title: '安全提示',
                                  subtitle: '主密码和恢复密钥都不存放在云端。请离线保存恢复密钥。',
                                ),
                                const SizedBox(height: 14),
                                _InfoLine(
                                  icon: Icons.cloud_off_outlined,
                                  text: '云端只能看到密文、文件大小和备份时间，无法看到账号密码。',
                                ),
                                const SizedBox(height: 8),
                                _InfoLine(
                                  icon: Icons.folder_outlined,
                                  text: '本地密码库：${widget.controller.vaultPath}',
                                ),
                                const SizedBox(height: 8),
                                _InfoLine(
                                  icon: Icons.restore_rounded,
                                  text: '恢复前会把当前本地文件保存为 lunabox.pwb.pre-restore；恢复完成后会重置同步基线。',
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }

  Future<void> _syncNowManual() async {
    if (_busy) return;
    try {
      await _storeConfig();
      await widget.controller.syncManager.syncNowManual();
    } catch (error) {
      if (mounted) {
        setState(() {
          _webDavError = _webDavErrorFrom(error);
        });
      }
    }
  }

  String _intervalLabel(int seconds) {
    return switch (seconds) {
      0 => '不定时检查',
      60 => '1 分钟',
      300 => '5 分钟',
      900 => '15 分钟',
      _ => '$seconds 秒',
    };
  }

  Widget _buildSyncSection(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final sync = widget.controller.syncManager;
    final busy = sync.busy;
    String status;
    if (busy) {
      status = '正在同步…';
    } else if (sync.lastError != null) {
      status = '同步失败：${sync.lastError}';
    } else if (sync.lastSyncAt != null) {
      final detail = sync.lastMessage;
      status =
          '上次同步：${formatDateTime(sync.lastSyncAt!)}'
          '${detail == null ? '' : '，$detail'}';
    } else {
      status = sync.lastMessage ?? '尚未同步。保存 WebDAV 配置后，解锁、回到前台或手动点击即可同步。';
    }
    if (!busy && !sync.autoSync) {
      status = '自动同步已关闭，本机修改不会自动上传。$status';
    } else if (!busy && sync.autoSync && sync.dirty) {
      status = '有本机修改待同步。$status';
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '同步',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '自动同步会在解锁、回到前台和本机修改后执行；定时检查只读取云端文件列表，不会下载已有的旧备份。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
            height: 1.45,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                '自动同步',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Switch(
              value: sync.autoSync,
              onChanged: (value) {
                sync.setAutoSync(value);
              },
            ),
          ],
        ),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text('检查间隔', style: theme.textTheme.bodySmall),
                const SizedBox(width: 8),
                DropdownButton<int>(
                  value: sync.intervalSeconds,
                  underline: const SizedBox.shrink(),
                  items: <DropdownMenuItem<int>>[
                    for (final seconds in syncIntervalOptions)
                      DropdownMenuItem<int>(
                        value: seconds,
                        child: Text(_intervalLabel(seconds)),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) sync.setIntervalSeconds(value);
                  },
                ),
              ],
            ),
            OutlinedButton.icon(
              key: const ValueKey<String>('sync-now'),
              onPressed: busy ? null : _syncNowManual,
              icon: busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.sync_rounded),
              label: Text(busy ? '同步中…' : '立即同步'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          status,
          style: theme.textTheme.bodySmall?.copyWith(
            color: sync.lastError != null
                ? scheme.error
                : scheme.onSurfaceVariant,
            height: 1.45,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '默认每 5 分钟只发起一次文件列表请求；担心 WebDAV 配额时可改为“不定时检查”或关闭自动同步。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
            height: 1.45,
          ),
        ),
      ],
    );
  }

  Widget _buildLocalActionRow(BuildContext context) {
    final theme = Theme.of(context);
    final labelStyle = theme.textTheme.labelLarge?.copyWith(fontSize: 13);
    return Row(
      children: <Widget>[
        Expanded(
          child: FilledButton.tonalIcon(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 42),
              textStyle: labelStyle,
            ),
            onPressed: _busy ? null : _exportLocal,
            icon: const Icon(Icons.download_rounded, size: 18),
            label: const FittedBox(
              fit: BoxFit.scaleDown,
              child: Text('导出到本地', maxLines: 1),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 42),
              textStyle: labelStyle,
            ),
            onPressed: _busy ? null : _importLocal,
            icon: const Icon(Icons.upload_file_rounded, size: 18),
            label: const FittedBox(
              fit: BoxFit.scaleDown,
              child: Text('从本地备份恢复', maxLines: 1),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildWebDavActionRow(BuildContext context) {
    final theme = Theme.of(context);
    final labelStyle = theme.textTheme.labelLarge?.copyWith(
      fontSize: 12.5,
      fontWeight: FontWeight.w700,
    );
    return Row(
      children: <Widget>[
        Expanded(
          child: FilledButton.tonal(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              minimumSize: const Size(0, 42),
              textStyle: labelStyle,
            ),
            onPressed: _busy ? null : _saveConfig,
            child: const FittedBox(
              fit: BoxFit.scaleDown,
              child: Text('保存配置', maxLines: 1),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              minimumSize: const Size(0, 42),
              textStyle: labelStyle,
            ),
            onPressed: _busy ? null : _testConnection,
            child: const FittedBox(
              fit: BoxFit.scaleDown,
              child: Text('测试连接', maxLines: 1),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRefreshButton() {
    return TextButton.icon(
      onPressed: _busy ? null : () => _refreshList(),
      icon: _loadingList
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.refresh_rounded),
      label: const Text('刷新列表'),
    );
  }

  Widget _usernameField() {
    return TextField(
      controller: _username,
      autocorrect: false,
      decoration: const InputDecoration(
        labelText: '用户名',
        prefixIcon: Icon(Icons.person_outline_rounded),
      ),
    );
  }

  Widget _passwordField() {
    return TextField(
      controller: _password,
      obscureText: _obscurePassword,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(
        labelText: '应用专用密码',
        prefixIcon: const Icon(Icons.key_rounded),
        suffixIcon: IconButton(
          onPressed: () => setState(() {
            _obscurePassword = !_obscurePassword;
          }),
          icon: Icon(
            _obscurePassword
                ? Icons.visibility_rounded
                : Icons.visibility_off_rounded,
          ),
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: scheme.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(11),
          ),
          child: Icon(icon, color: scheme.primary, size: 20),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Flexible(
                    child: Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (trailing != null) ...<Widget>[
                    const SizedBox(width: 4),
                    trailing!,
                  ],
                ],
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Icon(icon, size: 17, color: scheme.onSurfaceVariant),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant, height: 1.45),
          ),
        ),
      ],
    );
  }
}

class _SuccessBanner extends StatelessWidget {
  const _SuccessBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            Icons.check_circle_outline_rounded,
            color: scheme.primary,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: scheme.onPrimaryContainer,
                fontSize: 13.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RemoteBackupRow extends StatelessWidget {
  const _RemoteBackupRow({
    required this.backup,
    required this.busy,
    required this.canDelete,
    required this.onRestore,
    required this.onDelete,
  });

  final WebDavBackup backup;
  final bool busy;
  final bool canDelete;
  final VoidCallback onRestore;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dateText = formatBackupTime(backup.modified);
    final kindText = isSyncSnapshotName(backup.name) ? '同步快照' : '手动备份';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.description_outlined, color: scheme.primary, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  backup.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$kindText · $dateText · ${(backup.size / 1024).toStringAsFixed(1)} KB',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: canDelete ? '删除云端备份' : '至少保留 1 份云端备份',
            onPressed: busy || !canDelete ? null : onDelete,
            icon: const Icon(Icons.delete_outline_rounded),
          ),
          TextButton(
            onPressed: busy ? null : onRestore,
            child: const Text('恢复'),
          ),
        ],
      ),
    );
  }
}

class _LockPolicySection extends StatefulWidget {
  const _LockPolicySection({required this.controller});

  final VaultController controller;

  @override
  State<_LockPolicySection> createState() => _LockPolicySectionState();
}

class _LockPolicySectionState extends State<_LockPolicySection> {
  bool _busy = false;
  String? _error;

  Future<void> _setPolicy(LockPolicy policy) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.controller.setLockPolicy(policy);
      if (mounted) setState(() => _busy = false);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(error);
        });
      }
    }
  }

  Future<void> _setTimeout(int seconds) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.controller.setBalancedLockTimeoutSeconds(seconds);
      if (mounted) setState(() => _busy = false);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final policy = widget.controller.lockPolicy;
        return SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const _SectionTitle(
                icon: Icons.lock_clock_rounded,
                title: '自动锁定',
                subtitle: '策略只保存在本机；手动锁定始终有效。',
              ),
              const SizedBox(height: 14),
              if (_error != null) ...<Widget>[
                ErrorBanner(message: _error!),
                const SizedBox(height: 12),
              ],
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final item in LockPolicy.values)
                    ChoiceChip(
                      key: ValueKey<String>('lock-policy-${item.name}'),
                      label: Text(item.label),
                      selected: policy == item,
                      onSelected: _busy ? null : (_) => _setPolicy(item),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                policy.description,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.5,
                ),
              ),
              if (policy == LockPolicy.balanced) ...<Widget>[
                const SizedBox(height: 16),
                Text(
                  '离开应用后锁定时间',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (final seconds in lockTimeoutOptions)
                      ChoiceChip(
                        key: ValueKey<String>('lock-timeout-$seconds'),
                        label: Text(lockTimeoutLabel(seconds)),
                        selected:
                            widget.controller.balancedLockTimeoutSeconds ==
                            seconds,
                        onSelected: _busy ? null : (_) => _setTimeout(seconds),
                      ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _WindowsHelloSection extends StatefulWidget {
  const _WindowsHelloSection({required this.controller});

  final VaultController controller;

  @override
  State<_WindowsHelloSection> createState() => _WindowsHelloSectionState();
}

class _WindowsHelloSectionState extends State<_WindowsHelloSection> {
  bool _busy = false;
  String? _error;
  String? _message;

  Future<void> _enable() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      await widget.controller.enableWindowsHello();
      if (mounted) {
        setState(() {
          _busy = false;
          _message = '已启用 Windows PIN 快速解锁。下次锁定后，解锁页可选择「使用 Windows PIN 解锁」。';
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(error);
        });
      }
    }
  }

  Future<void> _disable() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      await widget.controller.disableWindowsHello();
      if (mounted) {
        setState(() {
          _busy = false;
          _message = '已停用 Windows PIN 快速解锁，本机设备密钥已删除。';
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(error);
        });
      }
    }
  }

  Future<void> _recheck() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    await widget.controller.refreshWindowsHelloAvailability();
    if (mounted) {
      setState(() {
        _busy = false;
        _message = widget.controller.windowsHelloAvailable
            ? '已检测到可用的 Windows Hello PIN，可以启用快速解锁。'
            : null;
      });
    }
  }

  Future<void> _openSettings() async {
    try {
      await Process.start('explorer.exe', <String>[
        'ms-settings:signinoptions',
      ], mode: ProcessStartMode.detached);
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = '无法打开 Windows 设置。请手动进入：Windows 设置 → 账户 → 登录选项 → PIN (Windows Hello)。';
        });
      }
    }
  }

  String _availabilityText(String status) {
    return switch (status) {
      'not_configured' => '当前 Windows 用户尚未配置 Windows Hello PIN。',
      'device_not_present' => '未检测到可用的 Windows Hello PIN 或验证方式。',
      'disabled_by_policy' => 'Windows Hello 已被系统策略禁用。',
      'device_busy' => 'Windows Hello 正忙，请稍后重试。',
      'unknown' => '正在检查 Windows Hello 状态…',
      _ => '无法检查 Windows Hello 状态，请确认系统组件可用。',
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final available = widget.controller.windowsHelloAvailable;
        final enabled = widget.controller.windowsHelloEnabled;
        final status = widget.controller.windowsHelloStatus;
        final unavailable = !available && !enabled;
        final enabledButUnavailable = enabled && !available;
        return SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const _SectionTitle(
                icon: Icons.verified_user_rounded,
                title: 'Windows PIN 快速解锁',
                subtitle: '通过 Windows Hello 验证系统 PIN，解锁本机密码库。',
              ),
              const SizedBox(height: 16),
              if (_message != null) ...<Widget>[
                _SuccessBanner(message: _message!),
                const SizedBox(height: 12),
              ],
              if (_error != null) ...<Widget>[
                ErrorBanner(message: _error!),
                const SizedBox(height: 12),
              ],
              Row(
                children: <Widget>[
                  Icon(
                    enabled
                        ? Icons.verified_user_rounded
                        : available
                        ? Icons.lock_open_rounded
                        : Icons.info_outline_rounded,
                    color: enabled && available
                        ? scheme.primary
                        : scheme.onSurfaceVariant,
                    size: 21,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      enabled
                          ? 'Windows PIN 快速解锁已启用，解锁页会选择「使用 Windows PIN 解锁」或输入主密码。'
                          : available
                          ? 'Windows PIN 可用但尚未启用。启用后，解锁页会增加 Windows PIN 入口。'
                          : _availabilityText(status),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (enabledButUnavailable) ...<Widget>[
                Text(
                  '当前系统检测不到可用的 Windows Hello PIN，已启用的快速解锁暂时无法使用。'
                  '请重新配置系统 PIN，或停用后重新启用。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: <Widget>[
                  if (enabled)
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _disable,
                      icon: _busy
                          ? const SizedBox(
                              width: 17,
                              height: 17,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.1,
                              ),
                            )
                          : const Icon(Icons.delete_outline_rounded),
                      label: const Text('停用 Windows PIN'),
                    )
                  else if (available)
                    FilledButton.tonalIcon(
                      onPressed: _busy ? null : _enable,
                      icon: _busy
                          ? const SizedBox(
                              width: 17,
                              height: 17,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.1,
                              ),
                            )
                          : const Icon(Icons.verified_user_rounded),
                      label: const Text('启用 Windows PIN'),
                    ),
                  if (unavailable || enabledButUnavailable)
                    FilledButton.tonalIcon(
                      onPressed: _busy ? null : _openSettings,
                      icon: const Icon(Icons.settings_rounded),
                      label: const Text('打开 Windows 设置'),
                    ),
                  if (unavailable || enabledButUnavailable)
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _recheck,
                      icon: _busy
                          ? const SizedBox(
                              width: 17,
                              height: 17,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.1,
                              ),
                            )
                          : const Icon(Icons.refresh_rounded),
                      label: const Text('重新检查'),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                unavailable
                    ? '设置路径：Windows 设置 → 账户 → 登录选项 → PIN (Windows Hello)。'
                          '设置完成后回到这里点「重新检查」，即可启用快速解锁。'
                    : '启用时先通过 Windows Hello 验证你的身份，再用 DPAPI 保护的本机设备密钥封装密码库密钥。'
                          '解锁时可以选择 Windows PIN 或主密码；设备密钥保存在本机 windows_hello.json，'
                          '不会进入 .pwb 或 WebDAV 备份。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _BiometricSection extends StatefulWidget {
  const _BiometricSection({required this.controller});

  final VaultController controller;

  @override
  State<_BiometricSection> createState() => _BiometricSectionState();
}

class _BiometricSectionState extends State<_BiometricSection> {
  bool _busy = false;
  String? _error;
  String? _message;

  Future<void> _enable() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      await widget.controller.enableBiometric();
      if (mounted) {
        setState(() {
          _busy = false;
          _message = '已启用指纹解锁。证书只保存在本机，不会进入备份。';
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(error);
        });
      }
    }
  }

  Future<void> _disable() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      await widget.controller.disableBiometric();
      if (mounted) {
        setState(() {
          _busy = false;
          _message = '已停用指纹解锁，本机指纹密钥已删除。';
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final available = widget.controller.biometricAvailable;
        final enabled = widget.controller.biometricEnabled;
        return SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const _SectionTitle(
                icon: Icons.fingerprint_rounded,
                title: 'Android 指纹解锁',
                subtitle: '只在本机保存设备密钥，用 Android Keystore 绑定系统强指纹。',
              ),
              const SizedBox(height: 16),
              if (_message != null) ...<Widget>[
                _SuccessBanner(message: _message!),
                const SizedBox(height: 12),
              ],
              if (_error != null) ...<Widget>[
                ErrorBanner(message: _error!),
                const SizedBox(height: 12),
              ],
              if (!available)
                Text(
                  '当前设备不支持强指纹识别，或尚未录入指纹。仍可使用主密码解锁。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.5,
                  ),
                )
              else ...<Widget>[
                Row(
                  children: <Widget>[
                    Icon(
                      enabled
                          ? Icons.verified_user_rounded
                          : Icons.fingerprint_rounded,
                      color: enabled ? scheme.primary : scheme.onSurfaceVariant,
                      size: 21,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        enabled ? '指纹解锁已启用，下次解锁可使用本机指纹。' : '指纹解锁未启用。',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                FilledButton.tonalIcon(
                  onPressed: _busy
                      ? null
                      : enabled
                      ? _disable
                      : _enable,
                  icon: _busy
                      ? const SizedBox(
                          width: 17,
                          height: 17,
                          child: CircularProgressIndicator(strokeWidth: 2.1),
                        )
                      : Icon(
                          enabled
                              ? Icons.delete_outline_rounded
                              : Icons.fingerprint_rounded,
                        ),
                  label: Text(enabled ? '停用指纹解锁' : '启用指纹解锁'),
                ),
                const SizedBox(height: 12),
                Text(
                  '系统新增指纹、修改锁屏密码或恢复备份后，指纹密钥可能失效，届时需要用主密码重新启用。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _AppearanceSection extends StatefulWidget {
  const _AppearanceSection({
    required this.controller,
    required this.mobileLayout,
  });

  final VaultController controller;
  final bool mobileLayout;

  @override
  State<_AppearanceSection> createState() => _AppearanceSectionState();
}

class _AppearanceSectionState extends State<_AppearanceSection> {
  String? _error;

  Future<void> _setMode(AppThemeMode mode) async {
    try {
      await widget.controller.setThemeMode(mode);
      if (mounted) setState(() => _error = null);
    } catch (error) {
      if (mounted) setState(() => _error = friendlyError(error));
    }
  }

  Future<void> _setAccent(String accentId) async {
    try {
      await widget.controller.setAccentId(accentId);
      if (mounted) setState(() => _error = null);
    } catch (error) {
      if (mounted) setState(() => _error = friendlyError(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        return SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const _SectionTitle(
                icon: Icons.palette_outlined,
                title: '外观',
                subtitle: '切换明暗主题和配色方案。月光宝盒是 LunaBox 品牌主题；设置保存在本机，不进入密码库文件。',
              ),
              const SizedBox(height: 18),
              Text(
                '主题',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  _modeChip('跟随系统', AppThemeMode.system),
                  _modeChip('浅色', AppThemeMode.light),
                  _modeChip('深色', AppThemeMode.dark),
                ],
              ),
              const SizedBox(height: 18),
              Text(
                '配色方案',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              if (widget.mobileLayout)
                LayoutBuilder(
                  builder: (context, constraints) {
                    final columns = constraints.maxWidth < 260
                        ? 2
                        : constraints.maxWidth >= 520
                        ? 4
                        : 3;
                    return GridView.builder(
                      shrinkWrap: true,
                      primary: false,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: accentPresets.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                        mainAxisExtent: 42,
                      ),
                      itemBuilder: (context, index) {
                        final preset = accentPresets[index];
                        return _AccentGridTile(
                          key: ValueKey<String>('accent-${preset.id}'),
                          preset: preset,
                          selected: widget.controller.accentId == preset.id,
                          onTap: () => _setAccent(preset.id),
                        );
                      },
                    );
                  },
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (final preset in accentPresets)
                      ChoiceChip(
                        avatar: CircleAvatar(
                          backgroundColor: Color(preset.colorValue),
                          radius: 8,
                        ),
                        label: Text(preset.name),
                        selected: widget.controller.accentId == preset.id,
                        onSelected: (_) => _setAccent(preset.id),
                      ),
                  ],
                ),
              if (_error != null) ...<Widget>[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.error,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _modeChip(String label, AppThemeMode mode) {
    return ChoiceChip(
      label: Text(label),
      selected: widget.controller.themeMode == mode,
      onSelected: (_) => _setMode(mode),
    );
  }
}

class _AccentGridTile extends StatelessWidget {
  const _AccentGridTile({
    super.key,
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  final AppAccentPreset preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: selected
          ? scheme.secondary.withValues(alpha: 0.16)
          : scheme.surfaceContainerHighest.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? scheme.primary
                  : scheme.outlineVariant.withValues(alpha: 0.5),
              width: selected ? 1.4 : 1,
            ),
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: Color(preset.colorValue),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.black.withValues(alpha: 0.12),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  preset.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                    color: selected ? scheme.primary : scheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
