use sha2::{Digest, Sha256};
use zeroize::Zeroizing;

use crate::crypto::random_bytes;
use crate::error::{Result, VaultError};

pub const RECOVERY_ENTROPY_BYTES: usize = 30;
const RECOVERY_CHECKSUM_BYTES: usize = 2;
const RECOVERY_TOTAL_BYTES: usize = RECOVERY_ENTROPY_BYTES + RECOVERY_CHECKSUM_BYTES;
const RECOVERY_CODE_CHARS: usize = 52;
const ALPHABET: &[u8; 32] = b"0123456789ABCDEFGHJKMNPQRSTVWXYZ";

pub(crate) fn generate_recovery_code() -> Result<(String, Zeroizing<[u8; RECOVERY_ENTROPY_BYTES]>)>
{
    let entropy = Zeroizing::new(random_bytes::<RECOVERY_ENTROPY_BYTES>()?);
    let code = encode_recovery_code(&entropy);
    Ok((code, entropy))
}

pub fn encode_recovery_code(entropy: &[u8; RECOVERY_ENTROPY_BYTES]) -> String {
    let digest = Sha256::digest(entropy);
    let mut data = [0u8; RECOVERY_TOTAL_BYTES];
    data[..RECOVERY_ENTROPY_BYTES].copy_from_slice(entropy);
    data[RECOVERY_ENTROPY_BYTES..].copy_from_slice(&digest[..RECOVERY_CHECKSUM_BYTES]);

    let raw = encode_base32(&data);
    let mut grouped = String::with_capacity(RECOVERY_CODE_CHARS + 13);
    for (index, chunk) in raw.as_bytes().chunks(4).enumerate() {
        if index > 0 {
            grouped.push('-');
        }
        grouped.push_str(std::str::from_utf8(chunk).expect("base32 output is ASCII"));
    }
    grouped
}

pub fn decode_recovery_code(code: &str) -> Result<Zeroizing<[u8; RECOVERY_ENTROPY_BYTES]>> {
    let normalized = normalize_code(code)?;
    let data = decode_base32(&normalized)?;
    if data.len() != RECOVERY_TOTAL_BYTES {
        return Err(VaultError::InvalidRecoveryCode);
    }
    let digest = Sha256::digest(&data[..RECOVERY_ENTROPY_BYTES]);
    if data[RECOVERY_ENTROPY_BYTES..] != digest[..RECOVERY_CHECKSUM_BYTES] {
        return Err(VaultError::InvalidRecoveryCode);
    }
    let mut entropy = Zeroizing::new([0u8; RECOVERY_ENTROPY_BYTES]);
    entropy.copy_from_slice(&data[..RECOVERY_ENTROPY_BYTES]);
    Ok(entropy)
}

fn normalize_code(code: &str) -> Result<String> {
    let mut normalized = String::with_capacity(RECOVERY_CODE_CHARS);
    for character in code.chars() {
        if character == '-' || character.is_whitespace() {
            continue;
        }
        let upper = character.to_ascii_uppercase();
        let mapped = match upper {
            'I' | 'L' => '1',
            'O' => '0',
            other => other,
        };
        if !mapped.is_ascii() || !ALPHABET.contains(&(mapped as u8)) {
            return Err(VaultError::InvalidRecoveryCode);
        }
        normalized.push(mapped);
    }
    if normalized.len() != RECOVERY_CODE_CHARS {
        return Err(VaultError::InvalidRecoveryCode);
    }
    Ok(normalized)
}

fn encode_base32(bytes: &[u8]) -> String {
    let mut output = String::with_capacity(RECOVERY_CODE_CHARS);
    let mut accumulator: u32 = 0;
    let mut bits: u8 = 0;
    for byte in bytes {
        accumulator = (accumulator << 8) | u32::from(*byte);
        bits += 8;
        while bits >= 5 {
            bits -= 5;
            let index = ((accumulator >> bits) & 31) as usize;
            output.push(ALPHABET[index] as char);
        }
        if bits == 0 {
            accumulator = 0;
        } else {
            accumulator &= (1u32 << bits) - 1;
        }
    }
    if bits > 0 {
        let index = ((accumulator << (5 - bits)) & 31) as usize;
        output.push(ALPHABET[index] as char);
    }
    output
}

fn decode_base32(input: &str) -> Result<Vec<u8>> {
    let mut output = Vec::with_capacity(RECOVERY_TOTAL_BYTES);
    let mut accumulator: u32 = 0;
    let mut bits: u8 = 0;
    for byte in input.bytes() {
        let value = ALPHABET
            .iter()
            .position(|candidate| *candidate == byte)
            .ok_or(VaultError::InvalidRecoveryCode)? as u32;
        accumulator = (accumulator << 5) | value;
        bits += 5;
        if bits >= 8 {
            bits -= 8;
            output.push(((accumulator >> bits) & 0xFF) as u8);
        }
        if bits == 0 {
            accumulator = 0;
        } else {
            accumulator &= (1u32 << bits) - 1;
        }
    }
    if bits > 0 && accumulator != 0 {
        return Err(VaultError::InvalidRecoveryCode);
    }
    Ok(output)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn recovery_code_roundtrip() {
        let entropy = [0x42u8; RECOVERY_ENTROPY_BYTES];
        let code = encode_recovery_code(&entropy);
        assert_eq!(code.replace('-', "").len(), RECOVERY_CODE_CHARS);
        let decoded = decode_recovery_code(&code).expect("recovery code must decode");
        assert_eq!(&*decoded, &entropy);
    }

    #[test]
    fn recovery_code_accepts_lowercase_and_aliases() {
        let entropy = [0x7Au8; RECOVERY_ENTROPY_BYTES];
        let code = encode_recovery_code(&entropy)
            .to_lowercase()
            .replace('-', " ");
        let decoded = decode_recovery_code(&code).expect("normalized recovery code must decode");
        assert_eq!(&*decoded, &entropy);
    }

    #[test]
    fn recovery_code_rejects_wrong_checksum() {
        let entropy = [0x11u8; RECOVERY_ENTROPY_BYTES];
        let mut code = encode_recovery_code(&entropy);
        let replacement = if code.ends_with('A') { '0' } else { 'A' };
        code.pop();
        code.push(replacement);
        assert!(matches!(
            decode_recovery_code(&code),
            Err(VaultError::InvalidRecoveryCode)
        ));
    }

    #[test]
    fn generated_recovery_code_roundtrip() {
        let (code, entropy) = generate_recovery_code().expect("random recovery code");
        let decoded = decode_recovery_code(&code).expect("generated code must decode");
        assert_eq!(&*decoded, &*entropy);
    }
}
