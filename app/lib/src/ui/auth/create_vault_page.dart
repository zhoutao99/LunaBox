import 'package:material_ui/material_ui.dart';

import '../../core/vault_controller.dart';
import '../format.dart';
import '../input_formatters.dart';
import '../widgets.dart';
import 'cloud_restore_page.dart';
import 'recovery_code_dialog.dart';

class CreateVaultPage extends StatefulWidget {
  const CreateVaultPage({super.key, required this.controller});

  final VaultController controller;

  @override
  State<CreateVaultPage> createState() => _CreateVaultPageState();
}

class _CreateVaultPageState extends State<CreateVaultPage> {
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
      final recoveryCode = await widget.controller.createVault(password);
      if (!mounted) return;
      await showRecoveryCodeDialog(context, recoveryCode);
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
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
        title: const Text('创建密码库'),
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
                      Row(
                        children: <Widget>[
                          const BrandMark(size: 54),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  '设置主密码',
                                  style: theme.textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '它只用于本机解密，不会发送到任何服务器。',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 26),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.07),
                          borderRadius: BorderRadius.circular(13),
                          border: Border.all(
                            color: scheme.primary.withValues(alpha: 0.18),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              '这里用于第一台设备。',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '如果已经在其他设备上使用 LunaBox，请改为从云端恢复加入。'
                              '两台设备分别创建的是两份独立密码库，不会自动合并。',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                                height: 1.45,
                              ),
                            ),
                            const SizedBox(height: 4),
                            TextButton.icon(
                              onPressed: _busy
                                  ? null
                                  : () {
                                      Navigator.of(context).push(
                                        MaterialPageRoute<void>(
                                          builder: (_) => CloudRestorePage(
                                            controller: widget.controller,
                                          ),
                                        ),
                                      );
                                    },
                              icon: const Icon(Icons.cloud_download_outlined),
                              label: const Text('改为从云端恢复已有密码库'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                      if (_error != null) ...<Widget>[
                        ErrorBanner(message: _error!),
                        const SizedBox(height: 14),
                      ],
                      TextField(
                        controller: _password,
                        autofocus: true,
                        obscureText: _obscure,
                        autocorrect: false,
                        enableSuggestions: false,
                        inputFormatters: [asciiMasterPasswordFormatter],
                        decoration: InputDecoration(
                          labelText: '主密码',
                          hintText: '至少 12 个字符，仅支持英文、数字和英文符号',
                          suffixIcon: IconButton(
                            tooltip: _obscure ? '显示' : '隐藏',
                            onPressed: () =>
                                setState(() => _obscure = !_obscure),
                            icon: Icon(
                              _obscure
                                  ? Icons.visibility_rounded
                                  : Icons.visibility_off_rounded,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: _confirm,
                        obscureText: _obscure,
                        autocorrect: false,
                        enableSuggestions: false,
                        inputFormatters: [asciiMasterPasswordFormatter],
                        onSubmitted: (_) => _submit(),
                        decoration: const InputDecoration(labelText: '确认主密码'),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        '主密码不会上传，也无法由我们找回。创建完成后会显示一次恢复密钥，请离线保存。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: 22),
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
                            : const Text('创建并生成恢复密钥'),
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
