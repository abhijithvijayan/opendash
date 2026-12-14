package `in`.abhijithvijayan.opendash

import java.io.ByteArrayOutputStream
import java.net.InetAddress
import java.util.concurrent.TimeUnit
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/// `diagnostics_server`'s ExecuteADBCommand for the cellular firewall, which
/// must run at boot without the Flutter engine (Dart's `RecoveryService` is
/// the client everywhere else). Same address as Dart's, 127.0.0.1:50005;
/// cleartext is allowed for "localhost" only (network_security_config.xml)
/// and "localhost" resolves to loopback only.
internal object CellFirewallRpc {
    /// The server answered UNIMPLEMENTED: it runs no commands.
    class Absent : Exception("ExecuteADBCommand absent")

    private val client = OkHttpClient.Builder()
        .protocols(listOf(Protocol.H2_PRIOR_KNOWLEDGE))
        .proxy(java.net.Proxy.NO_PROXY)
        .dns(object : okhttp3.Dns {
            override fun lookup(hostname: String): List<InetAddress> {
                require(hostname == "localhost")
                return listOf(InetAddress.getByAddress("localhost", byteArrayOf(127, 0, 0, 1)))
            }
        })
        .connectTimeout(3, TimeUnit.SECONDS)
        .callTimeout(20, TimeUnit.SECONDS)
        .build()

    fun execute(command: String): String {
        val text = command.toByteArray(Charsets.UTF_8)
        val proto = ByteArrayOutputStream().apply {
            write(10)
            var size = text.size
            while (size >= 128) { write((size and 127) or 128); size = size ushr 7 }
            write(size)
            write(text)
        }.toByteArray()
        val frame = ByteArrayOutputStream().apply {
            write(0)
            for (shift in listOf(24, 16, 8, 0)) write((proto.size ushr shift) and 255)
            write(proto)
        }.toByteArray()
        val request = Request.Builder()
            .url("http://localhost:50005/wifican.WifiCanRpc/ExecuteADBCommand")
            .header("te", "trailers")
            .header("grpc-timeout", "18S")
            .post(frame.toRequestBody("application/grpc".toMediaType()))
            .build()
        client.newCall(request).execute().use { response ->
            check(response.isSuccessful) { "Diagnostic HTTP ${response.code}" }
            // A method the server lacks comes back trailers-only: the status
            // in the headers and no message.
            response.header("grpc-status")?.let { status(it); error("Diagnostic reply without a message") }
            val source = checkNotNull(response.body).source()
            if (source.exhausted()) {
                status(response.trailers()["grpc-status"])
                error("Diagnostic reply without a message")
            }
            val compressed = source.readByte().toInt()
            val length = source.readInt()
            check(compressed == 0 && length in 0..65536) { "Invalid diagnostic response" }
            val bytes = source.readByteArray(length.toLong())
            // Drain boundedly to reach trailers; exactly one unary message.
            check(source.exhausted()) { "Unexpected diagnostic messages" }
            status(response.trailers()["grpc-status"])
            return CellFirewallWire.decode(bytes)
        }
    }

    private fun status(code: String?) {
        if (code == "12") throw Absent()
        check(code == "0") { "Diagnostic gRPC ${code ?: "missing status"}" }
    }
}
