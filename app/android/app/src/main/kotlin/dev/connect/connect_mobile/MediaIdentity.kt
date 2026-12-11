package dev.connect.connect_mobile

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.math.BigInteger
import java.net.Socket
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.MessageDigest
import java.security.Principal
import java.security.PrivateKey
import java.security.SecureRandom
import java.security.cert.X509Certificate
import java.security.spec.ECGenParameterSpec
import java.util.Date
import javax.net.ssl.SSLEngine
import javax.net.ssl.X509ExtendedKeyManager
import javax.security.auth.x500.X500Principal

internal fun scopeHash(value: String): String = MessageDigest.getInstance("SHA-256")
    .digest(value.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it.toInt() and 255) }

internal class MediaIdentity(origin: String, accountId: String) {
    private val alias = "connect-e2ee-${scopeHash("$origin\n$accountId")}"
    private val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    val keys: X509ExtendedKeyManager

    init {
        require(origin.length in 1..2048 && Regex("[0-9a-fA-F-]{36}").matches(accountId))
        if (!store.containsAlias(alias)) {
            val generator = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore")
            generator.initialize(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY)
                .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                // Conscrypt hashes the TLS transcript itself and asks Keystore
                // for NONEwithECDSA on that digest. SHA256 also permits the
                // standard self-signed certificate. No raw key export is needed.
                .setDigests(KeyProperties.DIGEST_SHA256, KeyProperties.DIGEST_NONE)
                .setCertificateSubject(X500Principal("CN=Connect Voice"))
                .setCertificateSerialNumber(BigInteger(128, SecureRandom()).setBit(127))
                .setCertificateNotBefore(Date(System.currentTimeMillis() - 86400000L))
                .setCertificateNotAfter(Date(System.currentTimeMillis() + 20L * 365 * 86400000))
                .setUserAuthenticationRequired(false).build())
            generator.generateKeyPair()
        }
        val certificate = store.getCertificate(alias) as X509Certificate
        keys = object : X509ExtendedKeyManager() {
            override fun getPrivateKey(value: String?): PrivateKey? = if (value == alias) store.getKey(alias, null) as PrivateKey else null
            override fun getCertificateChain(value: String?): Array<X509Certificate>? = if (value == alias) arrayOf(certificate) else null
            override fun getClientAliases(type: String?, issuers: Array<out Principal>?): Array<String>? = if (type == "EC") arrayOf(alias) else null
            override fun getServerAliases(type: String?, issuers: Array<out Principal>?): Array<String>? = getClientAliases(type, issuers)
            override fun chooseClientAlias(types: Array<out String>?, issuers: Array<out Principal>?, socket: Socket?): String? = if (types?.contains("EC") == true) alias else null
            override fun chooseServerAlias(type: String?, issuers: Array<out Principal>?, socket: Socket?): String? = if (type == "EC") alias else null
            override fun chooseEngineClientAlias(types: Array<out String>?, issuers: Array<out Principal>?, engine: SSLEngine?): String? = chooseClientAlias(types, issuers, null)
            override fun chooseEngineServerAlias(type: String?, issuers: Array<out Principal>?, engine: SSLEngine?): String? = chooseServerAlias(type, issuers, null)
        }
    }
}
