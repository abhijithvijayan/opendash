package `in`.abhijithvijayan.opendash

import java.net.InetAddress
import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import javax.net.ssl.SSLContext
import javax.net.ssl.X509TrustManager
import okhttp3.Dns
import okhttp3.OkHttpClient

/// An update source the signed catalogue (or `UPDATE_IP_SOURCE`) pins to
/// one certificate: `{"url": "https://<ip>/gh", "certSha256": "<hex>"}`.
object PinnedSource {
    private val ipv4 = Regex("^\\d{1,3}(\\.\\d{1,3}){3}$")
    fun isAddress(host: String) = host.contains(':') || ipv4.matches(host)

    /// [client] for that source alone: TLS trusts only a server whose own
    /// certificate has [certSha256] (DER), self-signed or not, with no CA and
    /// no host name check, so the source may be an address, which is then
    /// used as it is rather than looked up. Any other certificate fails the
    /// handshake. Used for that source's requests and downloads only.
    fun client(client: OkHttpClient, certSha256: String): OkHttpClient {
        val trust = PinnedTrust(certSha256)
        val tls = SSLContext.getInstance("TLS").apply { init(null, arrayOf(trust), null) }
        val names = client.dns
        return client.newBuilder()
            // GitHub's retry by address (DirectTls) has nothing to do here.
            .apply { interceptors().removeAll { it is DirectTls } }
            .sslSocketFactory(tls.socketFactory, trust)
            .hostnameVerifier { _, _ -> true }
            .dns(object : Dns {
                override fun lookup(hostname: String): List<InetAddress> =
                    if (isAddress(hostname)) InetAddress.getAllByName(hostname).toList() else names.lookup(hostname)
            })
            .build()
    }
}

/// Trusts exactly one server certificate, by the SHA-256 of its DER bytes.
class PinnedTrust(certSha256: String) : X509TrustManager {
    private val pin = certSha256.lowercase().replace(":", "")

    override fun checkClientTrusted(chain: Array<X509Certificate>, authType: String) =
        throw CertificateException("no client certificates")

    override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) {
        val leaf = chain.firstOrNull() ?: throw CertificateException("no certificate")
        val sum = MessageDigest.getInstance("SHA-256").digest(leaf.encoded).joinToString("") { "%02x".format(it) }
        if (!MessageDigest.isEqual(sum.toByteArray(), pin.toByteArray())) throw CertificateException("not the pinned certificate")
    }

    override fun getAcceptedIssuers(): Array<X509Certificate> = arrayOf()
}
