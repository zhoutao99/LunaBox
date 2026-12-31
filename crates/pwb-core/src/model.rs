use serde::{Deserialize, Serialize};
use std::fmt;
use uuid::Uuid;

use crate::format::PAYLOAD_SCHEMA_VERSION;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct VaultSettings {
    pub auto_lock_seconds: u32,
    pub clipboard_clear_seconds: u32,
}

impl Default for VaultSettings {
    fn default() -> Self {
        Self {
            auto_lock_seconds: 300,
            clipboard_clear_seconds: 30,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct Category {
    pub id: Uuid,
    pub name: String,
    #[serde(default)]
    pub parent_id: Option<Uuid>,
    pub sort_order: i32,
    pub created_at: u64,
    pub updated_at: u64,
}

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "snake_case")]
pub enum ItemType {
    #[default]
    Login,
}

#[derive(Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct Item {
    pub id: Uuid,
    pub category_id: Option<Uuid>,
    #[serde(rename = "type")]
    pub item_type: ItemType,
    pub title: String,
    pub username: String,
    pub password: String,
    pub url: String,
    pub notes: String,
    pub tags: Vec<String>,
    pub favorite: bool,
    pub created_at: u64,
    pub updated_at: u64,
}

impl fmt::Debug for Item {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Item")
            .field("id", &self.id)
            .field("category_id", &self.category_id)
            .field("item_type", &self.item_type)
            .field("title", &self.title)
            .field("username", &"<redacted>")
            .field("password", &"<redacted>")
            .field("url", &self.url)
            .field("notes", &"<redacted>")
            .field("tags", &self.tags)
            .field("favorite", &self.favorite)
            .field("created_at", &self.created_at)
            .field("updated_at", &self.updated_at)
            .finish()
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct ItemDraft {
    pub category_id: Option<Uuid>,
    #[serde(default)]
    pub item_type: ItemType,
    pub title: String,
    pub username: String,
    pub password: String,
    pub url: String,
    pub notes: String,
    #[serde(default)]
    pub tags: Vec<String>,
    #[serde(default)]
    pub favorite: bool,
}

impl Default for ItemDraft {
    fn default() -> Self {
        Self {
            category_id: None,
            item_type: ItemType::Login,
            title: String::new(),
            username: String::new(),
            password: String::new(),
            url: String::new(),
            notes: String::new(),
            tags: Vec::new(),
            favorite: false,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct VaultPayload {
    pub schema_version: u16,
    pub settings: VaultSettings,
    pub categories: Vec<Category>,
    pub items: Vec<Item>,
    #[serde(default)]
    pub deleted_items: Vec<Tombstone>,
    #[serde(default)]
    pub deleted_categories: Vec<Tombstone>,
}

/// A deletion marker kept so a merge with an offline device cannot resurrect a
/// deleted item or category.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct Tombstone {
    pub id: Uuid,
    #[serde(default)]
    pub deleted_at: u64,
    /// For categories this is the parent the children were promoted to when
    /// the category was deleted locally.
    #[serde(default)]
    pub parent_id: Option<Uuid>,
}

impl VaultPayload {
    pub fn empty() -> Self {
        Self {
            schema_version: PAYLOAD_SCHEMA_VERSION,
            settings: VaultSettings::default(),
            categories: Vec::new(),
            items: Vec::new(),
            deleted_items: Vec::new(),
            deleted_categories: Vec::new(),
        }
    }
}
