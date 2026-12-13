package in.abhijithvijayan.opendash;

/** Cellular INPUT protection only. No OUTPUT, FORWARD, radio or vehicle changes. */
public final class CellFirewallRules {
    private CellFirewallRules() {}
    public static final String CHAIN = "od_cell_in";

    public static String script(boolean enabled) {
        StringBuilder s = new StringBuilder("set -eu\n[ \"$(id -u)\" = 0 ]\n");
        for (String tool : new String[]{"iptables", "ip6tables"}) {
            String[] devices = tool.equals("iptables")
                    ? new String[]{"rmnet+", "v4-rmnet+"} : new String[]{"rmnet+"};
            if (enabled) {
                // Snapshot only exact owned jumps. Android can change INPUT
                // concurrently, so never delete rules by a numeric position.
                s.append("rules=$(").append(tool).append(" -w 5 -S INPUT)\n")
                        .append("jumps=$(printf '%s\\n' \"$rules\" | awk 'NF == 6 && $1 == \"-A\" && $2 == \"INPUT\" && $3 == \"-i\" && (");
                for (int i = 0; i < devices.length; i++) {
                    if (i > 0) s.append(" || ");
                    s.append("$4 == \"").append(devices[i]).append("\"");
                }
                s.append(") && $5 == \"-j\" && $6 == \"").append(CHAIN)
                        .append("\" {print \"-D INPUT -i \" $4 \" -j ")
                        .append(CHAIN).append("\"}')\n");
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
                for (String device : devices) {
                    s.append("-I INPUT 1 -i ").append(device).append(" -j ").append(CHAIN).append('\n');
                }
                s.append("COMMIT\nOD_RULES\n");
                for (String device : devices) {
                    s.append(tool).append(" -w 5 -C INPUT -i ").append(device)
                            .append(" -j ").append(CHAIN).append('\n');
                }
                s.append(tool).append(" -w 5 -C ").append(CHAIN)
                        .append(" -p tcp -m multiport --dports 5555,50005 -j DROP\n")
                        .append(tool).append(" -w 5 -C ").append(CHAIN).append(" -j DROP\n");
            } else {
                for (String device : devices) {
                    s.append("while ").append(tool).append(" -w 5 -C INPUT -i ").append(device)
                            .append(" -j ").append(CHAIN).append(" 2>/dev/null; do\n  ")
                            .append(tool).append(" -w 5 -D INPUT -i ").append(device)
                            .append(" -j ").append(CHAIN).append("\ndone\n");
                }
                s.append("if ").append(tool).append(" -S ").append(CHAIN).append(" >/dev/null 2>&1; then\n  ")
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
