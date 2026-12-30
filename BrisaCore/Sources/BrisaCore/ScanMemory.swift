import FileProbe
import Foundation

/// Remembers which files were read whole and were clean, so that the next scan reads only what changed. A file is the same
/// when its number on the disk, its size and its two dates are. macOS writes the second date by itself at each change, and
/// programs cannot choose it. No name and no path is kept, and everything is forgotten when the rules change.
public final class ScanMemory: @unchecked Sendable {
    private let lock = NSLock()
    private let rules: UInt64
    private let key: (UInt64, UInt64)
    private var known = Set<UInt64>()
    private var fresh = Set<UInt64>()
    static let most = 6_000_000
    private static let magic = Data("BRISA-S1".utf8)

    /// - Parameter data: what `data(whole:)` gave before. Anything else is an empty memory.
    public init(rules: UInt64, data: Data? = nil) {
        self.rules = rules
        if let data, data.count >= 32, data.count % 8 == 0, data.prefix(8) == Self.magic {
            let words = data.withUnsafeBytes { bytes in
                stride(from: 8, to: data.count, by: 8).map { UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: $0, as: UInt64.self)) }
            }
            if words[0] == rules {
                key = (words[1], words[2])
                known = Set(words.dropFirst(3).prefix(Self.most))
                return
            }
        }
        // A key of this Mac, so that nobody can prepare a file that looks like another one.
        key = (.random(in: .min ... .max), .random(in: .min ... .max))
    }

    public var count: Int { lock.withLock { known.union(fresh).count } }

    /// - Parameter kind: separates what was checked in different ways, as a file and an archive that was opened.
    private func mark(_ info: BrisaStat, _ kind: UInt64) -> UInt64 {
        Self.hash([UInt64(bitPattern: info.inode), UInt64(bitPattern: info.bytes), UInt64(bitPattern: info.modified), UInt64(bitPattern: info.changed), kind], key)
    }
    func knows(_ info: BrisaStat, _ kind: UInt64 = 0) -> Bool {
        let mark = mark(info, kind)
        return lock.withLock {
            guard known.contains(mark) else { return fresh.contains(mark) }
            fresh.insert(mark)
            return true
        }
    }
    func keep(_ info: BrisaStat, _ kind: UInt64 = 0) {
        let mark = mark(info, kind)
        lock.withLock { if fresh.count < Self.most { fresh.insert(mark) } }
    }

    /// An archive, an installer or an image that was opened, with everything inside read and clean.
    public func knows(parcel path: String) -> Bool { Self.info(path).map { knows($0, 1) } ?? false }
    public func keep(parcel path: String, _ before: Before?) {
        // It may have changed while it was open.
        guard let info = Self.info(path), let before, before == Before(info) else { return }
        keep(info, 1)
    }
    public struct Before: Sendable, Equatable {
        let inode, bytes, modified, changed: Int64
        init(_ info: BrisaStat) {
            inode = info.inode
            bytes = info.bytes
            modified = info.modified
            changed = info.changed
        }
        public init?(_ path: String) {
            guard let info = ScanMemory.info(path) else { return nil }
            self.init(info)
        }
    }

    private static func info(_ path: String) -> BrisaStat? {
        var info = BrisaStat()
        return br_info(-1, path, &info) == 0 && info.regular != 0 ? info : nil
    }

    /// - Parameter whole: the scan saw everything, so what it did not see again is gone.
    public func data(whole: Bool) -> Data {
        let marks = lock.withLock { () -> Set<UInt64> in
            let all = whole ? fresh : fresh.union(known)
            return all.count > Self.most ? fresh : all
        }
        var data = Self.magic
        data.reserveCapacity(32 + marks.count * 8)
        for word in [rules, key.0, key.1] { withUnsafeBytes(of: word.littleEndian) { data.append(contentsOf: $0) } }
        for word in marks { withUnsafeBytes(of: word.littleEndian) { data.append(contentsOf: $0) } }
        return data
    }

    /// SipHash-2-4, made for this: without the key, nobody can find two inputs with the same answer.
    static func hash(_ words: [UInt64], _ key: (UInt64, UInt64)) -> UInt64 {
        var a = key.0 ^ 0x736f_6d65_7073_6575
        var b = key.1 ^ 0x646f_7261_6e64_6f6d
        var c = key.0 ^ 0x6c79_6765_6e65_7261
        var d = key.1 ^ 0x7465_6462_7974_6573
        func turn(_ value: UInt64, _ bits: UInt64) -> UInt64 { value << bits | value >> (64 - bits) }
        func round() {
            a = a &+ b
            b = turn(b, 13) ^ a
            a = turn(a, 32)
            c = c &+ d
            d = turn(d, 16) ^ c
            a = a &+ d
            d = turn(d, 21) ^ a
            c = c &+ b
            b = turn(b, 17) ^ c
            c = turn(c, 32)
        }
        for word in words + [UInt64(words.count * 8) << 56] {
            d ^= word
            round()
            round()
            a ^= word
        }
        c ^= 0xFF
        for _ in 0..<4 { round() }
        return a ^ b ^ c ^ d
    }
}
