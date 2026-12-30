import Foundation

/// The kind of damage, from the family of the malware or from what the file does.
public enum Harm: String, Codable, Sendable, CaseIterable {
    case adware, stealer, downloader, backdoor, miner, spy, ransom, unknown
    /// The harmless file that every scanner recognizes.
    case sample
    /// Things that are not malware, and deserve a look all the same.
    case unsigned, changed, revoked, startup, setting, running, leftover

    /// Families whose behavior is public. The names of Apple are kept beside the finding, for whoever wants to read more.
    private static let families: [(Harm, [String])] = [
        (
            .adware,
            [
                "adload", "pirrit", "bundlore", "genieo", "mughthesec", "aceinstaller", "vsearch", "conduit", "crossrider", "surfbuyer",
                "mmsearch", "searchnt", "trovi", "installcore", "macdefender", "maxofferdeal", "operatormac", "linkury", "advancedmaccleaner",
                "wizardupdate", "silverinstaller", "installimitator", "hmining", "opinionspy", "findmymac", "bnodlero", "fkcodec", "yontoo", "prxl", "atg15",
                "eleanor.adware", "chillbrowser",
            ]
        ),
        (.downloader, ["shlayer", "dolittle", "updateagent", "zuru", "rloader", "smokeloader", "loader", "dropper", "flashback", "silver", "iservice"]),
        (
            .stealer,
            [
                "atomic", "amos", "metastealer", "realst", "banshee", "cthulhu", "pureland", "keysteal", "keychainstealer", "stealer", "steal", "macstealer",
                "poseidon", "odyssey", "cuckoo", "ghostclaw", "ferret", "beavertail", "filesteal", "xcsset", "dubrobber", "proton", "macsync", "snake",
            ]
        ),
        (
            .backdoor,
            [
                "rustbucket", "kandykorn", "sugarloader", "bluenoroff", "lazarus", "applejeus", "nukesped", "smoothoperator", "3cx", "silentconnector",
                "keranger.backdoor", "tsunami", "eleanor", "komplex", "xagent", "hiddenlotus", "mokes", "oceanlotus", "gimmick", "macma", "sysjoker", "geacon",
                "jokerspy", "chromepatch", "leverage", "revir", "imuler", "hellrts", "macontrol", "sabpab", "olyx", "morcut", "devilrobber", "netwire", "calisto",
                "coldzero", "rootpipe", "ventir", "wirelurker", "spectralblur", "nightdoor", "macc", "evilosx", "empyre", "cobaltstrike", "sliver", "mythic", "poolrat",
                "backdoor", "rat.",
            ]
        ),
        (.spy, ["cloudmensis", "snowdrift", "fruitfly", "lightspy", "bluetop", "finspy", "spy", "pegasus", "xslcmd", "mughunter", "crisis"]),
        (.miner, ["honkbox", "coinminer", "miner", "cpumeaner", "lamepyre", "bird", "osaminer", "creativeupdate", "loudminer", "kpot"]),
        (.ransom, ["keranger", "filecoder", "evilquest", "thiefquest", "lockbit", "patcher", "turtleransom", "ransom"]),
    ]

    /// - Parameter name: as Apple writes it, in `MACOS.ADLOAD.A` or `XProtect_MACOS_ADLOAD_A`.
    public static func family(_ name: String) -> Harm {
        let name = name.lowercased()
        return families.first { $0.1.contains(where: name.contains) }?.0 ?? .unknown
    }
}

/// What a finding means for somebody who never heard of malware: what it is, how sure Brisa is, what it could do and what
/// to do now.
public struct Meaning: Sendable, Equatable {
    public let what, sure, could, now: String
}

extension Finding {
    public var meaning: Meaning { Meaning(what: what, sure: sure, could: could, now: now) }

    private var what: String {
        switch harm {
        case .adware: "Adware. It lives from showing you ads."
        case .stealer: "A thief of passwords. It runs once, takes what it finds and sends it away."
        case .downloader: "A door for other malware. It arrives small and brings the rest."
        case .backdoor: "A back door. Whoever made it can use this Mac from far away."
        case .miner: "A miner. It uses your Mac and your electricity to make money for others."
        case .spy: "A spy. It watches what you do."
        case .ransom: "It locks your files and asks for money to open them."
        case .unknown: level == .malware ? "Malware that is already known." : "Something out of the ordinary."
        case .sample: "A test file. It is harmless, and it exists only to check that a scan works."
        case .unsigned: "An app that nobody signed."
        case .changed: "An app that changed after its maker signed it."
        case .revoked: "An app whose maker lost the trust of Apple."
        case .startup: "A program that opens by itself."
        case .setting: "A setting of this Mac that programs also use to hide or to stay."
        case .running: "A program that is open now."
        case .leftover: "What stayed behind when a program was removed."
        }
    }

    private var sure: String {
        switch (source, level) {
        case (_, _) where harm == .sample: "Certain. It is the file that every scanner recognizes."
        case (.apple, _): "Very sure. It matches what Apple keeps on every Mac about malware."
        case (.clam, _): "Sure. ClamAV recognized it. It is right almost always."
        case (.signature, .malware): "Very sure. Apple itself took the trust away."
        case (.brisa, .malware): "Almost sure. Honest programs do not do these things together."
        case (_, .malware): "Almost sure. Everything about it points to malware."
        case (_, .suspicious): "Not sure. It may be honest, and you are the one who can tell."
        case (_, .notice) where harm == .leftover: "Sure. The file it opens is not there."
        case (_, .notice): "It is probably fine. It is here so that you know."
        }
    }

    private var could: String {
        switch harm {
        case .adware: "Change the page and the search of the browser, open ads and follow what you visit."
        case .stealer: "Take passwords, open sessions, cards and wallets, and enter your accounts."
        case .downloader: "Install anything without asking, today or later."
        case .backdoor: "See your files, your screen and what you type, and install more."
        case .miner: "Make the Mac hot and slow, and wear it out."
        case .spy: "Copy messages, files, what you type and what is on the screen."
        case .ransom: "Make your documents impossible to open."
        case .sample: "Nothing."
        case .unknown: level == .malware ? "It depends on the kind. None of them is good for you." : "Maybe nothing. It depends on where it came from."
        case .unsigned: "Anything an app can do, and there is nobody to answer for it."
        case .changed: "Do something its maker did not put there. A damaged download looks the same."
        case .revoked: "Harm you. Apple does this when an app is used to do it."
        case .startup: "Work in the background every day without you noticing."
        case .setting: "Change where the internet takes you, or what opens with the Mac."
        case .running: "Work without being seen."
        case .leftover: "Nothing. macOS tries to open it and finds nothing."
        }
    }

    private var now: String {
        switch (level, harm) {
        case (_, .sample): "Nothing, or remove it when your test is over."
        case (.malware, .stealer):
            "Put it in quarantine. If you opened it, change your passwords from another device, starting with your e-mail."
        case (.malware, .setting): "Ask for help, or open the place where it is and take it out."
        case (.malware, _): "Put it in quarantine. If you opened it, restart the Mac and make a full scan."
        case (.suspicious, .setting): "If you do not know why it is there, take it out. If you put it there, tell Brisa that you trust it."
        case (.suspicious, .running): "If you do not know it, stop it in Processes and make a scan."
        case (.suspicious, _): "If you do not remember it, put it in quarantine. You can give it back. If you know it, tell Brisa that you trust it."
        case (.notice, .leftover): "Nothing, or move it to the Trash."
        case (.notice, _): "Nothing, if you know what it is."
        }
    }
}
