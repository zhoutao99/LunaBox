import 'package:material_ui/material_ui.dart';

import '../clipboard_utils.dart';
import '../widgets.dart';

Future<void> showRecoveryCodeDialog(BuildContext context, String recoveryCode) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _RecoveryCodeDialog(recoveryCode: recoveryCode),
  );
}

class _RecoveryCodeDialog extends StatefulWidget {
  const _RecoveryCodeDialog({required this.recoveryCode});

  final String recoveryCode;

  @override
  State<_RecoveryCodeDialog> createState() => _RecoveryCodeDialogState();
}

class _RecoveryCodeDialogState extends State<_RecoveryCodeDialog> {
  bool _saved = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
      contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
      actionsPadding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
      title: const Row(
        children: <Widget>[
          Icon(Icons.key_rounded),
          SizedBox(width: 10),
          Text('保存恢复密钥'),
        ],
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                '如果忘记主密码，或换到新设备，只能靠它恢复密码库。'
                '恢复密钥只显示这一次，请离线保存，不要截图或放进云端备份。',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.55,
                ),
              ),
              const SizedBox(height: 18),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: scheme.primary.withValues(alpha: 0.25),
                  ),
                ),
                child: Stack(
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.only(right: 40),
                      child: SelectableText(
                        widget.recoveryCode,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w700,
                          height: 1.6,
                          letterSpacing: 0.3,
                        ),
                      ),
                    ),
                    Positioned(
                      top: 0,
                      right: 0,
                      child: IconButton(
                        tooltip: '复制恢复密钥',
                        onPressed: () => ClipboardVault.copy(
                          context,
                          widget.recoveryCode,
                          label: '已复制恢复密钥',
                        ),
                        icon: const Icon(Icons.copy_rounded, size: 20),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: () => ClipboardVault.copy(
                  context,
                  widget.recoveryCode,
                  label: '已复制恢复密钥',
                ),
                icon: const Icon(Icons.copy_rounded),
                label: const Text('复制恢复密钥'),
              ),
              const SizedBox(height: 18),
              SectionCard(
                color: scheme.errorContainer.withValues(alpha: 0.35),
                padding: const EdgeInsets.all(14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(
                      Icons.info_outline_rounded,
                      color: scheme.error,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '主密码和恢复密钥都丢失后，数据无法找回。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onErrorContainer,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              CheckboxListTile(
                value: _saved,
                onChanged: (value) => setState(() => _saved = value ?? false),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('我已离线保存恢复密钥'),
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        FilledButton(
          onPressed: _saved ? () => Navigator.of(context).pop() : null,
          child: const Text('完成'),
        ),
      ],
    );
  }
}
