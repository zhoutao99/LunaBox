use base64::{engine::general_purpose::STANDARD, Engine as _};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::error::{Result, VaultError};

pub const MAGIC: &[u8; 4] = b"PWB1";
pub const FORMAT_VERSION: u16 = 1;
pub const PAYLOAD_SCHEMA_VERSION: u16 = 1;
pub const HEADER_ALGORITHM: &str = "argon2id";
pub const PAYLOAD_ALGORITHM: &str = "xchacha20poly1305";
pub const MAX_HEADER_LEN: usize = 64 * 1024;
pub const MIN_SALT_LEN: usize = 16;
pub const MIN_KDF_MEMORY_KIB: u32 = 8 * 1024;
pub const MAX_KDF_MEMORY_KIB: u32 = 1024 * 1024;
pub const MAX_KDF_ITERATIONS: u32 = 20;
pub const MAX_KDF_PARALLELISM: u32 = 16;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct AeadBlob {
    pub nonce: String,
    pub ciphertext: String,
}

impl AeadBlob {
    pub fn nonce_bytes(&self) -> Result<Vec<u8>> {
        STANDARD
            .decode(self.nonce.as_bytes())
            .map_err(|_| VaultError::InvalidFormat)
    }

    pub fn ciphertext_bytes(&self) -> Result<Vec<u8>> {
        STANDARD
            .decode(self.ciphertext.as_bytes())
            .map_err(|_| VaultError::InvalidFormat)
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct KdfParams {
    pub algorithm: String,
    pub salt: String,
    pub memory_kib: u32,
    pub iterations: u32,
    pub parallelism: u32,
}

impl KdfParams {
    pub fn new(salt: &[u8], memory_kib: u32, iterations: u32, parallelism: u32) -> Result<Self> {
        let params = Self {
            algorithm: HEADER_ALGORITHM.to_owned(),
            salt: STANDARD.encode(salt),
            memory_kib,
            iterations,
            parallelism,
        };
        params.validate()?;
        Ok(params)
    }

    pub fn salt_bytes(&self) -> Result<Vec<u8>> {
        STANDARD
            .decode(self.salt.as_bytes())
            .map_err(|_| VaultError::InvalidFormat)
    }

    pub fn validate(&self) -> Result<()> {
        if self.algorithm != HEADER_ALGORITHM {
            return Err(VaultError::InvalidFormat);
        }
        let salt = self.salt_bytes()?;
        if salt.len() < MIN_SALT_LEN {
            return Err(VaultError::InvalidFormat);
        }
        if self.memory_kib < MIN_KDF_MEMORY_KIB
            || self.memory_kib > MAX_KDF_MEMORY_KIB
            || self.iterations == 0
            || self.iterations > MAX_KDF_ITERATIONS
            || self.parallelism == 0
            || self.parallelism > MAX_KDF_PARALLELISM
        {
            return Err(VaultError::InvalidFormat);
        }
        Ok(())
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct VaultHeader {
    pub format_version: u16,
    pub payload_schema_version: u16,
    pub vault_id: Uuid,
    pub created_at: u64,
    pub updated_at: u64,
    pub kdf: KdfParams,
    pub wrapped_vault_key: AeadBlob,
    pub wrapped_recovery_vault_key: AeadBlob,
    pub payload_nonce: String,
    pub payload_algorithm: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ParsedFile {
    pub header: VaultHeader,
    pub payload_ciphertext: Vec<u8>,
}

pub fn encode_file(header: &VaultHeader, payload_ciphertext: &[u8]) -> Result<Vec<u8>> {
    let header_bytes = serde_json::to_vec(header)?;
    if header_bytes.len() > MAX_HEADER_LEN {
        return Err(VaultError::InvalidInput(
            "vault header is too large".to_owned(),
        ));
    }
    let header_len = u32::try_from(header_bytes.len()).map_err(|_| VaultError::InvalidFormat)?;
    let mut out = Vec::with_capacity(8 + header_bytes.len() + payload_ciphertext.len());
    out.extend_from_slice(MAGIC);
    out.extend_from_slice(&header_len.to_le_bytes());
    out.extend_from_slice(&header_bytes);
    out.extend_from_slice(payload_ciphertext);
    Ok(out)
}

pub fn parse_file(bytes: &[u8]) -> Result<ParsedFile> {
    if bytes.len() < 8 || &bytes[..4] != MAGIC {
        return Err(VaultError::InvalidFormat);
    }
    let header_len = u32::from_le_bytes(
        bytes[4..8]
            .try_into()
            .map_err(|_| VaultError::InvalidFormat)?,
    ) as usize;
    if header_len == 0 || header_len > MAX_HEADER_LEN {
        return Err(VaultError::InvalidFormat);
    }
    let header_end = 8usize
        .checked_add(header_len)
        .ok_or(VaultError::InvalidFormat)?;
    if header_end > bytes.len() {
        return Err(VaultError::InvalidFormat);
    }
    let header: VaultHeader =
        serde_json::from_slice(&bytes[8..header_end]).map_err(|_| VaultError::InvalidFormat)?;
    validate_header(&header)?;
    Ok(ParsedFile {
        header,
        payload_ciphertext: bytes[header_end..].to_vec(),
    })
}

pub fn validate_header(header: &VaultHeader) -> Result<()> {
    if header.format_version != FORMAT_VERSION {
        return Err(VaultError::UnsupportedFormatVersion(header.format_version));
    }
    if header.payload_schema_version != PAYLOAD_SCHEMA_VERSION {
        return Err(VaultError::UnsupportedPayloadSchema(
            header.payload_schema_version,
        ));
    }
    if header.payload_algorithm != PAYLOAD_ALGORITHM {
        return Err(VaultError::InvalidFormat);
    }
    header.kdf.validate()?;
    Ok(())
}

pub(crate) fn wrap_aad(vault_id: &Uuid, purpose: &str) -> Vec<u8> {
    format!("pwb1:wrap:{vault_id}:{purpose}").into_bytes()
}

pub(crate) fn payload_aad(vault_id: &Uuid, payload_schema_version: u16) -> Vec<u8> {
    format!("pwb1:payload:{vault_id}:{payload_schema_version}").into_bytes()
}
