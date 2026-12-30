package com.elashvili.baruch

import android.content.Context
import android.os.Build
import android.util.Base64
import io.github.muntashirakon.adb.AbsAdbConnectionManager
import org.bouncycastle.asn1.x500.X500Name
import org.bouncycastle.cert.jcajce.JcaX509v3CertificateBuilder
import org.bouncycastle.operator.jcajce.JcaContentSignerBuilder
import java.io.File
import java.math.BigInteger
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.PrivateKey
import java.security.cert.Certificate
import java.security.cert.CertificateFactory
import java.security.interfaces.RSAPrivateCrtKey
import java.security.spec.PKCS8EncodedKeySpec
import java.security.spec.RSAPublicKeySpec
import java.util.Date
import java.util.concurrent.TimeUnit

/** Baruch's own adb key, in the app's private storage. In Settings it is listed under Wireless debugging as "Baruch", where it can be removed. */
class AdbKey(context: Context) : AbsAdbConnectionManager() {
    private val key: PrivateKey
    private val certificate: Certificate

    init {
        api = Build.VERSION.SDK_INT
        setTimeout(10, TimeUnit.SECONDS)
        val secrets = Secrets(context)
        // It used to be in a file of its own, unencrypted.
        val file = File(context.filesDir, "adb.key")
        // If it can't be read just now, this throws and is tried again the next time: with a new key the phone would have to be paired again.
        var made = secrets.read(KEY_NAME)?.let { AdbIdentity.key(Base64.decode(it, Base64.NO_WRAP)) }
        if (made != null) file.delete()
        else {
            // One cut short was never paired with.
            made = file.takeIf(File::exists)?.let { runCatching { AdbIdentity.key(it.readBytes()) }.getOrNull() }
            val isNew = made == null
            made = made ?: AdbIdentity.newKey()
            if (secrets.setSync(KEY_NAME, Base64.encodeToString(made.encoded, Base64.NO_WRAP))) file.delete()
            else check(!isNew) { "Could not save adb key." }
        }
        key = made
        certificate = AdbIdentity.certificate(made)
        File(context.filesDir, "adb.cert").delete()  // From before it was made anew each time.
    }

    override fun getPrivateKey() = key
    override fun getCertificate() = certificate
    override fun getDeviceName() = "Baruch"

    private companion object { const val KEY_NAME = "adb-key" }
}

/** Makes what adb knows Baruch by. */
internal object AdbIdentity {
    fun newKey(): RSAPrivateCrtKey = KeyPairGenerator.getInstance("RSA").apply { initialize(2048) }.generateKeyPair().private as RSAPrivateCrtKey

    fun key(bytes: ByteArray) = KeyFactory.getInstance("RSA").generatePrivate(PKCS8EncodedKeySpec(bytes)) as RSAPrivateCrtKey

    /** The phone goes by the public key in it, which the private one has too. So it isn't saved, and can't be missing or damaged. */
    fun certificate(key: RSAPrivateCrtKey): Certificate {
        val name = X500Name("CN=Baruch")
        val public = KeyFactory.getInstance("RSA").generatePublic(RSAPublicKeySpec(key.modulus, key.publicExponent))
        val made = JcaX509v3CertificateBuilder(name, BigInteger.ONE, Date(0), Date(4_102_444_800_000), name, public)
            .build(JcaContentSignerBuilder("SHA256withRSA").build(key))
        return made.encoded.inputStream().use { CertificateFactory.getInstance("X.509").generateCertificate(it) }
    }
}
