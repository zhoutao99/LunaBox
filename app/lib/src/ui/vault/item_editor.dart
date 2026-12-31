import 'package:material_ui/material_ui.dart';

import '../../core/models.dart';
import '../../core/vault_controller.dart';
import '../format.dart';
import '../widgets.dart';

Future<void> showItemEditor(
  BuildContext context,
  VaultController controller, {
  VaultItem? item,
  String? initialCategoryId,
  String noun = '签',
  String titleHint = '例如：GitHub、公司邮箱',
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _ItemEditorDialog(
      controller: controller,
      item: item,
      initialCategoryId: initialCategoryId,
      noun: noun,
      titleHint: titleHint,
    ),
  );
}

class _ItemEditorDialog extends StatefulWidget {
  const _ItemEditorDialog({
    required this.controller,
    this.item,
    this.initialCategoryId,
    required this.noun,
    required this.titleHint,
  });

  final VaultController controller;
  final VaultItem? item;
  final String? initialCategoryId;
  final String noun;
  final String titleHint;

  @override
  State<_ItemEditorDialog> createState() => _ItemEditorDialogState();
}

class _ItemEditorDialogState extends State<_ItemEditorDialog> {
  late final TextEditingController _title;
  late final TextEditingController _username;
  late final TextEditingController _password;
  late final TextEditingController _url;
  late final TextEditingController _notes;
  late final TextEditingController _tags;
  String? _categoryId;
  bool _favorite = false;
  bool _obscure = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    _title = TextEditingController(text: item?.title ?? '');
    _username = TextEditingController(text: item?.username ?? '');
    _password = TextEditingController(text: item?.password ?? '');
    _url = TextEditingController(text: item?.url ?? '');
    _notes = TextEditingController(text: item?.notes ?? '');
    _tags = TextEditingController(text: item?.tags.join(', ') ?? '');
    _favorite = item?.favorite ?? false;
    final snapshot = widget.controller.snapshot;
    final categories =
        snapshot?.categoriesInTreeOrder() ?? const <VaultCategory>[];
    final wanted = item?.categoryId ?? widget.initialCategoryId;
    _categoryId = categories.any((category) => category.id == wanted)
        ? wanted
        : null;
  }

  @override
  void dispose() {
    _title.dispose();
    _username.dispose();
    _password.dispose();
    _url.dispose();
    _notes.dispose();
    _tags.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    if (_title.text.trim().isEmpty) {
      setState(() => _error = '标题不能为空。');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final tags = _tags.text
        .split(RegExp('[,，]'))
        .map((tag) => tag.trim())
        .where((tag) => tag.isNotEmpty)
        .toList();
    final draft = ItemDraft(
      categoryId: _categoryId,
      title: _title.text,
      username: _username.text,
      password: _password.text,
      url: _url.text,
      notes: _notes.text,
      tags: tags,
      favorite: _favorite,
    );
    try {
      final item = widget.item;
      if (item == null) {
        await widget.controller.addItem(draft);
      } else {
        await widget.controller.updateItem(item.id, draft);
      }
      if (mounted) Navigator.of(context).pop();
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
    final snapshot = widget.controller.snapshot;
    final categories =
        snapshot?.categoriesInTreeOrder() ?? const <VaultCategory>[];
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600, maxHeight: 760),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(
                    widget.item == null
                        ? Icons.add_rounded
                        : Icons.edit_rounded,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.item == null
                          ? '新建${widget.noun}'
                          : '编辑${widget.noun}',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              if (_error != null) ...<Widget>[
                ErrorBanner(message: _error!),
                const SizedBox(height: 14),
              ],
              TextField(
                controller: _title,
                autofocus: true,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: '标题',
                  hintText: widget.titleHint,
                  prefixIcon: const Icon(Icons.title_rounded),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                '宝盒 / 格',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  ChoiceChip(
                    label: const Text('未分类'),
                    selected: _categoryId == null,
                    onSelected: _busy
                        ? null
                        : (_) => setState(() => _categoryId = null),
                  ),
                  for (final category in categories)
                    ChoiceChip(
                      label: Text(
                        snapshot?.categoryPath(category.id) ?? category.name,
                      ),
                      selected: _categoryId == category.id,
                      onSelected: _busy
                          ? null
                          : (_) => setState(() => _categoryId = category.id),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _username,
                textInputAction: TextInputAction.next,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: '账号',
                  prefixIcon: Icon(Icons.person_outline_rounded),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _password,
                obscureText: _obscure,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: '密码',
                  prefixIcon: const Icon(Icons.key_rounded),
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
              const SizedBox(height: 14),
              TextField(
                controller: _url,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: '网址',
                  prefixIcon: Icon(Icons.link_rounded),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _notes,
                minLines: 2,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: '备注',
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _tags,
                decoration: const InputDecoration(
                  labelText: '标签',
                  hintText: '用逗号分隔，例如：工作, 开发',
                  prefixIcon: Icon(Icons.sell_outlined),
                ),
              ),
              const SizedBox(height: 10),
              SwitchListTile(
                value: _favorite,
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _favorite = value),
                contentPadding: EdgeInsets.zero,
                title: const Text('收藏'),
                secondary: Icon(
                  _favorite ? Icons.star_rounded : Icons.star_border_rounded,
                  color: _favorite
                      ? Colors.amber.shade600
                      : scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  TextButton(
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _busy ? null : _save,
                    child: _busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2.2),
                          )
                        : const Text('保存'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
