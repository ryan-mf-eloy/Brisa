import Foundation

/// A few rules of Brisa for programs, in the same language as the ones of Apple and read by the same engine. Each one asks
/// for several signs together. As in `Habits`, the words are kept backwards.
public enum OwnRules {
    struct Rule: Sendable {
        let id, name, reason: String
        let harm: Harm
        let level: Finding.Level
        let words: [(String, String)]
        let condition: String
    }

    static let prefix = "Brisa_"
    public static var count: Int { all.count }

    static let all = [
        Rule(
            id: "Brisa_Thief", name: "Password stealer", reason: "Asks for your password in a false window and looks for your secrets.",
            harm: .stealer, level: .malware,
            words: [
                ("a1", "rewsna neddih"), ("a2", "golaid yalpsid"), ("b1", "ylnohtua-"), ("b2", "lanimreT llallik"),
                ("c1", "bd-niahcyek.nigol"), ("c2", "egarotS efaS"), ("d1", "murtcelE"), ("d2", "sudoxE"),
                ("d3", "eviL regdeL"), ("d4", "imonioC"), ("d5", "etiuS rozerT"),
            ], condition: "all of ($a*) and ((any of ($b*) and any of ($c*)) or 3 of ($d*)) and filesize < 80MB"),
        Rule(
            id: "Brisa_Hidden_Script", name: "Hidden AppleScript", reason: "Carries an AppleScript written in code, so that nobody reads it.",
            harm: .downloader, level: .suspicious, words: [("a", "0235145546371664")], condition: "$a and filesize < 40MB"),
        Rule(
            id: "Brisa_Miner", name: "Cryptocurrency miner", reason: "Uses the Mac to make cryptocurrency.", harm: .miner, level: .suspicious,
            words: [
                ("a1", "//:pct+mutarts"), ("a2", "//:lss+mutarts"), ("b1", "level-etanod"), ("b2", "xmodnar"),
                ("b3", "thginotpyrc"), ("b4", "hsahecin"),
            ], condition: "any of ($a*) and 2 of ($b*)"),
        Rule(
            id: "Brisa_Door", name: "Remote control", reason: "Opens a way for another computer to give orders.", harm: .backdoor,
            level: .suspicious, words: [("a1", "/pct/ved/"), ("b1", "i- hsab"), ("b2", "i- hs"), ("c1", "1&>0")],
            condition: "$a1 and any of ($b*) and $c1 and filesize < 40MB"),
    ]

    /// Written only in the memory, and right before it is read.
    public static var source: String {
        var text = """

            private rule Brisa_Program {
                condition: uint32(0) == 0xfeedface or uint32(0) == 0xfeedfacf or uint32be(0) == 0xcafebabe or uint32be(0) == 0xcafebabf
            }

            """
        for rule in all {
            text += "rule \(rule.id) { strings:"
            for (name, word) in rule.words { text += " $\(name) = \"\(String(word.reversed()))\" nocase" }
            text += " condition: Brisa_Program and \(rule.condition) }\n"
        }
        return text
    }

    static func finding(_ id: String, _ path: String) -> Finding? {
        guard let rule = all.first(where: { $0.id == id }) else { return nil }
        return Finding(path: path, name: rule.name, level: rule.level, reason: rule.reason, source: .brisa, harm: rule.harm, evidence: [rule.reason])
    }
}
