use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};

use base64::{engine::general_purpose::STANDARD, Engine as _};
use uuid::Uuid;
use zeroize::{Zeroize, Zeroizing};

use crate::crypto::{
    derive_kek, derive_payload_key, derive_recovery_wrap_key, new_payload_nonce, open_payload,
    random_bytes, seal_payload, unwrap_key, validate_master_password, wrap_key,
};
use crate::error::{Result, VaultError};
use crate::format::{
    encode_file, parse_file, payload_aad, wrap_aad, KdfParams, VaultHeader, PAYLOAD_ALGORITHM,
    PAYLOAD_SCHEMA_VERSION,
};
use crate::merge::MergeReport;
use crate::model::{Category, Item, ItemDraft, Tombstone, VaultPayload, VaultSettings};
use crate::recovery::{decode_recovery_code, generate_recovery_code};
use crate::storage::{read_file, write_atomic};

const DEFAULT_KDF_MEMORY_KIB: u32 = 64 * 1024;
const DEFAULT_KDF_ITERATIONS: u32 = 3;
const DEFAULT_KDF_PARALLELISM: u32 = 1;
const KDF_SALT_BYTES: usize = 16;

pub struct VaultSession {
    header: VaultHeader,
    payload: VaultPayload,
    vault_key: Zeroizing<[u8; 32]>,
}

impl VaultSession {
    pub fn create(master_password: &str) -> Result<(Self, String)> {
        Self::create_with_kdf(
            master_password,
            DEFAULT_KDF_MEMORY_KIB,
            DEFAULT_KDF_ITERATIONS,
            DEFAULT_KDF_PARALLELISM,
        )
    }

    pub fn create_with_kdf(
        master_password: &str,
        memory_kib: u32,
        iterations: u32,
        parallelism: u32,
    ) -> Result<(Self, String)> {
        validate_master_password(master_password)?;

        let salt = random_bytes::<KDF_SALT_BYTES>()?;
        let kdf = KdfParams::new(&salt, memory_kib, iterations, parallelism)?;
        let vault_id = Uuid::new_v4();
        let now = now_unix();
        let vault_key = Zeroizing::new(random_bytes::<32>()?);

        let kek = derive_kek(master_password, &kdf)?;
        let wrapped_vault_key = wrap_key(&vault_key, &kek, &wrap_aad(&vault_id, "master"))?;

        let (recovery_code, recovery_entropy) = generate_recovery_code()?;
        let recovery_kek = derive_recovery_wrap_key(&recovery_entropy[..], &vault_id)?;
        let wrapped_recovery_vault_key =
            wrap_key(&vault_key, &recovery_kek, &wrap_aad(&vault_id, "recovery"))?;

        let payload = VaultPayload::empty();
        let payload_nonce = STANDARD.encode(new_payload_nonce()?);
        let header = VaultHeader {
            format_version: crate::format::FORMAT_VERSION,
            payload_schema_version: PAYLOAD_SCHEMA_VERSION,
            vault_id,
            created_at: now,
            updated_at: now,
            kdf,
            wrapped_vault_key,
            wrapped_recovery_vault_key,
            payload_nonce,
            payload_algorithm: PAYLOAD_ALGORITHM.to_owned(),
        };

        Ok((
            Self {
                header,
                payload,
                vault_key,
            },
            recovery_code,
        ))
    }

    pub fn open(bytes: &[u8], master_password: &str) -> Result<Self> {
        let parsed = parse_file(bytes)?;
        let header = parsed.header;
        let kek = derive_kek(master_password, &header.kdf)?;
        let vault_key = unwrap_key(
            &header.wrapped_vault_key,
            &kek,
            &wrap_aad(&header.vault_id, "master"),
        )?;
        Self::from_unlocked(header, &parsed.payload_ciphertext, vault_key)
    }

    pub fn open_with_recovery_code(bytes: &[u8], recovery_code: &str) -> Result<Self> {
        let parsed = parse_file(bytes)?;
        let header = parsed.header;
        let recovery_entropy = decode_recovery_code(recovery_code)?;
        let recovery_kek = derive_recovery_wrap_key(&recovery_entropy[..], &header.vault_id)?;
        let vault_key = match unwrap_key(
            &header.wrapped_recovery_vault_key,
            &recovery_kek,
            &wrap_aad(&header.vault_id, "recovery"),
        ) {
            Ok(key) => key,
            Err(VaultError::AuthenticationFailed) => {
                return Err(VaultError::InvalidRecoveryCode);
            }
            Err(error) => return Err(error),
        };
        Self::from_unlocked(header, &parsed.payload_ciphertext, vault_key)
    }

    pub fn load(path: &Path, master_password: &str) -> Result<Self> {
        let bytes = read_file(path)?;
        Self::open(&bytes, master_password)
    }

    pub fn load_with_recovery_code(path: &Path, recovery_code: &str) -> Result<Self> {
        let bytes = read_file(path)?;
        Self::open_with_recovery_code(&bytes, recovery_code)
    }

    pub fn recover_and_reset_master_password(
        bytes: &[u8],
        recovery_code: &str,
        new_master_password: &str,
    ) -> Result<Self> {
        let mut session = Self::open_with_recovery_code(bytes, recovery_code)?;
        session.change_master_password(new_master_password)?;
        Ok(session)
    }

    /// Creates a device-bound wrapping key and wraps the vault key with it.
    /// The device key is intended to be protected by the platform secure
    /// keystore (for example Android Keystore) and must never be written to the
    /// `.pwb` file or included in a backup.
    pub fn wrap_vault_key_for_device(
        &self,
    ) -> Result<(Zeroizing<[u8; 32]>, crate::format::AeadBlob)> {
        let device_key = Zeroizing::new(random_bytes::<32>()?);
        let wrapped = wrap_key(
            &self.vault_key,
            &device_key,
            &wrap_aad(&self.header.vault_id, "biometric"),
        )?;
        Ok((device_key, wrapped))
    }

    /// Opens a vault using a vault key previously wrapped for a device-bound
    /// key. This bypasses the master-password KDF only because the caller must
    /// already have recovered the platform-protected device key.
    pub fn open_with_device_key(
        bytes: &[u8],
        device_key: &[u8; 32],
        wrapped_vault_key: &crate::format::AeadBlob,
    ) -> Result<Self> {
        let parsed = parse_file(bytes)?;
        let header = parsed.header;
        let vault_key = unwrap_key(
            wrapped_vault_key,
            device_key,
            &wrap_aad(&header.vault_id, "biometric"),
        )?;
        Self::from_unlocked(header, &parsed.payload_ciphertext, vault_key)
    }

    /// Merges an encrypted snapshot from another device that belongs to the
    /// same vault lineage. The local vault key must be able to decrypt the
    /// remote payload; the local header (password wrapper, recovery wrapper and
    /// settings) is kept unchanged.
    pub fn merge_remote_bytes(&mut self, bytes: &[u8]) -> Result<MergeReport> {
        let parsed = parse_file(bytes)?;
        if parsed.header.vault_id != self.header.vault_id {
            return Err(VaultError::InvalidInput(
                "vault id mismatch: snapshot belongs to another vault".to_owned(),
            ));
        }
        let remote = Self::from_unlocked(
            parsed.header,
            &parsed.payload_ciphertext,
            self.vault_key.clone(),
        )?;
        let (merged, report) = crate::merge::merge_payloads(&self.payload, &remote.payload);
        self.payload = merged;
        Ok(report)
    }

    pub fn to_bytes(&self) -> Result<Vec<u8>> {
        let mut header = self.header.clone();
        header.updated_at = now_unix();

        let payload_plaintext = serde_json::to_vec(&self.payload)?;
        let payload_key = derive_payload_key(&self.vault_key, &header.vault_id)?;
        let nonce = new_payload_nonce()?;
        let aad = payload_aad(&header.vault_id, header.payload_schema_version);
        let ciphertext = seal_payload(&payload_key, &nonce, &payload_plaintext, &aad)?;
        header.payload_nonce = STANDARD.encode(nonce);

        encode_file(&header, &ciphertext)
    }

    pub fn save(&self, path: &Path) -> Result<Vec<u8>> {
        let bytes = self.to_bytes()?;
        write_atomic(path, &bytes)?;
        Ok(bytes)
    }

    pub fn change_master_password(&mut self, new_master_password: &str) -> Result<()> {
        validate_master_password(new_master_password)?;
        let salt = random_bytes::<KDF_SALT_BYTES>()?;
        let kdf = KdfParams::new(
            &salt,
            self.header.kdf.memory_kib,
            self.header.kdf.iterations,
            self.header.kdf.parallelism,
        )?;
        let kek = derive_kek(new_master_password, &kdf)?;
        let wrapped_vault_key = wrap_key(
            &self.vault_key,
            &kek,
            &wrap_aad(&self.header.vault_id, "master"),
        )?;

        self.header.kdf = kdf;
        self.header.wrapped_vault_key = wrapped_vault_key;
        self.header.updated_at = now_unix();
        Ok(())
    }

    pub fn verify_master_password(&self, master_password: &str) -> Result<bool> {
        let kek = derive_kek(master_password, &self.header.kdf)?;
        match unwrap_key(
            &self.header.wrapped_vault_key,
            &kek,
            &wrap_aad(&self.header.vault_id, "master"),
        ) {
            Ok(key) => {
                let mut difference = 0u8;
                for (left, right) in key.iter().zip(self.vault_key.iter()) {
                    difference |= left ^ right;
                }
                Ok(difference == 0)
            }
            Err(VaultError::AuthenticationFailed) => Ok(false),
            Err(error) => Err(error),
        }
    }

    /// Changes the master password only after verifying the current one. Used
    /// by the normal in-app change-password entry, distinct from the recovery
    /// flow which intentionally has no old password to verify.
    pub fn change_master_password_verified(
        &mut self,
        current_password: &str,
        new_master_password: &str,
    ) -> Result<()> {
        if !self.verify_master_password(current_password)? {
            return Err(VaultError::AuthenticationFailed);
        }
        self.change_master_password(new_master_password)
    }

    pub fn vault_id(&self) -> Uuid {
        self.header.vault_id
    }

    pub fn header(&self) -> &VaultHeader {
        &self.header
    }

    pub fn payload(&self) -> &VaultPayload {
        &self.payload
    }

    pub fn settings(&self) -> &VaultSettings {
        &self.payload.settings
    }

    pub fn items(&self) -> &[Item] {
        &self.payload.items
    }

    pub fn categories(&self) -> &[Category] {
        &self.payload.categories
    }

    pub fn add_item(&mut self, draft: ItemDraft) -> Result<Item> {
        self.validate_draft(&draft)?;
        let now = now_unix();
        let item = Item {
            id: Uuid::new_v4(),
            category_id: draft.category_id,
            item_type: draft.item_type,
            title: draft.title.trim().to_owned(),
            username: draft.username,
            password: draft.password,
            url: draft.url,
            notes: draft.notes,
            tags: draft.tags,
            favorite: draft.favorite,
            created_at: now,
            updated_at: now,
        };
        self.payload.items.push(item.clone());
        clear_tombstone(&mut self.payload.deleted_items, item.id);
        Ok(item)
    }

    pub fn update_item(&mut self, id: Uuid, draft: ItemDraft) -> Result<Item> {
        self.validate_draft(&draft)?;
        let now = now_unix();
        if !self.payload.items.iter().any(|item| item.id == id) {
            return Err(VaultError::InvalidInput("item not found".to_owned()));
        }
        clear_tombstone(&mut self.payload.deleted_items, id);
        let item = self
            .payload
            .items
            .iter_mut()
            .find(|item| item.id == id)
            .ok_or_else(|| VaultError::InvalidInput("item not found".to_owned()))?;
        item.category_id = draft.category_id;
        item.item_type = draft.item_type;
        item.title = draft.title.trim().to_owned();
        item.username = draft.username;
        item.password = draft.password;
        item.url = draft.url;
        item.notes = draft.notes;
        item.tags = draft.tags;
        item.favorite = draft.favorite;
        item.updated_at = now;
        Ok(item.clone())
    }

    pub fn delete_item(&mut self, id: Uuid) -> Result<bool> {
        let Some(index) = self.payload.items.iter().position(|item| item.id == id) else {
            return Ok(false);
        };
        let now = now_unix();
        self.payload.items.remove(index);
        record_tombstone(&mut self.payload.deleted_items, id, now, None);
        Ok(true)
    }

    pub fn add_category(&mut self, name: &str) -> Result<Category> {
        self.add_category_under(name, None)
    }

    pub fn add_category_under(&mut self, name: &str, parent_id: Option<Uuid>) -> Result<Category> {
        let name = name.trim();
        if name.is_empty() {
            return Err(VaultError::InvalidInput(
                "category name must not be empty".to_owned(),
            ));
        }
        if let Some(parent_id) = parent_id {
            let parent_depth = self.category_depth(parent_id)?;
            if parent_depth >= 3 {
                return Err(VaultError::InvalidInput(
                    "category nesting cannot exceed three levels".to_owned(),
                ));
            }
        }
        if self.payload.categories.iter().any(|category| {
            category.parent_id == parent_id && category.name.eq_ignore_ascii_case(name)
        }) {
            return Err(VaultError::InvalidInput(
                "category already exists".to_owned(),
            ));
        }
        let now = now_unix();
        let sort_order = self
            .payload
            .categories
            .iter()
            .filter(|category| category.parent_id == parent_id)
            .map(|category| category.sort_order)
            .max()
            .unwrap_or(-1)
            .saturating_add(1);
        let category = Category {
            id: Uuid::new_v4(),
            name: name.to_owned(),
            parent_id,
            sort_order,
            created_at: now,
            updated_at: now,
        };
        self.payload.categories.push(category.clone());
        clear_tombstone(&mut self.payload.deleted_categories, category.id);
        Ok(category)
    }

    pub fn update_category(&mut self, id: Uuid, name: &str) -> Result<Category> {
        let name = name.trim();
        if name.is_empty() {
            return Err(VaultError::InvalidInput(
                "category name must not be empty".to_owned(),
            ));
        }
        let parent_id = self
            .payload
            .categories
            .iter()
            .find(|category| category.id == id)
            .ok_or_else(|| VaultError::InvalidInput("category not found".to_owned()))?
            .parent_id;
        if self.payload.categories.iter().any(|category| {
            category.id != id
                && category.parent_id == parent_id
                && category.name.eq_ignore_ascii_case(name)
        }) {
            return Err(VaultError::InvalidInput(
                "category already exists".to_owned(),
            ));
        }
        clear_tombstone(&mut self.payload.deleted_categories, id);
        let category = self
            .payload
            .categories
            .iter_mut()
            .find(|category| category.id == id)
            .ok_or_else(|| VaultError::InvalidInput("category not found".to_owned()))?;
        category.name = name.to_owned();
        category.updated_at = now_unix();
        Ok(category.clone())
    }

    pub fn move_category(&mut self, id: Uuid, parent_id: Option<Uuid>) -> Result<Category> {
        let existing = self
            .payload
            .categories
            .iter()
            .find(|category| category.id == id)
            .cloned()
            .ok_or_else(|| VaultError::InvalidInput("category not found".to_owned()))?;
        if existing.parent_id == parent_id {
            return Ok(existing);
        }
        if parent_id == Some(id) {
            return Err(VaultError::InvalidInput(
                "category cannot be moved under itself".to_owned(),
            ));
        }
        let mut new_top_depth = 1u8;
        if let Some(parent_id) = parent_id {
            let parent_depth = self.category_depth(parent_id)?;
            if parent_depth >= 3 {
                return Err(VaultError::InvalidInput(
                    "category nesting cannot exceed three levels".to_owned(),
                ));
            }
            // Reject cycles: the target parent cannot be a descendant of id.
            let mut current = Some(parent_id);
            let mut seen = std::collections::HashSet::new();
            while let Some(current_id) = current {
                if current_id == id {
                    return Err(VaultError::InvalidInput(
                        "category cannot be moved under its own descendant".to_owned(),
                    ));
                }
                if !seen.insert(current_id) {
                    return Err(VaultError::InvalidInput(
                        "category hierarchy contains a cycle".to_owned(),
                    ));
                }
                current = self
                    .payload
                    .categories
                    .iter()
                    .find(|category| category.id == current_id)
                    .and_then(|category| category.parent_id);
            }
            new_top_depth = parent_depth + 1;
        }
        let subtree_height = self.category_subtree_height(id)?;
        if new_top_depth
            .saturating_add(subtree_height)
            .saturating_sub(1)
            > 3
        {
            return Err(VaultError::InvalidInput(
                "category nesting cannot exceed three levels".to_owned(),
            ));
        }
        if self.payload.categories.iter().any(|category| {
            category.id != id
                && category.parent_id == parent_id
                && category.name.eq_ignore_ascii_case(&existing.name)
        }) {
            return Err(VaultError::InvalidInput(
                "category already exists".to_owned(),
            ));
        }
        clear_tombstone(&mut self.payload.deleted_categories, id);
        let category = self
            .payload
            .categories
            .iter_mut()
            .find(|category| category.id == id)
            .ok_or_else(|| VaultError::InvalidInput("category not found".to_owned()))?;
        category.parent_id = parent_id;
        category.updated_at = now_unix();
        Ok(category.clone())
    }

    pub fn delete_category(&mut self, id: Uuid) -> Result<bool> {
        let Some(index) = self
            .payload
            .categories
            .iter()
            .position(|category| category.id == id)
        else {
            return Ok(false);
        };
        let parent_id = self.payload.categories[index].parent_id;
        let now = now_unix();
        self.payload.categories.remove(index);
        record_tombstone(&mut self.payload.deleted_categories, id, now, parent_id);
        for category in &mut self.payload.categories {
            if category.parent_id == Some(id) {
                category.parent_id = parent_id;
                category.updated_at = now;
            }
        }
        for item in &mut self.payload.items {
            if item.category_id == Some(id) {
                item.category_id = None;
                item.updated_at = now;
            }
        }
        Ok(true)
    }

    fn category_depth(&self, id: Uuid) -> Result<u8> {
        let mut depth = 1u8;
        let mut current = Some(id);
        let mut seen = std::collections::HashSet::new();
        while let Some(category_id) = current {
            if !seen.insert(category_id) {
                return Err(VaultError::InvalidInput(
                    "category hierarchy contains a cycle".to_owned(),
                ));
            }
            let category = self
                .payload
                .categories
                .iter()
                .find(|category| category.id == category_id)
                .ok_or_else(|| VaultError::InvalidInput("category not found".to_owned()))?;
            current = category.parent_id;
            if current.is_some() {
                depth = depth.saturating_add(1);
                if depth > 3 {
                    return Err(VaultError::InvalidInput(
                        "category nesting cannot exceed three levels".to_owned(),
                    ));
                }
            }
        }
        Ok(depth)
    }

    fn category_subtree_height(&self, id: Uuid) -> Result<u8> {
        let mut height = 1u8;
        for child in self
            .payload
            .categories
            .iter()
            .filter(|category| category.parent_id == Some(id))
        {
            if child.id == id {
                return Err(VaultError::InvalidInput(
                    "category hierarchy contains a cycle".to_owned(),
                ));
            }
            height = height.max(1u8.saturating_add(self.category_subtree_height(child.id)?));
        }
        Ok(height)
    }

    pub fn set_settings(&mut self, settings: VaultSettings) {
        self.payload.settings = settings;
    }

    fn from_unlocked(
        header: VaultHeader,
        payload_ciphertext: &[u8],
        vault_key: Zeroizing<[u8; 32]>,
    ) -> Result<Self> {
        let nonce = STANDARD
            .decode(header.payload_nonce.as_bytes())
            .map_err(|_| VaultError::InvalidFormat)?;
        let payload_key = derive_payload_key(&vault_key, &header.vault_id)?;
        let aad = payload_aad(&header.vault_id, header.payload_schema_version);
        let plaintext = open_payload(&payload_key, &nonce, payload_ciphertext, &aad)?;
        let payload: VaultPayload = serde_json::from_slice(&plaintext)?;
        if payload.schema_version != PAYLOAD_SCHEMA_VERSION
            || payload.schema_version != header.payload_schema_version
        {
            return Err(VaultError::UnsupportedPayloadSchema(payload.schema_version));
        }
        Ok(Self {
            header,
            payload,
            vault_key,
        })
    }

    fn validate_draft(&self, draft: &ItemDraft) -> Result<()> {
        if draft.title.trim().is_empty() {
            return Err(VaultError::InvalidInput(
                "item title must not be empty".to_owned(),
            ));
        }
        if let Some(category_id) = draft.category_id {
            if !self
                .payload
                .categories
                .iter()
                .any(|category| category.id == category_id)
            {
                return Err(VaultError::InvalidInput("category not found".to_owned()));
            }
        }
        Ok(())
    }
}

impl Drop for VaultSession {
    fn drop(&mut self) {
        for item in &mut self.payload.items {
            item.title.zeroize();
            item.username.zeroize();
            item.password.zeroize();
            item.url.zeroize();
            item.notes.zeroize();
            for tag in &mut item.tags {
                tag.zeroize();
            }
        }
        for category in &mut self.payload.categories {
            category.name.zeroize();
        }
    }
}

fn now_unix() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|duration| duration.as_secs())
        .unwrap_or(0)
}

fn record_tombstone(
    tombstones: &mut Vec<Tombstone>,
    id: Uuid,
    deleted_at: u64,
    parent_id: Option<Uuid>,
) {
    if let Some(existing) = tombstones.iter_mut().find(|tombstone| tombstone.id == id) {
        if deleted_at > existing.deleted_at {
            existing.deleted_at = deleted_at;
            existing.parent_id = parent_id;
        }
        return;
    }
    tombstones.push(Tombstone {
        id,
        deleted_at,
        parent_id,
    });
}

fn clear_tombstone(tombstones: &mut Vec<Tombstone>, id: Uuid) {
    tombstones.retain(|tombstone| tombstone.id != id);
}
