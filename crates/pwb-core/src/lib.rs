#![forbid(unsafe_code)]

mod crypto;
mod error;
mod format;
mod merge;
mod model;
mod recovery;
mod session;
mod storage;

pub use error::{Result, VaultError};
pub use format::{
    encode_file, parse_file, validate_header, AeadBlob, KdfParams, ParsedFile, VaultHeader,
    FORMAT_VERSION, HEADER_ALGORITHM, PAYLOAD_ALGORITHM, PAYLOAD_SCHEMA_VERSION,
};
pub use merge::{merge_payloads, MergeReport};
pub use model::{Category, Item, ItemDraft, ItemType, Tombstone, VaultPayload, VaultSettings};
pub use recovery::{decode_recovery_code, encode_recovery_code};
pub use session::VaultSession;
pub use storage::{read_file, write_atomic};
