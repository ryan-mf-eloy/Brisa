import Foundation

/// What a script does, read from its words. The rules of Apple look for programs that are already known. New ones appear
/// every week, but their habits change little: a false window that asks for the password, a command that downloads and
/// runs in one line, a text in code that hides another command.
///
/// One habit alone is common in honest tools, so almost none of them accuses by itself. The words are written backwards,
/// so that no other scanner takes Brisa for what it looks for.
public enum Habit: String, CaseIterable, Sendable, Codable {
    case asksPassword, testsPassword, readsKeychain, readsBrowsers, readsWallets, sendsFiles
    case downloadsAndRuns, decodesAndRuns, hiddenCommand, hiddenDownload, bareAddress
    case dropsQuarantine, closesTerminal, avoidsTests, stopsProtection, opensDoor, mines, staysOpen

    /// The evidence, in words for anybody.
    public var text: String {
        switch self {
        case .asksPassword: "Opens a window that asks for your password"
        case .testsPassword: "Tests by itself whether a password is yours"
        case .readsKeychain: "Reads the Keychain, where your passwords are"
        case .readsBrowsers: "Reads the passwords or sessions of browsers"
        case .readsWallets: "Looks for wallets of cryptocurrency"
        case .sendsFiles: "Sends files to the internet"
        case .downloadsAndRuns: "Downloads something and runs it at once"
        case .decodesAndRuns: "Turns a text in code into a command and runs it"
        case .hiddenCommand: "Hides a command inside a text in code"
        case .hiddenDownload: "What it hides downloads and runs something"
        case .bareAddress: "Talks to a server that has only a number, without a name"
        case .dropsQuarantine: "Takes away the mark macOS uses to check downloads"
        case .closesTerminal: "Closes the Terminal, so that you do not see it"
        case .avoidsTests: "Looks for signs that somebody is studying it"
        case .stopsProtection: "Turns off protections of macOS"
        case .opensDoor: "Lets another computer give orders to this one"
        case .mines: "Uses your Mac to make cryptocurrency"
        case .staysOpen: "Installs itself to open alone"
        }
    }
}

/// What the habits together mean.
public struct Behavior: Sendable, Equatable {
    public let name: String
    public let level: Finding.Level
    public let harm: Harm
    public let habits: [Habit]
}

public enum Habits {
    /// Larger texts are data and not scripts.
    static let largest = 3_000_000

    /// - Parameter alone: it opens by itself, without the person asking. The same command deserves less trust there.
    public static func judge(_ data: UnsafeRawBufferPointer, alone: Bool = false) -> Behavior? {
        guard data.count > 0, data.count <= largest else { return nil }
        return judge(read(data), alone: alone)
    }
    public static func judge(_ text: String, alone: Bool = false) -> Behavior? {
        Array(text.utf8).withUnsafeBytes { judge($0, alone: alone) }
    }

    /// The order is from the most serious to the least.
    static func judge(_ found: Set<Habit>, alone: Bool) -> Behavior? {
        func result(_ name: String, _ level: Finding.Level, _ harm: Harm) -> Behavior {
            Behavior(name: name, level: level, harm: harm, habits: Habit.allCases.filter(found.contains))
        }
        func has(_ habit: Habit) -> Bool { found.contains(habit) }
        let secrets = [Habit.readsKeychain, .readsBrowsers, .readsWallets].count(where: has)
        let password = has(.asksPassword) || has(.testsPassword)
        if (password && secrets > 0) || (secrets > 1 && has(.sendsFiles)) { return result("Password stealer", .malware, .stealer) }
        if has(.hiddenDownload) { return result("Hidden download", .malware, .downloader) }
        if has(.opensDoor) { return result("Remote control", alone ? .malware : .suspicious, .backdoor) }
        let tricks = [Habit.bareAddress, .closesTerminal, .dropsQuarantine, .avoidsTests, .stopsProtection].count(where: has)
        let runs = has(.downloadsAndRuns) || has(.decodesAndRuns)
        if runs && tricks > 1 { return result("Hidden download", .malware, .downloader) }
        if has(.mines) {
            let hidden = has(.hiddenCommand) || has(.closesTerminal) || (alone && has(.bareAddress))
            return result("Cryptocurrency miner", hidden ? .malware : .suspicious, .miner)
        }
        if has(.asksPassword) && (has(.testsPassword) || has(.sendsFiles)) {
            return result("Asks for your password", .suspicious, .stealer)
        }
        if has(.hiddenCommand) && (alone || has(.decodesAndRuns) || tricks > 0) {
            return result("Hidden command", .suspicious, .downloader)
        }
        if runs && (alone || tricks > 0) { return result("Download that runs at once", .suspicious, .downloader) }
        return nil
    }

    // MARK: Words

    /// The words are kept backwards in the program.
    static func word(_ text: String) -> [UInt8] { Array(text.utf8.reversed()) }
    static func words(_ texts: String...) -> [[UInt8]] { texts.map(word) }

    private struct Sign: Sendable {
        let habit: Habit
        /// Each group needs one of its words.
        let groups: [[[UInt8]]]
        init(_ habit: Habit, _ groups: [[UInt8]]...) {
            self.habit = habit
            self.groups = groups
        }
    }

    private static let signs = [
        Sign(.asksPassword, words("golaid yalpsid", "golaidyalpsid"), words("rewsna neddih", "rewsnaneddih")),
        Sign(.testsPassword, words("ylnohtua- ", "ylnohtua /lacol/ lcsd", "ylnohtua . lcsd", "p- niahcyek-kcolnu ytiruces")),
        Sign(
            .readsKeychain,
            words(
                "bd-niahcyek.nigol", "egarots efas emorhc", "egarots efas evarb", "egarots efas egde",
                "niahcyek-pmud ytiruces", "ag- drowssap-cireneg-dnif ytiruces", "aw- drowssap-cireneg-dnif ytiruces")),
        Sign(
            .closesTerminal,
            words("lanimret llallik", "lanimret 9- llallik", "lanimret llikp", "lanimret x- llikp", "swodniw lla esolc ot lanimret")),
        Sign(
            .dropsQuarantine,
            words(" c- rttax", " cr- rttax", " rc- rttax"),
            words(" lruc", " tegw", "x+ domhc", "7 domhc", " nepo", " 46esab", " piznu")),
        Sign(
            .dropsQuarantine,
            words("enitnarauq.elppa.moc d- rttax", "enitnarauq.elppa.moc dr- rttax", "enitnarauq.elppa.moc rd- rttax", "enitnarauq.elppa.moc d- r- rttax")),
        Sign(.avoidsTests, words("reliforp_metsys", "geroi"), words("umeq", "erawmv", "xoblautriv", "lautriv elppa")),
        Sign(.stopsProtection, words("elbasid-retsam-- ltcps", "elbasid-labolg-- ltcps", "elbasid litursc")),
        Sign(
            .stopsProtection, words("tcetorpx.elppa.moc", "ecivresnigulptcetorpx", "ecivrestcetorpx"),
            words("daolnu ltchcnual", "tuotoob ltchcnual", "elbasid ltchcnual", "evomer ltchcnual")),
        Sign(.opensDoor, words("/pct/ved/"), words("i- hsab", "i- hs", "i- hsz", "enil$ od", "&>2 enil$ ;")),
        Sign(.opensDoor, words("ofifkm"), words(" cn ", " cn/", " tacn", "tneilc_s lssnepo"), words("i- hs", "i- hsab", "i- hsz")),
        Sign(.opensDoor, words("hs/nib/ e- cn", "hsab/nib/ e- cn", "hsz/nib/ e- cn", "hs/nib/ c- cn", "/nib/ e- tacn")),
        Sign(.opensDoor, words(")(onelif.s(2pud", ")(onelif.kcos(2pud"), words("hs/nib/", "hsab/nib/", "hsz/nib/", "nwaps.ytp")),
        Sign(.mines, words("//:pct+mutarts", "//:lss+mutarts", "//:slt+mutarts", "level-etanod--", "orenom=nioc--", "orenom nioc--")),
        Sign(.mines, words("girmx"), words(" o- ", "lru--", ".loop", ":loop")),
        Sign(.staysOpen, words("stnegahcnual/", "snomeadhcnual/"), words("daol ltchcnual", "partstoob ltchcnual", "daoltanur")),
        Sign(.sendsFiles, words(" lruc"), words(" f- ", " mrof-- "), words("@=")),
        Sign(.sendsFiles, words(" lruc"), words("@ yranib-atad--", "@ d- ", "@ atad--", " elif-daolpu--")),
        Sign(.sendsFiles, words("(tsop.stseuqer"), words("=selif")),
    ]
    /// Two of these are needed, and the name of a browser: one alone is any tool that knows one browser.
    private static let browsers = [
        words("atad nigol"), words("atad bew"), words("nosj.snigol", "bd.4yek"),
        words("seikooc/", "etilqs.seikooc", "seikoocyranib.seikooc"), words("sgnittes noisnetxe lacol"),
    ]
    private static let families = words(
        "emorhc/elgoog", "erawtfosevarb", "egde tfosorcim", "/xoferif", "idlaviv", "erawtfosarepo", "atad resu/cra", "muimorhc", "/irafas")
    /// The last four are how the extensions of MetaMask, Phantom, Coinbase and Binance are called on the disk.
    private static let wallets = [
        words("murtcele"), words("sudoxe"), words("xxaj.ytrebil.moc"), words("imonioc"), words("evil regdel"),
        words("etius rozert"), words("stellaw/orenom", "tad.tellaw"), words("egarots lacol/cimota"), words("tellaw ibasaw", "ibasawtellaw"),
        words("nnkgpgfebdoknfelheoaeagoebfhibkn"), words("apjlokkphhpojnjgmplhmiemomleanfb"),
        words("daandknfnhmnjicgddbfoefconknafnh"), words("pjdodnpancgncdlbbjphobleamihobhf"),
    ]

    // MARK: Reading

    static func read(_ data: UnsafeRawBufferPointer) -> Set<Habit> {
        var text = [UInt8]()
        if let script = compiled(data) { text = script } else if let plain = plain(data) { text = plain }
        guard !text.isEmpty else { return [] }
        var found = Set<Habit>()
        var parts = [text]
        var opens = false
        // A text in code may hold another one. Three times is more than anybody honest needs.
        for depth in 0..<4 {
            guard !parts.isEmpty else { break }
            var next = [[UInt8]]()
            for part in parts {
                let bare = bare(part)
                var here = signs(in: bare)
                runs(in: bare, &here)
                // A text in code that nothing opens is only a text.
                opens = opens || bare.withUnsafeBytes { bare in openers.contains { holds(bare, $0) } }
                if depth > 0 && opens {
                    found.insert(.hiddenCommand)
                    if here.contains(.downloadsAndRuns) || here.contains(.bareAddress) || fetches(bare) { found.insert(.hiddenDownload) }
                }
                found.formUnion(here)
                if depth < 3 { next += decoded(part) }
            }
            parts = next
        }
        return found
    }

    /// In small letters, with one space between words, lines that go on in the next one joined, and without the quotes and
    /// bars that only serve to hide a word, as in `cu""rl`.
    static func bare(_ text: [UInt8]) -> [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(text.count)
        var index = 0
        while index < text.count {
            var byte = text[index]
            index += 1
            if byte == 92 {
                if index < text.count, text[index] == 10 || text[index] == 13 { index += 1 }
                continue
            }
            if byte == 34 || byte == 39 { continue }
            if byte == 9 || byte == 13 { byte = 32 }
            if byte == 32, let last = out.last, last == 32 || last == 10 { continue }
            if (65...90).contains(byte) { byte |= 0x20 }
            out.append(byte)
        }
        return out
    }

    private static func signs(in text: [UInt8]) -> Set<Habit> {
        text.withUnsafeBytes { text in
            func any(_ words: [[UInt8]]) -> Bool { words.contains { holds(text, $0) } }
            func several(_ groups: [[[UInt8]]]) -> Bool { groups.count(where: any) > 1 }
            var found = Set<Habit>()
            for sign in signs where !found.contains(sign.habit) && sign.groups.allSatisfy(any) { found.insert(sign.habit) }
            if several(browsers) && any(families) { found.insert(.readsBrowsers) }
            if several(wallets) { found.insert(.readsWallets) }
            if bareAddress(text) { found.insert(.bareAddress) }
            return found
        }
    }

    static func holds(_ text: UnsafeRawBufferPointer, _ word: [UInt8]) -> Bool {
        guard let base = text.baseAddress, text.count >= word.count else { return false }
        return word.withUnsafeBytes { memmem(base, text.count, $0.baseAddress!, $0.count) != nil }
    }

    /// `http://203.0.113.7/x`, but not an address of the house.
    private static func bareAddress(_ text: UnsafeRawBufferPointer) -> Bool {
        let sign = Array("://".utf8)
        var from = 0
        while from < text.count - 10 {
            let rest = UnsafeRawBufferPointer(rebasing: text[from...])
            guard let place = sign.withUnsafeBytes({ memmem(rest.baseAddress!, rest.count, $0.baseAddress!, 3) }) else { return false }
            let start = UnsafeRawPointer(place) - text.baseAddress! + 3
            from = start
            var numbers = [Int]()
            var value = -1
            var index = start
            while index < text.count, index < start + 16 {
                let byte = text[index]
                if (48...57).contains(byte) {
                    value = max(0, value) * 10 + Int(byte - 48)
                } else if byte == 46, value >= 0 {
                    numbers.append(value)
                    value = -1
                } else {
                    break
                }
                index += 1
            }
            if value >= 0 { numbers.append(value) }
            guard numbers.count == 4, numbers.allSatisfy({ $0 < 256 }) else { continue }
            let home = [0, 10, 127].contains(numbers[0]) || (numbers[0] == 192 && numbers[1] == 168) || (numbers[0] == 169 && numbers[1] == 254)
                || (numbers[0] == 172 && (16...31).contains(numbers[1]))
            if !home { return true }
        }
        return false
    }

    private static let shells: Set<String> = [
        "sh", "bash", "zsh", "ksh", "dash", "osascript", "python", "python2", "python3", "perl", "ruby", "node",
    ]
    private static let getters = words(" lruc", " tegw")
    private static let readers = words(
        "d- 46esab", "edoced-- 46esab", " cne lssnepo", "d- 46esab lssnepo", "r- dxx", "r- p- dxx", " piznug", "d- pizg")

    /// What turns a text in code into what it hides.
    private static let openers = readers + words("edoced46b", "yfilxehnu", "xehmorf", "(bota", "46esabhtiwtini")

    private static func fetches(_ text: [UInt8]) -> Bool {
        text.withUnsafeBytes { text in
            getters.contains { holds(text, $0) } && holds(text, Array("http".utf8))
        }
    }

    /// Whether one line hands what it downloads, or what it decodes, to something that runs it.
    private static func runs(in text: [UInt8], _ found: inout Set<Habit>) {
        for line in text.split(separator: 10) where line.count < 200_000 {
            // Notes and examples in a comment do nothing.
            guard line.first(where: { $0 != 32 }) != 35 else { continue }
            let line = Array(line)
            let (gets, reads) = line.withUnsafeBytes { line in
                (getters.contains { holds(line, $0) }, readers.contains { holds(line, $0) })
            }
            guard gets || reads else { continue }
            if runs(String(decoding: line, as: UTF8.self)) { found.formUnion((gets ? [.downloadsAndRuns] : []) + (reads ? [.decodesAndRuns] : [])) }
        }
    }

    private static func runs(_ line: String) -> Bool {
        let inside = line.contains("curl ") || line.contains("wget ") || line.contains("base64 ") || line.contains("openssl ") || line.contains("xxd ")
        guard inside else { return false }
        for start in ["sh -c $(", "sh -c `", "eval $(", "eval `", "sh <(", "source <(", "exec $(", "sh <<< $(", "sh <<<$("] {
            guard let place = line.range(of: start) else { continue }
            let rest = line[place.upperBound...].prefix(400)
            if ["curl ", "wget ", "base64 ", "openssl ", "xxd "].contains(where: rest.contains) { return true }
        }
        let parts = line.split(separator: "|")
        for part in parts.dropFirst() {
            // The first word that is not only a way to call the next one.
            let first = part.split(whereSeparator: { $0 == " " || $0 == ";" || $0 == ")" || $0 == "&" || $0 == "`" })
                .first { !["sudo", "env", "nohup", "exec", "command", "-e", "-s", "-n", "-u"].contains($0) }
            guard let first, let name = first.split(separator: "/").last else { continue }
            guard shells.contains(String(name)) else { continue }
            // `curl … | python3 -m json.tool` and `… | ruby -ne` only read the answer.
            let more = part.drop { $0 == " " }.split(separator: " ").dropFirst().first ?? ""
            if ["python", "python2", "python3", "perl", "ruby", "node"].contains(String(name)), more.hasPrefix("-"), more != "-" { continue }
            return true
        }
        return false
    }

    // MARK: Texts in code

    /// Commands hidden in base64 or in hexadecimal. Pictures, keys and settings in code are common, and are left alone.
    static func decoded(_ text: [UInt8]) -> [[UInt8]] {
        var out = [[UInt8]]()
        var total = 0
        var start = 0
        var index = 0
        func isCode(_ byte: UInt8) -> Bool {
            switch byte {
            case 48...57, 65...90, 97...122, 43, 47, 61, 45, 95: true
            default: false
            }
        }
        while index <= text.count, out.count < 64, total < largest {
            if index < text.count, isCode(text[index]) {
                index += 1
                continue
            }
            // A long text in code is written in lines of the same size.
            if index - start >= 60, index + 1 < text.count, text[index] == 10, isCode(text[index + 1]) {
                index += 1
                continue
            }
            if index - start >= 32 {
                let code = text[start..<index]
                // The word that ends a text in several lines is not part of it.
                let found = decode(code) ?? code.lastIndex(of: 10).flatMap { decode(code[..<$0]) }
                if let found {
                    out.append(found)
                    total += found.count
                }
            }
            index += 1
            start = index
        }
        return out
    }

    private static func decode(_ code: ArraySlice<UInt8>) -> [UInt8]? {
        guard code.count < 2_000_000 else { return nil }
        let code = code.filter { $0 != 10 }[...]
        if code.count % 2 == 0, code.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) {
            func digit(_ byte: UInt8) -> UInt8 { byte < 58 ? byte - 48 : (byte | 0x20) - 87 }
            let base = code.startIndex
            let bytes = (0..<code.count / 2).map { digit(code[base + $0 * 2]) << 4 | digit(code[base + $0 * 2 + 1]) }
            if let command = command(bytes) { return command }
        }
        var clean = code.map { $0 == 45 ? 43 : $0 == 95 ? 47 : $0 }
        while clean.last == 61 { clean.removeLast() }
        guard clean.count % 4 != 1 else { return nil }
        clean += [UInt8](repeating: 61, count: (4 - clean.count % 4) % 4)
        guard let data = Data(base64Encoded: Data(clean)) else { return nil }
        return command(Array(data))
    }

    private static let commands = words(
        " lruc", " tegw", "tpircsaso", "hs/nib/", "hsab/nib/", "hsz/nib/", "llehs od", "ltchcnual", " hsab", " hsz", "lave", " 46esab", "golaid yalpsid",
        " domhc ", "nohtyp", "tekcos tropmi", "metsys.so", "ssecorpbus")

    /// Only a readable text with the words of a command, or an AppleScript that was turned into a program.
    private static func command(_ bytes: [UInt8]) -> [UInt8]? {
        guard bytes.count >= 16 else { return nil }
        if bytes.starts(with: magic) { return bytes.withUnsafeBytes { compiled($0) } }
        // Two bytes for each letter, as PowerShell and AppleScript write.
        let narrow = bytes.count > 32 && bytes.prefix(32).count(where: { $0 == 0 }) >= 14 ? bytes.filter { $0 != 0 } : bytes
        let readable = narrow.count { ($0 >= 32 && $0 < 127) || (9...13).contains($0) }
        guard readable * 100 >= narrow.count * 92 else { return nil }
        let bare = bare(narrow)
        return bare.withUnsafeBytes { text in commands.contains { holds(text, $0) } } ? narrow : nil
    }

    // MARK: AppleScript

    /// The first bytes of a compiled AppleScript.
    static let magic = word("SAUdsaF")

    static func isScript(_ data: UnsafeRawBufferPointer) -> Bool { data.count > 16 && data.starts(with: magic) }

    /// A compiled script keeps its texts with two bytes for each letter, and its commands as codes of eight letters.
    /// Writing them again as words lets the same rules read it, also when the script was saved so that nobody can open it.
    static func compiled(_ data: UnsafeRawBufferPointer) -> [UInt8]? {
        guard isScript(data) else { return nil }
        var out = [UInt8]()
        var index = 0
        while index + 1 < data.count {
            guard data[index] == 0, data[index + 1] >= 32 || data[index + 1] == 10, data[index + 1] < 127 else {
                index += 1
                continue
            }
            var text = [UInt8]()
            var place = index
            while place + 1 < data.count, data[place] == 0, data[place + 1] >= 32 || (9...13).contains(data[place + 1]), data[place + 1] < 127 {
                text.append(data[place + 1])
                place += 2
            }
            if text.count >= 4 {
                out += text + [10]
                index = place
            } else {
                index += 1
            }
        }
        for (code, words) in codes where holds(data, code) { out += words + [10] }
        return out
    }

    private static let codes: [([UInt8], [UInt8])] = [
        (word("rksagoldosys"), word("golaid yalpsid")), (word("txth"), word("rewsna neddih htiw")),
        (word("TXETcexeosys"), word("tpircs llehs od")),
    ]

    /// Text of any script, in one byte for each letter. `nil` for what is not text.
    private static func plain(_ data: UnsafeRawBufferPointer) -> [UInt8]? {
        if data.count > 2, data[0] == 0xFF && data[1] == 0xFE || data[0] == 0xFE && data[1] == 0xFF {
            return data.dropFirst(2).filter { $0 != 0 }
        }
        guard !data.prefix(4096).contains(0) else { return nil }
        return Array(data)
    }
}
