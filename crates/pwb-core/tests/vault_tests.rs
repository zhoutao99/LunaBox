use pwb_core::{
    encode_file, merge_payloads, parse_file, Category, Item, ItemDraft, ItemType, Tombstone,
    VaultError, VaultPayload, VaultSession, VaultSettings,
};
use uuid::Uuid;

const PASSWORD: &str = "correct horse battery staple";
const NEW_PASSWORD: &str = "another long master password";
const TEST_MEMORY_KIB: u32 = 8 * 1024;
const TEST_ITERATIONS: u32 = 1;
const TEST_PARALLELISM: u32 = 1;

fn create() -> (VaultSession, String) {
    VaultSession::create_with_kdf(PASSWORD, TEST_MEMORY_KIB, TEST_ITERATIONS, TEST_PARALLELISM)
        .expect("test vault creation")
}

fn draft() -> ItemDraft {
    ItemDraft {
        title: "GitHub".to_owned(),
        username: "alice@example.com".to_owned(),
        password: "very-secret-password".to_owned(),
        url: "https://github.com".to_owned(),
        notes: "personal account".to_owned(),
        tags: vec!["dev".to_owned()],
        ..ItemDraft::default()
    }
}

#[test]
fn create_open_and_crud_roundtrip() {
    let (mut session, _recovery_code) = create();
    let category = session.add_category("Work").expect("category");
    let mut item_draft = draft();
    item_draft.category_id = Some(category.id);
    let item = session.add_item(item_draft.clone()).expect("item");
    assert_eq!(session.items().len(), 1);
    assert_eq!(item.title, "GitHub");

    let bytes = session.to_bytes().expect("encrypted bytes");
    assert_eq!(&bytes[..4], b"PWB1");

    let mut opened = VaultSession::open(&bytes, PASSWORD).expect("open with password");
    assert_eq!(opened.vault_id(), session.vault_id());
    assert_eq!(opened.items().len(), 1);
    assert_eq!(opened.items()[0].password, "very-secret-password");
    assert_eq!(opened.items()[0].category_id, Some(category.id));
    assert_eq!(opened.categories()[0].name, "Work");

    let mut changed = draft();
    changed.title = "GitHub Enterprise".to_owned();
    changed.password = "new-secret".to_owned();
    let updated = opened.update_item(item.id, changed).expect("update item");
    assert_eq!(updated.title, "GitHub Enterprise");
    assert_eq!(updated.password, "new-secret");
    assert!(opened.delete_item(item.id).expect("delete item"));
    assert!(opened.items().is_empty());
    assert!(opened
        .delete_category(category.id)
        .expect("delete category"));
}

#[test]
fn debug_output_redacts_item_secrets() {
    let (mut session, _recovery_code) = create();
    let item = session.add_item(draft()).expect("item");
    let debug = format!("{item:?}");
    assert!(!debug.contains("very-secret-password"));
    assert!(!debug.contains("alice@example.com"));
    assert!(!debug.contains("personal account"));
    assert!(debug.contains("GitHub"));
}

#[test]
fn wrong_password_is_rejected() {
    let (session, _recovery_code) = create();
    let bytes = session.to_bytes().expect("encrypted bytes");
    let error = VaultSession::open(&bytes, "wrong master password")
        .err()
        .expect("must reject");
    assert!(matches!(error, VaultError::AuthenticationFailed));
}

#[test]
fn tampering_is_detected() {
    let (mut session, _recovery_code) = create();
    session.add_item(draft()).expect("item");
    let mut bytes = session.to_bytes().expect("encrypted bytes");

    let last = bytes.len() - 1;
    bytes[last] ^= 0x01;
    let error = VaultSession::open(&bytes, PASSWORD)
        .err()
        .expect("must reject ciphertext tamper");
    assert!(matches!(error, VaultError::AuthenticationFailed));

    let mut bytes = session.to_bytes().expect("encrypted bytes");
    bytes[0] = b'X';
    let error = VaultSession::open(&bytes, PASSWORD)
        .err()
        .expect("must reject magic tamper");
    assert!(matches!(error, VaultError::InvalidFormat));

    let parsed = parse_file(&session.to_bytes().expect("encrypted bytes")).expect("parse");
    let mut header = parsed.header;
    header.vault_id = Uuid::new_v4();
    let tampered = encode_file(&header, &parsed.payload_ciphertext).expect("encode");
    let error = VaultSession::open(&tampered, PASSWORD)
        .err()
        .expect("must reject header tamper");
    assert!(matches!(error, VaultError::AuthenticationFailed));
}

#[test]
fn unsupported_versions_are_rejected() {
    let (session, _recovery_code) = create();
    let parsed = parse_file(&session.to_bytes().expect("encrypted bytes")).expect("parse");

    let mut header = parsed.header.clone();
    header.format_version = 2;
    let bytes = encode_file(&header, &parsed.payload_ciphertext).expect("encode");
    let error = parse_file(&bytes).expect_err("must reject format version");
    assert!(matches!(error, VaultError::UnsupportedFormatVersion(2)));

    let mut header = parsed.header;
    header.payload_schema_version = 2;
    let bytes = encode_file(&header, &parsed.payload_ciphertext).expect("encode");
    let error = parse_file(&bytes).expect_err("must reject payload schema");
    assert!(matches!(error, VaultError::UnsupportedPayloadSchema(2)));
}

#[test]
fn change_master_password_keeps_data() {
    let (mut session, recovery_code) = create();
    session.add_item(draft()).expect("item");
    let old_bytes = session.to_bytes().expect("old bytes");
    session
        .change_master_password(NEW_PASSWORD)
        .expect("change password");
    let new_bytes = session.to_bytes().expect("new bytes");

    assert!(matches!(
        VaultSession::open(&new_bytes, PASSWORD),
        Err(VaultError::AuthenticationFailed)
    ));
    let opened = VaultSession::open(&new_bytes, NEW_PASSWORD).expect("new password");
    assert_eq!(opened.items()[0].password, "very-secret-password");
    assert!(VaultSession::open_with_recovery_code(&new_bytes, &recovery_code).is_ok());

    // Old backups remain point-in-time snapshots and still open with their old password.
    assert!(VaultSession::open(&old_bytes, PASSWORD).is_ok());
}

#[test]
fn change_master_password_requires_current_password() {
    let (mut session, recovery_code) = create();
    session.add_item(draft()).expect("item");
    assert!(session.verify_master_password(PASSWORD).expect("verify"));
    assert!(!session
        .verify_master_password("wrong current password")
        .expect("verify wrong"));
    assert!(matches!(
        session.change_master_password_verified("wrong current password", NEW_PASSWORD),
        Err(VaultError::AuthenticationFailed)
    ));
    assert!(matches!(
        session.change_master_password_verified(PASSWORD, "short"),
        Err(VaultError::InvalidInput(_))
    ));
    session
        .change_master_password_verified(PASSWORD, NEW_PASSWORD)
        .expect("verified change");
    let new_bytes = session.to_bytes().expect("new bytes");
    assert!(VaultSession::open(&new_bytes, PASSWORD).is_err());
    let opened = VaultSession::open(&new_bytes, NEW_PASSWORD).expect("new password");
    assert_eq!(opened.items().len(), 1);
    assert!(VaultSession::open_with_recovery_code(&new_bytes, &recovery_code).is_ok());
}

#[test]
fn recovery_code_resets_master_password() {
    let (mut session, recovery_code) = create();
    session.add_item(draft()).expect("item");
    let original = session.to_bytes().expect("encrypted bytes");
    let formatted_code = recovery_code.to_lowercase().replace('-', " ");

    let mut recovered =
        VaultSession::open_with_recovery_code(&original, &formatted_code).expect("recover");
    assert_eq!(recovered.items().len(), 1);
    recovered
        .change_master_password(NEW_PASSWORD)
        .expect("reset password");
    let new_bytes = recovered.to_bytes().expect("new bytes");

    assert!(matches!(
        VaultSession::open(&new_bytes, PASSWORD),
        Err(VaultError::AuthenticationFailed)
    ));
    let opened = VaultSession::open(&new_bytes, NEW_PASSWORD).expect("new password");
    assert_eq!(opened.items()[0].username, "alice@example.com");
    assert!(VaultSession::open_with_recovery_code(&new_bytes, &recovery_code).is_ok());
}

#[test]
fn recover_and_reset_convenience_works() {
    let (session, recovery_code) = create();
    let bytes = session.to_bytes().expect("bytes");
    let reset =
        VaultSession::recover_and_reset_master_password(&bytes, &recovery_code, NEW_PASSWORD)
            .expect("recover and reset");
    let reset_bytes = reset.to_bytes().expect("reset bytes");
    assert!(VaultSession::open(&reset_bytes, NEW_PASSWORD).is_ok());
}

#[test]
fn device_key_wrap_opens_only_with_the_matching_device_key() {
    let (mut session, _recovery_code) = create();
    session.add_item(draft()).expect("item");
    let (device_key, wrapped) = session.wrap_vault_key_for_device().expect("device wrap");
    let bytes = session.to_bytes().expect("encrypted bytes");

    let opened = VaultSession::open_with_device_key(&bytes, &*device_key, &wrapped)
        .expect("open with device key");
    assert_eq!(opened.items().len(), 1);

    let wrong_key = [0u8; 32];
    let error = VaultSession::open_with_device_key(&bytes, &wrong_key, &wrapped)
        .err()
        .expect("wrong device key must fail");
    assert!(matches!(error, VaultError::AuthenticationFailed));
}

#[test]
fn invalid_recovery_code_is_rejected() {
    let (session, recovery_code) = create();
    let bytes = session.to_bytes().expect("bytes");
    let mut altered: Vec<char> = recovery_code.chars().collect();
    let data_index = altered
        .iter()
        .position(|character| *character != '-')
        .expect("data character");
    altered[data_index] = if altered[data_index] == 'A' { 'B' } else { 'A' };
    let altered: String = altered.into_iter().collect();
    let error = VaultSession::open_with_recovery_code(&bytes, &altered)
        .err()
        .expect("invalid recovery code");
    assert!(matches!(error, VaultError::InvalidRecoveryCode));
}

#[test]
fn save_is_atomic_and_matches_returned_bytes() {
    let (mut session, _recovery_code) = create();
    session.add_item(draft()).expect("item");
    let directory = tempfile::Builder::new()
        .tempdir_in(env!("CARGO_TARGET_TMPDIR"))
        .expect("temp dir");
    let path = directory.path().join("lunabox.pwb");

    let saved = session.save(&path).expect("save");
    assert_eq!(std::fs::read(&path).expect("read file"), saved);
    let loaded = VaultSession::load(&path, PASSWORD).expect("load");
    assert_eq!(loaded.items().len(), 1);

    // Saving twice replaces the existing file and leaves no temporary files behind.
    session.add_category("Personal").expect("category");
    let saved_again = session.save(&path).expect("save again");
    assert_eq!(std::fs::read(&path).expect("read file"), saved_again);
    let entries: Vec<_> = std::fs::read_dir(directory.path())
        .expect("read dir")
        .map(|entry| entry.expect("entry").file_name())
        .collect();
    assert_eq!(entries.len(), 1);
    assert_eq!(entries[0], "lunabox.pwb");
}

#[test]
fn category_hierarchy_is_limited_to_three_levels_and_promotes_on_delete() {
    let (mut session, _recovery_code) = create();
    let root = session.add_category("Root").expect("root category");
    let child = session
        .add_category_under("Child", Some(root.id))
        .expect("child category");
    let grandchild = session
        .add_category_under("Grandchild", Some(child.id))
        .expect("grandchild category");
    assert!(session
        .add_category_under("Too deep", Some(grandchild.id))
        .is_err());

    let other_root = session.add_category("Other").expect("other root");
    let same_name_elsewhere = session
        .add_category_under("Child", Some(other_root.id))
        .expect("same name under another parent");
    assert_ne!(child.id, same_name_elsewhere.id);

    let mut root_draft = draft();
    root_draft.category_id = Some(root.id);
    let root_item = session.add_item(root_draft).expect("root item");
    let mut child_draft = draft();
    child_draft.category_id = Some(child.id);
    let child_item = session.add_item(child_draft).expect("child item");
    let mut grand_draft = draft();
    grand_draft.category_id = Some(grandchild.id);
    let grand_item = session.add_item(grand_draft).expect("grand item");

    assert!(session.delete_category(child.id).expect("delete child"));
    let promoted = session
        .categories()
        .iter()
        .find(|category| category.id == grandchild.id)
        .expect("grandchild remains")
        .clone();
    assert_eq!(promoted.parent_id, Some(root.id));

    let items = session.items();
    assert_eq!(
        items
            .iter()
            .find(|item| item.id == root_item.id)
            .unwrap()
            .category_id,
        Some(root.id)
    );
    assert_eq!(
        items
            .iter()
            .find(|item| item.id == child_item.id)
            .unwrap()
            .category_id,
        None
    );
    assert_eq!(
        items
            .iter()
            .find(|item| item.id == grand_item.id)
            .unwrap()
            .category_id,
        Some(grandchild.id)
    );

    // Moving a parent under its own descendant must be rejected.
    assert!(session.move_category(root.id, Some(grandchild.id)).is_err());
    // Moving a subtree that would exceed three levels must be rejected.
    let grandchild_child = session
        .add_category_under("Leaf", Some(grandchild.id))
        .expect("third-level category under promoted grandchild");
    let other_child = session
        .add_category_under("OtherChild", Some(other_root.id))
        .expect("other second-level category");
    assert!(session
        .move_category(grandchild.id, Some(other_child.id))
        .is_err());
    assert_eq!(
        session
            .categories()
            .iter()
            .find(|category| category.id == grandchild_child.id)
            .unwrap()
            .parent_id,
        Some(grandchild.id)
    );
}

#[test]
fn legacy_payload_without_category_parent_id_loads() {
    let legacy = r#"{
      "schema_version": 1,
      "settings": {"auto_lock_seconds": 300, "clipboard_clear_seconds": 30},
      "categories": [
        {
          "id": "550e8400-e29b-41d4-a716-446655440000",
          "name": "Work",
          "sort_order": 0,
          "created_at": 1,
          "updated_at": 2
        }
      ],
      "items": []
    }"#;
    let payload: pwb_core::VaultPayload = serde_json::from_str(legacy).expect("legacy payload");
    assert_eq!(payload.categories.len(), 1);
    assert_eq!(payload.categories[0].name, "Work");
    assert_eq!(payload.categories[0].parent_id, None);
}

fn test_item(id: Uuid, title: &str, updated_at: u64, category_id: Option<Uuid>) -> Item {
    Item {
        id,
        category_id,
        item_type: ItemType::Login,
        title: title.to_owned(),
        username: "user".to_owned(),
        password: format!("secret-{title}"),
        url: "https://example.com".to_owned(),
        notes: String::new(),
        tags: Vec::new(),
        favorite: false,
        created_at: 1,
        updated_at,
    }
}

fn test_category(id: Uuid, name: &str, parent_id: Option<Uuid>, updated_at: u64) -> Category {
    Category {
        id,
        name: name.to_owned(),
        parent_id,
        sort_order: 0,
        created_at: 1,
        updated_at,
    }
}

fn test_payload(
    items: Vec<Item>,
    categories: Vec<Category>,
    deleted_items: Vec<Tombstone>,
    deleted_categories: Vec<Tombstone>,
) -> VaultPayload {
    VaultPayload {
        schema_version: 1,
        settings: VaultSettings::default(),
        categories,
        items,
        deleted_items,
        deleted_categories,
    }
}

#[test]
fn merge_unions_new_items_and_is_idempotent() {
    let (mut a, _) = create();
    a.add_item(draft()).expect("shared item");
    let base = a.to_bytes().expect("base bytes");
    let mut b = VaultSession::open(&base, PASSWORD).expect("device b");
    a.add_item(ItemDraft {
        title: "Only A".to_owned(),
        ..ItemDraft::default()
    })
    .expect("a item");
    b.add_item(ItemDraft {
        title: "Only B".to_owned(),
        ..ItemDraft::default()
    })
    .expect("b item");
    let b_bytes = b.to_bytes().expect("b bytes");
    let report = a.merge_remote_bytes(&b_bytes).expect("merge b into a");
    assert!(report.changed);
    assert!(report.local_newer);
    assert_eq!(a.items().len(), 3);
    assert!(a.items().iter().any(|item| item.title == "Only A"));
    assert!(a.items().iter().any(|item| item.title == "Only B"));

    let report_again = a.merge_remote_bytes(&b_bytes).expect("idempotent merge");
    assert!(!report_again.changed);
    assert!(report_again.local_newer);
    assert_eq!(a.items().len(), 3);
}

#[test]
fn deleted_item_tombstone_prevents_resurrection() {
    let (mut a, _) = create();
    let item = a.add_item(draft()).expect("item");
    let base = a.to_bytes().expect("base bytes");
    let mut b = VaultSession::open(&base, PASSWORD).expect("device b");
    assert!(a.delete_item(item.id).expect("delete on a"));
    assert_eq!(a.items().len(), 0);
    assert_eq!(a.payload().deleted_items.len(), 1);

    // Merging the old snapshot from B must not bring the item back on A.
    let b_bytes = b.to_bytes().expect("old b bytes");
    a.merge_remote_bytes(&b_bytes).expect("merge old b");
    assert!(a.items().is_empty());
    assert_eq!(a.payload().deleted_items.len(), 1);

    // And A's deletion propagates to B.
    let a_bytes = a.to_bytes().expect("a bytes");
    b.merge_remote_bytes(&a_bytes).expect("merge a into b");
    assert!(b.items().is_empty());
    assert_eq!(b.payload().deleted_items.len(), 1);
}

#[test]
fn merge_detects_other_vault_snapshots() {
    let (a, _) = create();
    let (b, _) = create();
    let mut a = a;
    let b_bytes = b.to_bytes().expect("b bytes");
    let error = a.merge_remote_bytes(&b_bytes).expect_err("must reject");
    assert!(matches!(error, VaultError::InvalidInput(_)));
}

#[test]
fn merge_uses_newer_timestamp_and_deterministic_conflict_copies() {
    let id = Uuid::new_v4();
    let local = test_payload(
        vec![test_item(id, "Local newer", 20, None)],
        Vec::new(),
        Vec::new(),
        Vec::new(),
    );
    let remote_older = test_payload(
        vec![test_item(id, "Remote older", 10, None)],
        Vec::new(),
        Vec::new(),
        Vec::new(),
    );
    let (merged, report) = merge_payloads(&local, &remote_older);
    assert_eq!(merged.items.len(), 1);
    assert_eq!(merged.items[0].title, "Local newer");
    assert_eq!(report.conflicts, 0);
    assert!(!report.changed);
    assert!(report.local_newer);

    let left = test_payload(
        vec![test_item(id, "Alpha", 30, None)],
        Vec::new(),
        Vec::new(),
        Vec::new(),
    );
    let right = test_payload(
        vec![test_item(id, "Beta", 30, None)],
        Vec::new(),
        Vec::new(),
        Vec::new(),
    );
    let (merged_left, report_left) = merge_payloads(&left, &right);
    let (merged_right, report_right) = merge_payloads(&right, &left);
    assert_eq!(merged_left, merged_right);
    assert_eq!(report_left.conflicts, 1);
    assert_eq!(report_right.conflicts, 1);
    assert_eq!(merged_left.items.len(), 2);
    assert!(merged_left
        .items
        .iter()
        .any(|item| item.title.contains("冲突副本")));
    let (merged_again, report_again) = merge_payloads(&merged_left, &right);
    assert!(!report_again.changed);
    assert_eq!(merged_again, merged_left);
    assert!(report_again.local_newer);
}

#[test]
fn merge_repairs_children_and_items_of_deleted_categories() {
    let root = Uuid::new_v4();
    let child = Uuid::new_v4();
    let item_id = Uuid::new_v4();
    let local = test_payload(
        vec![test_item(item_id, "Item", 10, Some(root))],
        vec![
            test_category(root, "Root", None, 10),
            test_category(child, "Child", Some(root), 10),
        ],
        Vec::new(),
        Vec::new(),
    );
    let remote = test_payload(
        Vec::new(),
        Vec::new(),
        Vec::new(),
        vec![Tombstone {
            id: root,
            deleted_at: 11,
            parent_id: None,
        }],
    );
    let (merged, _) = merge_payloads(&local, &remote);
    assert_eq!(merged.categories.len(), 1);
    assert_eq!(merged.categories[0].id, child);
    assert_eq!(merged.categories[0].parent_id, None);
    assert_eq!(merged.items.len(), 1);
    assert_eq!(merged.items[0].category_id, None);
    assert_eq!(merged.deleted_categories.len(), 1);
}
