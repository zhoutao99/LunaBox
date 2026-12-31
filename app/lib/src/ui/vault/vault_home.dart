import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/models.dart';
import '../../core/vault_controller.dart';
import '../backup/backup_page.dart';
import '../clipboard_utils.dart';
import '../format.dart';
import '../widgets.dart';
import 'category_manager.dart';
import 'item_detail.dart';
import 'item_editor.dart';
import 'mobile_vault_home.dart';

const String _allCategory = '__all__';
const String _uncategorized = '__none__';

class VaultHome extends StatefulWidget {
  const VaultHome({super.key, required this.controller, this.useMobileLayout});

  final VaultController controller;

  /// Defaults to [Platform.isAndroid]; only overridden by widget tests that
  /// need to render the Android layout on a desktop test host.
  final bool? useMobileLayout;

  @override
  State<VaultHome> createState() => _VaultHomeState();
}

class _VaultHomeState extends State<VaultHome> {
  final _searchController = TextEditingController();
  String _selectedCategoryId = _allCategory;
  String _query = '';
  String? _selectedItemId;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openAddItem() async {
    final initialCategory = _selectedCategoryId.startsWith('__')
        ? null
        : _selectedCategoryId;
    await showItemEditor(
      context,
      widget.controller,
      initialCategoryId: initialCategory,
    );
  }

  Future<void> _openBackup() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BackupPage(controller: widget.controller),
      ),
    );
  }

  Future<void> _lock() async {
    await ClipboardVault.clearNow();
    await widget.controller.lock();
  }

  List<VaultItem> _filteredItems(VaultSnapshot snapshot) {
    final query = _query.trim().toLowerCase();
    final selectedCategoryExists =
        _selectedCategoryId.startsWith('__') ||
        snapshot.categoryById(_selectedCategoryId) != null;
    final subtreeIds = _selectedCategoryId.startsWith('__')
        ? const <String>{}
        : snapshot.categorySubtreeIds(_selectedCategoryId);
    final result = snapshot.items.where((item) {
      final categoryMatches = switch (_selectedCategoryId) {
        _allCategory => true,
        _uncategorized => item.categoryId == null,
        _ when !selectedCategoryExists => true,
        _ => item.categoryId != null && subtreeIds.contains(item.categoryId),
      };
      if (!categoryMatches) return false;
      if (query.isEmpty) return true;
      final haystack = <String>[
        item.title,
        item.username,
        item.url,
        item.notes,
        ...item.tags,
      ].join(' ').toLowerCase();
      return haystack.contains(query);
    }).toList();
    result.sort((a, b) {
      if (a.favorite != b.favorite) return a.favorite ? -1 : 1;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });
    return result;
  }

  String _titleForCategory(VaultSnapshot snapshot) {
    if (_selectedCategoryId == _allCategory) return '全部签';
    if (_selectedCategoryId == _uncategorized) return '未分类';
    return snapshot.categoryById(_selectedCategoryId) == null
        ? '全部签'
        : snapshot.categoryPath(_selectedCategoryId);
  }

  void _selectCategory(String id, bool isDrawer) {
    setState(() {
      _selectedCategoryId = id;
      _selectedItemId = null;
    });
    if (isDrawer) {
      Navigator.of(context).pop();
    }
  }

  void _openBackupFromDrawer(bool isDrawer) {
    if (isDrawer) {
      Navigator.of(context).pop();
    }
    _openBackup();
  }

  void _lockFromDrawer(bool isDrawer) {
    if (isDrawer) {
      Navigator.of(context).pop();
    }
    _lock();
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.controller.snapshot;
    if (snapshot == null) {
      return const SizedBox.shrink();
    }
    // Windows keeps the sidebar layout untouched; Android uses the card
    // drill-down home instead.
    if (widget.useMobileLayout ?? Platform.isAndroid) {
      return MobileVaultHome(controller: widget.controller);
    }
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 900;
        final inlineDetail = constraints.maxWidth >= 1220;
        final list = _buildListPanel(
          context,
          snapshot,
          showAddButton: wide,
          inlineDetail: inlineDetail,
        );

        if (wide) {
          final content = inlineDetail
              ? Row(
                  children: <Widget>[
                    SizedBox(width: 390, child: list),
                    VerticalDivider(
                      width: 1,
                      color: theme.colorScheme.outlineVariant.withValues(
                        alpha: 0.35,
                      ),
                    ),
                    Expanded(child: _buildInlineDetail(snapshot)),
                  ],
                )
              : list;
          return Scaffold(
            backgroundColor: Colors.transparent,
            body: AppBackground(
              child: SafeArea(
                child: Row(
                  children: <Widget>[
                    SizedBox(
                      width: 252,
                      child: _Sidebar(
                        controller: widget.controller,
                        snapshot: snapshot,
                        selectedCategoryId: _selectedCategoryId,
                        isDrawer: false,
                        onSelect: _selectCategory,
                        onOpenBackup: () => _openBackupFromDrawer(false),
                        onLock: () => _lockFromDrawer(false),
                      ),
                    ),
                    VerticalDivider(
                      width: 1,
                      color: theme.colorScheme.outlineVariant.withValues(
                        alpha: 0.35,
                      ),
                    ),
                    Expanded(child: content),
                  ],
                ),
              ),
            ),
          );
        }

        return Scaffold(
          backgroundColor: theme.scaffoldBackgroundColor,
          drawer: Drawer(
            width: 306,
            child: SafeArea(
              child: _Sidebar(
                controller: widget.controller,
                snapshot: snapshot,
                selectedCategoryId: _selectedCategoryId,
                isDrawer: true,
                onSelect: _selectCategory,
                onOpenBackup: () => _openBackupFromDrawer(true),
                onLock: () => _lockFromDrawer(true),
              ),
            ),
          ),
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            titleSpacing: 4,
            title: Row(
              children: <Widget>[
                const BrandMark(size: 34),
                const SizedBox(width: 10),
                Text(
                  'LunaBox',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          floatingActionButton: FloatingActionButton(
            onPressed: _openAddItem,
            tooltip: '新建签',
            child: const Icon(Icons.add_rounded),
          ),
          body: AppBackground(child: SafeArea(top: false, child: list)),
        );
      },
    );
  }

  Widget _buildListPanel(
    BuildContext context,
    VaultSnapshot snapshot, {
    required bool showAddButton,
    required bool inlineDetail,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final items = _filteredItems(snapshot);
    final title = _titleForCategory(snapshot);

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 22, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${items.length} 个签 · 本地加密',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (showAddButton)
                inlineDetail
                    ? IconButton.filledTonal(
                        tooltip: '新建签',
                        onPressed: _openAddItem,
                        icon: const Icon(Icons.add_rounded),
                      )
                    : FilledButton.icon(
                        onPressed: _openAddItem,
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('新建签'),
                      ),
            ],
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _searchController,
            onChanged: (value) => setState(() => _query = value),
            decoration: InputDecoration(
              hintText: '搜索标题、账号、网址、标签',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清除搜索',
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _query = '');
                      },
                      icon: const Icon(Icons.close_rounded),
                    ),
            ),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: items.isEmpty
                ? EmptyState(
                    icon: snapshot.items.isEmpty
                        ? Icons.inventory_2_outlined
                        : Icons.search_off_rounded,
                    title: snapshot.items.isEmpty ? '密码库还是空的' : '没有找到匹配的签',
                    subtitle: snapshot.items.isEmpty
                        ? '这里还是一片静谧的夜空，开始记录你的星光吧。'
                        : '换个关键词，或者切换到其他宝盒。',
                    action: snapshot.items.isEmpty
                        ? FilledButton.icon(
                            onPressed: _openAddItem,
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('新建签'),
                          )
                        : null,
                  )
                : ListView.separated(
                    padding: const EdgeInsets.only(bottom: 96),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final item = items[index];
                      final selected =
                          inlineDetail && item.id == _selectedItemId;
                      return _ItemCard(
                        item: item,
                        categoryName: snapshot.categoryPath(item.categoryId),
                        selected: selected,
                        onTap: () {
                          if (inlineDetail) {
                            setState(() => _selectedItemId = item.id);
                          } else {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => ItemDetailPage(
                                  controller: widget.controller,
                                  itemId: item.id,
                                ),
                              ),
                            );
                          }
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildInlineDetail(VaultSnapshot snapshot) {
    VaultItem? selected;
    if (_selectedItemId != null) {
      for (final item in snapshot.items) {
        if (item.id == _selectedItemId) {
          selected = item;
          break;
        }
      }
    }
    if (selected == null) {
      return const EmptyState(
        icon: Icons.keyboard_alt_outlined,
        title: '选择一个签查看详情',
        subtitle: '也可以新建签，账号和密码会分开复制。',
      );
    }
    final item = selected;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 700),
          child: ItemDetailView(
            key: ValueKey<String>('${item.id}-${item.updatedAt}'),
            item: item,
            categoryName: snapshot.categoryPath(item.categoryId),
            clipboardClearSeconds: snapshot.settings.clipboardClearSeconds,
            onEdit: () =>
                showItemEditor(context, widget.controller, item: item),
            onDelete: () async {
              final deleted = await confirmDeleteItem(
                context,
                widget.controller,
                item,
              );
              if (deleted && mounted) {
                setState(() => _selectedItemId = null);
              }
            },
          ),
        ),
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.controller,
    required this.snapshot,
    required this.selectedCategoryId,
    required this.isDrawer,
    required this.onSelect,
    required this.onOpenBackup,
    required this.onLock,
  });

  final VaultController controller;
  final VaultSnapshot snapshot;
  final String selectedCategoryId;
  final bool isDrawer;
  final void Function(String id, bool isDrawer) onSelect;
  final VoidCallback onOpenBackup;
  final VoidCallback onLock;

  int _countFor(String categoryId) {
    if (categoryId == _allCategory) return snapshot.items.length;
    if (categoryId == _uncategorized) {
      return snapshot.items.where((item) => item.categoryId == null).length;
    }
    final ids = snapshot.categorySubtreeIds(categoryId);
    return snapshot.items
        .where(
          (item) => item.categoryId != null && ids.contains(item.categoryId),
        )
        .length;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final collapsedIds = controller.collapsedCategoryIds;
    final visibleCategories = snapshot.categoriesVisibleWhenCollapsed(
      collapsedIds,
    );
    final collapsibleIds = <String>[
      for (final category in snapshot.categories)
        if (snapshot.categoryHasChildren(category.id)) category.id,
    ];
    final anyExpanded = collapsibleIds.any((id) => !collapsedIds.contains(id));
    return Material(
      color: scheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 20, 14, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: <Widget>[
                  const BrandMark(size: 42),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'LunaBox',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                          ),
                        ),
                        Text(
                          '本地加密密码库',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 26),
            Row(
              children: <Widget>[
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '宝盒',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: anyExpanded ? '折叠全部宝盒' : '展开全部宝盒',
                  visualDensity: VisualDensity.compact,
                  onPressed: collapsibleIds.isEmpty
                      ? null
                      : () => controller.setCategoriesCollapsed(
                          collapsibleIds,
                          collapsed: anyExpanded,
                        ),
                  icon: Icon(
                    anyExpanded
                        ? Icons.unfold_less_rounded
                        : Icons.unfold_more_rounded,
                    size: 20,
                  ),
                ),
                IconButton(
                  tooltip: '新建宝盒',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _promptAddCategory(context, controller),
                  icon: const Icon(Icons.create_new_folder_outlined, size: 20),
                ),
                IconButton(
                  tooltip: '管理宝盒与格',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => showCategoryManager(context, controller),
                  icon: const Icon(Icons.tune_rounded, size: 20),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: <Widget>[
                  _SidebarItem(
                    icon: Icons.shield_outlined,
                    label: '全部',
                    count: _countFor(_allCategory),
                    selected: selectedCategoryId == _allCategory,
                    onTap: () => onSelect(_allCategory, isDrawer),
                  ),
                  _SidebarItem(
                    icon: Icons.inbox_outlined,
                    label: '未分类',
                    count: _countFor(_uncategorized),
                    selected: selectedCategoryId == _uncategorized,
                    onTap: () => onSelect(_uncategorized, isDrawer),
                  ),
                  for (final category in visibleCategories)
                    _SidebarItem(
                      key: ValueKey<String>('sidebar-category-${category.id}'),
                      icon:
                          snapshot.categoryHasChildren(category.id) &&
                              !collapsedIds.contains(category.id)
                          ? Icons.folder_open_rounded
                          : Icons.folder_outlined,
                      label: category.name,
                      count: _countFor(category.id),
                      selected: selectedCategoryId == category.id,
                      depth: snapshot.categoryDepth(category.id),
                      hasChildren: snapshot.categoryHasChildren(category.id),
                      expanded: !collapsedIds.contains(category.id),
                      onTap: () {
                        onSelect(category.id, isDrawer);
                        // On the desktop sidebar the whole row folds/unfolds the
                        // subtree. In the transient drawer, selecting a category
                        // closes the drawer, so folding stays on the chevron to
                        // avoid surprising state changes between opens.
                        if (!isDrawer &&
                            snapshot.categoryHasChildren(category.id)) {
                          controller.toggleCategoryCollapsed(category.id);
                        }
                      },
                      onToggleExpand:
                          isDrawer && snapshot.categoryHasChildren(category.id)
                          ? () =>
                                controller.toggleCategoryCollapsed(category.id)
                          : null,
                    ),
                  if (snapshot.categories.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 18, 12, 0),
                      child: Text(
                        '还没有宝盒。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const Divider(),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: onOpenBackup,
              icon: const Icon(Icons.backup_outlined, size: 19),
              label: const Text('备份与设置'),
            ),
            const SizedBox(height: 6),
            TextButton.icon(
              onPressed: onLock,
              icon: const Icon(Icons.lock_outline_rounded, size: 19),
              label: const Text('锁定密码库'),
            ),
          ],
        ),
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    super.key,
    required this.icon,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
    this.depth = 1,
    this.hasChildren = false,
    this.expanded = true,
    this.onToggleExpand,
  });

  final IconData icon;
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;
  final int depth;
  final bool hasChildren;
  final bool expanded;
  final VoidCallback? onToggleExpand;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final levels = (depth - 1).clamp(0, 8);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected
            ? scheme.secondary.withValues(alpha: 0.16)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 44,
            child: Row(
              children: <Widget>[
                for (var level = 0; level < levels; level++)
                  SizedBox(
                    width: 14,
                    height: 44,
                    child: Center(
                      child: Container(
                        width: 1,
                        height: 44,
                        color: scheme.outlineVariant.withValues(alpha: 0.55),
                      ),
                    ),
                  ),
                SizedBox(
                  width: 30,
                  height: 44,
                  child: hasChildren
                      ? Material(
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: onToggleExpand,
                            borderRadius: BorderRadius.circular(8),
                            child: Center(
                              child: AnimatedRotation(
                                turns: expanded ? 0.25 : 0,
                                duration: const Duration(milliseconds: 180),
                                curve: Curves.easeOutCubic,
                                child: Icon(
                                  Icons.chevron_right_rounded,
                                  size: 22,
                                  color: selected
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        )
                      : null,
                ),
                Icon(
                  icon,
                  size: 19,
                  color: selected ? scheme.primary : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: selected ? scheme.primary : scheme.onSurface,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  '$count',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: selected
                        ? scheme.primary
                        : scheme.onSurfaceVariant.withValues(alpha: 0.8),
                  ),
                ),
                const SizedBox(width: 12),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ItemCard extends StatelessWidget {
  const _ItemCard({
    required this.item,
    required this.categoryName,
    required this.selected,
    required this.onTap,
  });

  final VaultItem item;
  final String categoryName;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: selected
                ? scheme.secondary.withValues(alpha: isDark ? 0.2 : 0.12)
                : scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected
                  ? scheme.primary.withValues(alpha: 0.45)
                  : scheme.outlineVariant.withValues(alpha: 0.38),
            ),
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(13),
                ),
                alignment: Alignment.center,
                child: Text(
                  item.title.trim().isEmpty
                      ? '?'
                      : item.title.trim().substring(0, 1).toUpperCase(),
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (item.favorite)
                          Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: Icon(
                              Icons.star_rounded,
                              size: 17,
                              color: Colors.amber.shade600,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      item.username.isEmpty ? '未填写账号' : item.username,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 140),
                    child: Text(
                      categoryName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 19,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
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

Future<void> _promptAddCategory(
  BuildContext context,
  VaultController controller,
) async {
  final nameController = TextEditingController();
  final name = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('新建宝盒'),
      content: TextField(
        controller: nameController,
        autofocus: true,
        onSubmitted: (value) => Navigator.of(context).pop(value.trim()),
        decoration: const InputDecoration(
          labelText: '宝盒名称',
          hintText: '例如：工作宝盒',
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.of(context).pop(nameController.text.trim()),
          child: const Text('创建'),
        ),
      ],
    ),
  );
  nameController.dispose();
  if (name == null || name.isEmpty) return;
  try {
    await controller.addCategory(name);
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(friendlyError(error))));
    }
  }
}
