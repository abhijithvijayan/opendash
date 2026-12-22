package `in`.abhijithvijayan.opendash

import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.security.cert.CertificateException
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate

/// An update source the catalogue pins trusts its one certificate and
/// nothing else, self-signed and for an address as it is.
class PinnedTrustTest {
    private fun cert(pem: String) =
        CertificateFactory.getInstance("X.509").generateCertificate(pem.trimIndent().byteInputStream()) as X509Certificate

    // Two throwaway self-signed certificates for CN=203.0.113.5.
    private val a = cert(
        """
        -----BEGIN CERTIFICATE-----
        MIIBXzCCAQagAwIBAgIUIniYuffGrgCa0V6d+v7fI0C3nf0wCgYIKoZIzj0EAwIw
        FjEUMBIGA1UEAwwLMjAzLjAuMTEzLjUwHhcNMjYxMjA3MTAxNzM5WhcNMzYxMjA0
        MTAxNzM5WjAWMRQwEgYDVQQDDAsyMDMuMC4xMTMuNTBZMBMGByqGSM49AgEGCCqG
        SM49AwEHA0IABPaIh9KrYqgkCVC8ODoHDR5IFnks7WfFcpW1svfhyTW8uzI6r+Pj
        bQxa3ba5N/PR8tNprTGrdNsFBvda5qvBuymjMjAwMB0GA1UdDgQWBBSNJ51gElWJ
        ltSbCp2RkRHyAd/zzjAPBgNVHRMBAf8EBTADAQH/MAoGCCqGSM49BAMCA0cAMEQC
        IAmzvV9tfQm61gNhD+kVA2qyipVQA+oWAAgBfPrgoYf+AiBU2lrvDDOlTKyzDRyw
        WRayxQzrUW1XuHd80Am0BcYbRw==
        -----END CERTIFICATE-----
        """,
    )
    private val b = cert(
        """
        -----BEGIN CERTIFICATE-----
        MIIBYTCCAQagAwIBAgIUI3E2haZFve5M2BHPPLFvSIHSGQkwCgYIKoZIzj0EAwIw
        FjEUMBIGA1UEAwwLMjAzLjAuMTEzLjUwHhcNMjYxMjA3MTAxNzM5WhcNMzYxMjA0
        MTAxNzM5WjAWMRQwEgYDVQQDDAsyMDMuMC4xMTMuNTBZMBMGByqGSM49AgEGCCqG
        SM49AwEHA0IABBr9niPUeVNuGW+9jLFuEx4eDqUZXTFgBADbps0rqs9zAqjnts1N
        5P9y0mumJHCT+4zSAzmvJw8UXUW+bhmhx7+jMjAwMB0GA1UdDgQWBBTC3OoV44LL
        NSN9f8D+J30VuFc6eDAPBgNVHRMBAf8EBTADAQH/MAoGCCqGSM49BAMCA0kAMEYC
        IQDCJ5Uodiot/qO4PcOrBnRFY2ikvR9rW3p+/GcOHI6wRAIhANqoGkkUhBHzyaO3
        JhoekkNyCbbZTXqZFeOMLx5re0oJ
        -----END CERTIFICATE-----
        """,
    )
    private val aSha = "b13af5a684556bd10f1069b259d24d14a9ee046747f6e6c2f03520cdff4d25a9"

    @Test
    fun trustsThePinnedCertificate() {
        PinnedTrust(aSha).checkServerTrusted(arrayOf(a), "ECDHE_ECDSA")
        PinnedTrust(aSha.uppercase()).checkServerTrusted(arrayOf(a), "ECDHE_ECDSA")
    }

    @Test
    fun refusesACertificateWithAnotherHash() {
        assertThrows(CertificateException::class.java) { PinnedTrust(aSha).checkServerTrusted(arrayOf(b), "ECDHE_ECDSA") }
        // Not as an issuer further up the chain either: only the server's own counts.
        assertThrows(CertificateException::class.java) { PinnedTrust(aSha).checkServerTrusted(arrayOf(b, a), "ECDHE_ECDSA") }
        assertThrows(CertificateException::class.java) { PinnedTrust(aSha).checkServerTrusted(arrayOf(), "ECDHE_ECDSA") }
    }

    @Test
    fun addressesAreNotLookedUp() {
        assertTrue(PinnedSource.isAddress("203.0.113.5"))
        assertTrue(PinnedSource.isAddress("2001:db8::5"))
        assertFalse(PinnedSource.isAddress("api.github.com"))
    }
}
