package in.abhijithvijayan.opendash;

import org.junit.Test;
import static org.junit.Assert.*;

public class CellFirewallTest {
    @Test public void successfulReplyIsDecoded() {
        assertEquals("ok", CellFirewallWire.decode(new byte[]{8, 1, 18, 2, 111, 107}));
    }
    @Test public void failedOrTruncatedReplyCannotReportProtection() {
        for (byte[] reply : new byte[][]{new byte[0], {8, 2}, {8, 1, 18, 10, 65}, {8, 1, 18, (byte)128}}) {
            boolean rejected = false;
            try { CellFirewallWire.decode(reply); }
            catch (IllegalArgumentException | IllegalStateException expected) { rejected = true; }
            assertTrue("Invalid reply accepted", rejected);
        }
    }
    @Test public void ingressRulesPreserveOutboundReplies() {
        String script = CellFirewallRules.script(true);
        assertTrue(script.contains("--ctstate ESTABLISHED,RELATED -j RETURN"));
        assertTrue(script.contains("-p ipv6-icmp -j RETURN"));
        assertTrue(script.contains("-p udp --sport 67 --dport 68 -j RETURN"));
        assertTrue(script.indexOf("--dports 5555,50005 -j DROP") < script.indexOf("--ctstate"));
        assertTrue(script.contains("-i rmnet+"));
        assertTrue(script.contains("-i v4-rmnet+"));
        assertFalse(script.contains("-A OUTPUT"));
        assertFalse(script.contains("-F INPUT"));
        assertFalse(script.contains("-P INPUT"));
    }
    @Test public void disableOnlyRemovesOwnedRules() {
        String script = CellFirewallRules.script(false);
        assertFalse(script.contains("restore"));
        assertFalse(script.contains("-F INPUT"));
        assertTrue(script.contains("-X od_cell_in"));
        assertTrue(script.endsWith("echo OD_CELL_DISABLED\n"));
    }
}
