use argon2::{Algorithm, Argon2, Params, Version};
use base64::{engine::general_purpose::STANDARD, Engine as _};
use chacha20poly1305::aead::{Aead, Payload};
use chacha20poly1305::{KeyInit, XChaCha20Poly1305, XNonce};
use hkdf::Hkdf;
use rand::rngs::OsRng;
use rand::RngCore;
use sha2::Sha256;
use uuid::Uuid;
use zeroize::Zeroizing;

use crate::error::{Result, VaultError};
use crate::format::{AeadBlob, KdfParams};

pub(crate) const KEY_LEN: usize = 32;
pub(crate) const NONCE_LEN: usize = 24;
pub(crate) const MASTER_PASSWORD_MIN_CHARS: usize = 12;

pub(crate) fn random_bytes<const N: usize>() -> Result<[u8; N]> {
    let mut bytes = [0u8; N];
    OsRng
        .try_fill_bytes(&mut bytes)
        .map_err(|_| VaultError::Crypto)?;
    Ok(bytes)
}

pub(crate) fn validate_master_password(password: &str) -> Result<()> {
    if password.chars().count() < MASTER_PASSWORD_MIN_CHARS {
        return Err(VaultError::InvalidInput(format!(
            "master password must be at least {MASTER_PASSWORD_MIN_CHARS} characters"
        )));
    }
    Ok(())
}

pub(crate) fn derive_kek(password: &str, params: &KdfParams) -> Result<Zeroizing<[u8; KEY_LEN]>> {
    params.validate()?;
    let salt = params.salt_bytes()?;
    let argon_params = Params::new(
        params.memory_kib,
        params.iterations,
        params.parallelism,
        Some(KEY_LEN),
    )
    .map_err(|_| VaultError::Crypto)?;
    let argon2 = Argon2::new(Algorithm::Argon2id, Version::V0x13, argon_params);
    let mut key = Zeroizing::new([0u8; KEY_LEN]);
    argon2
        .hash_password_into(password.as_bytes(), &salt, key.as_mut())
        .map_err(|_| VaultError::Crypto)?;
    Ok(key)
}

pub(crate) fn wrap_key(
    key: &[u8; KEY_LEN],
    wrapping_key: &[u8; KEY_LEN],
    aad: &[u8],
) -> Result<AeadBlob> {
    let cipher = XChaCha20Poly1305::new_from_slice(wrapping_key).map_err(|_| VaultError::Crypto)?;
    let nonce_bytes = random_bytes::<NONCE_LEN>()?;
    let nonce = XNonce::from_slice(&nonce_bytes);
    let ciphertext = cipher
        .encrypt(nonce, Payload { msg: key, aad })
        .map_err(|_| VaultError::Crypto)?;
    Ok(AeadBlob {
        nonce: STANDARD.encode(nonce_bytes),
        ciphertext: STANDARD.encode(ciphertext),
    })
}

pub(crate) fn unwrap_key(
    blob: &AeadBlob,
    wrapping_key: &[u8; KEY_LEN],
    aad: &[u8],
) -> Result<Zeroizing<[u8; KEY_LEN]>> {
    let nonce_bytes = blob.nonce_bytes()?;
    if nonce_bytes.len() != NONCE_LEN {
        return Err(VaultError::InvalidFormat);
    }
    let ciphertext = blob.ciphertext_bytes()?;
    let cipher = XChaCha20Poly1305::new_from_slice(wrapping_key).map_err(|_| VaultError::Crypto)?;
    let plaintext = cipher
        .decrypt(
            XNonce::from_slice(&nonce_bytes),
            Payload {
                msg: ciphertext.as_slice(),
                aad,
            },
        )
        .map_err(|_| VaultError::AuthenticationFailed)?;
    if plaintext.len() != KEY_LEN {
        return Err(VaultError::AuthenticationFailed);
    }
    let mut key = Zeroizing::new([0u8; KEY_LEN]);
    key.copy_from_slice(&plaintext);
    Ok(key)
}

pub(crate) fn new_payload_nonce() -> Result<[u8; NONCE_LEN]> {
    random_bytes::<NONCE_LEN>()
}

pub(crate) fn derive_payload_key(
    vault_key: &[u8; KEY_LEN],
    vault_id: &Uuid,
) -> Result<Zeroizing<[u8; KEY_LEN]>> {
    derive_hkdf32(vault_key, vault_id.as_bytes(), b"pwb1:payload-key")
}

pub(crate) fn derive_recovery_wrap_key(
    recovery_entropy: &[u8],
    vault_id: &Uuid,
) -> Result<Zeroizing<[u8; KEY_LEN]>> {
    derive_hkdf32(recovery_entropy, vault_id.as_bytes(), b"pwb1:recovery-wrap")
}

fn derive_hkdf32(ikm: &[u8], salt: &[u8], info: &[u8]) -> Result<Zeroizing<[u8; KEY_LEN]>> {
    let hkdf = Hkdf::<Sha256>::new(Some(salt), ikm);
    let mut out = Zeroizing::new([0u8; KEY_LEN]);
    hkdf.expand(info, out.as_mut())
        .map_err(|_| VaultError::Crypto)?;
    Ok(out)
}

pub(crate) fn seal_payload(
    payload_key: &[u8; KEY_LEN],
    nonce_bytes: &[u8; NONCE_LEN],
    plaintext: &[u8],
    aad: &[u8],
) -> Result<Vec<u8>> {
    let cipher = XChaCha20Poly1305::new_from_slice(payload_key).map_err(|_| VaultError::Crypto)?;
    cipher
        .encrypt(
            XNonce::from_slice(nonce_bytes),
            Payload {
                msg: plaintext,
                aad,
            },
        )
        .map_err(|_| VaultError::Crypto)
}

pub(crate) fn open_payload(
    payload_key: &[u8; KEY_LEN],
    nonce_bytes: &[u8],
    ciphertext: &[u8],
    aad: &[u8],
) -> Result<Vec<u8>> {
    if nonce_bytes.len() != NONCE_LEN {
        return Err(VaultError::InvalidFormat);
    }
    let cipher = XChaCha20Poly1305::new_from_slice(payload_key).map_err(|_| VaultError::Crypto)?;
    cipher
        .decrypt(
            XNonce::from_slice(nonce_bytes),
            Payload {
                msg: ciphertext,
                aad,
            },
        )
        .map_err(|_| VaultError::AuthenticationFailed)
}
