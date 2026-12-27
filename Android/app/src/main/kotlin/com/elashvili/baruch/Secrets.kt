package com.elashvili.baruch

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Keys and sign-ins, encrypted with a key that never leaves the phone's secure hardware. */
class Secrets(context: Context) {
    private val saved = context.getSharedPreferences("secrets", Context.MODE_PRIVATE)

    /** Null if there is none, or it can't be read any more. */
    operator fun get(name: String): String? {
        val bytes = Base64.decode(saved.getString(name, null) ?: return null, Base64.NO_WRAP)
        return runCatching {
            val cipher = Cipher.getInstance(KIND)
            cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, 12))
            String(cipher.doFinal(bytes, 12, bytes.size - 12))
        }.getOrNull()
    }

    operator fun set(name: String, value: String?) {
        if (value.isNullOrEmpty()) { saved.edit().remove(name).apply(); return }
        val cipher = Cipher.getInstance(KIND)
        cipher.init(Cipher.ENCRYPT_MODE, key())
        saved.edit().putString(name, Base64.encodeToString(cipher.iv + cipher.doFinal(value.toByteArray()), Base64.NO_WRAP)).apply()
    }

    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setKeySize(256).build())
        }.generateKey()
    }

    private companion object { const val KIND = "AES/GCM/NoPadding"; const val ALIAS = "baruch-secrets" }
}
