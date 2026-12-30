package com.elashvili.baruch

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Keys and sign-ins, encrypted with a key that never leaves the phone's secure hardware. */
class Secrets(context: Context) {
    private val saved = context.getSharedPreferences("secrets", Context.MODE_PRIVATE)

    /** Null if there is none, or it can't be read, now or any more. */
    operator fun get(name: String): String? = runCatching { read(name) }.getOrNull()

    /** Null only if there is none, or it is lost for good. Throws if it is there and just can't be read now, so that nobody replaces it. */
    fun read(name: String): String? {
        val bytes = Base64.decode(saved.getString(name, null) ?: return null, Base64.NO_WRAP)
        return unlessLost {
            val key = existingKey() ?: return null  // What it encrypted can't be read without it.
            val cipher = Cipher.getInstance(KIND)
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, bytes, 0, 12))
            String(cipher.doFinal(bytes, 12, bytes.size - 12))
        }
    }

    operator fun set(name: String, value: String?) { write(name, value, sync = false) }

    /** Persists synchronously, returning true only if written to disk. */
    fun setSync(name: String, value: String?): Boolean = write(name, value, sync = true)

    private fun write(name: String, value: String?, sync: Boolean): Boolean {
        val edit = if (value.isNullOrEmpty()) saved.edit().remove(name) else {
            val cipher = Cipher.getInstance(KIND)
            cipher.init(Cipher.ENCRYPT_MODE, key())
            saved.edit().putString(name, Base64.encodeToString(cipher.iv + cipher.doFinal(value.toByteArray()), Base64.NO_WRAP))
        }
        return if (sync) edit.commit() else { edit.apply(); true }
    }

    private fun existingKey() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.getKey(ALIAS, null) as? SecretKey

    private fun key(): SecretKey {
        existingKey()?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setKeySize(256).build())
        }.generateKey()
    }

    internal companion object {
        private const val KIND = "AES/GCM/NoPadding"; private const val ALIAS = "baruch-secrets"

        /** Null if it was encrypted with another key. Every other error may pass. */
        inline fun <T> unlessLost(read: () -> T): T? = try { read() } catch (e: AEADBadTagException) { null }
    }
}
