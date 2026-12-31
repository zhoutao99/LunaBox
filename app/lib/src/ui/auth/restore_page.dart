import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/vault_controller.dart';
import '../format.dart';
import '../widgets.dart';
import 'set_new_password_dialog.dart';

enum _RestoreMode { password, recovery }

class RestorePage extends StatefulWidget {
  const RestorePage({
    super.key,
    required this.controller,
    this.initialName,
    this.initialBytes,
  });

  final VaultController controller;
  final String? initialName;
  final List<int>? initialBytes;

  @override
  State<RestorePage> createState() => _RestorePageState();
}

class _RestorePageState extends State<RestorePage> {
  final _password = TextEditingController();
  final _recovery = TextEditingController();
  _RestoreMode _mode = _RestoreMode.password;
  String? _selectedName;
  List<int>? _selectedBytes;
  String? _selectedVaultId;
  String? _currentVaultId;
  String? _inspectionError;
  bool _inspecting = false;
  bool _hasCurrentVault = false;
  int _inspectionGeneration = 0;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _selectedName = widget.initialName;
    _selectedBytes = widget.initialBytes;
    final vaultPath = widget.controller.vaultPath;
    _hasCurrentVault = vaultPath != null && File(vaultPath).existsSync();
    _loadCurrentVaultId();
    if (_selectedBytes != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _inspectSelected();
      });
    }
  }

  @override
  void dispose() {
    _password.dispose();
    _recovery.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    try {
      final path = await widget.controller.pickOpenFile(title: '选择 PWB 备份文件');
      if (path == null) return;
      final bytes = await File(path).readAsBytes();
      if (!mounted) return;
      setState(() {
        _selectedName = path.split(Platform.pathSeparator).last;
        _selectedBytes = bytes;
        _selectedVaultId = null;
        _inspectionError = null;
        _error = null;
      });
      await _inspectSelected();
    } catch (error) {
      if (mounted) setState(() => _error = '无法读取备份文件：$error');
    }
  }

  Future<void> _loadCurrentVaultId() async {
    final vaultId = await widget.controller.currentLocalVaultId();
    if (!mounted) return;
    setState(() => _currentVaultId = vaultId);
  }

  Future<void> _inspectSelected() async {
    final bytes = _selectedBytes;
    if (bytes == null) return;
    final generation = ++_inspectionGeneration;
    setState(() {
      _inspecting = true;
      _selectedVaultId = null;
      _inspectionError = null;
    });
    try {
      final vaultId = await widget.controller.inspectVaultIdBytes(bytes);
      if (!mounted || generation != _inspectionGeneration) return;
      setState(() {
        _selectedVaultId = vaultId;
        _inspecting = false;
      });
    } catch (error) {
      if (!mounted || generation != _inspectionGeneration) return;
      setState(() {
        _inspectionError = '无法读取这份备份的文件头：${friendlyError(error)}';
        _inspecting = false;
      });
    }
  }

  bool get _isDifferentVault =>
      _selectedVaultId != null &&
      _currentVaultId != null &&
      _selectedVaultId != _currentVaultId;

  Future<void> _restore() async {
    if (_busy) return;
    final bytes = _selectedBytes;
    if (bytes == null) {
      setState(() => _error = '请先选择备份文件。');
      return;
    }
    if (_inspecting) {
      setState(() => _error = '正在检查备份身份，请稍候。');
      return;
    }
    if (_inspectionError != null) {
      setState(() => _error = '这份备份无法读取，不能用于恢复。');
      return;
    }
    final differentVault = _isDifferentVault;
    final hasCurrentVault = _hasCurrentVault;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          differentVault
              ? '替换为另一个密码库？'
              : hasCurrentVault
              ? '恢复本机密码库？'
              : '恢复密码库？',
        ),
        content: Text(
          differentVault
              ? '这份备份属于另一个密码库。继续会用它的数据替换当前本机密码库，'
                    '当前数据不会合并进来，只会保存为同目录的 '
                    'lunabox.pwb.pre-restore。恢复后，本机会改用备份中的密码库身份。'
              : !hasCurrentVault
              ? '恢复后本机会使用这份备份作为密码库。备份必须是完整的 PWB 文件。'
              : '恢复会用这份备份替换当前本机的密码库。备份必须是完整的 PWB 文件；'
                    '恢复前应用会把当前本地文件保存为 lunabox.pwb.pre-restore。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(differentVault ? '仍然替换' : '继续恢复'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_mode == _RestoreMode.password) {
        await widget.controller.restoreBackupBytes(
          bytes: bytes,
          password: _password.text,
        );
        if (!mounted) return;
        Navigator.of(context).popUntil((route) => route.isFirst);
      } else {
        await widget.controller.restoreBackupBytes(
          bytes: bytes,
          recoveryCode: _recovery.text.trim(),
        );
        if (!mounted) return;
        final changed = await showSetNewPasswordDialog(
          context,
          widget.controller,
        );
        if (!mounted) return;
        if (changed) {
          Navigator.of(context).popUntil((route) => route.isFirst);
        }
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
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('从备份恢复'),
      ),
      body: AppBackground(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: SectionCard(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Text(
                        '选择一份 PWB 备份',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '恢复会替换当前本机的密码库，不是把两份数据合并。'
                        '应用会先检查这份备份是否属于当前密码库。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: 18),
                      if (_error != null) ...<Widget>[
                        ErrorBanner(message: _error!),
                        const SizedBox(height: 14),
                      ],
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.07),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: scheme.primary.withValues(alpha: 0.2),
                          ),
                        ),
                        child: Row(
                          children: <Widget>[
                            Icon(
                              Icons.description_outlined,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    _selectedName == null
                                        ? '尚未选择备份文件'
                                        : _selectedName!,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  if (_selectedBytes != null)
                                    Text(
                                      '${(_selectedBytes!.length / 1024).toStringAsFixed(1)} KB',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: scheme.onSurfaceVariant,
                                          ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            FilledButton.tonal(
                              onPressed: _busy ? null : _pickFile,
                              child: const Text('选择文件'),
                            ),
                          ],
                        ),
                      ),
                      if (_inspecting) ...<Widget>[
                        const SizedBox(height: 12),
                        Row(
                          children: <Widget>[
                            const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              '正在检查备份身份…',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (_inspectionError != null) ...<Widget>[
                        const SizedBox(height: 12),
                        ErrorBanner(message: _inspectionError!),
                      ],
                      if (!_inspecting &&
                          _inspectionError == null &&
                          _selectedBytes != null &&
                          _currentVaultId != null) ...<Widget>[
                        const SizedBox(height: 12),
                        _VaultRelationNotice(differentVault: _isDifferentVault),
                      ],
                      const SizedBox(height: 20),
                      Text(
                        '如何解锁这份备份？',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        children: <Widget>[
                          ChoiceChip(
                            label: const Text('主密码'),
                            selected: _mode == _RestoreMode.password,
                            onSelected: _busy
                                ? null
                                : (_) => setState(
                                    () => _mode = _RestoreMode.password,
                                  ),
                          ),
                          ChoiceChip(
                            label: const Text('恢复密钥'),
                            selected: _mode == _RestoreMode.recovery,
                            onSelected: _busy
                                ? null
                                : (_) => setState(
                                    () => _mode = _RestoreMode.recovery,
                                  ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      if (_mode == _RestoreMode.password)
                        TextField(
                          controller: _password,
                          obscureText: true,
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: const InputDecoration(
                            labelText: '备份的主密码',
                            prefixIcon: Icon(Icons.key_rounded),
                          ),
                        )
                      else
                        TextField(
                          controller: _recovery,
                          minLines: 2,
                          maxLines: 4,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            height: 1.5,
                          ),
                          decoration: const InputDecoration(
                            labelText: '备份的恢复密钥',
                            hintText: 'XXXX-XXXX-XXXX-...',
                          ),
                        ),
                      if (_mode == _RestoreMode.recovery) ...<Widget>[
                        const SizedBox(height: 10),
                        Text(
                          '用恢复密钥恢复后，需要为本地密码库设置一个新的主密码。',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                      const SizedBox(height: 22),
                      FilledButton.icon(
                        onPressed:
                            _busy || _inspecting || _inspectionError != null
                            ? null
                            : _restore,
                        icon: _busy
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                ),
                              )
                            : const Icon(Icons.restore_rounded),
                        label: Text(_isDifferentVault ? '替换并解锁' : '恢复并解锁'),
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
}

class _VaultRelationNotice extends StatelessWidget {
  const _VaultRelationNotice({required this.differentVault});

  final bool differentVault;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final background = differentVault
        ? scheme.errorContainer.withValues(alpha: 0.55)
        : scheme.primary.withValues(alpha: 0.08);
    final foreground = differentVault
        ? scheme.onErrorContainer
        : scheme.onSurface;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(13),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            differentVault
                ? Icons.warning_amber_rounded
                : Icons.verified_user_outlined,
            color: differentVault ? scheme.error : scheme.primary,
            size: 22,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  differentVault ? '这份备份属于另一个密码库' : '这份备份属于当前密码库',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: foreground,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  differentVault
                      ? '恢复会替换当前本机密码库，当前数据不会合并进来，'
                            '只会保存为 lunabox.pwb.pre-restore。'
                      : '恢复会用这份备份替换本机数据，并重置同步基线。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: foreground.withValues(alpha: 0.85),
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
