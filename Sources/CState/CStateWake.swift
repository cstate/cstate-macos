import Darwin
import Foundation

// Wake a sleeping Mac from another Mac on the same network. A sleeping Mac cannot read a command, so an awake Mac sends a
// Wake-on-LAN packet for it. Each Mac reports what that takes: the hardware address of its network port, its network and
// broadcast address, and whether "Wake for network access" is on. It works best over an Ethernet cable and on power.

enum CStateWake {
    private static var cachedWakeSetting: (value: Bool?, at: Date) = (nil, .distantPast)

    /// The first wired or Wi-Fi port with an IPv4 address. Nil when the Mac has no such port.
    static func info() -> CompanionWakeInfo? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var hardware: [String: String] = [:]
        var ipv4: [String: (address: UInt32, mask: UInt32)] = [:]
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            let name = String(cString: entry.ifa_name)
            guard name.hasPrefix("en"), let address = entry.ifa_addr, entry.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            switch Int32(address.pointee.sa_family) {
            case AF_LINK:
                let link = UnsafeRawPointer(address).assumingMemoryBound(to: sockaddr_dl.self).pointee
                guard link.sdl_alen == 6, let offset = MemoryLayout<sockaddr_dl>.offset(of: \sockaddr_dl.sdl_data) else { continue }
                let start = UnsafeRawPointer(address).advanced(by: offset + Int(link.sdl_nlen))
                let bytes = (0..<6).map { start.load(fromByteOffset: $0, as: UInt8.self) }
                guard bytes.contains(where: { $0 != 0 }) else { continue }
                hardware[name] = bytes.map { String(format: "%02x", $0) }.joined(separator: ":")
            case AF_INET:
                guard let mask = entry.ifa_netmask else { continue }
                let ip = UnsafeRawPointer(address).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr.s_addr
                let netmask = UnsafeRawPointer(mask).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr.s_addr
                ipv4[name] = (UInt32(bigEndian: ip), UInt32(bigEndian: netmask))
            default: break
            }
        }
        // en0 first: the built-in port. Then the others by name.
        guard let name = ipv4.keys.filter({ hardware[$0] != nil }).sorted(by: { ($0 == "en0" ? "" : $0) < ($1 == "en0" ? "" : $1) }).first,
              let address = ipv4[name], let mac = hardware[name] else { return nil }
        let network = address.address & address.mask
        let broadcast = network | ~address.mask
        let prefix = address.mask.nonzeroBitCount
        return CompanionWakeInfo(hardwareAddress: mac, broadcast: dotted(broadcast), network: "\(dotted(network))/\(prefix)", enabled: wakeSetting())
    }

    /// "Wake for network access", from pmset. Read at most every 10 minutes. Nil when macOS does not say.
    private static func wakeSetting() -> Bool? {
        if Date().timeIntervalSince(cachedWakeSetting.at) < 600 { return cachedWakeSetting.value }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        var value: Bool?
        if (try? process.run()) != nil {
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
                let words = line.split(separator: " ", omittingEmptySubsequences: true)
                if words.first == "womp", words.count > 1 { value = words[1] == "1" }
            }
        }
        cachedWakeSetting = (value, Date())
        return value
    }

    /// Sends the magic packet: 6 bytes of FF, then the hardware address 16 times, to UDP ports 9 and 7 of the broadcast address.
    static func send(hardwareAddress: String, broadcast: String) throws {
        let parts = hardwareAddress.split(separator: ":").compactMap { UInt8($0, radix: 16) }
        guard parts.count == 6 else { throw RemoteEnergyError.unavailable("The hardware address of that Mac is not valid.") }
        var target = in_addr()
        guard inet_pton(AF_INET, broadcast, &target) == 1 else { throw RemoteEnergyError.unavailable("The network address of that Mac is not valid.") }
        let packet = [UInt8](repeating: 0xff, count: 6) + Array([[UInt8]](repeating: parts, count: 16).joined())
        let socket = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard socket >= 0 else { throw RemoteEnergyError.unavailable("cState could not open a network socket.") }
        defer { close(socket) }
        var on: Int32 = 1
        setsockopt(socket, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size))
        var sent = false
        for port in [UInt16(9), 7] {
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = port.bigEndian
            address.sin_addr = target
            let result = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { target in
                    packet.withUnsafeBytes { bytes in sendto(socket, bytes.baseAddress, bytes.count, 0, target, socklen_t(MemoryLayout<sockaddr_in>.size)) }
                }
            }
            if result == packet.count { sent = true }
        }
        guard sent else { throw RemoteEnergyError.unavailable("macOS did not send the wake packet. Allow cState on the local network in System Settings, Privacy & Security.") }
    }

    private static func dotted(_ value: UInt32) -> String {
        [24, 16, 8, 0].map { String((value >> UInt32($0)) & 0xff) }.joined(separator: ".")
    }
}
