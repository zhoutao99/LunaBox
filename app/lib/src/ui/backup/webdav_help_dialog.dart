import 'package:material_ui/material_ui.dart';

/// Shows the built-in WebDAV setup guide.
Future<void> showWebDavHelpDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const _WebDavHelpDialog(),
  );
}

class _WebDavHelpDialog extends StatelessWidget {
  const _WebDavHelpDialog();

  static const _steps = <String>[
    '打开坚果云网站：https://www.jianguoyun.com/d/home#/',
    '如果还没有坚果云账号，先注册并登录。',
    '点击右上角用户名，先选择“切换版本”，再进入“账户信息”。',
    '进入“安全选项”。',
    '在“第三方应用管理”中添加应用，生成应用专用密码。',
    '复制页面给出的服务器地址、用户名和应用专用密码。',
    '在 LunaBox 的“备份与设置”中找到“WebDAV 云同步与备份”，填入服务器地址、用户名和应用专用密码。',
    '“远程目录”保持默认的 PasswordVault 即可，也可以填写其他目录。',
    '点击“保存配置”，再点击“测试连接”，确认目录可用。',
    '点击“立即同步”验证上传；恢复时在云端备份列表中选择想要恢复的文件。',
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.86;
    final bodyStyle = theme.textTheme.bodyMedium?.copyWith(height: 1.6);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 560, maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 10, 10),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '帮助',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  TextButton(
                    key: const ValueKey<String>('webdav-help-close'),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('关闭'),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: SelectionArea(
                child: SingleChildScrollView(
                  key: const ValueKey<String>('webdav-help-scroll'),
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'WebDAV 备份教程',
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Divider(color: scheme.outlineVariant),
                      const SizedBox(height: 12),
                      Text(
                        'LunaBox 支持通过 WebDAV 进行加密云备份，所有支持 WebDAV 的云盘都可以使用。下面以坚果云为例说明配置步骤。WebDAV 地址必须以 https:// 开头；当前不支持 HTTP 明文和不受信任的自签名证书。',
                        style: bodyStyle,
                      ),
                      const SizedBox(height: 18),
                      for (
                        var index = 0;
                        index < _steps.length;
                        index++
                      ) ...<Widget>[
                        _HelpStep(index: index + 1, text: _steps[index]),
                        if (index != _steps.length - 1)
                          const SizedBox(height: 10),
                      ],
                      const SizedBox(height: 22),
                      Text(
                        '自动同步说明',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '• 打开“自动同步”后，LunaBox 会在解锁、回到前台、本机修改后和定时检查时自动同步。',
                        style: bodyStyle,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '• 每次同步都会生成新的快照，不会覆盖已有备份。自动同步快照超过 30 份时会清理旧快照，保留约 20 份；手动云端备份不会自动清理。',
                        style: bodyStyle,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '• 云端只保存加密的 .pwb 文件，主密码和恢复密钥不会上传；恢复时仍需要备份当时使用的主密码或恢复密钥。',
                        style: bodyStyle,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HelpStep extends StatelessWidget {
  const _HelpStep({required this.index, required this.text});

  final int index;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyMedium?.copyWith(height: 1.6);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SizedBox(
          width: 26,
          child: Text(
            '$index.',
            style: style?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
        Expanded(child: Text(text, style: style)),
      ],
    );
  }
}
