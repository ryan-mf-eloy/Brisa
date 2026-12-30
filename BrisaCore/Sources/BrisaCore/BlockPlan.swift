import Foundation

/// What has to be written so that macOS blocks the list, in layers, because each one alone has a way around it:
///
/// - the **file of hosts**, for every program that asks macOS for a name. It has no wildcards.
/// - a **proxy for some domains**, that leads nowhere. It is what Safari and the apps made with the tools of Apple obey,
///   for the domain and everything below it. It lives in the memory of macOS and belongs to no network.
/// - an **automatic proxy file** in each network without a proxy, for Chrome, Edge, Firefox and others. They ask it before
///   each request, so it also closes the pages that were already open. Apple goes around it when the proxy does not
///   answer, which is why the layer above exists.
/// - the **firewall**, for addresses, and to end the connections Safari had open with the site.
///
/// All of them belong to the administrator, so the person types the password for each change. One item of the system puts
/// back what macOS forgets when it restarts, covers networks that appear later and takes out what is over.
public struct BlockPlan: Sendable {
    public static let anchor = "com.apple/org.brisa.blocker"
    public static let label = "org.brisa.blocker"
    static let begin = "# Brisa blocked sites, begin"
    static let end = "# Brisa blocked sites, end"
    static let mark = "# site "
    /// Nothing answers in this port of the Mac, so the browser gives up at once.
    static let nowhere = "127.0.0.1:9"
    /// The start of every automatic file made by Brisa, to never take out the one of somebody else.
    public static let signature = "data:application/x-ns-proxy-autoconfig;base64,Ly8gQnJpc2EK"

    public let hosts, rules, daemon, folder: String
    public let live: Bool
    /// Where the programs are looked for.
    let path: String

    /// The files of the system. Only the administrator can write in these folders, and what is in them runs as one.
    public static let system = BlockPlan(
        hosts: "/etc/hosts", rules: "/etc/pf.anchors/org.brisa.blocker",
        daemon: "/Library/LaunchDaemons/org.brisa.blocker.plist",
        folder: "/Library/PrivilegedHelperTools/org.brisa.blocker", live: true)

    /// Other places are for the tests, which never touch the network of the Mac.
    public init(
        hosts: String, rules: String, daemon: String, folder: String? = nil, live: Bool,
        path: String = "/usr/bin:/bin:/usr/sbin:/sbin"
    ) {
        self.hosts = hosts
        self.rules = rules
        self.daemon = daemon
        self.folder = folder ?? (daemon as NSString).deletingLastPathComponent + "/org.brisa.blocker"
        self.live = live
        self.path = path
    }

    // MARK: Reading

    /// What the person blocked, read from files that everyone can read. It needs no password.
    public func current(at now: Date = Date()) -> BlockList {
        var list = BlockList()
        if let text = Self.text(folder + "/list") {
            for line in text.split(whereSeparator: \.isNewline) {
                let words = line.split(separator: " ")
                guard words.count == 3, words[0] == "site" || words[0] == "address", let end = Double(words[2]) else { continue }
                // The same letters are accepted from the files as from the person.
                _ = try? list.add(String(words[1]), until: end > 0 ? Date(timeIntervalSince1970: end) : nil)
            }
            return list.at(now)
        }
        for entry in legacy() { _ = try? list.add(entry) }
        return list
    }

    /// The first versions of Brisa wrote only the names and the rules of the firewall.
    public var isOld: Bool { Self.text(folder + "/list") == nil && !legacy().isEmpty }

    private func legacy() -> [String] {
        // Other tools may leave Windows line endings or odd bytes in the file.
        let text = Self.text(hosts) ?? ""
        var inside = false
        var sites = [String]()
        for line in text.split(whereSeparator: \.isNewline) {
            if line == Self.begin { inside = true }
            if line == Self.end { inside = false }
            // Only the names the person wrote. The ones that go along are below each of them.
            if inside, line.hasPrefix(Self.mark) { sites.append(String(line.dropFirst(Self.mark.count))) }
        }
        let start = "block drop quick from any to "
        let firewall = (Self.text(rules) ?? "").split(separator: "\n")
        return sites + firewall.filter { $0.hasPrefix(start) }.map { String($0.dropFirst(start.count)) }
    }

    /// The names of the list that are in the file of hosts now.
    public func named() -> Set<String> {
        let text = Self.text(hosts) ?? ""
        return Set(text.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("0.0.0.0 ") }.map { String($0.dropFirst(8)) })
    }

    /// Whether the firewall took the addresses since this Mac started. Asking the firewall itself needs the password.
    public func isLoaded(session: String) -> Bool {
        !session.isEmpty && Self.text(folder + "/firewall")?.trimmingCharacters(in: .whitespacesAndNewlines) == session
    }

    private static func text(_ path: String) -> String? {
        FileManager.default.contents(atPath: path).map { String(decoding: $0, as: UTF8.self) }
    }

    /// The domains an automatic file made by Brisa closes, or nil when somebody else made it. Everything but the names is
    /// compared, so that a file with another way inside is never taken for this one.
    public static func zones(ofAutomaticFile address: String) -> Set<String>? {
        guard address.hasPrefix(signature), let comma = address.firstIndex(of: ","),
            let data = Data(base64Encoded: String(address[address.index(after: comma)...]))
        else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        guard text.hasPrefix(before), text.hasSuffix(after), text.count >= before.count + after.count else { return nil }
        let names = text.dropFirst(before.count).dropLast(after.count).split(separator: "|")
        let letters = Set("abcdefghijklmnopqrstuvwxyz0123456789-_.")
        guard names.allSatisfy({ $0.hasPrefix(".") && $0.allSatisfy(letters.contains) }) else { return nil }
        return Set(names.map { String($0.dropFirst()) })
    }
    /// The same file that the program below writes, for who has to recognize it.
    public static func automaticFile(_ zones: [String]) -> String {
        "data:application/x-ns-proxy-autoconfig;base64," + Data((before + zones.map { ".\($0)|" }.joined() + after).utf8).base64EncodedString()
    }
    /// What the program below writes around the names.
    private static let before = #"""
        // Brisa
        function FindProxyForURL(u,h){h="."+h.toLowerCase().replace(/[.]$/,"");var b="|
        """#
    private static let after = #"""
        ";for(var i=0;i>=0;i=h.indexOf(".",i+1))if(b.indexOf("|"+h.substring(i)+"|")>=0)return"PROXY 127.0.0.1:9";return"DIRECT"}
        """#

    // MARK: Writing

    /// One line for each thing. Every entry was checked letter by letter before it got here.
    /// - Parameter near: beginnings of the addresses the sites had until now, to end what is open with them.
    func lines(_ list: BlockList, near: [String] = []) -> [String] {
        func end(_ entry: String) -> String { list.ends[entry].map { String(Int($0.timeIntervalSince1970)) } ?? "0" }
        var lines = list.sites.flatMap { site in
            ["site \(site) \(end(site))"] + BlockList.names(site).map { "name " + $0 } + BlockList.zones(site).map { "zone " + $0 }
        }
        lines += list.addresses.map { "address \($0) \(end($0))" }
        let letters = Set("0123456789abcdef:.")
        lines += near.filter { !$0.isEmpty && $0.count < 40 && $0.allSatisfy(letters.contains) }.map { "near " + $0 }
        return lines
    }

    /// Big sites answer from many addresses that are neighbors, so the beginning is what is compared.
    public static func near(_ addresses: [String]) -> [String] {
        var seen = Set<String>()
        return addresses.compactMap { text -> String? in
            guard let block = Block(text), !block.isLocal, block.bytes.contains(where: { $0 != 0 }) else { return nil }
            let six = text.contains(":")
            let groups = text.split(separator: six ? ":" : ".", omittingEmptySubsequences: false).prefix(2)
            guard groups.count == 2, !groups.contains("") else { return nil }
            return groups.map { String($0) + (six ? ":" : ".") }.joined()
        }.filter { seen.insert($0).inserted }
    }

    /// The script the person allows with the password. It writes the list and the program that keeps it, and runs it once.
    /// Nothing in it comes from outside but the lines above, so nothing can become a command.
    public func script(_ list: BlockList, near: [String] = [], calendar: Calendar = .current) -> String {
        let owner = live ? " -o root -g wheel" : ""
        var lines = [
            "umask 022", "export PATH='\(path)' LC_ALL=C", "F='\(folder)'", "P=$(dirname \"$F\")",
            // A folder or a link made by somebody else is never trusted: what is inside runs as the administrator.
            "if [ -L \"$F\" ] || { [ -e \"$F\" ] && [ ! -O \"$F\" ]; }; then rm -rf \"$F\"; fi",
            "N=; [ -d \"$P\" ] || { install -d\(owner) -m 755 \"$P\" || exit 5; N=1; }",
            "install -d\(owner) -m 755 \"$F\" || exit 5",
            "[ -z \"$N\" ] || : > \"$F/parent\"",
        ]
        func write(_ text: String, to file: String, mode: String) {
            lines.append("T=$(mktemp \"$F/new.XXXXXX\") || exit 5")
            lines.append("cat > \"$T\" <<'BRISA'\n" + text + "\nBRISA")
            lines.append("chmod \(mode) \"$T\" && mv -f \"$T\" \(file) || exit 5")
        }
        let head = [
            "# What Brisa blocks. Change it in Brisa, Network, Block. Without Brisa, this takes everything out:",
            "# sudo sh -c ': > \(folder)/wanted; sh \(folder)/Brisa apply'",
        ]
        // The item of the system may be working on the list of now, so the new one waits beside it for its turn.
        write(program, to: "\"$F/Brisa\"", mode: "755")
        write(property(list, calendar: calendar), to: "\"$F/item\"", mode: "644")
        write((head + self.lines(list, near: near)).joined(separator: "\n"), to: "\"$F/wanted\"", mode: "644")
        lines.append("exec /bin/sh \"$F/Brisa\" apply")
        return lines.joined(separator: "\n") + "\n"
    }

    /// The item of the system. It runs when the Mac starts, when its networks change and when an entry is over.
    private func property(_ list: BlockList, calendar: Calendar) -> String {
        var extra = ""
        if !list.ends.isEmpty {
            // On the next whole minute, so that it is never early.
            let moments = Set(list.ends.values.map { Date(timeIntervalSince1970: ($0.timeIntervalSince1970 / 60).rounded(.up) * 60) })
            let items = moments.sorted().map { moment -> String in
                let parts = calendar.dateComponents([.month, .day, .hour, .minute], from: moment)
                let pairs = [("Month", parts.month), ("Day", parts.day), ("Hour", parts.hour), ("Minute", parts.minute)]
                return "<dict>" + pairs.map { "<key>\($0.0)</key><integer>\($0.1 ?? 0)</integer>" }.joined() + "</dict>"
            }
            extra = "\n<key>StartCalendarInterval</key><array>\(items.joined())</array>\n<key>StartInterval</key><integer>900</integer>"
        }
        return """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0"><dict>
            <key>Label</key><string>\(Self.label)</string>
            <key>ProgramArguments</key><array><string>\(folder)/Brisa</string><string>keep</string></array>
            <key>AssociatedBundleIdentifiers</key><string>org.brisa.Brisa</string>
            <key>RunAtLoad</key><true/>
            <key>WatchPaths</key><array><string>/Library/Preferences/SystemConfiguration/preferences.plist</string><string>/private/var/run/resolv.conf</string></array>\(extra)
            </dict></plist>
            """
    }

    /// The program that keeps the list. It is the same for every list, and running it twice is the same as once.
    var program: String {
        """
        #!/bin/sh
        # Made by Brisa. It keeps what is in "list", beside this file, blocked. With an empty list it takes out everything it
        # wrote, and then itself.
        PATH='\(path)'; LC_ALL=C; export PATH LC_ALL
        umask 022
        F='\(folder)'; H='\(hosts)'; R='\(rules)'; D='\(daemon)'; LIVE='\(live ? "1" : "")'
        B='\(Self.begin)'; E='\(Self.end)'; A='\(Self.anchor)'; L='\(Self.label)'; S='\(Self.signature)'
        """ + "\n" + Self.steps
    }

    private static let steps = #"""
        # Words are split and never taken for names of files.
        set -f
        MODE=${1:-keep}; CODE=0; EMPTY=; P=
        fail() { CODE=$1; echo "$2" >&2; }
        [ -d "$F" ] || exit 0
        # Only one at a time. What was left by a program that ended badly is not waited for.
        i=0; while ! mkdir "$F/busy" 2>/dev/null; do i=$((i + 1)); [ $i -gt 30 ] && break; sleep 1; done
        W=$(mktemp -d "$F/work.XXXXXX") || exit 5
        trap 'rm -rf "$W" "$F/busy"' EXIT
        trap 'exit 1' HUP INT TERM
        if [ "$MODE" = apply ] && [ -f "$F/wanted" ]; then mv -f "$F/wanted" "$F/list"; fi
        [ -f "$F/list" ] || exit 0

        # The list without what is over.
        awk -v now="$(date +%s)" '
            $1 == "site" || $1 == "address" { on = $3 == 0 || $3 + 0 > now + 0 }
            $1 == "near" { print > near; next }
            on || /^#/' near="$W/near" "$F/list" > "$W/list"
        of() { awk -v kind="$1" '$1 == kind && !seen[$2]++ { print $2 }' "$W/list"; }
        of name > "$W/names"; of zone > "$W/zones"; of address > "$W/addresses"
        [ -s "$W/names" ] || [ -s "$W/addresses" ] || EMPTY=1
        cmp -s "$W/list" "$F/list" || { cp "$W/list" "$F/new" && mv -f "$F/new" "$F/list"; }

        # The file of hosts. Only the part between the two marks belongs to Brisa.
        names() {
            # With only one of the marks, somebody edited it by hand. It is better to stop than to lose lines.
            if [ "$(grep -cxF "$B" "$H")" != "$(grep -cxF "$E" "$H")" ]; then
                fail 3 'The file of hosts was edited by hand.'; return
            fi
            awk -v b="$B" -v e="$E" '$0 == b { s = 1 } !s { print } $0 == e { s = 0 }' "$H" > "$W/hosts" || return
            C="$H.before-brisa"
            if [ -s "$W/names" ]; then
                { echo "$B"
                  awk '$1 == "site" { print "# site " $2 } $1 == "name" && !seen[$2]++ { print "0.0.0.0 " $2; print ":: " $2 }' "$W/list"
                  echo "$E"; } >> "$W/hosts"
            fi
            # The last line may have no end, and that is not a change.
            if awk 1 "$H" | cmp -s - "$W/hosts"; then [ -s "$W/names" ] || rm -f "$C"; return; fi
            if ! ( : >> "$H" ) 2>/dev/null; then fail 6 'The file of hosts is locked.'; return; fi
            if [ -s "$W/names" ]; then [ -e "$C" ] || cp -p "$H" "$C"
            elif [ -e "$C" ]; then
                # Nobody else changed it: the first file comes back as it was, with its date and its last line.
                if awk 1 "$C" | cmp -s - "$W/hosts" && [ ! -L "$H" ] && mv -f "$C" "$H"; then flush; return; fi
                rm -f "$C"
            fi
            if [ -L "$H" ]; then cat "$W/hosts" > "$H"
            else
                T=$(mktemp "$H.XXXXXX") && cp -p "$H" "$T" && cat "$W/hosts" > "$T" && mv -f "$T" "$H" ||
                    { rm -f "$T"; fail 6 'The file of hosts could not be changed.'; }
            fi
            flush
        }
        flush() { [ -z "$LIVE" ] || { dscacheutil -flushcache; killall -HUP mDNSResponder 2>/dev/null; }; }

        # The firewall, for addresses.
        awake() {
            T=$(cat "$F/token" 2>/dev/null)
            pfctl -s info 2>/dev/null | grep -q 'Status: Enabled' && [ -n "$T" ] && pfctl -s References 2>/dev/null | grep -qw "$T" && return
            pfctl -E 2>&1 | sed -n 's/^Token : //p' > "$F/token"
        }
        firewall() {
            if [ ! -s "$W/addresses" ]; then
                [ -z "$LIVE" ] || [ ! -e "$R" ] || pfctl -q -a "$A" -F all 2>/dev/null
                rm -f "$R" "$F/firewall"; return
            fi
            awk '{ print "block drop quick from any to " $1; print "block drop quick from " $1 " to any" }' "$W/addresses" > "$W/rules"
            cmp -s "$W/rules" "$R" || { cp "$W/rules" "$F/new" && mv -f "$F/new" "$R"; }
            [ -n "$LIVE" ] || return
            awake
            if ! pfctl -q -a "$A" -f "$R" 2>/dev/null; then rm -f "$F/firewall"; fail 4 'The firewall of macOS refused the list.'; return; fi
            sysctl -n kern.bootsessionuuid > "$F/firewall"
            [ "$MODE" = apply ] || return
            # Connections already open would go on until they end.
            forget "$W/addresses"
        }
        forget() {
            while read -r x; do
                case $x in *:*) all=::/0;; *) all=0.0.0.0/0;; esac
                pfctl -q -k "$all" -k "$x" 2>/dev/null
            done < "$1"
        }

        # The proxy for some domains. The lines of this program have a limit, so a long list goes in parts.
        domains() {
            awk '
                function part() {
                    if (line == "") return
                    print "d.init"; print "d.add SupplementalMatchDomains *" line
                    print "d.add HTTPEnable # 1"; print "d.add HTTPProxy 127.0.0.1"; print "d.add HTTPPort # 9"
                    print "d.add HTTPSEnable # 1"; print "d.add HTTPSProxy 127.0.0.1"; print "d.add HTTPSPort # 9"
                    n++; print "set State:/Network/Service/org.brisa.blocker." n "/Proxies"; line = ""
                }
                { if (length(line) + length($1) > 1500) part(); line = line " " $1 }
                END { part(); print n + 0 > count }' count="$W/count" "$W/zones" > "$W/set"
            n=$(cat "$W/count")
            echo 'list State:/Network/Service/org\.brisa\.blocker\.[0-9]+/Proxies' | scutil |
                sed -n 's/.*\(State:.*blocker\.\)\([0-9]*\)\(\/Proxies\)$/\2 \1\2\3/p' |
                while read -r i k; do [ "$i" -gt "$n" ] && echo "remove $k"; done >> "$W/set"
            [ ! -s "$W/set" ] || scutil < "$W/set" > /dev/null
        }

        # The automatic file of each network. Who already has a proxy keeps it.
        show() { printf 'get /NetworkServices/%s\nd.show\n' "$1" | scutil --prefs; }
        key() { printf '%s\n' "$I" | sed -n "s/^  $1 : //p"; }
        networks() {
            : > "$W/undo"; [ -e "$F/networks" ] || : > "$F/networks"
            V=$( { printf '// Brisa\nfunction FindProxyForURL(u,h){h="."+h.toLowerCase().replace(/[.]$/,"");var b="|'
                sed 's/^/./' "$W/zones" | tr '\n' '|'
                printf '";for(var i=0;i>=0;i=h.indexOf(".",i+1))if(b.indexOf("|"+h.substring(i)+"|")>=0)return"PROXY 127.0.0.1:9";return"DIRECT"}'
            } | base64 | tr -d '\n')
            V="data:application/x-ns-proxy-autoconfig;base64,$V"
            echo 'list /NetworkServices' | scutil --prefs | sed -n 's|.*/NetworkServices/\([0-9A-Za-z-]*\)$|\1|p' > "$W/services"
            while read -r id; do
                I=$(show "$id"); name=$(key UserDefinedName)
                I=$(show "$id/Proxies"); url=$(key ProxyAutoConfigURLString); on=$(key ProxyAutoConfigEnable)
                known=$(grep "^$id " "$F/networks")
                case $url in "$S"*) ours=1;; *) ours=;; esac
                if [ ! -s "$W/zones" ]; then
                    [ -z "$ours" ] || undo
                    continue
                fi
                if [ -n "$ours" ]; then
                    # Somebody turned it off in System Settings. Only the person turns it on again.
                    [ "$on" = 1 ] || [ "$MODE" = apply ] || continue
                    [ "$url" = "$V" ] && [ "$on" = 1 ] || networksetup -setautoproxyurl "$name" "$V" > /dev/null 2>&1
                    continue
                fi
                [ -z "$known" ] || [ "$MODE" = apply ] || continue
                if printf '%s\n' "$I" | grep -qE '^  (ProxyAutoConfig|ProxyAutoDiscovery|HTTP|HTTPS|SOCKS)Enable : 1$'; then continue; fi
                # What cannot be put back letter by letter is not touched.
                case $url in *[!A-Za-z0-9._~:/?#@!\$\&\(\)*+,\;=%-]*) continue;; esac
                [ ${#url} -lt 1500 ] || continue
                case $I in *'<dictionary>'*) had=1;; *) had=0;; esac
                # Written down first, so that nothing is lost if the Mac turns off in between.
                remember "$had ${on:--} ${url:--}" || continue
                networksetup -setautoproxyurl "$name" "$V" > /dev/null 2>&1
                I=$(show "$id/Proxies"); url=$(key ProxyAutoConfigURLString)
                case $url in "$S"*) ;; *) remember '';; esac
            done < "$W/services"
            if [ -s "$W/undo" ]; then { cat "$W/undo"; echo commit; echo apply; } | scutil --prefs > /dev/null; fi
            [ -s "$W/zones" ] || rm -f "$F/networks"
        }
        remember() {
            { grep -v "^$id " "$F/networks"; [ -z "$1" ] || echo "$id $1"; } > "$W/taken"
            cp "$W/taken" "$F/new" && mv -f "$F/new" "$F/networks"
        }
        undo() {
            set -- $known
            p="/NetworkServices/$id/Proxies"
            if [ "${2:-1}" = 0 ]; then echo "remove $p" >> "$W/undo"; return; fi
            { echo "get $p"; echo 'd.remove ProxyAutoConfigEnable'; echo 'd.remove ProxyAutoConfigURLString'
              [ "${3:--}" = - ] || echo "d.add ProxyAutoConfigEnable # $3"
              [ "${4:--}" = - ] || echo "d.add ProxyAutoConfigURLString $4"
              echo "set $p"; } >> "$W/undo"
        }

        # The connections Safari has open with the sites that were just closed, one by one. The others go on.
        cut() {
            [ "$MODE" = apply ] && [ -s "$W/near" ] || return
            # It should answer in a second. If it does not, nobody waits for it.
            nettop -L 1 -n -x -J state < /dev/null > "$W/open" 2>/dev/null & p=$!
            i=0; while kill -0 $p 2>/dev/null; do i=$((i + 1)); [ $i -gt 16 ] && kill $p; sleep 0.5; done
            awk '
                FNR == NR { near[$2]; next }
                !/<->/ { safari = /com\.apple\.WebKi/; next }
                safari {
                    sub(/,.*/, ""); split($2, side, "<->"); from = side[1]; to = side[2]
                    kind = $1 ~ /^tcp/ ? "tcp" : "udp"
                    if (!match(from, /[.:][0-9]+$/)) next
                    a = substr(from, RSTART + 1)
                    if (!match(to, /[.:][0-9]+$/)) next
                    b = substr(to, RSTART + 1); to = substr(to, 1, RSTART - 1); sub(/%.*/, "", to)
                    if (to !~ /^[0-9a-f.:]+$/) next
                    for (x in near) if (index(to, x) == 1) {
                        # Both ways: an answer of the site would open the way again.
                        print "block drop quick proto " kind " from any port " a " to " to " port " b
                        print "block drop quick proto " kind " from " to " port " b " to any port " a
                        print to > ends; break
                    }
                }' ends="$W/ends" "$W/near" "$W/open" > "$W/cut"
            [ -s "$W/cut" ] || return
            awake; pfctl -q -a "$A.open" -f "$W/cut" 2>/dev/null
            # What the firewall already let through goes on, whatever the rules say, until it forgets it.
            forget "$W/ends"
        }

        if [ -n "$LIVE" ]; then networks; domains; fi
        names; firewall
        if [ -z "$EMPTY" ]; then
            [ "$MODE" != apply ] || [ ! -f "$F/item" ] || mv -f "$F/item" "$D"
            if [ -n "$LIVE" ]; then
                cut
                if [ "$MODE" = apply ]; then
                    launchctl bootout "system/$L" 2>/dev/null
                    i=0; until launchctl bootstrap system "$D" 2>/dev/null; do i=$((i + 1)); [ $i -gt 4 ] && break; sleep 1; done
                fi
            fi
            exit $CODE
        fi
        # Nothing is blocked. If a part could not be taken out, what is needed to try again stays.
        [ $CODE = 0 ] || exit $CODE
        # Somebody asked for something new in the meantime. That one goes on from here.
        [ ! -f "$F/wanted" ] || exit 0
        if [ -n "$LIVE" ]; then
            pfctl -q -a "$A.open" -F all 2>/dev/null
            T=$(cat "$F/token" 2>/dev/null); [ -z "$T" ] || pfctl -X "$T" 2>/dev/null
        fi
        rm -f "$D"
        [ ! -e "$F/parent" ] || P=$(dirname "$F")
        cd /; rm -rf "$F"; [ -z "$P" ] || rmdir "$P" 2>/dev/null
        # The last one, because it also ends this program when macOS opened it.
        [ -z "$LIVE" ] || launchctl bootout "system/$L" 2>/dev/null
        exit 0
        """#
}
