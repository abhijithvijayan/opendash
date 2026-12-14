package in.abhijithvijayan.opendash;

import java.util.Arrays;
import java.util.Collections;
import java.util.List;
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
        assertTrue(script.contains("-i ccmni+"));
        assertTrue(script.contains("-i v4-ccmni+"));
        assertTrue(script.contains("--noflush"));
        assertFalse(script.contains("-A OUTPUT"));
        assertFalse(script.contains("-F INPUT"));
        assertFalse(script.contains("-P INPUT"));
        assertFalse(script.contains("-D INPUT 1"));
    }
    @Test public void disableOnlyRemovesOwnedRules() {
        String script = CellFirewallRules.script(false);
        assertFalse(script.contains("restore"));
        assertFalse(script.contains("-F INPUT"));
        assertFalse(script.contains("-I INPUT"));
        assertTrue(script.contains("-X od_cell_in"));
        assertTrue(script.contains("$6 == \"od_cell_in\""));
        assertTrue(script.endsWith("echo OD_CELL_DISABLED\n"));
    }

    private static List<String> v4(List<String> reported) { return CellFirewallRules.devices(reported).get(0); }
    private static List<String> v6(List<String> reported) { return CellFirewallRules.devices(reported).get(1); }

    @Test public void interfacesAreTheModemPatternsWithNothingReported() {
        assertEquals(Arrays.asList("rmnet+", "v4-rmnet+", "ccmni+", "v4-ccmni+"), v4(Collections.<String>emptyList()));
        assertEquals(Arrays.asList("rmnet+", "ccmni+"), v6(Collections.<String>emptyList()));
    }
    @Test public void aReportedCellularNameThePatternsMissIsAdded() {
        List<String> reported = Arrays.asList("radio0", "rmnet_data0", "ccmni1", "v4-rmnet_data0");
        assertEquals(Arrays.asList("rmnet+", "v4-rmnet+", "ccmni+", "v4-ccmni+", "radio0", "v4-radio0"), v4(reported));
        assertEquals(Arrays.asList("rmnet+", "ccmni+", "radio0"), v6(reported));
    }
    @Test public void aStackedClatLinkIsIpv4Only() {
        List<String> reported = Collections.singletonList("v4-seth_lte0");
        assertTrue(v4(reported).contains("v4-seth_lte0"));
        assertFalse(v6(reported).contains("v4-seth_lte0"));
    }
    @Test public void wifiHotspotUsbAndEthernetAreNeverIncluded() {
        List<String> reported = Arrays.asList("wlan0", "swlan0", "ap0", "softap0", "p2p0", "rndis0", "usb0", "ncm0",
                "eth0", "lo", "tun0", "bt-pan", "v4-wlan0", "wifi0");
        assertEquals(CellFirewallRules.V4_PATTERNS, v4(reported));
        assertEquals(CellFirewallRules.V6_PATTERNS, v6(reported));
        String script = CellFirewallRules.script(true, CellFirewallRules.devices(reported));
        for (String bad : new String[]{"wlan", "ap0", "rndis", "usb", "eth"}) assertFalse(bad, script.contains("-i " + bad));
    }
    @Test public void aNameThatCouldCarryShellOrRulesIsDropped() {
        List<String> reported = Arrays.asList("x;reboot", "a b", "$(id)", "radio0\n-F", "averyveryverylongname0", "", null);
        assertEquals(CellFirewallRules.V4_PATTERNS, v4(reported));
        assertEquals(CellFirewallRules.V6_PATTERNS, v6(reported));
    }
    @Test public void everyOwnedJumpGoesBeforeTheCurrentOnesAreInserted() {
        String script = CellFirewallRules.script(true, CellFirewallRules.devices(Collections.singletonList("radio0")));
        int restore = script.indexOf("iptables-restore");
        assertTrue(script.indexOf("$jumps", restore) < script.indexOf("-I INPUT 1 -i rmnet+", restore));
        assertTrue(script.contains("-I INPUT 1 -i radio0 -j od_cell_in"));
        assertTrue(script.contains("ip6tables -w 5 -C INPUT -i radio0 -j od_cell_in"));
        assertFalse(script.contains("ip6tables -w 5 -C INPUT -i v4-radio0"));
    }
}
