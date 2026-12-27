package com.elashvili.baruch

import android.content.Context
import android.os.Build
import io.github.muntashirakon.adb.AbsAdbConnectionManager
import org.bouncycastle.asn1.x500.X500Name
import org.bouncycastle.cert.jcajce.JcaX509CertificateConverter
import org.bouncycastle.cert.jcajce.JcaX509v3CertificateBuilder
import org.bouncycastle.operator.jcajce.JcaContentSignerBuilder
import java.io.File
import java.math.BigInteger
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.PrivateKey
import java.security.cert.Certificate
import java.security.cert.CertificateFactory
import java.security.spec.PKCS8EncodedKeySpec
import java.util.Date
import java.util.concurrent.TimeUnit

/** Baruch's own adb key, in the app's private storage. In Settings it is listed under Wireless debugging as "Baruch", where it can be removed. */
class AdbKey(context: Context) : AbsAdbConnectionManager() {
    private val key: PrivateKey
    private val certificate: Certificate

    init {
        api = Build.VERSION.SDK_INT
        setTimeout(10, TimeUnit.SECONDS)
        val keyFile = File(context.filesDir, "adb.key")
        val certificateFile = File(context.filesDir, "adb.cert")
        if (!keyFile.exists() || !certificateFile.exists()) {
            val pair = KeyPairGenerator.getInstance("RSA").apply { initialize(2048) }.generateKeyPair()
            val name = X500Name("CN=Baruch")
            val made = JcaX509v3CertificateBuilder(name, BigInteger.ONE, Date(0), Date(4_102_444_800_000), name, pair.public)
                .build(JcaContentSignerBuilder("SHA256withRSA").build(pair.private))
            certificateFile.writeBytes(JcaX509CertificateConverter().getCertificate(made).encoded)
            keyFile.writeBytes(pair.private.encoded)
        }
        key = KeyFactory.getInstance("RSA").generatePrivate(PKCS8EncodedKeySpec(keyFile.readBytes()))
        certificate = certificateFile.inputStream().use { CertificateFactory.getInstance("X.509").generateCertificate(it) }
    }

    override fun getPrivateKey() = key
    override fun getCertificate() = certificate
    override fun getDeviceName() = "Baruch"
}
