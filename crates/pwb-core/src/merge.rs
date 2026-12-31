use std::collections::{BTreeMap, HashMap, HashSet};

use serde::Serialize;
use sha2::{Digest, Sha256};
use uuid::Uuid;

use crate::model::{Category, Item, Tombstone, VaultPayload};

/// Summary of one local/remote merge. `changed` is true when the local payload
/// had to be updated and should be saved (and uploaded by the caller).
#[derive(Debug, Clone, Default, Serialize, PartialEq, Eq)]
pub struct MergeReport {
    pub changed: bool,
    /// True when the merged local data contains something the remote snapshot
    /// does not. The caller should upload the merged local snapshot.
    pub local_newer: bool,
    pub items_added: usize,
    pub items_updated: usize,
    pub items_deleted: usize,
    pub categories_added: usize,
    pub categories_updated: usize,
    pub categories_deleted: usize,
    pub conflicts: usize,
}

#[derive(Clone)]
enum ItemVersion {
    Present(Item),
    Deleted(Tombstone),
}

#[derive(Clone)]
enum CategoryVersion {
    Present(Category),
    Deleted(Tombstone),
}

/// Merges two snapshots of the same vault. The operation is deterministic,
/// commutative and idempotent for the same inputs, so two devices reconciling
/// the same pair of snapshots produce the same payload.
///
/// Rules:
/// - New IDs are unioned.
/// - Same-ID modifications use the newer `updated_at`; an exact timestamp tie
///   resolves by a deterministic content order. Item ties keep the losing
///   version as a conflict copy with a derived UUID.
/// - Deletions are tombstones and win ties against an edit at the same second,
///   so offline devices cannot resurrect deleted entries.
/// - Local settings and the local file header (including the master-password
///   wrapper) are never replaced by the remote snapshot.
pub fn merge_payloads(local: &VaultPayload, remote: &VaultPayload) -> (VaultPayload, MergeReport) {
    let (items, deleted_items, item_conflicts) = merge_items(local, remote);
    let (categories, deleted_categories) = merge_categories(local, remote);

    let categories = repair_categories(categories, &deleted_categories);
    let items = repair_items(items, &categories, &deleted_categories);

    let merged = VaultPayload {
        schema_version: local.schema_version,
        settings: local.settings.clone(),
        categories,
        items,
        deleted_items,
        deleted_categories,
    };

    let changed = merged != *local;
    let local_newer = !same_vault_data(&merged, remote);
    let mut report = build_report(local, &merged, item_conflicts);
    report.changed = changed;
    report.local_newer = local_newer;
    (merged, report)
}

fn same_vault_data(a: &VaultPayload, b: &VaultPayload) -> bool {
    a.categories == b.categories
        && a.items == b.items
        && a.deleted_items == b.deleted_items
        && a.deleted_categories == b.deleted_categories
}

fn merge_items(local: &VaultPayload, remote: &VaultPayload) -> (Vec<Item>, Vec<Tombstone>, usize) {
    let local_items: HashMap<Uuid, &Item> =
        local.items.iter().map(|item| (item.id, item)).collect();
    let remote_items: HashMap<Uuid, &Item> =
        remote.items.iter().map(|item| (item.id, item)).collect();
    let local_deleted: HashMap<Uuid, &Tombstone> = local
        .deleted_items
        .iter()
        .map(|tombstone| (tombstone.id, tombstone))
        .collect();
    let remote_deleted: HashMap<Uuid, &Tombstone> = remote
        .deleted_items
        .iter()
        .map(|tombstone| (tombstone.id, tombstone))
        .collect();

    let mut ids: HashSet<Uuid> = HashSet::new();
    ids.extend(local_items.keys().copied());
    ids.extend(remote_items.keys().copied());
    ids.extend(local_deleted.keys().copied());
    ids.extend(remote_deleted.keys().copied());

    let mut result: BTreeMap<Uuid, ItemVersion> = BTreeMap::new();
    let mut conflict_copies: Vec<Item> = Vec::new();
    let mut conflicts = 0usize;

    for id in ids {
        let local_item = local_items.get(&id).copied();
        let local_tomb = local_deleted.get(&id).copied();
        let remote_item = remote_items.get(&id).copied();
        let remote_tomb = remote_deleted.get(&id).copied();
        let local_version = local_item
            .map(|item| ItemVersion::Present(item.clone()))
            .or_else(|| local_tomb.map(|t| ItemVersion::Deleted(t.clone())));
        let remote_version = remote_item
            .map(|item| ItemVersion::Present(item.clone()))
            .or_else(|| remote_tomb.map(|t| ItemVersion::Deleted(t.clone())));

        let resolved = match (local_version, remote_version) {
            (Some(left), Some(right)) => {
                resolve_item(left, right, &mut conflict_copies, &mut conflicts)
            }
            (Some(version), None) | (None, Some(version)) => version,
            (None, None) => continue,
        };
        result.insert(id, resolved);
    }

    for copy in conflict_copies {
        let id = copy.id;
        result.entry(id).or_insert(ItemVersion::Present(copy));
    }

    let mut items = Vec::new();
    let mut deleted = Vec::new();
    for (_, version) in result {
        match version {
            ItemVersion::Present(item) => items.push(item),
            ItemVersion::Deleted(tombstone) => deleted.push(tombstone),
        }
    }
    (items, deleted, conflicts)
}

fn resolve_item(
    left: ItemVersion,
    right: ItemVersion,
    conflict_copies: &mut Vec<Item>,
    conflicts: &mut usize,
) -> ItemVersion {
    match (left, right) {
        (ItemVersion::Present(a), ItemVersion::Present(b)) => {
            if same_item_content(&a, &b) {
                let winner = if canonical_item(&b) > canonical_item(&a) {
                    b
                } else {
                    a
                };
                return ItemVersion::Present(winner);
            }
            if a.updated_at != b.updated_at {
                let winner = if a.updated_at > b.updated_at { a } else { b };
                return ItemVersion::Present(winner);
            }
            let (winner, loser) = if canonical_item(&a) >= canonical_item(&b) {
                (a, b)
            } else {
                (b, a)
            };
            *conflicts += 1;
            conflict_copies.push(conflict_copy(&winner, &loser));
            ItemVersion::Present(winner)
        }
        (ItemVersion::Present(item), ItemVersion::Deleted(tombstone))
        | (ItemVersion::Deleted(tombstone), ItemVersion::Present(item)) => {
            if item.updated_at > tombstone.deleted_at {
                ItemVersion::Present(item)
            } else {
                ItemVersion::Deleted(tombstone)
            }
        }
        (ItemVersion::Deleted(a), ItemVersion::Deleted(b)) => {
            let winner = if canonical_tombstone(&b) > canonical_tombstone(&a) {
                b
            } else {
                a
            };
            ItemVersion::Deleted(winner)
        }
    }
}

fn merge_categories(
    local: &VaultPayload,
    remote: &VaultPayload,
) -> (Vec<Category>, Vec<Tombstone>) {
    let local_categories: HashMap<Uuid, &Category> = local
        .categories
        .iter()
        .map(|category| (category.id, category))
        .collect();
    let remote_categories: HashMap<Uuid, &Category> = remote
        .categories
        .iter()
        .map(|category| (category.id, category))
        .collect();
    let local_deleted: HashMap<Uuid, &Tombstone> = local
        .deleted_categories
        .iter()
        .map(|tombstone| (tombstone.id, tombstone))
        .collect();
    let remote_deleted: HashMap<Uuid, &Tombstone> = remote
        .deleted_categories
        .iter()
        .map(|tombstone| (tombstone.id, tombstone))
        .collect();

    let mut ids: HashSet<Uuid> = HashSet::new();
    ids.extend(local_categories.keys().copied());
    ids.extend(remote_categories.keys().copied());
    ids.extend(local_deleted.keys().copied());
    ids.extend(remote_deleted.keys().copied());

    let mut result: BTreeMap<Uuid, CategoryVersion> = BTreeMap::new();
    for id in ids {
        let local_version = local_categories
            .get(&id)
            .map(|category| CategoryVersion::Present((*category).clone()))
            .or_else(|| {
                local_deleted
                    .get(&id)
                    .map(|tombstone| CategoryVersion::Deleted((*tombstone).clone()))
            });
        let remote_version = remote_categories
            .get(&id)
            .map(|category| CategoryVersion::Present((*category).clone()))
            .or_else(|| {
                remote_deleted
                    .get(&id)
                    .map(|tombstone| CategoryVersion::Deleted((*tombstone).clone()))
            });
        let resolved = match (local_version, remote_version) {
            (Some(left), Some(right)) => resolve_category(left, right),
            (Some(version), None) | (None, Some(version)) => version,
            (None, None) => continue,
        };
        result.insert(id, resolved);
    }

    let mut categories = Vec::new();
    let mut deleted = Vec::new();
    for (_, version) in result {
        match version {
            CategoryVersion::Present(category) => categories.push(category),
            CategoryVersion::Deleted(tombstone) => deleted.push(tombstone),
        }
    }
    (categories, deleted)
}

fn resolve_category(left: CategoryVersion, right: CategoryVersion) -> CategoryVersion {
    match (left, right) {
        (CategoryVersion::Present(a), CategoryVersion::Present(b)) => {
            if same_category_content(&a, &b) {
                let winner = if canonical_category(&b) > canonical_category(&a) {
                    b
                } else {
                    a
                };
                CategoryVersion::Present(winner)
            } else if a.updated_at >= b.updated_at {
                if a.updated_at == b.updated_at && canonical_category(&b) > canonical_category(&a) {
                    CategoryVersion::Present(b)
                } else {
                    CategoryVersion::Present(a)
                }
            } else {
                CategoryVersion::Present(b)
            }
        }
        (CategoryVersion::Present(category), CategoryVersion::Deleted(tombstone))
        | (CategoryVersion::Deleted(tombstone), CategoryVersion::Present(category)) => {
            if category.updated_at > tombstone.deleted_at {
                CategoryVersion::Present(category)
            } else {
                CategoryVersion::Deleted(tombstone)
            }
        }
        (CategoryVersion::Deleted(a), CategoryVersion::Deleted(b)) => {
            let winner = if canonical_tombstone(&b) > canonical_tombstone(&a) {
                b
            } else {
                a
            };
            CategoryVersion::Deleted(winner)
        }
    }
}

fn repair_categories(mut categories: Vec<Category>, deleted: &[Tombstone]) -> Vec<Category> {
    let deleted_map: HashMap<Uuid, &Tombstone> = deleted
        .iter()
        .map(|tombstone| (tombstone.id, tombstone))
        .collect();
    let mut by_id: BTreeMap<Uuid, Category> = categories
        .drain(..)
        .map(|category| (category.id, category))
        .collect();
    let ids: Vec<Uuid> = by_id.keys().copied().collect();

    // Move children of a deleted category to the promoted parent recorded in
    // the tombstone. Never leave a dangling parent reference.
    for id in &ids {
        let mut changed_parent: Option<Option<Uuid>> = None;
        let mut touched_at: Option<u64> = None;
        if let Some(category) = by_id.get(id) {
            if let Some(parent) = category.parent_id {
                if !by_id.contains_key(&parent) {
                    let mut next = None;
                    if let Some(tombstone) = deleted_map.get(&parent) {
                        touched_at = Some(tombstone.deleted_at);
                        let mut visited = HashSet::new();
                        let mut current = tombstone.parent_id;
                        while let Some(candidate) = current {
                            if candidate == *id || !visited.insert(candidate) {
                                break;
                            }
                            if by_id.contains_key(&candidate) {
                                next = Some(candidate);
                                break;
                            }
                            current = deleted_map
                                .get(&candidate)
                                .and_then(|parent_tombstone| parent_tombstone.parent_id);
                        }
                    } else if parent == *id {
                        next = None;
                    }
                    changed_parent = Some(next);
                } else if parent == *id {
                    changed_parent = Some(None);
                }
            }
        }
        if let Some(new_parent) = changed_parent {
            if let Some(category) = by_id.get_mut(id) {
                if category.parent_id != new_parent {
                    category.parent_id = new_parent;
                    category.updated_at = match touched_at {
                        Some(timestamp) => category.updated_at.max(timestamp),
                        None => category.updated_at.saturating_add(1),
                    };
                }
            }
        }
    }

    // Repair cycles and over-deep trees deterministically in UUID order.
    let ids: Vec<Uuid> = by_id.keys().copied().collect();
    for id in ids {
        let mut current = Some(id);
        let mut seen = HashSet::new();
        let mut depth = 0u8;
        while let Some(category_id) = current {
            if !seen.insert(category_id) {
                if let Some(category) = by_id.get_mut(&id) {
                    category.parent_id = None;
                    category.updated_at = category.updated_at.saturating_add(1);
                }
                break;
            }
            depth = depth.saturating_add(1);
            if depth > 3 {
                if let Some(category) = by_id.get_mut(&id) {
                    category.parent_id = None;
                    category.updated_at = category.updated_at.saturating_add(1);
                }
                break;
            }
            current = by_id
                .get(&category_id)
                .and_then(|category| category.parent_id);
        }
    }

    by_id.into_values().collect()
}

fn repair_items(
    mut items: Vec<Item>,
    categories: &[Category],
    deleted_categories: &[Tombstone],
) -> Vec<Item> {
    let category_ids: HashSet<Uuid> = categories.iter().map(|category| category.id).collect();
    let deleted_map: HashMap<Uuid, &Tombstone> = deleted_categories
        .iter()
        .map(|tombstone| (tombstone.id, tombstone))
        .collect();
    for item in &mut items {
        if let Some(category_id) = item.category_id {
            if !category_ids.contains(&category_id) {
                item.category_id = None;
                if let Some(tombstone) = deleted_map.get(&category_id) {
                    item.updated_at = item.updated_at.max(tombstone.deleted_at);
                } else {
                    item.updated_at = item.updated_at.saturating_add(1);
                }
            }
        }
    }
    items.sort_by_key(|item| item.id);
    items
}

fn build_report(local: &VaultPayload, merged: &VaultPayload, conflicts: usize) -> MergeReport {
    let local_items: HashMap<Uuid, &Item> =
        local.items.iter().map(|item| (item.id, item)).collect();
    let local_deleted_items: HashSet<Uuid> = local
        .deleted_items
        .iter()
        .map(|tombstone| tombstone.id)
        .collect();
    let merged_items: HashMap<Uuid, &Item> =
        merged.items.iter().map(|item| (item.id, item)).collect();
    let merged_deleted_items: HashSet<Uuid> = merged
        .deleted_items
        .iter()
        .map(|tombstone| tombstone.id)
        .collect();

    let local_categories: HashMap<Uuid, &Category> = local
        .categories
        .iter()
        .map(|category| (category.id, category))
        .collect();
    let local_deleted_categories: HashSet<Uuid> = local
        .deleted_categories
        .iter()
        .map(|tombstone| tombstone.id)
        .collect();
    let merged_categories: HashMap<Uuid, &Category> = merged
        .categories
        .iter()
        .map(|category| (category.id, category))
        .collect();
    let merged_deleted_categories: HashSet<Uuid> = merged
        .deleted_categories
        .iter()
        .map(|tombstone| tombstone.id)
        .collect();

    let mut report = MergeReport {
        changed: merged != local,
        conflicts,
        ..MergeReport::default()
    };

    for id in merged_items.keys() {
        match local_items.get(id) {
            Some(local_item) => {
                if let Some(merged_item) = merged_items.get(id) {
                    if *local_item != *merged_item {
                        report.items_updated += 1;
                    }
                }
            }
            None => {
                if !local_deleted_items.contains(id) {
                    report.items_added += 1;
                } else {
                    report.items_updated += 1;
                }
            }
        }
    }
    for id in local_items.keys() {
        if merged_deleted_items.contains(id) {
            report.items_deleted += 1;
        }
    }

    for id in merged_categories.keys() {
        match local_categories.get(id) {
            Some(local_category) => {
                if let Some(merged_category) = merged_categories.get(id) {
                    if *local_category != *merged_category {
                        report.categories_updated += 1;
                    }
                }
            }
            None => {
                if !local_deleted_categories.contains(id) {
                    report.categories_added += 1;
                } else {
                    report.categories_updated += 1;
                }
            }
        }
    }
    for id in local_categories.keys() {
        if merged_deleted_categories.contains(id) {
            report.categories_deleted += 1;
        }
    }

    report
}

fn same_item_content(a: &Item, b: &Item) -> bool {
    a.id == b.id
        && a.category_id == b.category_id
        && a.item_type == b.item_type
        && a.title == b.title
        && a.username == b.username
        && a.password == b.password
        && a.url == b.url
        && a.notes == b.notes
        && a.tags == b.tags
        && a.favorite == b.favorite
}

fn same_category_content(a: &Category, b: &Category) -> bool {
    a.id == b.id && a.name == b.name && a.parent_id == b.parent_id && a.sort_order == b.sort_order
}

fn canonical_item(item: &Item) -> String {
    serde_json::to_string(item).unwrap_or_default()
}

fn canonical_category(category: &Category) -> String {
    serde_json::to_string(category).unwrap_or_default()
}

fn canonical_tombstone(tombstone: &Tombstone) -> String {
    serde_json::to_string(tombstone).unwrap_or_default()
}

fn conflict_copy(winner: &Item, loser: &Item) -> Item {
    let mut copy = loser.clone();
    copy.id = conflict_copy_id(winner.id, &canonical_item(loser));
    copy.title = format!("{} (冲突副本)", loser.title);
    copy
}

fn conflict_copy_id(original_id: Uuid, loser_content: &str) -> Uuid {
    let mut hasher = Sha256::new();
    hasher.update(b"lunabox-conflict-v1");
    hasher.update(original_id.as_bytes());
    hasher.update(loser_content.as_bytes());
    let digest = hasher.finalize();
    let mut bytes = [0u8; 16];
    bytes.copy_from_slice(&digest[..16]);
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    Uuid::from_bytes(bytes)
}
