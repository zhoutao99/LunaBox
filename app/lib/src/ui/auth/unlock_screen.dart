import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/vault_controller.dart';
import '../format.dart';
import '../widgets.dart';
import 'cloud_restore_page.dart';
import 'recovery_unlock_page.dart';
import 'restore_page.dart';

class UnlockScreen extends StatefulWidget {
  const UnlockScreen({super.key, required this.controller});

  final VaultController controller;

  @override
  State<UnlockScreen> createState() => _UnlockScreenState();
}

class _UnlockScreenState extends State<UnlockScreen>
    with WidgetsBindingObserver {
  final _password = TextEditingController();
  bool _obscure = true;
  bool _busy = false;
  String? _error;
  bool _autoPromptAttempted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeAutoPrompt());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _password.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    if (state == AppLifecycleState.paused && !_busy) {
      _autoPromptAttempted = false;
    } else if (state == AppLifecycleState.resumed) {
      _maybeAutoPrompt();
    }
  }

  void _maybeAutoPrompt() {
    if (_autoPromptAttempted || _busy || !mounted) return;
    if (defaultTargetPlatform != TargetPlatform.android) return;
    if (!widget.controller.biometricEnabled ||
        !widget.controller.biometricAvailable) {
      return;
    }
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    _autoPromptAttempted = true;
    unawaited(_unlockWithQuick(automatic: true));
  }

  Future<void> _unlock() async {
    if (_busy) return;
    final password = _password.text;
    if (password.isEmpty) {
      setState(() => _error = '请输入主密码。');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.controller.unlock(password);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(error);
        });
      }
    }
  }

  Future<void> _unlockWithQuick({bool automatic = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (defaultTargetPlatform == TargetPlatform.windows) {
        await widget.controller.unlockWithWindowsHello();
      } else {
        await widget.controller.unlockWithBiometric();
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          final cancelled =
              error is PlatformException && error.code == 'cancelled';
          _error = automatic && cancelled ? null : friendlyError(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      body: AppBackground(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Column(
                  children: <Widget>[
                    const BrandMark(size: 82),
                    const SizedBox(height: 24),
                    Text(
                      '欢迎回来',
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.6,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '输入主密码，解锁只属于你的密码库。',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 28),
                    SectionCard(
                      padding: const EdgeInsets.all(22),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          if (_error != null) ...<Widget>[
                            ErrorBanner(message: _error!),
                            const SizedBox(height: 14),
                          ],
                          if (widget.controller.biometricEnabled ||
                              widget
                                  .controller
                                  .windowsHelloEnabled) ...<Widget>[
                            FilledButton.tonalIcon(
                              onPressed: _busy
                                  ? null
                                  : () => _unlockWithQuick(),
                              icon: Icon(
                                defaultTargetPlatform == TargetPlatform.windows
                                    ? Icons.verified_user_rounded
                                    : Icons.fingerprint_rounded,
                              ),
                              label: Text(
                                defaultTargetPlatform == TargetPlatform.windows
                                    ? '使用 Windows PIN 解锁'
                                    : '使用指纹解锁',
                              ),
                            ),
                            const SizedBox(height: 14),
                            Row(
                              children: <Widget>[
                                const Expanded(child: Divider()),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                  child: Text(
                                    '或使用主密码',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                                const Expanded(child: Divider()),
                              ],
                            ),
                            const SizedBox(height: 14),
                          ],
                          TextField(
                            controller: _password,
                            autofocus: true,
                            obscureText: _obscure,
                            autocorrect: false,
                            enableSuggestions: false,
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) => _unlock(),
                            onChanged: (_) {
                              if (_error != null) setState(() => _error = null);
                            },
                            decoration: InputDecoration(
                              labelText: '主密码',
                              prefixIcon: const Icon(Icons.key_rounded),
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
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: _busy ? null : _unlock,
                            child: _busy
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.4,
                                    ),
                                  )
                                : const Text('解锁'),
                          ),
                          if (defaultTargetPlatform == TargetPlatform.windows &&
                              widget.controller.windowsHelloAvailable &&
                              !widget
                                  .controller
                                  .windowsHelloEnabled) ...<Widget>[
                            const SizedBox(height: 10),
                            Text(
                              '尚未启用 Windows PIN 快速解锁。'
                              '用主密码解锁后，可在「备份与设置」中启用。',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                                height: 1.45,
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 4,
                            children: <Widget>[
                              TextButton(
                                onPressed: _busy
                                    ? null
                                    : () {
                                        Navigator.of(context).push(
                                          MaterialPageRoute<void>(
                                            builder: (_) => RecoveryUnlockPage(
                                              controller: widget.controller,
                                            ),
                                          ),
                                        );
                                      },
                                child: const Text('忘记主密码？使用恢复密钥'),
                              ),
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
                                child: const Text('从本地备份恢复'),
                              ),
                              TextButton(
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
                                child: const Text('从云端恢复'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      '你的密码只保存在本机；WebDAV 上只有加密快照。',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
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
}
