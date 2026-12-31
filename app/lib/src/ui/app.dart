import 'package:material_ui/material_ui.dart';

import '../core/appearance.dart';
import '../core/vault_controller.dart';
import '../core/window_theme.dart';
import 'auth/unlock_screen.dart';
import 'auth/welcome_screen.dart';
import 'clipboard_utils.dart';
import 'theme.dart';
import 'vault/vault_home.dart';
import 'widgets.dart';

class LunaBoxApp extends StatefulWidget {
  const LunaBoxApp({super.key, required this.controller});

  final VaultController controller;

  @override
  State<LunaBoxApp> createState() => _LunaBoxAppState();
}

class _LunaBoxAppState extends State<LunaBoxApp> with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_handleControllerChange);
    _syncWindowTheme();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncWindowTheme();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_handleControllerChange);
    super.dispose();
  }

  void _handleControllerChange() {
    _syncWindowTheme();
    if (widget.controller.status == VaultStatus.locked ||
        widget.controller.status == VaultStatus.welcome) {
      ClipboardVault.clearNow();
      // Locking must also dismiss dialogs and pushed pages. Otherwise a page
      // opened before locking (for example WebDAV settings) could remain
      // visible on top of the unlock screen.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _navigatorKey.currentState?.popUntil((route) => route.isFirst);
      });
    }
  }

  void _syncWindowTheme() {
    final mode = widget.controller.themeMode;
    final systemDark =
        WidgetsBinding.instance.platformDispatcher.platformBrightness ==
        Brightness.dark;
    final dark = switch (mode) {
      AppThemeMode.system => systemDark,
      AppThemeMode.light => false,
      AppThemeMode.dark => true,
    };
    final theme = buildPwbTheme(
      dark ? Brightness.dark : Brightness.light,
      accentId: widget.controller.accentId,
    );
    WindowThemeService.apply(theme);
  }

  @override
  void didChangePlatformBrightness() {
    _syncWindowTheme();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.controller.onAppResumed();
      return;
    }
    if (state == AppLifecycleState.inactive) {
      widget.controller.onAppInactive();
      return;
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      widget.controller.onAppBackgrounded();
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        return MaterialApp(
          navigatorKey: _navigatorKey,
          title: 'LunaBox',
          debugShowCheckedModeBanner: false,
          theme: buildPwbTheme(
            Brightness.light,
            accentId: widget.controller.accentId,
          ),
          darkTheme: buildPwbTheme(
            Brightness.dark,
            accentId: widget.controller.accentId,
          ),
          themeMode: switch (widget.controller.themeMode) {
            AppThemeMode.system => ThemeMode.system,
            AppThemeMode.light => ThemeMode.light,
            AppThemeMode.dark => ThemeMode.dark,
          },
          home: switch (widget.controller.status) {
            VaultStatus.loading => const _SplashScreen(),
            VaultStatus.error => _FatalErrorScreen(
              controller: widget.controller,
            ),
            VaultStatus.welcome => WelcomeScreen(controller: widget.controller),
            VaultStatus.locked => UnlockScreen(controller: widget.controller),
            VaultStatus.unlocked => VaultHome(controller: widget.controller),
          },
        );
      },
    );
  }
}

class _SplashScreen extends StatelessWidget {
  const _SplashScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: AppBackground(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const BrandMark(size: 84),
              const SizedBox(height: 22),
              const MoonPhaseLoader(size: 34),
            ],
          ),
        ),
      ),
    );
  }
}

class _FatalErrorScreen extends StatelessWidget {
  const _FatalErrorScreen({required this.controller});

  final VaultController controller;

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
                constraints: const BoxConstraints(maxWidth: 520),
                child: SectionCard(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Icon(
                        Icons.warning_amber_rounded,
                        color: scheme.error,
                        size: 46,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        '密码库核心没有启动',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '请确认应用包中包含 pwb_ffi 动态库，并且本地存储目录可访问。',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest.withValues(
                            alpha: 0.45,
                          ),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: SelectableText(
                          controller.errorMessage ?? '未知错误',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontFamily: 'monospace',
                            height: 1.45,
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      FilledButton.icon(
                        onPressed: controller.initialize,
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('重试'),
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
