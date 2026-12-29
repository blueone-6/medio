package com.example.media_client

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Base64
import android.util.Log
import java.security.KeyStore
import java.security.UnrecoverableKeyException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Hardware-backed Android KeyStore (AES-256-GCM) credential store isolated in
 * its own private SharedPreferences file (`medio_secure_store`).
 *
 * Uses only built-in Android SDK APIs (API 23+) with zero external dependencies
 * or biometric prompts, so it works identically on Android phones and TVs.
 */
class AndroidSecureStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences(
        PREFS_NAME,
        Context.MODE_PRIVATE,
    )

    @Synchronized
    fun read(key: String): String? {
        val encoded = prefs.getString(key, null) ?: return null
        return try {
            val raw = Base64.decode(encoded, Base64.NO_WRAP)
            if (raw.size < 2) {
                prefs.edit().remove(key).apply()
                return null
            }
            val ivLen = raw[0].toInt() and 0xFF
            if (ivLen <= 0 || 1 + ivLen >= raw.size) {
                prefs.edit().remove(key).apply()
                return null
            }
            val iv = raw.copyOfRange(1, 1 + ivLen)
            val ciphertext = raw.copyOfRange(1 + ivLen, raw.size)
            val secretKey = getOrCreateSecretKey()
            // Try AAD-bound decryption first; transparently migrate legacy entries without AAD.
            try {
                val cipher = Cipher.getInstance(TRANSFORMATION)
                cipher.init(Cipher.DECRYPT_MODE, secretKey, GCMParameterSpec(GCM_TAG_BITS, iv))
                cipher.updateAAD(key.toByteArray(Charsets.UTF_8))
                String(cipher.doFinal(ciphertext), Charsets.UTF_8)
            } catch (_: Exception) {
                val legacyCipher = Cipher.getInstance(TRANSFORMATION)
                legacyCipher.init(Cipher.DECRYPT_MODE, secretKey, GCMParameterSpec(GCM_TAG_BITS, iv))
                val plain = String(legacyCipher.doFinal(ciphertext), Charsets.UTF_8)
                try {
                    write(key, plain)
                } catch (_: Exception) {
                }
                plain
            }
        } catch (e: Exception) {
            // Key invalidated (e.g. cloud backup restore) or corrupt entry:
            // drop the undecryptable value so startup never crashes.
            Log.w(TAG, "Failed to decrypt key=$key (${e.javaClass.simpleName}); removing entry")
            prefs.edit().remove(key).commit()
            null
        }
    }

    @Synchronized
    fun write(key: String, value: String) {
        val plaintext = value.toByteArray(Charsets.UTF_8)
        val cipher = Cipher.getInstance(TRANSFORMATION)
        try {
            cipher.init(Cipher.ENCRYPT_MODE, getOrCreateSecretKey())
        } catch (e: KeyPermanentlyInvalidatedException) {
            Log.w(TAG, "KeyStore key permanently invalidated; regenerating")
            resetKeyStoreKey()
            cipher.init(Cipher.ENCRYPT_MODE, getOrCreateSecretKey())
        } catch (e: UnrecoverableKeyException) {
            Log.w(TAG, "KeyStore key unrecoverable; regenerating")
            resetKeyStoreKey()
            cipher.init(Cipher.ENCRYPT_MODE, getOrCreateSecretKey())
        }
        cipher.updateAAD(key.toByteArray(Charsets.UTF_8))
        val iv = cipher.iv
        val ciphertext = cipher.doFinal(plaintext)
        val payload = ByteArray(1 + iv.size + ciphertext.size)
        payload[0] = iv.size.toByte()
        System.arraycopy(iv, 0, payload, 1, iv.size)
        System.arraycopy(ciphertext, 0, payload, 1 + iv.size, ciphertext.size)
        val encoded = Base64.encodeToString(payload, Base64.NO_WRAP)
        prefs.edit().putString(key, encoded).commit()
    }

    @Synchronized
    fun delete(key: String) {
        prefs.edit().remove(key).commit()
    }

    private fun getOrCreateSecretKey(): SecretKey {
        val ks = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        val existing = ks.getKey(KEY_ALIAS, null) as? SecretKey
        if (existing != null) return existing

        val keyGen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        keyGen.init(spec)
        return keyGen.generateKey()
    }

    private fun resetKeyStoreKey() {
        try {
            val ks = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
            if (ks.containsAlias(KEY_ALIAS)) {
                ks.deleteEntry(KEY_ALIAS)
            }
        } catch (_: Exception) {
        }
        prefs.edit().clear().commit()
    }

    companion object {
        private const val TAG = "AndroidSecureStore"
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
        private const val PREFS_NAME = "medio_secure_store"
        private const val KEY_ALIAS = "com.medio.community.secure_store.aes256gcm"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val GCM_TAG_BITS = 128
    }
}
