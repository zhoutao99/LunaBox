use std::collections::HashMap;
use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::path::Path;
use std::sync::{Mutex, MutexGuard, OnceLock};

use base64::{engine::general_purpose::STANDARD, Engine as _};
use pwb_core::{
    parse_file, write_atomic, AeadBlob, Category, Item, ItemDraft, Result as CoreResult,
    VaultError, VaultSession, VaultSettings,
};
use serde_json::{json, Value};
use uuid::Uuid;
use zeroize::Zeroizing;

struct Store {
    next_id: u64,
    sessions: HashMap<u64, VaultSession>,
}

impl Store {
    fn new() -> Self {
        Self {
            next_id: 1,
            sessions: HashMap::new(),
        }
    }

    fn insert(&mut self, session: VaultSession) -> u64 {
        let id = self.next_id;
        self.next_id = self.next_id.saturating_add(1);
        self.sessions.insert(id, session);
        id
    }
}

static STORE: OnceLock<Mutex<Store>> = OnceLock::new();

#[cfg(target_os = "windows")]
windows_core::imp::com_interface!(
    IUserConsentVerifierInterop,
    IUserConsentVerifierInterop_Vtbl,
    0x39e050c3_4e74_441a_8dc0_b81104df949c
);

#[cfg(target_os = "windows")]
#[repr(C)]
#[allow(non_snake_case)]
pub struct IUserConsentVerifierInterop_Vtbl {
    pub base__: windows_core::IInspectable_Vtbl,
    pub RequestVerificationForWindowAsync: unsafe extern "system" fn(
        *mut std::ffi::c_void,
        windows::Win32::Foundation::HWND,
        windows_core::HSTRING,
        *const windows_core::GUID,
        *mut *mut std::ffi::c_void,
    ) -> windows_core::HRESULT,
}

fn store() -> MutexGuard<'static, Store> {
    STORE
        .get_or_init(|| Mutex::new(Store::new()))
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

#[derive(Debug)]
enum ApiError {
    Vault(VaultError),
    InvalidRequest(String),
    Secret(String),
    SessionNotFound,
    UnknownOperation(String),
}

impl ApiError {
    fn code(&self) -> &'static str {
        match self {
            Self::Vault(error) => match error {
                VaultError::InvalidFormat => "invalid_format",
                VaultError::UnsupportedFormatVersion(_) => "unsupported_format",
                VaultError::UnsupportedPayloadSchema(_) => "unsupported_payload",
                VaultError::AuthenticationFailed => "authentication_failed",
                VaultError::InvalidRecoveryCode => "invalid_recovery_code",
                VaultError::InvalidInput(_) => "invalid_input",
                VaultError::Crypto => "crypto_error",
                VaultError::Serialization(_) => "serialization_error",
                VaultError::Io(_) => "io_error",
            },
            Self::InvalidRequest(_) => "invalid_request",
            Self::Secret(_) => "secret_error",
            Self::SessionNotFound => "session_not_found",
            Self::UnknownOperation(_) => "unknown_operation",
        }
    }

    fn message(&self) -> String {
        match self {
            Self::Vault(error) => error.to_string(),
            Self::InvalidRequest(message) => message.clone(),
            Self::Secret(message) => message.clone(),
            Self::SessionNotFound => "vault session not found or locked".to_owned(),
            Self::UnknownOperation(operation) => format!("unknown operation: {operation}"),
        }
    }
}

impl From<VaultError> for ApiError {
    fn from(error: VaultError) -> Self {
        Self::Vault(error)
    }
}

fn require_string(value: &Value, field: &str) -> Result<String, ApiError> {
    value
        .get(field)
        .and_then(Value::as_str)
        .map(ToOwned::to_owned)
        .ok_or_else(|| ApiError::InvalidRequest(format!("missing string field: {field}")))
}

fn require_session_id(value: &Value) -> Result<u64, ApiError> {
    value
        .get("session_id")
        .and_then(Value::as_u64)
        .ok_or_else(|| ApiError::InvalidRequest("missing session_id".to_owned()))
}

fn require_uuid(value: &Value, field: &str) -> Result<Uuid, ApiError> {
    let raw = require_string(value, field)?;
    Uuid::parse_str(&raw).map_err(|_| ApiError::InvalidRequest(format!("invalid UUID: {field}")))
}

fn optional_uuid(value: &Value, field: &str) -> Result<Option<Uuid>, ApiError> {
    match value.get(field) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(raw)) => Uuid::parse_str(raw)
            .map(Some)
            .map_err(|_| ApiError::InvalidRequest(format!("invalid UUID: {field}"))),
        Some(_) => Err(ApiError::InvalidRequest(format!(
            "field {field} must be a UUID or null"
        ))),
    }
}

fn decode_buffer(value: &Value, field: &str) -> Result<Vec<u8>, ApiError> {
    let encoded = require_string(value, field)?;
    STANDARD
        .decode(encoded.as_bytes())
        .map_err(|_| ApiError::InvalidRequest(format!("field is not valid base64: {field}")))
}

fn snapshot(session: &VaultSession) -> Value {
    let header = session.header();
    let payload = session.payload();
    json!({
        "vault_id": session.vault_id(),
        "created_at": header.created_at,
        "updated_at": header.updated_at,
        "settings": session.settings(),
        "categories": session.categories(),
        "items": session.items(),
        "deleted_items": payload.deleted_items,
        "deleted_categories": payload.deleted_categories
    })
}

fn parse_item(value: &Value) -> Result<ItemDraft, ApiError> {
    let item = value
        .get("item")
        .ok_or_else(|| ApiError::InvalidRequest("missing item object".to_owned()))?;
    serde_json::from_value::<ItemDraft>(item.clone())
        .map_err(|error| ApiError::InvalidRequest(format!("invalid item: {error}")))
}

fn with_session<F, T>(value: &Value, action: F) -> Result<T, ApiError>
where
    F: FnOnce(&mut VaultSession) -> CoreResult<T>,
{
    let session_id = require_session_id(value)?;
    let mut guard = store();
    let session = guard
        .sessions
        .get_mut(&session_id)
        .ok_or(ApiError::SessionNotFound)?;
    Ok(action(session)?)
}

fn handle_inner(request: &str) -> Result<Value, ApiError> {
    let value: Value = serde_json::from_str(request)
        .map_err(|error| ApiError::InvalidRequest(error.to_string()))?;
    let operation = require_string(&value, "op")?;

    match operation.as_str() {
        "create_vault" => {
            let password = require_string(&value, "password")?;
            let (session, recovery_code) = VaultSession::create(&password)?;
            let bytes = session.to_bytes()?;
            let vault_id = session.vault_id();
            let session_id = store().insert(session);
            Ok(json!({
                "session_id": session_id,
                "vault_id": vault_id,
                "bytes": STANDARD.encode(bytes),
                "recovery_code": recovery_code
            }))
        }
        "inspect_vault" => {
            let bytes = decode_buffer(&value, "bytes")?;
            let parsed = parse_file(&bytes)?;
            let header = parsed.header;
            Ok(json!({
                "vault_id": header.vault_id,
                "format_version": header.format_version,
                "payload_schema_version": header.payload_schema_version,
                "created_at": header.created_at,
                "updated_at": header.updated_at
            }))
        }
        "unlock" => {
            let password = require_string(&value, "password")?;
            let bytes = decode_buffer(&value, "bytes")?;
            let session = VaultSession::open(&bytes, &password)?;
            let snapshot = snapshot(&session);
            let session_id = store().insert(session);
            Ok(json!({ "session_id": session_id, "snapshot": snapshot }))
        }
        "unlock_recovery" => {
            let recovery_code = require_string(&value, "recovery_code")?;
            let bytes = decode_buffer(&value, "bytes")?;
            let session = VaultSession::open_with_recovery_code(&bytes, &recovery_code)?;
            let snapshot = snapshot(&session);
            let session_id = store().insert(session);
            Ok(json!({ "session_id": session_id, "snapshot": snapshot }))
        }
        "lock" => {
            let session_id = require_session_id(&value)?;
            let removed = store().sessions.remove(&session_id);
            Ok(json!({ "locked": removed.is_some() }))
        }
        "snapshot" => {
            let session_id = require_session_id(&value)?;
            let guard = store();
            let session = guard
                .sessions
                .get(&session_id)
                .ok_or(ApiError::SessionNotFound)?;
            Ok(snapshot(session))
        }
        "merge_snapshot" => {
            let bytes = decode_buffer(&value, "bytes")?;
            let (report, snapshot) = {
                let session_id = require_session_id(&value)?;
                let mut guard = store();
                let session = guard
                    .sessions
                    .get_mut(&session_id)
                    .ok_or(ApiError::SessionNotFound)?;
                let report = session.merge_remote_bytes(&bytes)?;
                let snapshot = snapshot(session);
                (report, snapshot)
            };
            Ok(json!({
                "report": report,
                "snapshot": snapshot
            }))
        }
        "to_bytes" => {
            let bytes = with_session(&value, |session| session.to_bytes())?;
            Ok(json!({ "bytes": STANDARD.encode(bytes) }))
        }
        "save_file" => {
            let path = require_string(&value, "path")?;
            let saved_length = with_session(&value, |session| {
                session.save(Path::new(&path)).map(|bytes| bytes.len())
            })?;
            Ok(json!({ "bytes_length": saved_length }))
        }
        "write_file" => {
            let path = require_string(&value, "path")?;
            let bytes = decode_buffer(&value, "bytes")?;
            write_atomic(Path::new(&path), &bytes)?;
            Ok(json!({ "bytes_length": bytes.len() }))
        }
        "protect_secret" => {
            let value = require_string(&value, "value")?;
            let protected = protect_secret_native(&value)?;
            Ok(json!({ "protected": protected }))
        }
        "unprotect_secret" => {
            let protected = require_string(&value, "protected")?;
            let value = unprotect_secret_native(&protected)?;
            Ok(json!({ "value": value }))
        }
        "windows_hello_available" => {
            let status = windows_hello_availability();
            Ok(json!({
                "available": status == "available",
                "status": status
            }))
        }
        "windows_hello_verify" => {
            let message = value
                .get("message")
                .and_then(Value::as_str)
                .unwrap_or("Unlock LunaBox");
            let status = windows_hello_verify(message);
            Ok(json!({
                "verified": status == "verified",
                "status": status
            }))
        }
        "change_password" => {
            let new_password = require_string(&value, "new_password")?;
            let current_password = value.get("current_password").and_then(Value::as_str);
            with_session(&value, |session| {
                if let Some(current_password) = current_password {
                    session.change_master_password_verified(current_password, &new_password)
                } else {
                    session.change_master_password(&new_password)
                }
            })?;
            Ok(json!({ "changed": true }))
        }
        "biometric_prepare" => {
            let (device_key, wrapped_vault_key) =
                with_session(&value, |session| session.wrap_vault_key_for_device())?;
            Ok(json!({
                "device_key": STANDARD.encode(&device_key[..]),
                "wrapped_vault_key": wrapped_vault_key
            }))
        }
        "biometric_unlock" => {
            let bytes = decode_buffer(&value, "bytes")?;
            let encoded_key = require_string(&value, "device_key")?;
            let decoded_key = STANDARD.decode(encoded_key.as_bytes()).map_err(|_| {
                ApiError::InvalidRequest("device_key is not valid base64".to_owned())
            })?;
            if decoded_key.len() != 32 {
                return Err(ApiError::InvalidRequest(
                    "device_key must be 32 bytes".to_owned(),
                ));
            }
            let mut device_key = Zeroizing::new([0u8; 32]);
            device_key.copy_from_slice(&decoded_key);
            let wrapped_value = value
                .get("wrapped_vault_key")
                .ok_or_else(|| ApiError::InvalidRequest("missing wrapped_vault_key".to_owned()))?;
            let wrapped: AeadBlob =
                serde_json::from_value(wrapped_value.clone()).map_err(|error| {
                    ApiError::InvalidRequest(format!("invalid wrapped_vault_key: {error}"))
                })?;
            let session = VaultSession::open_with_device_key(&bytes, &*device_key, &wrapped)?;
            let snapshot = snapshot(&session);
            let session_id = store().insert(session);
            Ok(json!({ "session_id": session_id, "snapshot": snapshot }))
        }
        "add_item" => {
            let draft = parse_item(&value)?;
            let item: Item = with_session(&value, |session| session.add_item(draft))?;
            Ok(json!({ "item": item }))
        }
        "update_item" => {
            let id = require_uuid(&value, "id")?;
            let draft = parse_item(&value)?;
            let item = with_session(&value, |session| session.update_item(id, draft))?;
            Ok(json!({ "item": item }))
        }
        "delete_item" => {
            let id = require_uuid(&value, "id")?;
            let deleted = with_session(&value, |session| session.delete_item(id))?;
            Ok(json!({ "deleted": deleted }))
        }
        "add_category" => {
            let name = require_string(&value, "name")?;
            let parent_id = optional_uuid(&value, "parent_id")?;
            let category: Category = with_session(&value, |session| {
                session.add_category_under(&name, parent_id)
            })?;
            Ok(json!({ "category": category }))
        }
        "update_category" => {
            let id = require_uuid(&value, "id")?;
            let name = require_string(&value, "name")?;
            let category = with_session(&value, |session| session.update_category(id, &name))?;
            Ok(json!({ "category": category }))
        }
        "move_category" => {
            let id = require_uuid(&value, "id")?;
            let parent_id = optional_uuid(&value, "parent_id")?;
            let category = with_session(&value, |session| session.move_category(id, parent_id))?;
            Ok(json!({ "category": category }))
        }
        "delete_category" => {
            let id = require_uuid(&value, "id")?;
            let deleted = with_session(&value, |session| session.delete_category(id))?;
            Ok(json!({ "deleted": deleted }))
        }
        "set_settings" => {
            let settings = value
                .get("settings")
                .ok_or_else(|| ApiError::InvalidRequest("missing settings object".to_owned()))?;
            let settings: VaultSettings = serde_json::from_value(settings.clone())
                .map_err(|error| ApiError::InvalidRequest(format!("invalid settings: {error}")))?;
            with_session(&value, |session| {
                session.set_settings(settings);
                Ok(())
            })?;
            Ok(json!({ "updated": true }))
        }
        "pick_open_file" => {
            let path = pick_file_native(&value)?;
            Ok(json!({ "path": path }))
        }
        "pick_save_file" => {
            let suggested_name = value
                .get("suggested_name")
                .and_then(Value::as_str)
                .unwrap_or("lunabox-backup.pwb");
            let path = pick_save_path_native(suggested_name)?;
            Ok(json!({ "path": path }))
        }
        other => Err(ApiError::UnknownOperation(other.to_owned())),
    }
}

#[cfg(target_os = "windows")]
fn protect_secret_native(value: &str) -> Result<String, ApiError> {
    use std::ptr;
    use windows_sys::Win32::Foundation::LocalFree;
    use windows_sys::Win32::Security::Cryptography::{
        CryptProtectData, CRYPTPROTECT_UI_FORBIDDEN, CRYPT_INTEGER_BLOB,
    };

    let input = CRYPT_INTEGER_BLOB {
        cbData: u32::try_from(value.len())
            .map_err(|_| ApiError::Secret("secret is too large".to_owned()))?,
        pbData: value.as_ptr() as *mut u8,
    };
    let mut output = CRYPT_INTEGER_BLOB {
        cbData: 0,
        pbData: ptr::null_mut(),
    };
    // SAFETY: input/output are valid stack structures; output is freed with LocalFree.
    let ok = unsafe {
        CryptProtectData(
            &input,
            ptr::null(),
            ptr::null(),
            ptr::null(),
            ptr::null(),
            CRYPTPROTECT_UI_FORBIDDEN,
            &mut output,
        )
    };
    if ok == 0 {
        return Err(ApiError::Secret(
            "Windows DPAPI could not protect the secret".to_owned(),
        ));
    }
    // SAFETY: successful DPAPI output points to cbData bytes.
    let protected =
        unsafe { std::slice::from_raw_parts(output.pbData, output.cbData as usize) }.to_vec();
    // SAFETY: DPAPI allocated output with LocalAlloc, so it must be freed with LocalFree.
    unsafe {
        LocalFree(output.pbData as _);
    }
    Ok(STANDARD.encode(protected))
}

#[cfg(target_os = "windows")]
fn unprotect_secret_native(protected: &str) -> Result<String, ApiError> {
    use std::ptr;
    use windows_sys::Win32::Foundation::LocalFree;
    use windows_sys::Win32::Security::Cryptography::{
        CryptUnprotectData, CRYPTPROTECT_UI_FORBIDDEN, CRYPT_INTEGER_BLOB,
    };

    let encrypted = STANDARD
        .decode(protected.as_bytes())
        .map_err(|_| ApiError::InvalidRequest("protected secret is not valid base64".to_owned()))?;
    let input = CRYPT_INTEGER_BLOB {
        cbData: u32::try_from(encrypted.len())
            .map_err(|_| ApiError::InvalidRequest("protected secret is too large".to_owned()))?,
        pbData: encrypted.as_ptr() as *mut u8,
    };
    let mut output = CRYPT_INTEGER_BLOB {
        cbData: 0,
        pbData: ptr::null_mut(),
    };
    // SAFETY: input/output are valid stack structures; output is freed with LocalFree.
    let ok = unsafe {
        CryptUnprotectData(
            &input,
            ptr::null_mut(),
            ptr::null(),
            ptr::null(),
            ptr::null(),
            CRYPTPROTECT_UI_FORBIDDEN,
            &mut output,
        )
    };
    if ok == 0 {
        return Err(ApiError::Secret(
            "Windows DPAPI could not unprotect the saved secret".to_owned(),
        ));
    }
    // SAFETY: successful DPAPI output points to cbData bytes.
    let plaintext =
        unsafe { std::slice::from_raw_parts(output.pbData, output.cbData as usize) }.to_vec();
    // SAFETY: DPAPI allocated output with LocalAlloc, so it must be freed with LocalFree.
    unsafe {
        LocalFree(output.pbData as _);
    }
    String::from_utf8(plaintext)
        .map_err(|_| ApiError::Secret("saved secret is not valid UTF-8".to_owned()))
}

#[cfg(not(target_os = "windows"))]
fn protect_secret_native(_value: &str) -> Result<String, ApiError> {
    Err(ApiError::Secret(
        "platform secret protection is not available on this platform".to_owned(),
    ))
}

#[cfg(not(target_os = "windows"))]
fn unprotect_secret_native(_protected: &str) -> Result<String, ApiError> {
    Err(ApiError::Secret(
        "platform secret protection is not available on this platform".to_owned(),
    ))
}

#[cfg(target_os = "windows")]
fn windows_hello_availability() -> &'static str {
    use windows::Security::Credentials::UI::{
        UserConsentVerifier, UserConsentVerifierAvailability,
    };
    use windows::Win32::System::WinRT::{RoInitialize, RO_INIT_MULTITHREADED};

    // SAFETY: initializing the WinRT apartment is safe; a thread already
    // initialized with another apartment model simply keeps its current mode.
    let _ = unsafe { RoInitialize(RO_INIT_MULTITHREADED) };
    match UserConsentVerifier::CheckAvailabilityAsync().and_then(|operation| operation.get()) {
        Ok(availability) if availability == UserConsentVerifierAvailability::Available => {
            "available"
        }
        Ok(availability) if availability == UserConsentVerifierAvailability::DeviceNotPresent => {
            "device_not_present"
        }
        Ok(availability)
            if availability == UserConsentVerifierAvailability::NotConfiguredForUser =>
        {
            "not_configured"
        }
        Ok(availability) if availability == UserConsentVerifierAvailability::DisabledByPolicy => {
            "disabled_by_policy"
        }
        Ok(availability) if availability == UserConsentVerifierAvailability::DeviceBusy => {
            "device_busy"
        }
        _ => "error",
    }
}

#[cfg(not(target_os = "windows"))]
fn windows_hello_availability() -> &'static str {
    "unsupported"
}

#[cfg(target_os = "windows")]
fn windows_hello_interop_factory() -> windows_core::Result<IUserConsentVerifierInterop> {
    use windows::Win32::System::WinRT::{
        RoGetActivationFactory, RoInitialize, RO_INIT_MULTITHREADED,
    };
    use windows_core::HSTRING;

    // SAFETY: see windows_hello_availability.
    let _ = unsafe { RoInitialize(RO_INIT_MULTITHREADED) };
    if let Ok(factory) = unsafe {
        RoGetActivationFactory::<IUserConsentVerifierInterop>(&HSTRING::from(
            "Windows.Security.Credentials.UI.UserConsentVerifier",
        ))
    } {
        return Ok(factory);
    }

    // Some Windows builds only expose the static WinRT interfaces on the
    // registered activation factory, while the implementation DLL's own
    // DllGetActivationFactory exposes the desktop interop interface. This is
    // the same fallback C++/WinRT's get_activation_factory performs; load the
    // full class-named DLL explicitly because this class is not covered by the
    // C++/WinRT namespace-prefix search.
    windows_hello_dll_interop_factory()
}

#[cfg(target_os = "windows")]
fn windows_hello_dll_interop_factory() -> windows_core::Result<IUserConsentVerifierInterop> {
    use windows_core::{Error, IUnknown, Interface, HRESULT, HSTRING};
    use windows_sys::Win32::System::LibraryLoader::{GetProcAddress, LoadLibraryW};

    static MODULE: OnceLock<usize> = OnceLock::new();
    let raw_module = *MODULE.get_or_init(|| {
        let name: Vec<u16> = "Windows.Security.Credentials.UI.UserConsentVerifier.dll\0"
            .encode_utf16()
            .collect();
        // Keep the module loaded for the process lifetime, matching C++/WinRT's
        // fallback behavior; the returned COM objects live in this DLL.
        unsafe { LoadLibraryW(name.as_ptr()) as usize }
    });
    if raw_module == 0 {
        return Err(Error::from_win32());
    }

    let module = raw_module as windows_sys::Win32::Foundation::HMODULE;
    let function = unsafe { GetProcAddress(module, b"DllGetActivationFactory\0".as_ptr()) }
        .ok_or_else(Error::from_win32)?;
    type DllGetActivationFactory =
        unsafe extern "system" fn(HSTRING, *mut *mut std::ffi::c_void) -> HRESULT;
    let function: DllGetActivationFactory = unsafe { std::mem::transmute(function) };
    let mut factory = std::ptr::null_mut();
    let result = unsafe {
        function(
            HSTRING::from("Windows.Security.Credentials.UI.UserConsentVerifier"),
            &mut factory,
        )
    };
    result.ok()?;
    if factory.is_null() {
        return Err(Error::from_hresult(HRESULT(0x80004002u32 as i32)));
    }
    let unknown = unsafe { IUnknown::from_raw(factory) };
    unknown.cast::<IUserConsentVerifierInterop>()
}

#[cfg(all(test, target_os = "windows"))]
#[test]
fn windows_hello_interop_factory_is_available() {
    let status = windows_hello_availability();
    println!("Windows Hello availability: {status}");
    if status == "available" {
        let result = windows_hello_interop_factory();
        assert!(result.is_ok(), "interop factory failed: {result:?}");
    }
}

#[cfg(target_os = "windows")]
fn windows_hello_verify(message: &str) -> &'static str {
    use windows::Foundation::IAsyncOperation;
    use windows::Security::Credentials::UI::UserConsentVerificationResult;
    use windows::Win32::System::Threading::GetCurrentProcessId;
    use windows::Win32::System::WinRT::{RoInitialize, RO_INIT_MULTITHREADED};
    use windows::Win32::UI::WindowsAndMessaging::{GetForegroundWindow, GetWindowThreadProcessId};
    use windows_core::{Interface, HSTRING};

    // SAFETY: see windows_hello_availability.
    let _ = unsafe { RoInitialize(RO_INIT_MULTITHREADED) };
    let hwnd = unsafe { GetForegroundWindow() };
    let mut foreground_process = 0u32;
    unsafe { GetWindowThreadProcessId(hwnd, Some(&mut foreground_process)) };
    let current_process = unsafe { GetCurrentProcessId() };
    if hwnd.0 == 0 || foreground_process != current_process {
        return "not_foreground";
    }

    let factory = match windows_hello_interop_factory() {
        Ok(factory) => factory,
        Err(_) => return "error",
    };
    let message = HSTRING::from(message);
    let mut operation = std::ptr::null_mut();
    // SAFETY: the interop interface and its vtable are defined by the Windows
    // SDK; the foreground window belongs to this process.
    let result = unsafe {
        (Interface::vtable(&factory).RequestVerificationForWindowAsync)(
            factory.as_raw(),
            hwnd,
            message,
            &IAsyncOperation::<UserConsentVerificationResult>::IID,
            &mut operation,
        )
    };
    if result.is_err() || operation.is_null() {
        return "error";
    }
    // SAFETY: the interop call returned an owned IAsyncOperation pointer with
    // the IID requested above.
    let operation =
        unsafe { IAsyncOperation::<UserConsentVerificationResult>::from_raw(operation) };
    match operation.get() {
        Ok(value) if value == UserConsentVerificationResult::Verified => "verified",
        Ok(value) if value == UserConsentVerificationResult::Canceled => "canceled",
        Ok(value) if value == UserConsentVerificationResult::DeviceNotPresent => {
            "device_not_present"
        }
        Ok(value) if value == UserConsentVerificationResult::NotConfiguredForUser => {
            "not_configured"
        }
        Ok(value) if value == UserConsentVerificationResult::DisabledByPolicy => {
            "disabled_by_policy"
        }
        Ok(value) if value == UserConsentVerificationResult::DeviceBusy => "device_busy",
        Ok(value) if value == UserConsentVerificationResult::RetriesExhausted => {
            "retries_exhausted"
        }
        _ => "error",
    }
}

#[cfg(not(target_os = "windows"))]
fn windows_hello_verify(_message: &str) -> &'static str {
    "unsupported"
}

#[cfg(target_os = "windows")]
fn pick_file_native(value: &Value) -> Result<Option<String>, ApiError> {
    let title = value
        .get("title")
        .and_then(Value::as_str)
        .unwrap_or("选择 PWB 备份文件");
    let path = rfd::FileDialog::new()
        .set_title(title)
        .add_filter("LunaBox backup", &["pwb"])
        .pick_file();
    Ok(path.map(|path| path.to_string_lossy().into_owned()))
}

#[cfg(not(target_os = "windows"))]
fn pick_file_native(_value: &Value) -> Result<Option<String>, ApiError> {
    Err(ApiError::InvalidRequest(
        "native file dialogs are not available on this platform".to_owned(),
    ))
}

#[cfg(target_os = "windows")]
fn pick_save_path_native(suggested_name: &str) -> Result<Option<String>, ApiError> {
    let path = rfd::FileDialog::new()
        .set_title("导出 PWB 备份文件")
        .add_filter("LunaBox backup", &["pwb"])
        .set_file_name(suggested_name)
        .save_file();
    Ok(path.map(|path| path.to_string_lossy().into_owned()))
}

#[cfg(not(target_os = "windows"))]
fn pick_save_path_native(_suggested_name: &str) -> Result<Option<String>, ApiError> {
    Err(ApiError::InvalidRequest(
        "native file dialogs are not available on this platform".to_owned(),
    ))
}

fn response_json(request: &str) -> String {
    match handle_inner(request) {
        Ok(data) => json!({ "ok": true, "data": data }).to_string(),
        Err(error) => json!({
            "ok": false,
            "error": error.code(),
            "message": error.message()
        })
        .to_string(),
    }
}

fn panic_response() -> String {
    json!({
        "ok": false,
        "error": "internal_error",
        "message": "internal error"
    })
    .to_string()
}

fn into_c_string(value: String) -> *mut c_char {
    CString::new(value)
        .unwrap_or_else(|_| CString::new(panic_response()).expect("static JSON has no NUL"))
        .into_raw()
}

#[no_mangle]
pub extern "C" fn pwb_call(request: *const c_char) -> *mut c_char {
    let response = catch_unwind(AssertUnwindSafe(|| {
        if request.is_null() {
            return json!({
                "ok": false,
                "error": "invalid_request",
                "message": "request pointer is null"
            })
            .to_string();
        }
        // SAFETY: The caller guarantees a valid NUL-terminated request string.
        let request = unsafe { CStr::from_ptr(request) }
            .to_string_lossy()
            .into_owned();
        response_json(&request)
    }))
    .unwrap_or_else(|_| panic_response());
    into_c_string(response)
}

#[no_mangle]
pub unsafe extern "C" fn pwb_free_string(pointer: *mut c_char) {
    if !pointer.is_null() {
        // SAFETY: The pointer was allocated by `into_c_string` in this library.
        let _ = CString::from_raw(pointer);
    }
}
