package in.abhijithvijayan.opendash;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.regex.Pattern;

/** Cellular INPUT protection only. No OUTPUT, FORWARD, radio or vehicle changes. */
public final class CellFirewallRules {
    private CellFirewallRules() {}
    public static final String CHAIN = "od_cell_in";

    /** Qualcomm (rmnet) and MediaTek (ccmni) modems; v4- is the 464xlat CLAT link, IPv4 only. */
    static final List<String> V6_PATTERNS = Collections.unmodifiableList(Arrays.asList("rmnet+", "ccmni+"));
    static final List<String> V4_PATTERNS = Collections.unmodifiableList(Arrays.asList("rmnet+", "v4-rmnet+", "ccmni+", "v4-ccmni+"));

    /** Wi-Fi, hotspot, tethering, Ethernet, loopback, VPN: never firewalled, whatever Android calls them. */
    private static final List<String> NEVER = Arrays.asList(
            "wlan", "swlan", "ap", "softap", "p2p", "wifi", "rndis", "usb", "ncm", "eth", "lo", "bt", "tun", "ppp");
    private static final Pattern NAME = Pattern.compile("[A-Za-z0-9_.-]{1,15}");

    /** The interfaces for iptables and ip6tables: the patterns, plus each name Android reports for a cellular network that they miss. */
    public static List<List<String>> devices(List<String> reported) {
        List<String> v4 = new ArrayList<>(V4_PATTERNS);
        List<String> v6 = new ArrayList<>(V6_PATTERNS);
        for (String name : reported) {
            if (name == null || !NAME.matcher(name).matches()) continue;
            String base = name.startsWith("v4-") ? name.substring(3) : name;
            if (base.isEmpty() || never(base) || covered(base)) continue;
            if (name.startsWith("v4-")) {
                add(v4, name);
            } else {
                add(v6, name);
                add(v4, name);
                if (name.length() <= 12) add(v4, "v4-" + name);
            }
        }
        return Arrays.asList(v4, v6);
    }

    private static boolean never(String name) {
        for (String p : NEVER) if (name.startsWith(p)) return true;
        return false;
    }

    private static boolean covered(String name) {
        return name.startsWith("rmnet") || name.startsWith("ccmni");
    }

    private static void add(List<String> list, String name) {
        if (!list.contains(name)) list.add(name);
    }

    public static String script(boolean enabled) {
        return script(enabled, devices(Collections.<String>emptyList()));
    }

    public static String script(boolean enabled, List<List<String>> devices) {
        StringBuilder s = new StringBuilder("set -eu\n[ \"$(id -u)\" = 0 ]\n");
        // Every jump to our chain, on any interface: one this run no longer
        // names goes too. Exact rules only, never a position.
        String ownedJumps = "awk 'NF == 6 && $1 == \"-A\" && $2 == \"INPUT\" && $3 == \"-i\" && $5 == \"-j\" && $6 == \""
                + CHAIN + "\" {print $4}'";
        for (String tool : new String[]{"iptables", "ip6tables"}) {
            List<String> list = tool.equals("iptables") ? devices.get(0) : devices.get(1);
            if (enabled) {
                s.append("rules=$(").append(tool).append(" -w 5 -S INPUT)\n")
                        .append("jumps=$(printf '%s\\n' \"$rules\" | ").append(ownedJumps)
                        .append(" | awk '{print \"-D INPUT -i \" $1 \" -j ").append(CHAIN).append("\"}')\n");
                // --noflush preserves Android's chains. Chain replacement,
                // exact jump deletion and reinsertion share one transaction.
                // A competing removal can fail this transaction, but cannot
                // shift a deletion onto a vendor rule or open a repair gap.
                s.append(tool).append("-restore -w 5 --noflush <<OD_RULES\n*filter\n:")
                        .append(CHAIN).append(" - [0:0]\n-F ").append(CHAIN).append('\n');
                rule(s, "-p tcp -m multiport --dports 5555,50005 -j DROP");
                rule(s, "-m conntrack --ctstate ESTABLISHED,RELATED -j RETURN");
                rule(s, tool.equals("ip6tables") ? "-p ipv6-icmp -j RETURN"
                        : "-p udp --sport 67 --dport 68 -j RETURN");
                rule(s, "-j DROP");
                s.append("$jumps\n");
                for (String device : list) {
                    s.append("-I INPUT 1 -i ").append(device).append(" -j ").append(CHAIN).append('\n');
                }
                s.append("COMMIT\nOD_RULES\n");
                for (String device : list) {
                    s.append(tool).append(" -w 5 -C INPUT -i ").append(device)
                            .append(" -j ").append(CHAIN).append('\n');
                }
                s.append(tool).append(" -w 5 -C ").append(CHAIN)
                        .append(" -p tcp -m multiport --dports 5555,50005 -j DROP\n")
                        .append(tool).append(" -w 5 -C ").append(CHAIN).append(" -j DROP\n");
            } else {
                s.append(tool).append(" -w 5 -S INPUT | ").append(ownedJumps)
                        .append(" | while read -r dev; do ").append(tool).append(" -w 5 -D INPUT -i \"$dev\" -j ")
                        .append(CHAIN).append("; done\n");
                s.append("if ").append(tool).append(" -w 5 -S ").append(CHAIN).append(" >/dev/null 2>&1; then\n  ")
                        .append(tool).append(" -w 5 -F ").append(CHAIN).append("\n  ")
                        .append(tool).append(" -w 5 -X ").append(CHAIN).append("\nfi\n");
            }
        }
        s.append("echo OD_CELL_").append(enabled ? "PROTECTED" : "DISABLED").append('\n');
        return s.toString();
    }

    private static void rule(StringBuilder s, String rule) {
        s.append("-A ").append(CHAIN).append(' ').append(rule).append('\n');
    }
}
