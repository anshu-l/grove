package app.grove.data

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.security.GeneralSecurityException
import java.security.KeyStore
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Keeps the pairing secret unreadable in the database file. */
interface Vault {
    fun close(text: String): String

    /** Null when the key is gone, for example after the phone was reset. */
    fun open(sealed: String): String?
}

/** With a key that never leaves this phone's secure hardware. */
class KeystoreVault : Vault {
    private val store by lazy { KeyStore.getInstance(STORE).apply { load(null) } }

    private fun key(): SecretKey = store.getKey(ALIAS, null) as SecretKey? ?: KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE).run {
        init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        generateKey()
    }

    override fun close(text: String): String {
        val c = Cipher.getInstance(AES).apply { init(Cipher.ENCRYPT_MODE, key()) }
        return Base64.getEncoder().encodeToString(c.iv + c.doFinal(text.toByteArray()))
    }

    override fun open(sealed: String): String? = try {
        val b = Base64.getDecoder().decode(sealed)
        val c = Cipher.getInstance(AES).apply { init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, b, 0, IV)) }
        c.doFinal(b, IV, b.size - IV).decodeToString()
    } catch (_: GeneralSecurityException) {
        null
    } catch (_: IllegalArgumentException) {
        null
    }

    private companion object {
        const val STORE = "AndroidKeyStore"
        const val ALIAS = "grove"
        const val AES = "AES/GCM/NoPadding"
        const val IV = 12
    }
}
