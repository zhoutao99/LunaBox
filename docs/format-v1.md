# LunaBox `.pwb` format v1

## 中文摘要

`.pwb` v1 是 LunaBox 唯一的加密容器格式，本地当前密码库、本地导出/导入和 WebDAV 云端备份全部使用它。

- 文件由一个 JSON 文件头加 payload 密文组成。
- 主密码经 Argon2id 派生 KEK，KEK 封装随机密码库密钥 VK。
- 恢复密钥独立封装同一个 VK，因此忘记主密码时仍可恢复并重设密码。
- payload 使用由 VK 派生的子密钥进行 XChaCha20-Poly1305 加密，AAD 绑定密码库 ID 和 payload schema 版本。
- 恢复密钥是 30 字节随机熵加 2 字节校验，Crockford Base32 编码为 52 个字符。
- Android 指纹和 Windows Hello 使用额外的本地设备密钥封装 VK；这层封装不写入 `.pwb`，也不上传云端。
- 分类使用可选的 `parent_id` 表示父分类，最多三级；旧 v1 数据缺少该字段时按顶级分类读取，无需升级 payload schema 版本。
- 当前只接受 v1；遇到不支持的格式版本会直接拒绝，不做猜测式兼容。

完整密钥流程、字段和版本约定见下文。中文设计说明见 [design.md](design.md)。

Status: draft implementation for v0.1.

## Goals

1. One encrypted container used for:
   - the local current vault;
   - local export;
   - local import;
   - WebDAV upload and restore.
2. Standard, reviewable cryptography:
   - Argon2id for master-password derivation;
   - HKDF-SHA256 for domain-separated subkeys;
   - XChaCha20-Poly1305 for authenticated encryption.
3. Byte-for-byte equivalence between an exported file and a backup uploaded at the same
   snapshot.
4. Versioned header and payload for future migrations.
5. No plaintext account, password, title, URL, note, category, or tag in the cloud.

## File layout

All integers in the binary framing are little-endian.

```text
magic                4 bytes   ASCII "PWB1"
header_length        4 bytes   u32, must be <= 64 KiB
header               JSON, UTF-8, exactly header_length bytes
payload_ciphertext   remaining bytes
```

The JSON header is not encrypted. It contains only public parameters and wrapped keys:

```json
{
  "format_version": 1,
  "payload_schema_version": 1,
  "vault_id": "uuid",
  "created_at": 0,
  "updated_at": 0,
  "kdf": {
    "algorithm": "argon2id",
    "salt": "base64",
    "memory_kib": 65536,
    "iterations": 3,
    "parallelism": 1
  },
  "wrapped_vault_key": {
    "nonce": "base64",
    "ciphertext": "base64"
  },
  "wrapped_recovery_vault_key": {
    "nonce": "base64",
    "ciphertext": "base64"
  },
  "payload_nonce": "base64",
  "payload_algorithm": "xchacha20poly1305"
}
```

`created_at` and `updated_at` are Unix seconds in UTC. They are informational.

## Key hierarchy

```text
master_password
  + kdf.salt
      └─ Argon2id ──> KEK (32 bytes)

random vault_key VK (32 bytes)
  VK ──AEAD(KEK, aad="pwb1:wrap:{vault_id}:master")──> wrapped_vault_key

recovery_entropy (30 bytes)
  └─ HKDF-SHA256(ikm=entropy, salt=vault_id, info="pwb1:recovery-wrap")
      -> recovery_wrap_key
  VK ──AEAD(recovery_wrap_key,
           aad="pwb1:wrap:{vault_id}:recovery")
      -> wrapped_recovery_vault_key

payload_key = HKDF-SHA256(ikm=VK, salt=vault_id, info="pwb1:payload-key")
payload_json ──AEAD(payload_key, payload_nonce,
                    aad="pwb1:payload:{vault_id}:{payload_schema_version}")
      -> payload_ciphertext
```

AEAD is XChaCha20-Poly1305 with a 24-byte random nonce and a 32-byte key.

The wrapped vault key ciphertext is 32 bytes plus the 16-byte Poly1305 tag. The recovery
wrapped key is the same size. Bind each wrapped key to the vault ID and to its purpose so a
wrapped key cannot be moved between vaults or between wrap purposes.

## Recovery code

The recovery code is a 30-byte random value plus a 2-byte checksum:

```text
data = entropy(30 bytes) || SHA-256(entropy)[0..2]
```

The data is encoded with Crockford Base32 (alphabet `0123456789ABCDEFGHJKMNPQRSTVWXYZ`),
which produces 52 characters, displayed in groups of four:

```text
XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX
```

Decoding accepts lowercase, spaces, hyphens, and the Crockford aliases `I`/`L` to `1` and
`O` to `0`. After decoding, the checksum and the zero padding bits are verified. A wrong code
or a wrong checksum returns the same generic invalid-recovery-code error.

The recovery code is shown once at creation and is never stored in the vault file. The file
contains only the wrapped vault key under the recovery-derived key.

## Device-bound quick-unlock wrapper (Android fingerprint / Windows Hello)

This wrapper is **not part of the `.pwb` file** and is never uploaded:

```text
random device_key DK (32 bytes)
VK ──AEAD(DK, aad="pwb1:wrap:{vault_id}:biometric")──> wrapped_vault_key_by_device_key
```

The Android native layer encrypts `DK` with a non-exportable Android Keystore
AES-GCM key that requires strong biometric authentication for each use and is
invalidated when biometric enrollment changes. The local `biometric.json`
envelope stores the Keystore ciphertext and the Rust-wrapped vault key.

Windows Hello uses the same Rust device-key wrapper. The local
`windows_hello.json` envelope stores `DK` protected by Windows DPAPI and the
Rust-wrapped vault key; unlocking first requires Windows Hello verification
(system PIN) and then unwraps `DK` before opening the vault.

The `.pwb` file still contains only the master-password and recovery wrappers.
Therefore restoring a backup clears the local quick-unlock envelopes and
requires the master password or recovery code.

## Payload

After decryption, the payload is UTF-8 JSON:

```json
{
  "schema_version": 1,
  "settings": {
    "auto_lock_seconds": 300,
    "clipboard_clear_seconds": 30
  },
  "categories": [
    {
      "id": "uuid",
      "name": "Work",
      "parent_id": null,
      "sort_order": 0,
      "created_at": 0,
      "updated_at": 0
    }
  ],
  "items": [
    {
      "id": "uuid",
      "category_id": null,
      "type": "login",
      "title": "GitHub",
      "username": "alice@example.com",
      "password": "secret",
      "url": "https://github.com",
      "notes": "",
      "tags": ["dev"],
      "favorite": false,
      "created_at": 0,
      "updated_at": 0
    }
  ],
  "deleted_items": [
    {
      "id": "uuid",
      "deleted_at": 0,
      "parent_id": null
    }
  ],
  "deleted_categories": []
}
```

The payload JSON is encrypted as a whole. Cloud storage and WebDAV therefore do not see item
fields, categories, or tags.

`parent_id` is an optional additive field on categories: it holds the parent
category UUID or `null` for a top-level category. Readers must treat a missing
`parent_id` as `null`, which keeps pre-hierarchy v1 payloads readable without a
schema-version bump. Writers permit at most three levels (top-level, child,
grandchild) and reject deeper nesting, self-parenting, and cycles. Deleting a
category promotes its direct children to the deleted category's parent and
moves items directly assigned to the deleted category to uncategorized.

`deleted_items` and `deleted_categories` are optional additive tombstone arrays
used by cloud sync. Each entry records the deleted UUID, its deletion timestamp
and (for categories) the parent that children were promoted to. Readers must
treat a missing array as empty. Payload schema version stays 1. An older client
that rewrites the payload would drop these unknown fields, so every device that
participates in sync must be upgraded before deletions are trusted across
devices. Item/category `updated_at` timestamps are Unix seconds and are compared
against tombstone `deleted_at` during merges.

## Local storage and backups

- The local current file is `lunabox.pwb`.
- Saving writes a temporary file in the same directory, flushes it, and atomically replaces
  the current file.
- A local export is a copy of the current `.pwb` bytes.
- A WebDAV backup uploads the same `.pwb` bytes.
- Sync snapshots also upload the same `.pwb` bytes under a separate
  `sync-<vault-id-prefix>-<microseconds>.pwb` name; they are merged locally
  rather than shown as manual backups.
- A restore or import validates the password/recovery code and payload before replacing
  local data.
- Manual backup names use `lunabox-YYYYMMDD-HHmmss.pwb`; uploads never overwrite an existing
  remote name.
- Keeping multiple remote backups is intentional. A backup is a point-in-time snapshot;
  older snapshots may require an old master password or their recovery code after a password
  change.

## Versioning

- `format_version` identifies the binary framing and header schema.
- `payload_schema_version` identifies the decrypted payload schema.
- Changing the meaning of fields, KDF parameters, or crypto requires a new format version and
  a migration path.
- Unknown format versions and payload schemas are rejected rather than guessed.

## Security notes

- The master password and recovery code are not stored in the file.
- The KDF salt is public. Argon2id parameters are public and bounded before derivation.
- Master password length is at least 12 characters in the core.
- Wrong password, tampered wrapping, and tampered payload all surface as the same
  authentication failure.
- The payload secret is held in memory while the vault is unlocked. Android/Windows platform
  integration should minimize copies, disable sensitive-screen/log exposure, and lock the
  session on timeout.
- This format has not yet received an independent cryptographic review.
