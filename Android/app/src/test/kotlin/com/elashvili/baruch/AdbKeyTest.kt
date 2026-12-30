package com.elashvili.baruch

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test
import java.security.InvalidKeyException
import java.security.ProviderException
import java.security.Signature
import javax.crypto.AEADBadTagException

class AdbKeyTest {
    /** Without this the phone would no longer know Baruch after an update. */
    @Test fun theCertificateIsForTheSavedKeyAndTheSameEachTime() {
        val key = AdbIdentity.newKey()
        val read = AdbIdentity.key(key.encoded)
        val certificate = AdbIdentity.certificate(read)
        certificate.verify(certificate.publicKey)
        val signature = Signature.getInstance("SHA256withRSA").run { initSign(key); update(1); sign() }
        assertEquals(true, Signature.getInstance("SHA256withRSA").run { initVerify(certificate.publicKey); update(1); verify(signature) })
        assertArrayEquals(certificate.encoded, AdbIdentity.certificate(key).encoded)
    }

    @Test fun onlyWhatIsLostForGoodCountsAsMissing() {
        assertEquals("key", Secrets.unlessLost { "key" })
        assertNull(Secrets.unlessLost { throw AEADBadTagException() })
        // The Keystore is busy or restarting: the key is still there, and must not be replaced.
        assertThrows(ProviderException::class.java) { Secrets.unlessLost { throw ProviderException("Keystore") } }
        assertThrows(InvalidKeyException::class.java) { Secrets.unlessLost { throw InvalidKeyException("Keystore") } }
    }
}
