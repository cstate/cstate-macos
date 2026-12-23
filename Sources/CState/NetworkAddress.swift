import Darwin
import Foundation

/// One address of the internet or of a local network. An IPv4 address inside an IPv6 one counts as IPv4.
struct NetworkAddress: Hashable {
    let isFour: Bool
    let high: UInt64, low: UInt64

    init(four: UInt32) { isFour = true; high = 0; low = UInt64(four) }
    init(high: UInt64, low: UInt64) {
        let hasFour = high == 0 && low >> 32 == 0xffff || high == 0x0064_ff9b_0000_0000 && low >> 32 == 0
        isFour = hasFour
        // macOS hides the number of the port in the address of a direct neighbour.
        self.high = hasFour ? 0 : high >> 48 == 0xfe80 ? 0xfe80 << 48 : high
        self.low = hasFour ? low & 0xffff_ffff : low
    }
    /// Such as 17.57.146.28 or fe80::1%en0.
    init?(_ text: Substring) {
        let text = String(text.prefix { $0 != "%" })
        var four = in_addr(), six = in6_addr()
        if inet_pton(AF_INET, text, &four) == 1 { self.init(four: UInt32(bigEndian: four.s_addr)) }
        else if inet_pton(AF_INET6, text, &six) == 1 {
            let (high, low) = withUnsafeBytes(of: &six) { (UInt64(bigEndian: $0.load(as: UInt64.self)), UInt64(bigEndian: $0.load(fromByteOffset: 8, as: UInt64.self))) }
            self.init(high: high, low: low)
        } else { return nil }
    }
    /// The address and the port in a `sockaddr` of the kernel.
    static func read(_ data: Data?) -> (address: NetworkAddress, port: UInt16)? {
        guard let data, data.count >= 16 else { return nil }
        return data.withUnsafeBytes { box in
            let port = UInt16(box[2]) << 8 | UInt16(box[3])
            func word(_ start: Int) -> UInt64 { (0..<8).reduce(0) { $0 << 8 | UInt64(box[start + $1]) } }
            switch Int32(box[1]) {
            case AF_INET: return (NetworkAddress(four: (4..<8).reduce(0) { $0 << 8 | UInt32(box[$1]) }), port)
            case AF_INET6 where box.count >= 24: return (NetworkAddress(high: word(8), low: word(16)), port)
            default: return nil
            }
        }
    }

    var text: String {
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        if isFour { var four = in_addr(s_addr: UInt32(truncatingIfNeeded: low).bigEndian); inet_ntop(AF_INET, &four, &buffer, socklen_t(buffer.count)) }
        else {
            var six = in6_addr()
            withUnsafeMutableBytes(of: &six) { $0.storeBytes(of: high.bigEndian, as: UInt64.self); $0.storeBytes(of: low.bigEndian, toByteOffset: 8, as: UInt64.self) }
            inet_ntop(AF_INET6, &six, &buffer, socklen_t(buffer.count))
        }
        return String(cString: buffer)
    }

    enum Place { case none, thisMac, nearby, internet }
    /// `none` is the address of a socket that waits for anybody.
    var place: Place {
        if isFour {
            let a = UInt8(low >> 24 & 0xff), b = UInt8(low >> 16 & 0xff)
            if low == 0 { return .none }
            if a == 127 { return .thisMac }
            // Home and office networks, the range of Tailscale and of phone networks, direct neighbours, and messages to all.
            let isNear = a == 10 || a == 192 && b == 168 || a == 172 && (16...31).contains(b) || a == 100 && (64...127).contains(b) || a == 169 && b == 254 || a >= 224
            return isNear ? .nearby : .internet
        }
        if high == 0, low == 0 { return .none }
        if high == 0, low == 1 { return .thisMac }
        let first = high >> 56
        return first == 0xfc || first == 0xfd || first == 0xff || high >> 54 == 0x3fa ? .nearby : .internet
    }
}

/// Which company runs an address. The list is in the app, so cState asks nobody.
/// IP to ASN Lite by DB-IP, https://db-ip.com, CC BY 4.0. build-address-owners.mjs makes the file and says what is in it.
final class AddressOwners: @unchecked Sendable {
    static let shared = AddressOwners(url: Bundle.main.url(forResource: "address-owners", withExtension: "bin"))
    private let data: Data
    private let names: Int, fours: Int, sixes: Int
    /// The year and the month of the list, such as 202612.
    let month: Int
    private let sixStart, fourStart, fourName, sixName, nameStart, text: Int

    /// The file stays on the disk. macOS reads only the parts that a search touches.
    init(url: URL?) {
        let file = url.flatMap { try? Data(contentsOf: $0, options: .alwaysMapped) } ?? Data()
        func word(_ i: Int) -> Int { file.count >= 32 ? Int(file.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self) }.littleEndian) : 0 }
        let isGood = file.count >= 32 && file.prefix(4) == Data("CSAO".utf8) && word(1) == 1
        names = isGood ? word(3) : 0; fours = isGood ? word(4) : 0; sixes = isGood ? word(5) : 0; month = isGood ? word(2) : 0
        sixStart = 32; fourStart = sixStart + sixes * 8; fourName = fourStart + fours * 4; sixName = fourName + fours * 4; nameStart = sixName + sixes * 4; text = nameStart + (names + 1) * 4
        data = isGood && file.count == text + word(6) ? file : Data()
    }
    var isEmpty: Bool { data.isEmpty }

    func company(_ address: NetworkAddress) -> String? {
        guard !data.isEmpty else { return nil }
        return data.withUnsafeBytes { box in
            func four(_ at: Int) -> UInt32 { box.loadUnaligned(fromByteOffset: at, as: UInt32.self).littleEndian }
            /// The last row that starts at or before the address.
            func row(_ count: Int, _ isAfter: (Int) -> Bool) -> Int? {
                var from = 0, to = count
                while from < to { let middle = (from + to) / 2; if isAfter(middle) { to = middle } else { from = middle + 1 } }
                return from > 0 ? from - 1 : nil
            }
            let name: Int
            if address.isFour {
                let wanted = UInt32(truncatingIfNeeded: address.low)
                guard let found = row(fours, { four(fourStart + $0 * 4) > wanted }) else { return nil }
                name = Int(four(fourName + found * 4))
            } else {
                guard let found = row(sixes, { box.loadUnaligned(fromByteOffset: sixStart + $0 * 8, as: UInt64.self).littleEndian > address.high }) else { return nil }
                name = Int(four(sixName + found * 4))
            }
            guard name > 0, name < names else { return nil }
            let start = text + Int(four(nameStart + name * 4)), end = text + Int(four(nameStart + (name + 1) * 4))
            guard start <= end, end <= box.count else { return nil }
            return String(decoding: box[start..<end], as: UTF8.self)
        }
    }
}
