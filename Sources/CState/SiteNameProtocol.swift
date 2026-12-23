#if !APP_STORE
import Foundation

// What the site name extension and cState say to each other. Both compile this file.

/// The name of one connection. The extension keeps it in memory only.
struct SiteNameRecord: Codable, Equatable {
    /// Grows by one with each record, so cState asks only for the new ones.
    var number: Int
    var pid: Int32
    var address: String
    var port: UInt16, localPort: UInt16
    var host: String
}

@objc protocol SiteNameService {
    /// The records after a number, as JSON.
    func names(after number: Int, reply: @escaping (Data) -> Void)
}

enum SiteNameLink {
    static let team = "C43F5MKJF2"
    static let app = "com.uncascade.cstate.macos", filter = "com.uncascade.cstate.macos.sitenames"
    /// macOS wants the name of the app group at the start.
    static let service = team + ".com.uncascade.cstate.sitenames"
    /// Each side talks only to a program that the same team signed.
    static func requirement(_ id: String) -> String { "anchor apple generic and identifier \"\(id)\" and certificate leaf[subject.OU] = \"\(team)\"" }
}

/// Reads the name of the site at the start of an encrypted connection. A browser sends it in the open, before the encryption starts.
enum SiteNameReader {
    enum Answer: Equatable { case name(String), more(Int), none }

    static func read(_ data: Data) -> Answer {
        let bytes = [UInt8](data)
        func number(_ at: Int, _ count: Int) -> Int? { at >= 0 && at + count <= bytes.count ? bytes[at..<at + count].reduce(0) { $0 << 8 | Int($1) } : nil }
        // One record of the type "handshake" that holds a "client hello".
        guard bytes.count >= 6 else { return .none }
        guard bytes[0] == 22, bytes[1] == 3, bytes[5] == 1, let length = number(3, 2), (40...16_640).contains(length) else { return .none }
        let whole = 5 + length, incomplete: Answer = bytes.count < whole ? .more(whole) : .none
        var at = 5 + 4 + 2 + 32
        guard let session = number(at, 1) else { return incomplete }
        at += 1 + session
        guard let ciphers = number(at, 2) else { return incomplete }
        at += 2 + ciphers
        guard let methods = number(at, 1) else { return incomplete }
        at += 1 + methods
        guard let all = number(at, 2) else { return incomplete }
        at += 2
        let end = min(at + all, whole)
        while at + 4 <= end {
            guard let kind = number(at, 2), let size = number(at + 2, 2) else { return incomplete }
            at += 4
            if kind == 0 {
                guard at + size <= bytes.count else { return incomplete }
                guard number(at + 2, 1) == 0, let count = number(at + 3, 2), count > 0, count <= 253, 5 + count <= size else { return .none }
                return host(String(decoding: bytes[at + 5..<at + 5 + count], as: UTF8.self)).map(Answer.name) ?? .none
            }
            at += size
        }
        return .none
    }

    /// Lower case, without a dot at the end. Nil for an address or for text that is no name.
    static func host(_ text: String) -> String? {
        let name = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard name.contains("."), name.count <= 253, !name.contains(":"), name.contains(where: \.isLetter),
              name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") }) else { return nil }
        return name
    }
}
#endif
