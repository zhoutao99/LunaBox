import 'package:material_ui/material_ui.dart';

import '../../core/vault_controller.dart';
import '../format.dart';
import '../widgets.dart';
import 'set_new_password_dialog.dart';

class RecoveryUnlockPage extends StatefulWidget {
  const RecoveryUnlockPage({super.key, required this.controller});

  final VaultController controller;

  @override
  State<RecoveryUnlockPage> createState() => _RecoveryUnlockPageState();
}

class _RecoveryUnlockPageState extends State<RecoveryUnlockPage> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final code = _code.text.trim();
    if (code.isEmpty) {
      setState(() => _error = '请输入恢复密钥。');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.controller.unlockWithRecoveryCode(code);
      if (!mounted) return;
      final changed = await showSetNewPasswordDialog(
        context,
        widget.controller,
      );
      if (!mounted) return;
      if (changed) {
        Navigator.of(context).popUntil((route) => route.isFirst);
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
        title: const Text('使用恢复密钥'),
      ),
      body: AppBackground(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: SectionCard(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Text(
                        '输入创建密码库时保存的恢复密钥。',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '字母不区分大小写，可以带空格或短横线。恢复成功后需要设置新的主密码。',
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
                      TextField(
                        controller: _code,
                        autofocus: true,
                        minLines: 3,
                        maxLines: 5,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          height: 1.5,
                        ),
                        decoration: const InputDecoration(
                          labelText: '恢复密钥',
                          hintText: 'XXXX-XXXX-XXXX-...',
                        ),
                      ),
                      const SizedBox(height: 18),
                      FilledButton(
                        onPressed: _busy ? null : _submit,
                        child: _busy
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.4,
                                ),
                              )
                            : const Text('用恢复密钥解锁'),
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
