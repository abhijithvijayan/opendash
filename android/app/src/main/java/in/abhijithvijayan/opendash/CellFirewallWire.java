package in.abhijithvijayan.opendash;

import java.nio.charset.StandardCharsets;

/** Strict decoder for the vendor's Response {status=1, status_msg=2}. */
public final class CellFirewallWire {
    private CellFirewallWire() {}
    public static String decode(byte[] bytes) {
        int[] pos = {0};
        int status = 0;
        String text = "";
        while (pos[0] < bytes.length) {
            int tag = varint(bytes, pos);
            if (tag == 8) {
                status = varint(bytes, pos);
            } else if ((tag & 7) == 2) {
                int n = varint(bytes, pos);
                if (n < 0 || n > bytes.length - pos[0]) throw new IllegalArgumentException("Truncated response");
                if (tag == 18) text = new String(bytes, pos[0], n, StandardCharsets.UTF_8);
                pos[0] += n;
            } else if ((tag & 7) == 0) {
                varint(bytes, pos);
            } else {
                throw new IllegalArgumentException("Unexpected response field");
            }
        }
        if (status != 1) throw new IllegalStateException("Diagnostic command refused");
        return text;
    }
    private static int varint(byte[] b, int[] pos) {
        int n = 0;
        for (int shift = 0; shift <= 28; shift += 7) {
            if (pos[0] >= b.length) throw new IllegalArgumentException("Truncated varint");
            int v = b[pos[0]++] & 255;
            if (shift == 28 && (v & 0xf8) != 0) throw new IllegalArgumentException("Oversized varint");
            n |= (v & 127) << shift;
            if ((v & 128) == 0) return n;
        }
        throw new IllegalArgumentException("Oversized varint");
    }
}
