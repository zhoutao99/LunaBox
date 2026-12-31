package com.pwbvault.pwb_vault

import android.app.Activity
import android.content.Intent
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class MainActivity : FlutterActivity() {
    companion object {
        init {
            // Load the Rust core into the app's linker namespace before Dart FFI
            // asks for it by name.
            System.loadLibrary("pwb_ffi")
        }
    }

    private val channelName = "pwb/native"
    private val openDocumentRequest = 2001
    private val createDocumentRequest = 2002
    private val webdavSecretAlias = "pwb_webdav_credentials_v1"

    private var pendingOpenResult: MethodChannel.Result? = null
    private var pendingSaveResult: MethodChannel.Result? = null
    private var pendingSaveBytes: ByteArray? = null

    private var pendingBiometricResult: MethodChannel.Result? = null
    private var pendingBiometricCipher: Cipher? = null
    private var pendingBiometricInput: ByteArray? = null
    private var pendingBiometricAlias: String? = null
    private var pendingBiometricEncrypt: Boolean = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getFilesDir" -> result.success(filesDir.absolutePath)
                    "pickOpenFile" -> pickOpenFile(result)
                    "saveBackup" -> saveBackup(
                        call.argument<String>("name") ?: "lunabox-backup.pwb",
                        call.argument<ByteArray>("bytes"),
                        result,
                    )
                    "biometricAvailable" -> result.success(isBiometricAvailable())
                    "biometricEnroll" -> enrollBiometric(
                        call.argument<String>("alias"),
                        call.argument<ByteArray>("deviceKey"),
                        result,
                    )
                    "biometricUnlock" -> unlockBiometric(
                        call.argument<String>("alias"),
                        call.argument<String>("iv"),
                        call.argument<String>("ciphertext"),
                        result,
                    )
                    "biometricDelete" -> {
                        val alias = call.argument<String>("alias")
                        if (alias != null) {
                            try {
                                deleteBiometricKey(alias)
                                result.success(true)
                            } catch (error: Exception) {
                                result.error("biometric_delete_failed", error.message, null)
                            }
                        } else {
                            result.success(false)
                        }
                    }
                    "protectSecret" -> protectSecret(
                        call.argument<String>("value"),
                        result,
                    )
                    "unprotectSecret" -> unprotectSecret(
                        call.argument<String>("protected"),
                        result,
                    )
                    else -> result.notImplemented()
                }
            }
    }

    private fun pickOpenFile(result: MethodChannel.Result) {
        if (pendingOpenResult != null) {
            result.error("busy", "A file picker is already open.", null)
            return
        }
        pendingOpenResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivityForResult(intent, openDocumentRequest)
    }

    private fun saveBackup(
        name: String,
        bytes: ByteArray?,
        result: MethodChannel.Result,
    ) {
        if (pendingSaveResult != null) {
            result.error("busy", "A save dialog is already open.", null)
            return
        }
        if (bytes == null) {
            result.error("invalid_request", "Missing backup bytes.", null)
            return
        }
        pendingSaveResult = result
        pendingSaveBytes = bytes
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "application/octet-stream"
            putExtra(Intent.EXTRA_TITLE, name)
            addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        }
        startActivityForResult(intent, createDocumentRequest)
    }

    @Deprecated("Uses the platform activity result callback.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == openDocumentRequest) {
            val result = pendingOpenResult
            pendingOpenResult = null
            if (result == null) return
            if (resultCode != Activity.RESULT_OK) {
                result.success(null)
                return
            }
            val uri = data?.data
            if (uri == null) {
                result.error("invalid_request", "No file was selected.", null)
                return
            }
            try {
                val target = File(cacheDir, "import-${System.currentTimeMillis()}.pwb")
                contentResolver.openInputStream(uri).use { input ->
                    if (input == null) {
                        throw IllegalStateException("Unable to open selected file.")
                    }
                    target.outputStream().use { output -> input.copyTo(output) }
                }
                result.success(target.absolutePath)
            } catch (error: Exception) {
                result.error("read_failed", error.message, null)
            }
            return
        }

        if (requestCode == createDocumentRequest) {
            val result = pendingSaveResult
            val bytes = pendingSaveBytes
            pendingSaveResult = null
            pendingSaveBytes = null
            if (result == null) return
            if (resultCode != Activity.RESULT_OK) {
                result.success(false)
                return
            }
            val uri = data?.data
            if (uri == null || bytes == null) {
                result.error("invalid_request", "No destination was selected.", null)
                return
            }
            try {
                contentResolver.openOutputStream(uri).use { output ->
                    if (output == null) {
                        throw IllegalStateException("Unable to open destination.")
                    }
                    output.write(bytes)
                    output.flush()
                }
                result.success(true)
            } catch (error: Exception) {
                result.error("write_failed", error.message, null)
            }
        }
    }

    private fun keyStore(): KeyStore {
        return KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    }

    private fun webdavSecretKey(): SecretKey {
        val store = keyStore()
        val existing = store.getKey(webdavSecretAlias, null) as? SecretKey
        if (existing != null) return existing
        val generator = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES,
            "AndroidKeyStore",
        )
        val spec = KeyGenParameterSpec.Builder(
            webdavSecretAlias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setRandomizedEncryptionRequired(true)
            .build()
        generator.init(spec)
        return generator.generateKey()
    }

    private fun protectSecret(value: String?, result: MethodChannel.Result) {
        if (value == null) {
            result.error("invalid_request", "Missing secret value.", null)
            return
        }
        try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, webdavSecretKey())
            val encrypted = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
            val token = "v1:" +
                Base64.encodeToString(cipher.iv, Base64.NO_WRAP) + ":" +
                Base64.encodeToString(encrypted, Base64.NO_WRAP)
            result.success(token)
        } catch (error: Exception) {
            result.error("secret_protect_failed", error.message, null)
        }
    }

    private fun unprotectSecret(protected: String?, result: MethodChannel.Result) {
        if (protected == null) {
            result.error("invalid_request", "Missing protected secret.", null)
            return
        }
        try {
            val parts = protected.split(":", limit = 3)
            if (parts.size != 3 || parts[0] != "v1") {
                throw IllegalArgumentException("Unsupported credential format.")
            }
            val iv = Base64.decode(parts[1], Base64.NO_WRAP)
            val encrypted = Base64.decode(parts[2], Base64.NO_WRAP)
            val key = keyStore().getKey(webdavSecretAlias, null) as? SecretKey
                ?: throw IllegalStateException("Credential key is missing.")
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, iv))
            val plaintext = cipher.doFinal(encrypted)
            result.success(String(plaintext, Charsets.UTF_8))
        } catch (error: Exception) {
            result.error("secret_unprotect_failed", error.message, null)
        }
    }

    private fun deleteBiometricKey(alias: String) {
        val store = keyStore()
        if (store.containsAlias(alias)) {
            store.deleteEntry(alias)
        }
    }

    private fun createBiometricKey(alias: String) {
        deleteBiometricKey(alias)
        val generator = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES,
            "AndroidKeyStore",
        )
        val builder = KeyGenParameterSpec.Builder(
            alias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setUserAuthenticationRequired(true)
            .setInvalidatedByBiometricEnrollment(true)
            .setRandomizedEncryptionRequired(true)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            builder.setUserAuthenticationParameters(
                0,
                KeyProperties.AUTH_BIOMETRIC_STRONG,
            )
        } else {
            builder.setUserAuthenticationValidityDurationSeconds(-1)
        }
        builder.setUnlockedDeviceRequired(true)
        generator.init(builder.build())
        generator.generateKey()
    }

    private fun isBiometricAvailable(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return false
        if (!packageManager.hasSystemFeature("android.hardware.fingerprint")) {
            return false
        }
        val manager = getSystemService(BiometricManager::class.java) ?: return false
        val result = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            manager.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG)
        } else {
            manager.canAuthenticate()
        }
        return result == BiometricManager.BIOMETRIC_SUCCESS
    }

    private fun enrollBiometric(
        alias: String?,
        deviceKey: ByteArray?,
        result: MethodChannel.Result,
    ) {
        if (alias == null || deviceKey == null || deviceKey.size != 32) {
            result.error("invalid_request", "Missing biometric key material.", null)
            return
        }
        if (!isBiometricAvailable()) {
            result.error("biometric_unavailable", "Fingerprint authentication is unavailable.", null)
            return
        }
        if (pendingBiometricResult != null) {
            result.error("busy", "Biometric authentication is already in progress.", null)
            return
        }
        try {
            createBiometricKey(alias)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            val key = keyStore().getKey(alias, null) as? SecretKey
                ?: throw IllegalStateException("Biometric key is missing.")
            cipher.init(Cipher.ENCRYPT_MODE, key)
            startBiometricPrompt(
                alias = alias,
                cipher = cipher,
                input = deviceKey,
                encrypt = true,
                title = "启用指纹解锁",
                result = result,
            )
        } catch (error: KeyPermanentlyInvalidatedException) {
            result.error("key_invalidated", "The biometric key was invalidated.", null)
        } catch (error: Exception) {
            result.error("biometric_enroll_failed", error.message, null)
        }
    }

    private fun unlockBiometric(
        alias: String?,
        iv: String?,
        ciphertext: String?,
        result: MethodChannel.Result,
    ) {
        if (alias == null || iv == null || ciphertext == null) {
            result.error("invalid_request", "Missing biometric envelope.", null)
            return
        }
        if (!isBiometricAvailable()) {
            result.error("biometric_unavailable", "Fingerprint authentication is unavailable.", null)
            return
        }
        if (pendingBiometricResult != null) {
            result.error("busy", "Biometric authentication is already in progress.", null)
            return
        }
        try {
            val key = keyStore().getKey(alias, null) as? SecretKey
                ?: throw IllegalStateException("Biometric key is missing.")
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            val ivBytes = Base64.decode(iv, Base64.NO_WRAP)
            val encrypted = Base64.decode(ciphertext, Base64.NO_WRAP)
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, ivBytes))
            startBiometricPrompt(
                alias = alias,
                cipher = cipher,
                input = encrypted,
                encrypt = false,
                title = "指纹解锁",
                result = result,
            )
        } catch (error: KeyPermanentlyInvalidatedException) {
            result.error("key_invalidated", "The biometric key was invalidated.", null)
        } catch (error: Exception) {
            result.error("biometric_unlock_failed", error.message, null)
        }
    }

    private fun startBiometricPrompt(
        alias: String,
        cipher: Cipher,
        input: ByteArray,
        encrypt: Boolean,
        title: String,
        result: MethodChannel.Result,
    ) {
        pendingBiometricResult = result
        pendingBiometricCipher = cipher
        pendingBiometricInput = input
        pendingBiometricAlias = alias
        pendingBiometricEncrypt = encrypt

        val builder = BiometricPrompt.Builder(this)
            .setTitle(title)
        builder.setNegativeButton("使用主密码", mainExecutor) { _, _ ->
            val callbackResult = pendingBiometricResult
            val aliasToDelete = pendingBiometricAlias
            val wasEnrollment = pendingBiometricEncrypt
            pendingBiometricResult = null
            pendingBiometricCipher = null
            pendingBiometricInput = null
            pendingBiometricAlias = null
            if (wasEnrollment && aliasToDelete != null) {
                try {
                    deleteBiometricKey(aliasToDelete)
                } catch (_: Exception) {
                }
            }
            callbackResult?.error("cancelled", "用户取消了指纹验证。", null)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            builder.setAllowedAuthenticators(
                BiometricManager.Authenticators.BIOMETRIC_STRONG,
            )
        }
        val prompt = builder.build()
        val crypto = BiometricPrompt.CryptoObject(cipher)
        prompt.authenticate(
            crypto,
            CancellationSignal(),
            mainExecutor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(
                    authenticationResult: BiometricPrompt.AuthenticationResult,
                ) {
                    val callbackResult = pendingBiometricResult
                    val callbackCipher = authenticationResult.cryptoObject?.cipher
                        ?: pendingBiometricCipher
                    val callbackInput = pendingBiometricInput
                    val shouldEncrypt = pendingBiometricEncrypt
                    pendingBiometricResult = null
                    pendingBiometricCipher = null
                    pendingBiometricInput = null
                    pendingBiometricAlias = null
                    if (callbackResult == null || callbackCipher == null || callbackInput == null) {
                        callbackResult?.error("biometric_failed", "Biometric result was incomplete.", null)
                        return
                    }
                    try {
                        if (shouldEncrypt) {
                            val encrypted = callbackCipher.doFinal(callbackInput)
                            callbackResult.success(
                                mapOf(
                                    "iv" to Base64.encodeToString(
                                        callbackCipher.iv,
                                        Base64.NO_WRAP,
                                    ),
                                    "ciphertext" to Base64.encodeToString(
                                        encrypted,
                                        Base64.NO_WRAP,
                                    ),
                                ),
                            )
                        } else {
                            val decrypted = callbackCipher.doFinal(callbackInput)
                            callbackResult.success(decrypted)
                        }
                    } catch (error: Exception) {
                        callbackResult.error("biometric_crypto_failed", error.message, null)
                    }
                }

                override fun onAuthenticationError(
                    errorCode: Int,
                    errString: CharSequence,
                ) {
                    val callbackResult = pendingBiometricResult
                    val aliasToDelete = pendingBiometricAlias
                    val wasEnrollment = pendingBiometricEncrypt
                    pendingBiometricResult = null
                    pendingBiometricCipher = null
                    pendingBiometricInput = null
                    pendingBiometricAlias = null
                    if (wasEnrollment && aliasToDelete != null) {
                        try {
                            deleteBiometricKey(aliasToDelete)
                        } catch (_: Exception) {
                        }
                    }
                    val code = when (errorCode) {
                        BiometricPrompt.BIOMETRIC_ERROR_CANCELED,
                        BiometricPrompt.BIOMETRIC_ERROR_USER_CANCELED,
                        -> "cancelled"
                        BiometricPrompt.BIOMETRIC_ERROR_LOCKOUT -> "locked_out"
                        BiometricPrompt.BIOMETRIC_ERROR_LOCKOUT_PERMANENT -> "locked_out_permanent"
                        else -> "biometric_error"
                    }
                    callbackResult?.error(code, errString.toString(), null)
                }

                override fun onAuthenticationFailed() {
                    // The platform keeps the prompt open after a failed attempt.
                }
            },
        )
    }
}
