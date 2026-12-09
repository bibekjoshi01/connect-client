package dev.connect.connect_mobile

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.math.BigInteger
import java.io.File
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

internal class MediaIdentity(context: Context, origin: String, accountId: String, private val peer: String, pinStore: PeerPinStore? = null) : PeerTrust {
    private val scope = scopeHash("$origin\n$accountId")
    private val alias = "connect-e2ee-$scope"
    private val pin = "p.${scopeHash("$scope\n$peer")}" // Public-key pins, not private keys or raw CIDNs.
    private val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    private val pins = pinStore ?: PeerPinStore(File(context.noBackupFilesDir, PeerPinStore.NAME)) {
        store.aliases().asSequence().any { it.startsWith("connect-e2ee-") }
    }
    val certificate: X509Certificate
    val fingerprint: String
    val keys: X509ExtendedKeyManager

    init {
        require(origin.length in 1..2048 && Regex("[0-9a-fA-F-]{36}").matches(accountId))
        require(Regex("[0-9]{10}").matches(peer))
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
        certificate = store.getCertificate(alias) as X509Certificate
        fingerprint = keyFingerprint(certificate)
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

    private fun saved(): String? = pins.get(pin)
    override fun check(fingerprint: String) {
        val previous = saved()?.substringBefore(':')
        if (previous != null && previous != fingerprint) throw PeerKeyChanged(fingerprint)
    }
    override fun remember(fingerprint: String) {
        check(Regex("[0-9a-f]{64}").matches(fingerprint))
        pins.remember(pin, fingerprint)
    }
    override fun verified(fingerprint: String): Boolean = saved() == "$fingerprint:v"

    fun verify(fingerprint: String, replace: Boolean) {
        require(Regex("[0-9a-f]{64}").matches(fingerprint))
        pins.verify(pin, fingerprint, replace)
    }
}
