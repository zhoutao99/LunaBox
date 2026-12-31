use std::ffi::{CStr, CString};

use base64::{engine::general_purpose::STANDARD, Engine as _};
use pwb_ffi::{pwb_call, pwb_free_string};
use serde_json::{json, Value};

const PASSWORD: &str = "correct horse battery staple";

fn call(request: Value) -> Value {
    let request = CString::new(request.to_string()).expect("request has no NUL");
    let response_pointer = pwb_call(request.as_ptr());
    assert!(!response_pointer.is_null());
    let response = unsafe { CStr::from_ptr(response_pointer) }
        .to_string_lossy()
        .into_owned();
    unsafe { pwb_free_string(response_pointer) };
    serde_json::from_str(&response).expect("response is JSON")
}

fn create() -> Value {
    let response = call(json!({
        "op": "create_vault",
        "password": PASSWORD
    }));
    assert_eq!(response["ok"], true, "create response: {response}");
    response["data"].clone()
}

#[test]
fn ffi_create_add_and_save_roundtrip() {
    let created = create();
    let session_id = created["session_id"].as_u64().expect("session id");
    let bytes = created["bytes"].as_str().expect("bytes");
    assert!(!bytes.is_empty());
    assert!(created["recovery_code"].as_str().is_some());

    let added = call(json!({
        "op": "add_item",
        "session_id": session_id,
        "item": {
            "title": "GitHub",
            "username": "alice",
            "password": "secret",
            "url": "https://github.com",
            "notes": "",
            "tags": [],
            "favorite": false
        }
    }));
    assert_eq!(added["ok"], true, "add response: {added}");

    let exported = call(json!({
        "op": "to_bytes",
        "session_id": session_id
    }));
    assert_eq!(exported["ok"], true, "export response: {exported}");
    let bytes_after_add = exported["data"]["bytes"].clone();

    let saved = call(json!({
        "op": "lock",
        "session_id": session_id
    }));
    assert_eq!(saved["ok"], true);

    let unlocked = call(json!({
        "op": "unlock",
        "password": PASSWORD,
        "bytes": bytes_after_add
    }));
    assert_eq!(unlocked["ok"], true, "unlock response: {unlocked}");
    assert_eq!(unlocked["data"]["snapshot"]["items"][0]["title"], "GitHub");
    assert_eq!(
        unlocked["data"]["snapshot"]["items"][0]["password"],
        "secret"
    );
}

#[test]
fn ffi_wrong_password_is_an_error() {
    let created = create();
    let response = call(json!({
        "op": "unlock",
        "password": "wrong master password",
        "bytes": created["bytes"]
    }));
    assert_eq!(response["ok"], false);
    assert_eq!(response["error"], "authentication_failed");
}

#[test]
fn ffi_inspect_reads_identity_without_unlocking() {
    let created = create();
    let inspected = call(json!({
        "op": "inspect_vault",
        "bytes": created["bytes"]
    }));
    assert_eq!(inspected["ok"], true, "inspect response: {inspected}");
    assert_eq!(inspected["data"]["vault_id"], created["vault_id"]);
    assert_eq!(inspected["data"]["format_version"], 1);
    assert!(inspected["data"].get("items").is_none());
}

#[test]
fn ffi_windows_hello_availability_is_reported() {
    let response = call(json!({ "op": "windows_hello_available" }));
    assert_eq!(response["ok"], true, "hello response: {response}");
    assert!(response["data"]["available"].is_boolean());
    assert!(matches!(
        response["data"]["status"].as_str(),
        Some(
            "available"
                | "device_not_present"
                | "not_configured"
                | "disabled_by_policy"
                | "device_busy"
                | "unsupported"
                | "error"
        )
    ));
}

#[test]
fn ffi_save_file_and_reopen() {
    let created = create();
    let session_id = created["session_id"].as_u64().expect("session id");
    let directory = tempfile::Builder::new()
        .tempdir_in(env!("CARGO_TARGET_TMPDIR"))
        .expect("temp dir");
    let path = directory.path().join("lunabox.pwb");

    let response = call(json!({
        "op": "save_file",
        "session_id": session_id,
        "path": path.to_string_lossy()
    }));
    assert_eq!(response["ok"], true, "save response: {response}");
    assert!(path.exists());

    let bytes = std::fs::read(&path).expect("read saved file");
    let encoded = STANDARD.encode(&bytes);
    let unlocked = call(json!({
        "op": "unlock",
        "password": PASSWORD,
        "bytes": encoded
    }));
    assert_eq!(unlocked["ok"], true, "unlock response: {unlocked}");
}

#[test]
fn ffi_biometric_wrap_unlocks_the_vault() {
    let created = create();
    let session_id = created["session_id"].as_u64().expect("session id");

    let added = call(json!({
        "op": "add_item",
        "session_id": session_id,
        "item": {
            "title": "GitHub",
            "username": "alice",
            "password": "secret",
            "url": "https://github.com",
            "notes": "",
            "tags": [],
            "favorite": false
        }
    }));
    assert_eq!(added["ok"], true, "add response: {added}");

    let prepared = call(json!({
        "op": "biometric_prepare",
        "session_id": session_id
    }));
    assert_eq!(prepared["ok"], true, "biometric prepare: {prepared}");
    let device_key = prepared["data"]["device_key"].clone();
    let wrapped = prepared["data"]["wrapped_vault_key"].clone();

    let exported = call(json!({
        "op": "to_bytes",
        "session_id": session_id
    }));
    assert_eq!(exported["ok"], true, "export response: {exported}");

    let unlocked = call(json!({
        "op": "biometric_unlock",
        "bytes": exported["data"]["bytes"],
        "device_key": device_key,
        "wrapped_vault_key": wrapped
    }));
    assert_eq!(unlocked["ok"], true, "biometric unlock: {unlocked}");
    assert_eq!(
        unlocked["data"]["snapshot"]["items"][0]["password"],
        "secret"
    );

    let wrong_key = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";
    let rejected = call(json!({
        "op": "biometric_unlock",
        "bytes": exported["data"]["bytes"],
        "device_key": wrong_key,
        "wrapped_vault_key": wrapped
    }));
    assert_eq!(rejected["ok"], false);
    assert_eq!(rejected["error"], "authentication_failed");
}

#[cfg(target_os = "windows")]
#[test]
fn ffi_dpapi_secret_roundtrip() {
    let secret = "webdav-密码-test-only-secret";
    let protected = call(json!({
        "op": "protect_secret",
        "value": secret
    }));
    assert_eq!(protected["ok"], true, "protect secret: {protected}");
    let token = protected["data"]["protected"].clone();
    assert!(token.as_str().is_some());

    let unprotected = call(json!({
        "op": "unprotect_secret",
        "protected": token
    }));
    assert_eq!(unprotected["ok"], true, "unprotect secret: {unprotected}");
    assert_eq!(unprotected["data"]["value"], secret);
}
