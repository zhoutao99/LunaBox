import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/models.dart';
import '../../core/vault_controller.dart';
import '../clipboard_utils.dart';
import '../format.dart';
import '../widgets.dart';
import 'item_editor.dart';

class ItemDetailView extends StatefulWidget {
  const ItemDetailView({
    super.key,
    required this.item,
    required this.categoryName,
    required this.clipboardClearSeconds,
    required this.onEdit,
    required this.onDelete,
  });

  final VaultItem item;
  final String? categoryName;
  final int clipboardClearSeconds;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  State<ItemDetailView> createState() => _ItemDetailViewState();
}

class _ItemDetailViewState extends State<ItemDetailView> {
  bool _revealed = false;
  Timer? _hideTimer;

  @override
  void didUpdateWidget(covariant ItemDetailView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id) {
      _hideTimer?.cancel();
      _revealed = false;
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    super.dispose();
  }

  void _toggleReveal() {
    setState(() {
      _revealed = !_revealed;
      _hideTimer?.cancel();
      if (_revealed) {
        _hideTimer = Timer(const Duration(seconds: 10), () {
          if (mounted) setState(() => _revealed = false);
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final item = widget.item;
    final emptyPassword = item.password.isEmpty;
    final visiblePassword = emptyPassword
        ? '—'
        : _revealed
        ? item.password
        : '••••••••••••';
    return SectionCard(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.11),
                  borderRadius: BorderRadius.circular(16),
                ),
                alignment: Alignment.center,
                child: Text(
                  item.title.trim().isEmpty
                      ? '?'
                      : item.title.trim().substring(0, 1).toUpperCase(),
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      item.title,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: <Widget>[
                        _SmallPill(
                          icon: Icons.folder_outlined,
                          text: widget.categoryName ?? '未分类',
                        ),
                        if (item.favorite)
                          const _SmallPill(
                            icon: Icons.star_rounded,
                            text: '收藏',
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '编辑',
                onPressed: widget.onEdit,
                icon: const Icon(Icons.edit_outlined),
              ),
              IconButton(
                tooltip: '删除',
                onPressed: widget.onDelete,
                color: scheme.error,
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ],
          ),
          const SizedBox(height: 22),
          const Divider(),
          const SizedBox(height: 14),
          _DetailField(
            label: '账号',
            value: item.username.isEmpty ? '—' : item.username,
            onCopy: item.username.isEmpty
                ? null
                : () => ClipboardVault.copy(
                    context,
                    item.username,
                    clearAfterSeconds: widget.clipboardClearSeconds,
                    label: '账号已复制',
                  ),
          ),
          const SizedBox(height: 18),
          _DetailField(
            label: '密码',
            value: visiblePassword,
            monospace: true,
            onCopy: item.password.isEmpty
                ? null
                : () => ClipboardVault.copy(
                    context,
                    item.password,
                    clearAfterSeconds: widget.clipboardClearSeconds,
                    label: '密码已复制',
                  ),
            trailing: IconButton(
              tooltip: _revealed ? '隐藏密码' : '显示密码',
              onPressed: emptyPassword ? null : _toggleReveal,
              icon: Icon(
                _revealed
                    ? Icons.visibility_off_rounded
                    : Icons.visibility_rounded,
              ),
            ),
          ),
          if (item.url.isNotEmpty) ...<Widget>[
            const SizedBox(height: 18),
            _DetailField(
              label: '网址',
              value: item.url,
              onCopy: () => ClipboardVault.copy(
                context,
                item.url,
                clearAfterSeconds: widget.clipboardClearSeconds,
                label: '网址已复制',
              ),
            ),
          ],
          if (item.notes.isNotEmpty) ...<Widget>[
            const SizedBox(height: 18),
            _DetailLabel(label: '备注'),
            const SizedBox(height: 6),
            SelectableText(
              item.notes,
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.55),
            ),
          ],
          if (item.tags.isNotEmpty) ...<Widget>[
            const SizedBox(height: 18),
            _DetailLabel(label: '标签'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final tag in item.tags)
                  Chip(
                    label: Text(tag),
                    visualDensity: VisualDensity.compact,
                    side: BorderSide.none,
                    backgroundColor: scheme.primary.withValues(alpha: 0.08),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 22),
          Text(
            '更新于 ${formatDateTime(item.updatedAt)}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
            ),
          ),
        ],
      ),
    );
  }
}

class _SmallPill extends StatelessWidget {
  const _SmallPill({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 13, color: scheme.primary),
          const SizedBox(width: 4),
          Text(
            text,
            style: TextStyle(
              fontSize: 11.5,
              color: scheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailLabel extends StatelessWidget {
  const _DetailLabel({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      style: Theme.of(context).textTheme.labelLarge?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}

class _DetailField extends StatelessWidget {
  const _DetailField({
    required this.label,
    required this.value,
    this.onCopy,
    this.trailing,
    this.monospace = false,
  });

  final String label;
  final String value;
  final VoidCallback? onCopy;
  final Widget? trailing;
  final bool monospace;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _DetailLabel(label: label),
        const SizedBox(height: 4),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Expanded(
              child: SelectableText(
                value,
                style: theme.textTheme.bodyLarge?.copyWith(
                  height: 1.45,
                  fontFamily: monospace ? 'monospace' : null,
                  letterSpacing: monospace ? 0.5 : null,
                ),
              ),
            ),
            ?trailing,
            if (onCopy != null)
              IconButton(
                tooltip: '复制$label',
                onPressed: onCopy,
                icon: Icon(Icons.copy_rounded, size: 20, color: scheme.primary),
              ),
          ],
        ),
      ],
    );
  }
}

class ItemDetailPage extends StatelessWidget {
  const ItemDetailPage({
    super.key,
    required this.controller,
    required this.itemId,
    this.noun = '签',
    this.titleHint = '例如：GitHub、公司邮箱',
  });

  final VaultController controller;
  final String itemId;
  final String noun;
  final String titleHint;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text('$noun详情'),
      ),
      body: AppBackground(
        child: SafeArea(
          top: false,
          child: AnimatedBuilder(
            animation: controller,
            builder: (context, _) {
              final snapshot = controller.snapshot;
              VaultItem? item;
              if (snapshot != null) {
                for (final candidate in snapshot.items) {
                  if (candidate.id == itemId) {
                    item = candidate;
                    break;
                  }
                }
              }
              if (item == null) {
                return EmptyState(
                  icon: Icons.delete_outline_rounded,
                  title: '$noun已删除',
                  subtitle: '这条记录已不存在。',
                );
              }
              final current = item;
              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: ItemDetailView(
                      key: ValueKey<String>(
                        '${current.id}-${current.updatedAt}',
                      ),
                      item: current,
                      categoryName: snapshot?.categoryPath(current.categoryId),
                      clipboardClearSeconds:
                          snapshot?.settings.clipboardClearSeconds ?? 30,
                      onEdit: () => showItemEditor(
                        context,
                        controller,
                        item: current,
                        noun: noun,
                        titleHint: titleHint,
                      ),
                      onDelete: () => confirmDeleteItem(
                        context,
                        controller,
                        current,
                        closePage: true,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

Future<bool> confirmDeleteItem(
  BuildContext context,
  VaultController controller,
  VaultItem item, {
  bool closePage = false,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('删除“${item.title}”？'),
      content: const Text('删除后本地不会保留这条记录；云端旧备份仍可能包含它。'),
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
  if (confirmed != true) return false;
  try {
    await controller.deleteItem(item.id);
    if (closePage && context.mounted) {
      Navigator.of(context).pop();
    }
    return true;
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(friendlyError(error))));
    }
    return false;
  }
}
