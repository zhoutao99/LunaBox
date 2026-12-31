# Android fingerprint unlock

## 中文摘要

Android 指纹解锁只用于本机快捷解锁，不修改 `.pwb`，不进入备份，也不能在换手机后恢复密码库。

流程是：

1. 主密码解锁后，Rust 核心生成随机设备密钥，并用它封装密码库密钥。
2. Android Keystore 生成不可导出的 AES-GCM 密钥，要求每次使用都通过强生物识别。
3. BiometricPrompt 通过 `CryptoObject` 加密设备密钥。
4. 本机 `biometric.json` 保存 Keystore 密文和 Rust 封装的密码库密钥。
5. 解锁时，BiometricPrompt 解出设备密钥，Rust 再解出密码库密钥。

启用后，Android 解锁页会自动弹出 BiometricPrompt，不需要先点击按钮；用户主动取消后不会在当前解锁页反复弹出，仍可点击指纹按钮重试或输入主密码。应用从后台重新打开时，锁定页会再次自动弹出指纹验证。

系统新增/删除指纹、修改锁屏凭据、清除 Keystore、恢复备份或停用功能后，旧指纹绑定会被删除，必须用主密码重新启用。当前实现要求 `minSdk 29`，已编译进 APK，但尚未在带已录入指纹的实体机上完成运行时验证。

The fingerprint feature is local-only. It never changes the `.pwb` file format
and never enters a backup.

## Key flow

1. The vault is unlocked with the master password or recovery code.
2. Dart asks the Rust core to create a random 32-byte device key and wrap the
   vault key with it (`biometric_prepare`).
3. The Android plugin generates a non-exportable AES-GCM key in Android Keystore
   with:
   - `setUserAuthenticationRequired(true)`;
   - per-use biometric authentication (or a per-use `CryptoObject`);
   - `setInvalidatedByBiometricEnrollment(true)`;
   - `setAllowedAuthenticators(BIOMETRIC_STRONG)` on Android 11+.
4. `BiometricPrompt` with a `CryptoObject` encrypts the device key.
5. The encrypted device key and the Rust-wrapped vault key are stored locally in
   `biometric.json` in the app-private support directory.

## Unlock

1. `BiometricPrompt` with a `CryptoObject` decrypts the device key.
2. Dart passes the device key and the local `.pwb` bytes to the Rust core
   (`biometric_unlock`).
3. The Rust core unwraps the vault key and opens the payload.

When fingerprint unlock is enabled, the Android unlock screen opens
`BiometricPrompt` automatically on first display and again when the app
returns from the background. Cancelling the prompt does not re-open it on the
same screen; the manual fingerprint button and master-password field remain.

The raw vault key is never stored in the Android plugin. Only the random device
key crosses the Dart/native boundary.

## Invalidation

The local fingerprint envelope is deleted and the Keystore key is deleted when:

- the user disables fingerprint unlock;
- the vault is restored from a backup;
- the Keystore key is invalidated by new fingerprint enrollment, lock-screen
  changes, or a cleared Keystore key;
- a different vault/session replaces the current one.

After invalidation the user must unlock with the master password and enable
fingerprint again.

## Requirement

The Android `minSdk` is 29 because the implementation uses the platform
`BiometricManager` and `BiometricPrompt`. The emulator/device must support a
strong fingerprint sensor and have at least one fingerprint enrolled.

The feature has been enabled and used on a physical Android device by the
project author. The new automatic prompt behavior is covered by Flutter tests
and should be confirmed on that device after upgrading.
