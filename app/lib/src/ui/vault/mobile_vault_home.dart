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

const String _allScope = '__all__';
const String _uncategorizedScope = '__none__';
const String _manageAction = '__manage__';

/// Android home layout: 宝盒 tabs -> 格 cards -> 签 list.
///
/// The desktop sidebar layout lives in [VaultHome] and is intentionally left
/// untouched; this screen only replaces the Android navigation.
class MobileVaultHome extends StatefulWidget {
  const MobileVaultHome({super.key, required this.controller});

  final VaultController controller;

  @override
  State<MobileVaultHome> createState() => _MobileVaultHomeState();
}

class _MobileVaultHomeState extends State<MobileVaultHome> {
  final _searchController = TextEditingController();
  final List<String> _drillPath = <String>[];
  late final PageController _pageController;
  String _query = '';
  String? _selectedTabId;
  String _tabsSignature = '';
  String? _animatingTabId;

  @override
  void initState() {
    super.initState();
    final snapshot = widget.controller.snapshot;
    var initialPage = 0;
    if (snapshot != null) {
      final tabs = _tabsFor(_topLevelBoxes(snapshot));
      final index = tabs.indexWhere((tab) => tab.id == _effectiveTab(snapshot));
      if (index >= 0) initialPage = index;
    }
    _pageController = PageController(initialPage: initialPage);
  }

  @override
  void dispose() {
    _searchController.dispose();
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _openBackup() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            BackupPage(controller: widget.controller, useMobileLayout: true),
      ),
    );
  }

  Future<void> _lock() async {
    await ClipboardVault.clearNow();
    await widget.controller.lock();
  }

  Future<void> _openAddItem(String? categoryId) async {
    await showItemEditor(
      context,
      widget.controller,
      initialCategoryId: categoryId,
      noun: '签',
      titleHint: '例如：GitHub、邮箱',
    );
  }

  Future<void> _openItem(VaultItem item) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ItemDetailPage(
          controller: widget.controller,
          itemId: item.id,
          noun: '签',
          titleHint: '例如：GitHub、邮箱',
        ),
      ),
    );
  }

  Future<void> _selectTab(String id) async {
    final snapshot = widget.controller.snapshot;
    if (snapshot == null) return;
    final tabs = _tabsFor(_topLevelBoxes(snapshot));
    final index = tabs.indexWhere((tab) => tab.id == id);
    if (index < 0) return;
    if (_query.isNotEmpty) _searchController.clear();
    setState(() {
      _selectedTabId = id;
      _drillPath.clear();
      _query = '';
    });
    if (!_pageController.hasClients) return;
    if (_pageController.page?.round() == index) return;
    _animatingTabId = id;
    try {
      await _pageController.animateToPage(
        index,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    } finally {
      if (_animatingTabId == id) _animatingTabId = null;
    }
  }

  void _onPageChanged(int index) {
    if (_animatingTabId != null) return;
    final snapshot = widget.controller.snapshot;
    if (snapshot == null) return;
    final tabs = _tabsFor(_topLevelBoxes(snapshot));
    if (index < 0 || index >= tabs.length) return;
    final id = tabs[index].id;
    if (id == _effectiveTab(snapshot)) return;
    if (_query.isNotEmpty) _searchController.clear();
    setState(() {
      _selectedTabId = id;
      _drillPath.clear();
      _query = '';
    });
  }

  void _pushCategory(String id) {
    setState(() {
      final snapshot = widget.controller.snapshot;
      if (snapshot != null) {
        final tabId = _effectiveTab(snapshot);
        final current = _sanitizedDrillPath(snapshot, tabId);
        _drillPath
          ..clear()
          ..addAll(current)
          ..add(id);
      } else {
        _drillPath.add(id);
      }
    });
  }

  void _handleUp() {
    if (_query.trim().isNotEmpty) {
      _clearSearch();
      return;
    }
    if (_drillPath.isEmpty) return;
    setState(() {
      final snapshot = widget.controller.snapshot;
      if (snapshot != null) {
        final tabId = _effectiveTab(snapshot);
        final current = _sanitizedDrillPath(snapshot, tabId);
        _drillPath
          ..clear()
          ..addAll(current);
      }
      if (_drillPath.isNotEmpty) _drillPath.removeLast();
    });
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() => _query = '');
  }

  List<({String id, String label})> _tabsFor(List<VaultCategory> boxes) {
    return <({String id, String label})>[
      (id: _allScope, label: '全部'),
      for (final box in boxes) (id: box.id, label: box.name),
      (id: _uncategorizedScope, label: '未分类'),
    ];
  }

  List<VaultCategory> _topLevelBoxes(VaultSnapshot snapshot) {
    return snapshot
        .categoriesInTreeOrder()
        .where((category) => snapshot.categoryDepth(category.id) == 1)
        .toList(growable: false);
  }

  List<VaultCategory> _childrenOf(VaultSnapshot snapshot, String id) {
    return snapshot
        .categoriesInTreeOrder()
        .where((category) => category.parentId == id)
        .toList(growable: false);
  }

  String _effectiveTab(VaultSnapshot snapshot) {
    final selected = _selectedTabId;
    if (selected == _allScope || selected == _uncategorizedScope) {
      return selected!;
    }
    if (selected != null) {
      final category = snapshot.categoryById(selected);
      if (category != null && category.parentId == null) return selected;
    }
    final boxes = _topLevelBoxes(snapshot);
    if (boxes.isNotEmpty) return boxes.first.id;
    return _allScope;
  }

  List<String> _sanitizedDrillPath(VaultSnapshot snapshot, String tabId) {
    if (tabId == _allScope || tabId == _uncategorizedScope) {
      return const <String>[];
    }
    final result = <String>[];
    for (final id in _drillPath) {
      final category = snapshot.categoryById(id);
      if (category == null) break;
      final expectedParent = result.isEmpty ? tabId : result.last;
      if (category.parentId != expectedParent) break;
      result.add(id);
    }
    return result;
  }

  String? _addCategoryFor(
    VaultSnapshot snapshot,
    String tabId,
    List<String> drillPath,
  ) {
    if (drillPath.isNotEmpty) return drillPath.last;
    if (tabId == _allScope || tabId == _uncategorizedScope) return null;
    return snapshot.categoryById(tabId) == null ? null : tabId;
  }

  int _subtreeItemCount(VaultSnapshot snapshot, String categoryId) {
    final ids = snapshot.categorySubtreeIds(categoryId);
    return snapshot.items
        .where(
          (item) => item.categoryId != null && ids.contains(item.categoryId),
        )
        .length;
  }

  int _compareItems(VaultItem a, VaultItem b) {
    if (a.favorite != b.favorite) return a.favorite ? -1 : 1;
    return a.title.toLowerCase().compareTo(b.title.toLowerCase());
  }

  List<VaultItem> _matchingItems(VaultSnapshot snapshot, String query) {
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty) return const <VaultItem>[];
    final items = snapshot.items.where((item) {
      final haystack = <String>[
        item.title,
        item.username,
        item.url,
        item.notes,
        ...item.tags,
      ].join(' ').toLowerCase();
      return haystack.contains(needle);
    }).toList()..sort(_compareItems);
    return items;
  }

  Future<void> _promptAddCategory(
    BuildContext context, {
    required String title,
    required String fieldLabel,
    required String hint,
    String? parentId,
  }) async {
    final name = await showDialog<String>(
      context: context,
      builder: (context) => _MobileAddCategoryDialog(
        title: title,
        fieldLabel: fieldLabel,
        hint: hint,
      ),
    );
    if (name == null || name.isEmpty) return;
    try {
      await widget.controller.addCategory(name, parentId: parentId);
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(error))));
      }
    }
  }

  Future<void> _promptAddBox(BuildContext context) {
    return _promptAddCategory(
      context,
      title: '新建宝盒',
      fieldLabel: '宝盒名称',
      hint: '例如：工作宝盒',
    );
  }

  Future<void> _promptAddGrid(
    BuildContext context, {
    required String parentId,
    required String title,
    required String fieldLabel,
    required String hint,
  }) {
    return _promptAddCategory(
      context,
      title: title,
      fieldLabel: fieldLabel,
      hint: hint,
      parentId: parentId,
    );
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.controller.snapshot;
    if (snapshot == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final boxes = _topLevelBoxes(snapshot);
    final tabs = _tabsFor(boxes);
    final tabId = _effectiveTab(snapshot);
    final drillPath = _sanitizedDrillPath(snapshot, tabId);
    final signature = tabs.map((tab) => tab.id).join('|');
    if (signature != _tabsSignature) {
      _tabsSignature = signature;
      final targetIndex = tabs.indexWhere((tab) => tab.id == tabId);
      if (targetIndex >= 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_pageController.hasClients) return;
          if (_animatingTabId != null) return;
          if (_pageController.page?.round() != targetIndex) {
            _pageController.jumpToPage(targetIndex);
          }
        });
      }
    }
    final searching = _query.trim().isNotEmpty;
    final currentCategory = drillPath.isEmpty
        ? null
        : snapshot.categoryById(drillPath.last);
    final showBack = drillPath.isNotEmpty;
    final title = showBack && currentCategory != null
        ? currentCategory.name
        : 'LunaBox';
    return PopScope(
      canPop: !searching && drillPath.isEmpty,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleUp();
      },
      child: Scaffold(
        backgroundColor: theme.scaffoldBackgroundColor,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          titleSpacing: 4,
          leading: showBack
              ? IconButton(
                  tooltip: '返回上一级',
                  onPressed: _handleUp,
                  icon: const Icon(Icons.arrow_back_rounded),
                )
              : null,
          title: showBack
              ? Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                )
              : Row(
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
          actions: <Widget>[
            IconButton(
              tooltip: '备份与设置',
              onPressed: _openBackup,
              icon: const Icon(Icons.backup_outlined),
            ),
            IconButton(
              tooltip: '锁定密码库',
              onPressed: _lock,
              icon: const Icon(Icons.lock_outline_rounded),
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: () =>
              _openAddItem(_addCategoryFor(snapshot, tabId, drillPath)),
          tooltip: '新建签',
          child: const Icon(Icons.add_rounded),
        ),
        body: AppBackground(
          child: SafeArea(
            top: false,
            child: Column(
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: TextField(
                    key: const ValueKey<String>('mobile-search'),
                    controller: _searchController,
                    onChanged: (value) => setState(() => _query = value),
                    decoration: InputDecoration(
                      hintText: '搜索标题、账号、网址、标签',
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '清除搜索',
                              onPressed: _clearSearch,
                              icon: const Icon(Icons.close_rounded),
                            ),
                    ),
                  ),
                ),
                _buildTabStrip(context, boxes, tabId),
                Expanded(
                  child: PageView.builder(
                    key: const ValueKey<String>('mobile-tab-swipe'),
                    controller: _pageController,
                    physics: searching
                        ? const NeverScrollableScrollPhysics()
                        : const PageScrollPhysics(),
                    itemCount: tabs.length,
                    onPageChanged: _onPageChanged,
                    itemBuilder: (context, index) {
                      final tab = tabs[index];
                      if (searching && tab.id == tabId) {
                        return _buildSearchResults(context, snapshot);
                      }
                      final pageDrillPath = tab.id == tabId
                          ? drillPath
                          : const <String>[];
                      return _buildContent(
                        context,
                        snapshot,
                        boxes,
                        tab.id,
                        pageDrillPath,
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTabStrip(
    BuildContext context,
    List<VaultCategory> boxes,
    String tabId,
  ) {
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: SizedBox(
        height: 48,
        child: Row(
          children: <Widget>[
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.only(left: 12, right: 4),
                child: Row(
                  children: <Widget>[
                    _MobileTopTab(
                      key: const ValueKey<String>('mobile-tab-__all__'),
                      label: '全部',
                      selected: tabId == _allScope,
                      onTap: () => _selectTab(_allScope),
                    ),
                    for (final box in boxes)
                      _MobileTopTab(
                        key: ValueKey<String>('mobile-tab-${box.id}'),
                        label: box.name,
                        selected: tabId == box.id,
                        onTap: () => _selectTab(box.id),
                      ),
                    _MobileTopTab(
                      key: const ValueKey<String>('mobile-tab-__none__'),
                      label: '未分类',
                      selected: tabId == _uncategorizedScope,
                      onTap: () => _selectTab(_uncategorizedScope),
                    ),
                  ],
                ),
              ),
            ),
            if (boxes.isEmpty)
              TextButton.icon(
                key: const ValueKey<String>('mobile-add-box'),
                onPressed: () => _promptAddBox(context),
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('新建宝盒'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
              )
            else
              IconButton(
                key: const ValueKey<String>('mobile-add-box'),
                tooltip: '新建宝盒',
                visualDensity: VisualDensity.compact,
                onPressed: () => _promptAddBox(context),
                icon: const Icon(Icons.add_rounded, size: 21),
              ),
            IconButton(
              key: const ValueKey<String>('mobile-tabs-menu'),
              tooltip: '所有宝盒',
              visualDensity: VisualDensity.compact,
              onPressed: _showTabsSheet,
              icon: const Icon(Icons.menu, size: 21),
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }

  Future<void> _showTabsSheet() async {
    final snapshot = widget.controller.snapshot;
    if (snapshot == null) return;
    final boxes = _topLevelBoxes(snapshot);
    final tabId = _effectiveTab(snapshot);
    final selected = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => _MobileTabsSheet(
        key: const ValueKey<String>('mobile-tabs-sheet'),
        tabs: _tabsFor(boxes),
        selectedTabId: tabId,
      ),
    );
    if (!mounted || selected == null) return;
    if (selected == _manageAction) {
      await showCategoryManager(
        context,
        widget.controller,
        naming: const CategoryNaming.android(),
      );
      return;
    }
    await _selectTab(selected);
  }

  Widget _buildContent(
    BuildContext context,
    VaultSnapshot snapshot,
    List<VaultCategory> boxes,
    String tabId,
    List<String> drillPath,
  ) {
    if (drillPath.isNotEmpty) {
      final category = snapshot.categoryById(drillPath.last);
      if (category != null) {
        return _buildCategoryPage(context, snapshot, category);
      }
    }
    if (tabId == _uncategorizedScope) {
      final items =
          snapshot.items.where((item) => item.categoryId == null).toList()
            ..sort(_compareItems);
      return _buildSignList(
        context,
        snapshot,
        items: items,
        title: '未分类',
        categoryId: null,
        showCategoryOnCards: false,
        emptyTitle: '没有未分类的签',
        emptySubtitle: '所有签都已经归入宝盒。',
        header: boxes.isEmpty ? _buildNoBoxHint(context) : null,
      );
    }
    if (tabId == _allScope) {
      return _buildAllSigns(context, snapshot, boxes);
    }
    final box = snapshot.categoryById(tabId);
    if (box == null) {
      return _buildAllSigns(context, snapshot, boxes);
    }
    return _buildBoxPage(context, snapshot, box);
  }

  Widget _buildAllSigns(
    BuildContext context,
    VaultSnapshot snapshot,
    List<VaultCategory> boxes,
  ) {
    final items = snapshot.items.toList()..sort(_compareItems);
    return _buildSignList(
      context,
      snapshot,
      items: items,
      title: '全部签',
      categoryId: null,
      showCategoryOnCards: true,
      emptyTitle: '密码库还是空的',
      emptySubtitle: '这里还是一片静谧的夜空，开始记录你的星光吧。',
      header: boxes.isEmpty ? _buildNoBoxHint(context) : null,
    );
  }

  Widget _buildNoBoxHint(BuildContext context) {
    return _MobileEmptyInline(
      icon: Icons.folder_outlined,
      title: '还没有宝盒',
      subtitle: '新建一个宝盒来收纳格和签。',
      action: OutlinedButton.icon(
        onPressed: () => _promptAddBox(context),
        icon: const Icon(Icons.add_rounded),
        label: const Text('新建宝盒'),
      ),
    );
  }

  Widget _buildBoxPage(
    BuildContext context,
    VaultSnapshot snapshot,
    VaultCategory box,
  ) {
    final theme = Theme.of(context);
    final grids = _childrenOf(snapshot, box.id);
    final directSigns =
        snapshot.items.where((item) => item.categoryId == box.id).toList()
          ..sort(_compareItems);
    final width = MediaQuery.sizeOf(context).width;
    final columns = width >= 900
        ? 4
        : width >= 600
        ? 3
        : 2;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                '格（${grids.length}）',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            TextButton.icon(
              key: ValueKey<String>('mobile-add-grid-${box.id}'),
              onPressed: () => _promptAddGrid(
                context,
                parentId: box.id,
                title: '新建格',
                fieldLabel: '格名称',
                hint: '例如：常用',
              ),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('新建格'),
            ),
          ],
        ),
        if (grids.isEmpty)
          _MobileEmptyInline(
            icon: Icons.grid_view_rounded,
            title: '还没有格',
            subtitle: '新建一个格来收纳签。',
            action: OutlinedButton.icon(
              onPressed: () => _promptAddGrid(
                context,
                parentId: box.id,
                title: '新建格',
                fieldLabel: '格名称',
                hint: '例如：常用',
              ),
              icon: const Icon(Icons.add_rounded),
              label: const Text('新建格'),
            ),
          )
        else
          GridView.builder(
            shrinkWrap: true,
            primary: false,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: grids.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              mainAxisExtent: 140,
            ),
            itemBuilder: (context, index) {
              final grid = grids[index];
              return _MobileGridCard(
                key: ValueKey<String>('mobile-grid-${grid.id}'),
                category: grid,
                itemCount: _subtreeItemCount(snapshot, grid.id),
                childCount: _childrenOf(snapshot, grid.id).length,
                onTap: () => _pushCategory(grid.id),
              );
            },
          ),
        if (directSigns.isNotEmpty) ...<Widget>[
          const SizedBox(height: 18),
          Text(
            '未分格的签（${directSigns.length}）',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          for (final item in directSigns)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _MobileItemCard(
                key: ValueKey<String>('mobile-item-${item.id}'),
                item: item,
                categoryName: '',
                onTap: () => _openItem(item),
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildCategoryPage(
    BuildContext context,
    VaultSnapshot snapshot,
    VaultCategory category,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final childGrids = _childrenOf(snapshot, category.id);
    final directSigns =
        snapshot.items.where((item) => item.categoryId == category.id).toList()
          ..sort(_compareItems);
    if (childGrids.isEmpty) {
      return _buildSignList(
        context,
        snapshot,
        items: directSigns,
        title: '签',
        categoryId: category.id,
        breadcrumb: snapshot.categoryPath(category.id),
        showCategoryOnCards: false,
        emptyTitle: '这里还没有签',
        emptySubtitle: '点右下角 + 新建签。',
      );
    }
    final depth = snapshot.categoryDepth(category.id);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            snapshot.categoryPath(category.id),
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                '子格（${childGrids.length}）',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            if (depth < 3)
              TextButton.icon(
                onPressed: () => _promptAddGrid(
                  context,
                  parentId: category.id,
                  title: '新建子格',
                  fieldLabel: '子格名称',
                  hint: '例如：测试',
                ),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('新建子格'),
              ),
          ],
        ),
        for (final child in childGrids)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _MobileCategoryTile(
              key: ValueKey<String>('mobile-category-${child.id}'),
              category: child,
              itemCount: _subtreeItemCount(snapshot, child.id),
              childCount: _childrenOf(snapshot, child.id).length,
              onTap: () => _pushCategory(child.id),
            ),
          ),
        if (directSigns.isNotEmpty) ...<Widget>[
          const SizedBox(height: 14),
          Text(
            '直接签（${directSigns.length}）',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          for (final item in directSigns)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _MobileItemCard(
                key: ValueKey<String>('mobile-item-${item.id}'),
                item: item,
                categoryName: '',
                onTap: () => _openItem(item),
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildSignList(
    BuildContext context,
    VaultSnapshot snapshot, {
    required List<VaultItem> items,
    required String title,
    required String? categoryId,
    String? breadcrumb,
    required String emptyTitle,
    required String emptySubtitle,
    required bool showCategoryOnCards,
    Widget? header,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (items.isEmpty) {
      final empty = EmptyState(
        icon: Icons.inventory_2_outlined,
        title: emptyTitle,
        subtitle: emptySubtitle,
        action: FilledButton.icon(
          onPressed: () => _openAddItem(categoryId),
          icon: const Icon(Icons.add_rounded),
          label: const Text('新建签'),
        ),
      );
      if (header == null) return empty;
      return Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: header,
          ),
          Expanded(child: empty),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      children: <Widget>[
        if (header != null) ...<Widget>[header, const SizedBox(height: 14)],
        if (breadcrumb != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              breadcrumb,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Text(
                '${items.length} 个签',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        for (final item in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _MobileItemCard(
              key: ValueKey<String>('mobile-item-${item.id}'),
              item: item,
              categoryName: showCategoryOnCards
                  ? snapshot.categoryPath(item.categoryId)
                  : '',
              onTap: () => _openItem(item),
            ),
          ),
      ],
    );
  }

  Widget _buildSearchResults(BuildContext context, VaultSnapshot snapshot) {
    final items = _matchingItems(snapshot, _query);
    if (items.isEmpty) {
      return EmptyState(
        icon: snapshot.items.isEmpty
            ? Icons.inventory_2_outlined
            : Icons.search_off_rounded,
        title: snapshot.items.isEmpty ? '密码库还是空的' : '没有找到匹配的签',
        subtitle: snapshot.items.isEmpty
            ? '这里还是一片静谧的夜空，开始记录你的星光吧。'
            : '换个关键词试试，搜索会覆盖所有宝盒。',
        action: snapshot.items.isEmpty
            ? FilledButton.icon(
                onPressed: () => _openAddItem(null),
                icon: const Icon(Icons.add_rounded),
                label: const Text('新建签'),
              )
            : null,
      );
    }
    return _buildSignList(
      context,
      snapshot,
      items: items,
      title: '搜索结果',
      categoryId: null,
      emptyTitle: '没有找到匹配的签',
      emptySubtitle: '换个关键词试试，搜索会覆盖所有宝盒。',
      showCategoryOnCards: true,
    );
  }
}

class _MobileAddCategoryDialog extends StatefulWidget {
  const _MobileAddCategoryDialog({
    required this.title,
    required this.fieldLabel,
    required this.hint,
  });

  final String title;
  final String fieldLabel;
  final String hint;

  @override
  State<_MobileAddCategoryDialog> createState() =>
      _MobileAddCategoryDialogState();
}

class _MobileAddCategoryDialogState extends State<_MobileAddCategoryDialog> {
  final _nameController = TextEditingController();

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _submit() {
    Navigator.of(context).pop(_nameController.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _nameController,
        autofocus: true,
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          labelText: widget.fieldLabel,
          hintText: widget.hint,
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('创建')),
      ],
    );
  }
}

class _MobileTopTab extends StatelessWidget {
  const _MobileTopTab({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: SizedBox(
            height: 48,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 132),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: selected
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                        fontWeight: selected
                            ? FontWeight.w800
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    height: 3,
                    width: selected ? 18 : 0,
                    decoration: BoxDecoration(
                      color: selected ? scheme.primary : Colors.transparent,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MobileGridCard extends StatelessWidget {
  const _MobileGridCard({
    super.key,
    required this.category,
    required this.itemCount,
    required this.childCount,
    required this.onTap,
  });

  final VaultCategory category;
  final int itemCount;
  final int childCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final subtitle = childCount > 0
        ? '$childCount 个子格 · $itemCount 个签'
        : '$itemCount 个签';
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.4),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.grid_view_rounded,
                      color: scheme.primary,
                      size: 20,
                    ),
                  ),
                  const Spacer(),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
                  ),
                ],
              ),
              const Spacer(),
              Text(
                category.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  height: 1.15,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileCategoryTile extends StatelessWidget {
  const _MobileCategoryTile({
    super.key,
    required this.category,
    required this.itemCount,
    required this.childCount,
    required this.onTap,
  });

  final VaultCategory category;
  final int itemCount;
  final int childCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final subtitle = childCount > 0
        ? '$childCount 个子格 · $itemCount 个签'
        : '$itemCount 个签';
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.4),
            ),
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  childCount > 0
                      ? Icons.folder_open_rounded
                      : Icons.folder_outlined,
                  color: scheme.primary,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      category.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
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
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileItemCard extends StatelessWidget {
  const _MobileItemCard({
    super.key,
    required this.item,
    required this.categoryName,
    required this.onTap,
  });

  final VaultItem item;
  final String categoryName;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.38),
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
                    if (categoryName.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 2),
                      Text(
                        categoryName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant.withValues(
                            alpha: 0.85,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileEmptyInline extends StatelessWidget {
  const _MobileEmptyInline({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.action,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.4)),
      ),
      child: Column(
        children: <Widget>[
          Icon(icon, size: 34, color: scheme.primary),
          const SizedBox(height: 10),
          Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),
          action,
        ],
      ),
    );
  }
}

class _MobileTabsSheet extends StatelessWidget {
  const _MobileTabsSheet({
    super.key,
    required this.tabs,
    required this.selectedTabId,
  });

  final List<({String id, String label})> tabs;
  final String selectedTabId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.62;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Material(
          color: scheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 4),
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        '全部宝盒',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Divider(
                height: 1,
                color: scheme.outlineVariant.withValues(alpha: 0.35),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  children: <Widget>[
                    for (final tab in tabs)
                      ListTile(
                        key: ValueKey<String>('mobile-menu-tab-${tab.id}'),
                        dense: true,
                        selected: tab.id == selectedTabId,
                        leading: Icon(
                          tab.id == selectedTabId
                              ? Icons.check_circle_rounded
                              : Icons.radio_button_unchecked_rounded,
                          size: 20,
                          color: tab.id == selectedTabId
                              ? scheme.primary
                              : scheme.onSurfaceVariant.withValues(alpha: 0.5),
                        ),
                        title: Text(
                          tab.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: tab.id == selectedTabId
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: tab.id == selectedTabId
                                ? scheme.primary
                                : scheme.onSurface,
                          ),
                        ),
                        onTap: () => Navigator.of(context).pop(tab.id),
                      ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      child: Divider(
                        height: 1,
                        color: scheme.outlineVariant.withValues(alpha: 0.35),
                      ),
                    ),
                    ListTile(
                      key: const ValueKey<String>('mobile-menu-manage'),
                      leading: const Icon(Icons.tune_rounded),
                      title: const Text('管理宝盒与格'),
                      onTap: () => Navigator.of(context).pop(_manageAction),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
