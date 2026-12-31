import 'package:material_ui/material_ui.dart';

import '../../core/vault_controller.dart';
import '../format.dart';
import '../input_formatters.dart';
import '../widgets.dart';

Future<bool> showChangeMasterPasswordDialog(
  BuildContext context,
  VaultController controller,
) async {
  final changed = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ChangeMasterPasswordDialog(controller: controller),
  );
  return changed ?? false;
}

class _ChangeMasterPasswordDialog extends StatefulWidget {
  const _ChangeMasterPasswordDialog({required this.controller});

  final VaultController controller;

  @override
  State<_ChangeMasterPasswordDialog> createState() =>
      _ChangeMasterPasswordDialogState();
}

class _ChangeMasterPasswordDialogState
    extends State<_ChangeMasterPasswordDialog> {
  final _current = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _obscure = true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final current = _current.text;
    final password = _password.text;
    if (current.isEmpty) {
      setState(() => _error = '请输入当前主密码。');
      return;
    }
    if (password.characters.length < 12) {
      setState(() => _error = '新主密码至少需要 12 个字符。');
      return;
    }
    if (password == current) {
      setState(() => _error = '新主密码不能与当前主密码相同。');
      return;
    }
    if (password != _confirm.text) {
      setState(() => _error = '两次输入的新主密码不一致。');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.controller.changeMasterPassword(
        currentPassword: current,
        newPassword: password,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      final message = friendlyError(error);
      setState(() {
        _busy = false;
        _error = message.contains('密码不正确') ? '当前主密码不正确。' : message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AlertDialog(
      title: const Text('修改主密码'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                '只修改本机的解锁主密码，其他设备需要在各自设备上修改。\n'
                '恢复密钥保持不变；修改后本机解锁使用新主密码。\n'
                '之前的本地备份、云端备份和已有同步快照仍然需要旧主密码或恢复密钥。\n'
                '修改完成后建议重新导出一份本地备份。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.55,
                ),
              ),
              const SizedBox(height: 14),
              if (_error != null) ...<Widget>[
                ErrorBanner(message: _error!),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: _current,
                obscureText: _obscure,
                autocorrect: false,
                enableSuggestions: false,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: '当前主密码',
                  hintText: '用于验证身份',
                  prefixIcon: const Icon(Icons.lock_outline_rounded),
                  suffixIcon: IconButton(
                    tooltip: _obscure ? '显示' : '隐藏',
                    onPressed: () => setState(() => _obscure = !_obscure),
                    icon: Icon(
                      _obscure
                          ? Icons.visibility_rounded
                          : Icons.visibility_off_rounded,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _password,
                obscureText: _obscure,
                autocorrect: false,
                enableSuggestions: false,
                inputFormatters: [asciiMasterPasswordFormatter],
                decoration: const InputDecoration(
                  labelText: '新主密码',
                  hintText: '至少 12 个字符，仅支持英文、数字和英文符号',
                  prefixIcon: Icon(Icons.key_rounded),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _confirm,
                obscureText: _obscure,
                autocorrect: false,
                enableSuggestions: false,
                inputFormatters: [asciiMasterPasswordFormatter],
                onSubmitted: (_) => _submit(),
                decoration: const InputDecoration(
                  labelText: '确认新主密码',
                  prefixIcon: Icon(Icons.key_rounded),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2.2),
                )
              : const Text('确认修改'),
        ),
      ],
    );
  }
}
