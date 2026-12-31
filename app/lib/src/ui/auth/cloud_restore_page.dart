import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../backup/webdav_client.dart';
import '../../backup/webdav_config_store.dart';
import '../../core/vault_controller.dart';
import '../format.dart';
import '../widgets.dart';
import 'restore_page.dart';

class CloudRestorePage extends StatefulWidget {
  const CloudRestorePage({super.key, required this.controller});

  final VaultController controller;

  @override
  State<CloudRestorePage> createState() => _CloudRestorePageState();
}

class _CloudRestorePageState extends State<CloudRestorePage> {
  final _serverUrl = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _directory = TextEditingController();
  List<WebDavBackup> _backups = const <WebDavBackup>[];
  String? _selectedBackup;
  bool _loaded = false;
  bool _busy = false;
  bool _obscurePassword = true;
  String? _error;
  String? _message;

  String get _supportDirectory => p.dirname(widget.controller.vaultPath!);

  @override
  void initState() {
    super.initState();
    _loadConfig();
  }

  @override
  void dispose() {
    _serverUrl.dispose();
    _username.dispose();
    _password.dispose();
    _directory.dispose();
    super.dispose();
  }

  Future<void> _loadConfig() async {
    // Do not expose the persisted WebDAV endpoint/account/password while the
    // vault is locked. Cloud restore is allowed, but the user must type the
    // connection details again in this pre-unlock state.
    if (!widget.controller.isUnlocked) {
      if (mounted) setState(() => _loaded = true);
      return;
    }
    final config = await WebDavConfigStore.load(_supportDirectory);
    final protected = await WebDavConfigStore.readProtectedPassword(
      _supportDirectory,
    );
    String password = '';
    String? error;
    if (protected != null) {
      try {
        password = await widget.controller.unprotectSecret(protected) ?? '';
      } catch (_) {
        error = '已保存的 WebDAV 密码无法解密，请重新输入。';
      }
    }
    if (!mounted) return;
    _serverUrl.text = config.serverUrl;
    _username.text = config.username;
    _password.text = password;
    _directory.text = config.directory;
    setState(() {
      _loaded = true;
      _error = error;
    });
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
      _error = null;
      _message = null;
    });
    try {
      await _storeConfig();
      if (mounted) {
        setState(() {
          _busy = false;
          _message = 'WebDAV 配置已保存。';
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _webDavError(error);
        });
      }
    }
  }

  Future<void> _loadBackups() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
      _selectedBackup = null;
    });
    try {
      final config = _config();
      final client = WebDavClient(config);
      final backups = await client.listBackups();
      String? saveWarning;
      try {
        await _storeConfig();
      } catch (error) {
        saveWarning = '连接成功，但 WebDAV 配置未能保存：${_webDavError(error)}';
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _backups = backups;
        _error = saveWarning;
        _message = backups.isEmpty
            ? '连接成功，但云端目录里还没有 .pwb 备份。'
            : '已读取到 ${backups.length} 份云端备份。';
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _webDavError(error);
        });
      }
    }
  }

  Future<void> _restoreSelected() async {
    final name = _selectedBackup;
    if (_busy) return;
    if (name == null) {
      setState(() => _error = '请先选择一份云端备份。');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      final client = WebDavClient(_config());
      final bytes = await client.downloadBackup(name);
      if (!mounted) return;
      setState(() => _busy = false);
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => RestorePage(
            controller: widget.controller,
            initialName: name,
            initialBytes: bytes,
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _webDavError(error);
        });
      }
    }
  }

  Future<void> _deleteBackup(WebDavBackup backup) async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除云端备份？'),
        content: Text(
          '将删除 ${backup.name}。删除前会重新在线查询云端列表，'
          '只有在至少有 2 份备份且目标仍存在时才会删除，始终保留至少 1 份。',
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
      _error = null;
      _message = null;
    });
    try {
      final client = WebDavClient(_config());
      await client.deleteBackup(backup.name);
      final backups = await client.listBackups();
      if (!mounted) return;
      setState(() {
        _backups = backups;
        if (_selectedBackup == backup.name) _selectedBackup = null;
        _busy = false;
        _message = '已删除云端备份：${backup.name}';
      });
    } catch (error) {
      List<WebDavBackup>? latest;
      try {
        latest = await WebDavClient(_config()).listBackups();
      } catch (_) {
        latest = null;
      }
      if (!mounted) return;
      setState(() {
        if (latest != null) {
          _backups = latest;
          if (!latest.any((item) => item.name == _selectedBackup)) {
            _selectedBackup = null;
          }
        }
        _busy = false;
        _error = _webDavError(error);
      });
    }
  }

  String _webDavError(Object error) {
    if (error is WebDavException) return error.toString();
    return friendlyError(error);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('从云端恢复'),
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
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: SectionCard(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Container(
                                  width: 42,
                                  height: 42,
                                  decoration: BoxDecoration(
                                    color: scheme.primary.withValues(
                                      alpha: 0.1,
                                    ),
                                    borderRadius: BorderRadius.circular(13),
                                  ),
                                  child: Icon(
                                    Icons.cloud_download_outlined,
                                    color: scheme.primary,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Text(
                                        '从云端恢复或加入已有密码库',
                                        style: theme.textTheme.titleLarge
                                            ?.copyWith(
                                              fontWeight: FontWeight.w800,
                                            ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        '新设备选择已有密码库的备份恢复一次，之后会自动同步。'
                                        '云端目录可能保存多个独立密码库，恢复前会提示是否属于当前密码库。',
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              color: scheme.onSurfaceVariant,
                                              height: 1.45,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 20),
                            if (_message != null) ...<Widget>[
                              _CloudMessage(message: _message!),
                              const SizedBox(height: 12),
                            ],
                            if (_error != null) ...<Widget>[
                              ErrorBanner(message: _error!),
                              const SizedBox(height: 12),
                            ],
                            TextField(
                              controller: _serverUrl,
                              keyboardType: TextInputType.url,
                              autocorrect: false,
                              decoration: const InputDecoration(
                                labelText: 'WebDAV 地址',
                                hintText: 'https://dav.jianguoyun.com/dav/',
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
                                  crossAxisAlignment: CrossAxisAlignment.start,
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
                              '锁定状态下不会显示已保存的 WebDAV 配置，需要手动填写。解锁密码库后，可在“备份与设置”中管理已保存的连接。',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                                height: 1.45,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              children: <Widget>[
                                OutlinedButton.icon(
                                  onPressed: _busy ? null : _saveConfig,
                                  icon: const Icon(Icons.save_outlined),
                                  label: const Text('保存配置'),
                                ),
                                FilledButton.icon(
                                  onPressed: _busy ? null : _loadBackups,
                                  icon: _busy
                                      ? const SizedBox(
                                          width: 17,
                                          height: 17,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2.1,
                                          ),
                                        )
                                      : const Icon(Icons.cloud_sync_outlined),
                                  label: const Text('连接并读取列表'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 18),
                            const Divider(),
                            const SizedBox(height: 12),
                            Text(
                              '云端备份',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            if (_backups.isEmpty)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 10,
                                ),
                                child: Text(
                                  '还没有读取到备份。填写连接信息后点击“连接并读取列表”。',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                    height: 1.5,
                                  ),
                                ),
                              )
                            else
                              Column(
                                children: <Widget>[
                                  for (final backup in _backups)
                                    _CloudBackupRow(
                                      backup: backup,
                                      selected: backup.name == _selectedBackup,
                                      dateText: formatBackupTime(
                                        backup.modified,
                                      ),
                                      canDelete: _backups.length >= 2,
                                      busy: _busy,
                                      onTap: _busy
                                          ? null
                                          : () => setState(
                                              () =>
                                                  _selectedBackup = backup.name,
                                            ),
                                      onDelete: () => _deleteBackup(backup),
                                    ),
                                ],
                              ),
                            if (_backups.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  '时间按本机时区显示。至少保留 1 份云端备份；列表少于 2 条时不能删除，删除前会再次在线校验。',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                    height: 1.45,
                                  ),
                                ),
                              ),
                            const SizedBox(height: 10),
                            FilledButton.icon(
                              onPressed:
                                  _busy ||
                                      _selectedBackup == null ||
                                      _backups.isEmpty
                                  ? null
                                  : _restoreSelected,
                              icon: const Icon(Icons.download_rounded),
                              label: const Text('下载并继续恢复'),
                            ),
                            const SizedBox(height: 2),
                            TextButton(
                              onPressed: _busy
                                  ? null
                                  : () {
                                      Navigator.of(context).push(
                                        MaterialPageRoute<void>(
                                          builder: (_) => RestorePage(
                                            controller: widget.controller,
                                          ),
                                        ),
                                      );
                                    },
                              child: const Text('改用本地备份文件'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      ),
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

class _CloudMessage extends StatelessWidget {
  const _CloudMessage({required this.message});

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
          Icon(Icons.info_outline_rounded, color: scheme.primary, size: 20),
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

class _CloudBackupRow extends StatelessWidget {
  const _CloudBackupRow({
    required this.backup,
    required this.selected,
    required this.dateText,
    required this.canDelete,
    required this.busy,
    required this.onTap,
    required this.onDelete,
  });

  final WebDavBackup backup;
  final bool selected;
  final String dateText;
  final bool canDelete;
  final bool busy;
  final VoidCallback? onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(13),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              color: selected
                  ? scheme.primary.withValues(alpha: 0.11)
                  : scheme.primary.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(13),
              border: Border.all(
                color: selected
                    ? scheme.primary.withValues(alpha: 0.45)
                    : scheme.outlineVariant.withValues(alpha: 0.3),
              ),
            ),
            child: Row(
              children: <Widget>[
                Icon(
                  selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  color: selected ? scheme.primary : scheme.onSurfaceVariant,
                  size: 20,
                ),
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
                        '$dateText · ${(backup.size / 1024).toStringAsFixed(1)} KB',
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
                  icon: const Icon(Icons.delete_outline_rounded, size: 19),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
