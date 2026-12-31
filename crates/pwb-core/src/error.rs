use thiserror::Error;

#[derive(Debug, Error)]
pub enum VaultError {
    #[error("invalid vault file")]
    InvalidFormat,

    #[error("unsupported vault format version {0}")]
    UnsupportedFormatVersion(u16),

    #[error("unsupported payload schema version {0}")]
    UnsupportedPayloadSchema(u16),

    #[error("authentication failed: wrong password or corrupted vault")]
    AuthenticationFailed,

    #[error("invalid recovery code")]
    InvalidRecoveryCode,

    #[error("invalid input: {0}")]
    InvalidInput(String),

    #[error("cryptographic operation failed")]
    Crypto,

    #[error("serialization failed: {0}")]
    Serialization(#[from] serde_json::Error),

    #[error("I/O failed: {0}")]
    Io(#[from] std::io::Error),
}

pub type Result<T> = std::result::Result<T, VaultError>;
