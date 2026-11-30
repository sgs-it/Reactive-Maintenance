package com.rmcs.rmcs

import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import android.util.Base64
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricManager.Authenticators.BIOMETRIC_STRONG
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal class BiometricSession(private val activity: FragmentActivity) {
    private val keyAlias = "rmcs_biometric_session"
    private val file = AtomicFile(File(activity.noBackupFilesDir, "rmcs_biometric_session"))
    private var authenticating = false

    private fun keyStore() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    private fun available() = BiometricManager.from(activity).canAuthenticate(BIOMETRIC_STRONG) ==
        BiometricManager.BIOMETRIC_SUCCESS

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "status" -> {
                    val supported = available()
                    result.success(mapOf("available" to supported, "saved" to (supported && file.baseFile.exists())))
                }
                "save" -> save(requireNotNull(call.argument<String>("origin")),
                    requireNotNull(call.argument<String>("token")), result)
                "unlock" -> unlock(requireNotNull(call.argument<String>("origin")), result)
                "clear" -> {
                    clear()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (_: Exception) {
            result.error("BIOMETRIC_UNAVAILABLE", "Use your RMCS password to sign in.", null)
        }
    }

    private fun clear() {
        file.delete()
        keyStore().deleteEntry(keyAlias)
    }

    @Suppress("DEPRECATION")
    private fun newKey(): SecretKey {
        val spec = KeyGenParameterSpec.Builder(keyAlias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setUserAuthenticationRequired(true)
            .setInvalidatedByBiometricEnrollment(true)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            spec.setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
        } else {
            spec.setUserAuthenticationValidityDurationSeconds(-1)
        }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(spec.build())
            generateKey()
        }
    }

    private fun save(origin: String, token: String, result: MethodChannel.Result) {
        if (authenticating || !available()) {
            result.success(null)
            return
        }
        clear()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, newKey()) }
        authenticate("Enable biometric sign-in", cipher, result) { authorized ->
            authorized.updateAAD(origin.toByteArray(Charsets.UTF_8))
            val record = JSONObject()
                .put("iv", Base64.encodeToString(authorized.iv, Base64.NO_WRAP))
                .put("token", Base64.encodeToString(authorized.doFinal(token.toByteArray(Charsets.UTF_8)), Base64.NO_WRAP))
            val output = file.startWrite()
            try {
                output.write(record.toString().toByteArray(Charsets.UTF_8))
                file.finishWrite(output)
            } catch (failure: Exception) {
                file.failWrite(output)
                throw failure
            }
            true
        }
    }

    private fun unlock(origin: String, result: MethodChannel.Result) {
        if (authenticating || !available() || !file.baseFile.exists()) {
            result.success(null)
            return
        }
        val (cipher, encrypted) = try {
            val record = JSONObject(file.readFully().toString(Charsets.UTF_8))
            val iv = Base64.decode(record.getString("iv"), Base64.NO_WRAP)
            val key = keyStore().getKey(keyAlias, null) as SecretKey
            val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply {
                init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, iv))
            }
            cipher to Base64.decode(record.getString("token"), Base64.NO_WRAP)
        } catch (failure: Exception) {
            runCatching { clear() }
            throw failure
        }
        authenticate("Sign in to RMCS", cipher, result) { authorized ->
            authorized.updateAAD(origin.toByteArray(Charsets.UTF_8))
            authorized.doFinal(encrypted).toString(Charsets.UTF_8)
        }
    }

    private fun authenticate(
        title: String,
        cipher: Cipher,
        result: MethodChannel.Result,
        onSuccess: (Cipher) -> Any
    ) {
        val callback = object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(authentication: BiometricPrompt.AuthenticationResult) {
                authenticating = false
                try {
                    result.success(onSuccess(requireNotNull(authentication.cryptoObject?.cipher)))
                } catch (_: Exception) {
                    runCatching { clear() }
                    result.error("BIOMETRIC_UNAVAILABLE", "Use your RMCS password to sign in.", null)
                }
            }

            override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                authenticating = false
                when (errorCode) {
                    BiometricPrompt.ERROR_NEGATIVE_BUTTON,
                    BiometricPrompt.ERROR_USER_CANCELED,
                    BiometricPrompt.ERROR_CANCELED -> result.success(null)
                    else -> result.error("BIOMETRIC_UNAVAILABLE", "Use your RMCS password to sign in.", null)
                }
            }
        }
        val prompt = BiometricPrompt(activity, ContextCompat.getMainExecutor(activity), callback)
        val info = BiometricPrompt.PromptInfo.Builder()
            .setTitle(title)
            .setAllowedAuthenticators(BIOMETRIC_STRONG)
            .setNegativeButtonText("Cancel")
            .build()
        authenticating = true
        try {
            prompt.authenticate(info, BiometricPrompt.CryptoObject(cipher))
        } catch (failure: Exception) {
            authenticating = false
            throw failure
        }
    }
}
