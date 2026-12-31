class VaultSettings {
  const VaultSettings({
    required this.autoLockSeconds,
    required this.clipboardClearSeconds,
  });

  final int autoLockSeconds;
  final int clipboardClearSeconds;

  factory VaultSettings.fromJson(Map<String, dynamic> json) {
    return VaultSettings(
      autoLockSeconds: json['auto_lock_seconds'] as int? ?? 300,
      clipboardClearSeconds: json['clipboard_clear_seconds'] as int? ?? 30,
    );
  }
}

class VaultCategory {
  const VaultCategory({
    required this.id,
    required this.name,
    this.parentId,
    required this.sortOrder,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String name;
  final String? parentId;
  final int sortOrder;
  final int createdAt;
  final int updatedAt;

  factory VaultCategory.fromJson(Map<String, dynamic> json) {
    return VaultCategory(
      id: json['id'] as String,
      name: json['name'] as String,
      parentId: json['parent_id'] as String?,
      sortOrder: json['sort_order'] as int? ?? 0,
      createdAt: json['created_at'] as int? ?? 0,
      updatedAt: json['updated_at'] as int? ?? 0,
    );
  }
}

class VaultItem {
  const VaultItem({
    required this.id,
    required this.categoryId,
    required this.title,
    required this.username,
    required this.password,
    required this.url,
    required this.notes,
    required this.tags,
    required this.favorite,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String? categoryId;
  final String title;
  final String username;
  final String password;
  final String url;
  final String notes;
  final List<String> tags;
  final bool favorite;
  final int createdAt;
  final int updatedAt;

  factory VaultItem.fromJson(Map<String, dynamic> json) {
    return VaultItem(
      id: json['id'] as String,
      categoryId: json['category_id'] as String?,
      title: json['title'] as String? ?? '',
      username: json['username'] as String? ?? '',
      password: json['password'] as String? ?? '',
      url: json['url'] as String? ?? '',
      notes: json['notes'] as String? ?? '',
      tags: (json['tags'] as List<dynamic>? ?? const [])
          .map((tag) => tag.toString())
          .toList(growable: false),
      favorite: json['favorite'] as bool? ?? false,
      createdAt: json['created_at'] as int? ?? 0,
      updatedAt: json['updated_at'] as int? ?? 0,
    );
  }
}

class VaultSnapshot {
  const VaultSnapshot({
    required this.vaultId,
    required this.createdAt,
    required this.updatedAt,
    required this.settings,
    required this.categories,
    required this.items,
  });

  final String vaultId;
  final int createdAt;
  final int updatedAt;
  final VaultSettings settings;
  final List<VaultCategory> categories;
  final List<VaultItem> items;

  factory VaultSnapshot.fromJson(Map<String, dynamic> json) {
    return VaultSnapshot(
      vaultId: json['vault_id'] as String,
      createdAt: json['created_at'] as int? ?? 0,
      updatedAt: json['updated_at'] as int? ?? 0,
      settings: VaultSettings.fromJson(
        json['settings'] as Map<String, dynamic>? ?? const {},
      ),
      categories: (json['categories'] as List<dynamic>? ?? const [])
          .map((value) => VaultCategory.fromJson(value as Map<String, dynamic>))
          .toList(growable: false),
      items: (json['items'] as List<dynamic>? ?? const [])
          .map((value) => VaultItem.fromJson(value as Map<String, dynamic>))
          .toList(growable: false),
    );
  }

  VaultCategory? categoryById(String? id) {
    if (id == null) return null;
    for (final category in categories) {
      if (category.id == id) return category;
    }
    return null;
  }

  /// Returns categories in depth-first hierarchy order, including legacy orphan
  /// or cycle entries so that no category silently disappears from the UI.
  List<VaultCategory> categoriesInTreeOrder() {
    final byId = <String, VaultCategory>{
      for (final category in categories) category.id: category,
    };
    int compare(VaultCategory a, VaultCategory b) {
      final bySort = a.sortOrder.compareTo(b.sortOrder);
      return bySort != 0 ? bySort : a.name.compareTo(b.name);
    }

    final children = <String, List<VaultCategory>>{};
    final roots = <VaultCategory>[];
    for (final category in categories) {
      final parent = category.parentId;
      if (parent == null ||
          !byId.containsKey(parent) ||
          parent == category.id) {
        roots.add(category);
      } else {
        children.putIfAbsent(parent, () => <VaultCategory>[]).add(category);
      }
    }
    roots.sort(compare);
    for (final list in children.values) {
      list.sort(compare);
    }

    final result = <VaultCategory>[];
    final visited = <String>{};
    void visit(VaultCategory category) {
      if (!visited.add(category.id)) return;
      result.add(category);
      for (final child in children[category.id] ?? const <VaultCategory>[]) {
        visit(child);
      }
    }

    for (final root in roots) {
      visit(root);
    }
    // Malformed legacy data can contain a parent cycle; show those entries as
    // a final flat group rather than dropping them.
    for (final category in categories) {
      visit(category);
    }
    return result;
  }

  /// Zero for no category; one for a top-level category, up to three levels.
  int categoryDepth(String? id) {
    if (id == null) return 0;
    var depth = 1;
    var current = categoryById(id);
    final seen = <String>{};
    while (current != null && current.parentId != null) {
      if (!seen.add(current.id)) break;
      final parent = categoryById(current.parentId);
      if (parent == null) break;
      depth++;
      current = parent;
      if (depth > 64) break;
    }
    return depth;
  }

  String categoryPath(String? id, {String fallback = '未分类'}) {
    if (id == null) return fallback;
    final parts = <String>[];
    final seen = <String>{};
    var current = categoryById(id);
    while (current != null && seen.add(current.id)) {
      parts.add(current.name);
      final parentId = current.parentId;
      if (parentId == null) break;
      current = categoryById(parentId);
    }
    if (parts.isEmpty) return fallback;
    return parts.reversed.join(' / ');
  }

  Set<String> categorySubtreeIds(String id) {
    final result = <String>{};
    final pending = <String>[id];
    while (pending.isNotEmpty) {
      final current = pending.removeLast();
      if (!result.add(current)) continue;
      for (final category in categories) {
        if (category.parentId == current) pending.add(category.id);
      }
    }
    return result;
  }

  /// True when at least one category references [id] as its parent.
  bool categoryHasChildren(String id) {
    return categories.any((category) => category.parentId == id);
  }

  /// Categories that stay visible when [collapsedIds] are collapsed.
  ///
  /// Every descendant of a collapsed category is hidden, not only its direct
  /// children, so collapsing a top-level category really hides its whole
  /// subtree.
  List<VaultCategory> categoriesVisibleWhenCollapsed(Set<String> collapsedIds) {
    bool hasCollapsedAncestor(VaultCategory category) {
      final seen = <String>{};
      var parentId = category.parentId;
      while (parentId != null && seen.add(parentId)) {
        if (collapsedIds.contains(parentId)) return true;
        parentId = categoryById(parentId)?.parentId;
      }
      return false;
    }

    return categoriesInTreeOrder()
        .where((category) => !hasCollapsedAncestor(category))
        .toList(growable: false);
  }
}

class ItemDraft {
  ItemDraft({
    this.categoryId,
    this.title = '',
    this.username = '',
    this.password = '',
    this.url = '',
    this.notes = '',
    List<String>? tags,
    this.favorite = false,
  }) : tags = tags ?? <String>[];

  String? categoryId;
  String title;
  String username;
  String password;
  String url;
  String notes;
  List<String> tags;
  bool favorite;

  factory ItemDraft.fromItem(VaultItem item) {
    return ItemDraft(
      categoryId: item.categoryId,
      title: item.title,
      username: item.username,
      password: item.password,
      url: item.url,
      notes: item.notes,
      tags: List<String>.from(item.tags),
      favorite: item.favorite,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'category_id': categoryId,
      'type': 'login',
      'title': title,
      'username': username,
      'password': password,
      'url': url,
      'notes': notes,
      'tags': tags,
      'favorite': favorite,
    };
  }
}
