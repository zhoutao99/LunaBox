import 'package:material_ui/material_ui.dart';

import '../../core/vault_controller.dart';
import '../format.dart';
import '../input_formatters.dart';
import '../widgets.dart';

Future<bool> showSetNewPasswordDialog(
  BuildContext context,
  VaultController controller,
) async {
  final changed = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _SetNewPasswordDialog(controller: controller),
  );
  return changed ?? false;
}

class _SetNewPasswordDialog extends StatefulWidget {
  const _SetNewPasswordDialog({required this.controller});

  final VaultController controller;

  @override
  State<_SetNewPasswordDialog> createState() => _SetNewPasswordDialogState();
}

class _SetNewPasswordDialogState extends State<_SetNewPasswordDialog> {
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _obscure = true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final password = _password.text;
    if (password.characters.length < 12) {
      setState(() => _error = '主密码至少需要 12 个字符。');
      return;
    }
    if (password != _confirm.text) {
      setState(() => _error = '两次输入的主密码不一致。');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.controller.setMasterPassword(password);
      if (mounted) Navigator.of(context).pop(true);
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
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('设置新的主密码'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                '恢复密钥已解锁数据。请设置一个新的主密码，之后用它解锁本地密码库。',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant, height: 1.5),
              ),
              const SizedBox(height: 16),
              if (_error != null) ...<Widget>[
                ErrorBanner(message: _error!),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: _password,
                obscureText: _obscure,
                autofocus: true,
                inputFormatters: [asciiMasterPasswordFormatter],
                decoration: InputDecoration(
                  labelText: '新主密码',
                  hintText: '至少 12 个字符，仅支持英文、数字和英文符号',
                  suffixIcon: IconButton(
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
                controller: _confirm,
                obscureText: _obscure,
                inputFormatters: [asciiMasterPasswordFormatter],
                onSubmitted: (_) => _submit(),
                decoration: const InputDecoration(labelText: '再次输入新主密码'),
              ),
              const SizedBox(height: 12),
              Text(
                '旧备份仍然需要旧主密码或恢复密钥；设置完成后建议重新备份一次。',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2.2),
                )
              : const Text('完成'),
        ),
      ],
    );
  }
}
