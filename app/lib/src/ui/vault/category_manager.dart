import 'package:material_ui/material_ui.dart';

import '../../core/models.dart';
import '../../core/vault_controller.dart';
import '../format.dart';
import '../widgets.dart';

Future<void> showCategoryManager(
  BuildContext context,
  VaultController controller, {
  CategoryNaming naming = const CategoryNaming.standard(),
}) {
  return showDialog<void>(
    context: context,
    builder: (context) =>
        _CategoryManagerDialog(controller: controller, naming: naming),
  );
}

class _CategoryNameDialog extends StatefulWidget {
  const _CategoryNameDialog({
    required this.title,
    required this.fieldLabel,
    required this.initial,
    this.hint,
  });

  final String title;
  final String fieldLabel;
  final String initial;
  final String? hint;

  @override
  State<_CategoryNameDialog> createState() => _CategoryNameDialogState();
}

class _CategoryNameDialogState extends State<_CategoryNameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isNotEmpty) Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        autofillHints: const <String>[],
        decoration: InputDecoration(
          labelText: widget.fieldLabel,
          hintText: widget.hint,
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('确定')),
      ],
    );
  }
}

const String _topLevelParent = '__top_level__';

/// Terminology used by the category manager. Both desktop and Android use the
/// same 宝盒/格/签 hierarchy; the constructors are kept for existing call
/// sites.
class CategoryNaming {
  const CategoryNaming.standard();
  const CategoryNaming.android();

  String levelName(int depth) {
    if (depth <= 1) return '宝盒';
    if (depth == 2) return '格';
    return '子格';
  }

  String childName(int parentDepth) {
    return parentDepth <= 1 ? '格' : '子格';
  }

  String get itemName => '签';
  String get manageTitle => '管理宝盒与格';
  String get emptyLabel => '还没有宝盒';
  String get addRootFieldLabel => '新建宝盒';
  String get addRootHint => '例如：工作宝盒';
  String get description => '最多支持三级目录；点击右侧的 + 添加下一级。';
  String get topLevelLabel => '宝盒';
  String get topLevelSubtitle => '作为宝盒，不放在其他宝盒或格下';
  String get popupTooltip => '操作';

  String addChildTitle(String parentName, int parentDepth) =>
      '在“$parentName”下新建${childName(parentDepth)}';

  String addChildTooltip(int parentDepth) => '添加${childName(parentDepth)}';

  String addChildHint(int parentDepth) => parentDepth <= 1 ? '例如：常用' : '例如：测试';

  String renameTitle(int depth) => '重命名${levelName(depth)}';

  String moveTitle(String name, int depth) => '移动${levelName(depth)}“$name”';

  String fieldLabel(int depth) => '${levelName(depth)}名称';

  String nameRequiredMessage(int depth) => '请输入${levelName(depth)}名称。';

  String deleteTitle(String name, int depth) => '删除${levelName(depth)}“$name”？';

  String deleteDescription(int depth) =>
      '该${levelName(depth)}中的$itemName不会删除，会移动到“未分类”；'
      '直接下级${childName(depth)}会上移一级，不会被删除。';
}

class _CategoryManagerDialog extends StatefulWidget {
  const _CategoryManagerDialog({
    required this.controller,
    required this.naming,
  });

  final VaultController controller;
  final CategoryNaming naming;

  @override
  State<_CategoryManagerDialog> createState() => _CategoryManagerDialogState();
}

class _CategoryManagerDialogState extends State<_CategoryManagerDialog> {
  final _name = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _addRoot() async {
    if (_busy) return;
    if (_name.text.trim().isEmpty) {
      setState(() => _error = widget.naming.nameRequiredMessage(1));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.controller.addCategory(_name.text);
      _name.clear();
      if (mounted) {
        setState(() => _busy = false);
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

  Future<void> _runAction(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (mounted) setState(() => _busy = false);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(error);
        });
      }
    }
  }

  Future<String?> _askName({
    required String title,
    required String fieldLabel,
    String initial = '',
    String? hint,
  }) {
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => _CategoryNameDialog(
        title: title,
        fieldLabel: fieldLabel,
        initial: initial,
        hint: hint,
      ),
    );
  }

  Future<void> _addChild(VaultCategory parent) async {
    final depth = widget.controller.snapshot?.categoryDepth(parent.id) ?? 1;
    final name = await _askName(
      title: widget.naming.addChildTitle(parent.name, depth),
      fieldLabel: widget.naming.fieldLabel(depth + 1),
      hint: widget.naming.addChildHint(depth),
    );
    if (name == null) return;
    await _runAction(
      () => widget.controller.addCategory(name, parentId: parent.id),
    );
  }

  Future<void> _rename(VaultCategory category) async {
    final depth = widget.controller.snapshot?.categoryDepth(category.id) ?? 1;
    final name = await _askName(
      title: widget.naming.renameTitle(depth),
      fieldLabel: widget.naming.fieldLabel(depth),
      initial: category.name,
    );
    if (name == null || name == category.name) return;
    await _runAction(() => widget.controller.updateCategory(category.id, name));
  }

  Future<void> _move(VaultCategory category) async {
    final snapshot = widget.controller.snapshot;
    if (snapshot == null) return;
    final subtree = snapshot.categorySubtreeIds(category.id);
    final height = _subtreeHeight(snapshot, category.id);
    final targets = snapshot
        .categoriesInTreeOrder()
        .where(
          (candidate) =>
              !subtree.contains(candidate.id) &&
              snapshot.categoryDepth(candidate.id) <= 3 - height,
        )
        .toList(growable: false);
    final selected = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          widget.naming.moveTitle(
            category.name,
            widget.controller.snapshot?.categoryDepth(category.id) ?? 1,
          ),
        ),
        content: SizedBox(
          width: 360,
          height: 320,
          child: ListView(
            shrinkWrap: true,
            children: <Widget>[
              ListTile(
                leading: const Icon(Icons.home_outlined),
                title: Text(widget.naming.topLevelLabel),
                subtitle: Text(widget.naming.topLevelSubtitle),
                onTap: () => Navigator.of(dialogContext).pop(_topLevelParent),
              ),
              for (final target in targets)
                ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(target.name),
                  subtitle: Text(snapshot.categoryPath(target.id)),
                  onTap: () => Navigator.of(dialogContext).pop(target.id),
                ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
        ],
      ),
    );
    if (selected == null) return;
    final parentId = selected == _topLevelParent ? null : selected;
    await _runAction(
      () => widget.controller.moveCategory(category.id, parentId: parentId),
    );
  }

  int _subtreeHeight(VaultSnapshot snapshot, String id) {
    final topDepth = snapshot.categoryDepth(id);
    var maxDepth = topDepth;
    for (final childId in snapshot.categorySubtreeIds(id)) {
      final depth = snapshot.categoryDepth(childId);
      if (depth > maxDepth) maxDepth = depth;
    }
    return maxDepth - topDepth + 1;
  }

  Future<void> _delete(VaultCategory category) async {
    final depth = widget.controller.snapshot?.categoryDepth(category.id) ?? 1;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(widget.naming.deleteTitle(category.name, depth)),
        content: Text(widget.naming.deleteDescription(depth)),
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
    if (confirmed != true) return;
    await _runAction(() => widget.controller.deleteCategory(category.id));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AlertDialog(
      title: Text(widget.naming.manageTitle),
      content: SizedBox(
        width: double.maxFinite,
        height: 460,
        child: AnimatedBuilder(
          animation: widget.controller,
          builder: (context, _) {
            final snapshot = widget.controller.snapshot;
            final categories =
                snapshot?.categoriesInTreeOrder() ?? const <VaultCategory>[];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (_error != null) ...<Widget>[
                  ErrorBanner(message: _error!),
                  const SizedBox(height: 10),
                ],
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        controller: _name,
                        onSubmitted: (_) => _addRoot(),
                        decoration: InputDecoration(
                          labelText: widget.naming.addRootFieldLabel,
                          hintText: widget.naming.addRootHint,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilledButton(
                      onPressed: _busy ? null : _addRoot,
                      child: const Text('添加'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  widget.naming.description,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: categories.isEmpty
                      ? Center(
                          child: Text(
                            widget.naming.emptyLabel,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      : ListView.separated(
                          itemCount: categories.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final category = categories[index];
                            final depth =
                                snapshot?.categoryDepth(category.id) ?? 1;
                            return ListTile(
                              contentPadding: EdgeInsets.only(
                                left: (depth - 1) * 18,
                              ),
                              leading: Icon(
                                depth == 1
                                    ? Icons.folder_outlined
                                    : Icons.subdirectory_arrow_right_rounded,
                                color: scheme.primary,
                                size: 22,
                              ),
                              title: Text(
                                category.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: depth == 1
                                  ? null
                                  : Text(
                                      snapshot?.categoryPath(category.id) ?? '',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  if (depth < 3)
                                    IconButton(
                                      tooltip: widget.naming.addChildTooltip(
                                        depth,
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      onPressed: _busy
                                          ? null
                                          : () => _addChild(category),
                                      icon: const Icon(
                                        Icons.add_circle_outline_rounded,
                                      ),
                                    ),
                                  PopupMenuButton<String>(
                                    tooltip: widget.naming.popupTooltip,
                                    enabled: !_busy,
                                    onSelected: (action) {
                                      switch (action) {
                                        case 'rename':
                                          _rename(category);
                                          break;
                                        case 'move':
                                          _move(category);
                                          break;
                                        case 'delete':
                                          _delete(category);
                                          break;
                                      }
                                    },
                                    itemBuilder: (context) =>
                                        const <PopupMenuEntry<String>>[
                                          PopupMenuItem<String>(
                                            value: 'rename',
                                            child: Text('重命名'),
                                          ),
                                          PopupMenuItem<String>(
                                            value: 'move',
                                            child: Text('移动到…'),
                                          ),
                                          PopupMenuItem<String>(
                                            value: 'delete',
                                            child: Text('删除'),
                                          ),
                                        ],
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('完成'),
        ),
      ],
    );
  }
}
