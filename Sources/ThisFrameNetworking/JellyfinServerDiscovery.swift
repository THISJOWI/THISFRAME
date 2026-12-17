import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// A Jellyfin server announced on the local network.
public struct DiscoveredServer: Identifiable, Equatable, Sendable {
    /// Server id from the announcement (falls back to the URL).
    public let id: String
    public let name: String
    public let url: URL

    public init(id: String, name: String, url: URL) {
        self.id = id
        self.name = name
        self.url = url
    }
}

public protocol JellyfinServerDiscovering: Sendable {
    /// Broadcasts the Jellyfin client-discovery probe and collects the
    /// announcements arriving within `timeout` seconds.
    func discover(timeout: TimeInterval) async -> [DiscoveredServer]
}

/// UDP broadcast discovery on port 7359, the protocol Jellyfin clients use:
/// send `Who is JellyfinServer?` to the broadcast address and each server
/// answers with a JSON payload carrying its address, id and name.
public struct JellyfinServerDiscovery: JellyfinServerDiscovering {
    public static let udpPort: UInt16 = 7359
    public static let probeMessage = "Who is JellyfinServer?"

    public init() {}

    public func discover(timeout: TimeInterval = 2.5) async -> [DiscoveredServer] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: Self.broadcast(timeout: timeout))
            }
        }
    }

    // MARK: - Wiring

    #if canImport(Darwin)
    private static func broadcast(timeout: TimeInterval) -> [DiscoveredServer] {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return [] }
        defer { close(fd) }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        // Short receive timeout: the loop below re-checks the deadline so a
        // silent network never blocks longer than requested.
        var receiveTimeout = timeval(tv_sec: 0, tv_usec: 250_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &receiveTimeout, socklen_t(MemoryLayout<timeval>.size))

        let message = Array(probeMessage.utf8)

        // One probe per interface broadcast address: 255.255.255.255 is
        // dropped by many routers/phones, while 192.168.x.255 always reaches
        // the LAN the device is actually on.
        func probe() {
            for address in broadcastAddresses() {
                var target = sockaddr_in()
                target.sin_family = sa_family_t(AF_INET)
                target.sin_port = udpPort.bigEndian
                target.sin_addr = address
                _ = message.withUnsafeBytes { bytes in
                    withUnsafePointer(to: &target) { pointer in
                        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                            sendto(fd, bytes.baseAddress, bytes.count, 0, sockaddrPointer,
                                   socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                }
            }
        }

        probe()

        var found: [String: DiscoveredServer] = [:]
        var buffer = [UInt8](repeating: 0, count: 8192)
        let deadline = Date().addingTimeInterval(timeout)
        var lastProbe = Date()

        while Date() < deadline {
            // Re-probe periodically: a single lost datagram would otherwise
            // leave the list empty.
            if Date().timeIntervalSince(lastProbe) > 0.75 {
                lastProbe = Date()
                probe()
            }

            var source = sockaddr_in()
            var sourceLength = socklen_t(MemoryLayout<sockaddr_in>.size)
            let received = buffer.withUnsafeMutableBytes { bytes in
                withUnsafeMutablePointer(to: &source) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                        recvfrom(fd, bytes.baseAddress, bytes.count, 0, address, &sourceLength)
                    }
                }
            }
            guard received > 0 else { continue }

            let data = Data(buffer.prefix(received))
            if let server = decode(data) {
                // Same server can answer on several interfaces/ports.
                found[server.url.absoluteString.lowercased()] = server
            }
        }

        return found.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// Every IPv4 broadcast address of an up interface, plus the limited
    /// broadcast as a last resort.
    private static func broadcastAddresses() -> [in_addr] {
        var addresses: [in_addr] = [in_addr(s_addr: INADDR_BROADCAST)]
        var seen: Set<UInt32> = [UInt32(INADDR_BROADCAST)]

        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let first = interfaces else { return addresses }
        defer { freeifaddrs(interfaces) }

        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            defer { pointer = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard flags & IFF_UP != 0,
                  flags & IFF_BROADCAST != 0,
                  let address = current.pointee.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET),
                  let destination = current.pointee.ifa_dstaddr
            else { continue }

            let broadcast = destination
                .withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
            guard broadcast != 0, seen.insert(broadcast).inserted else { continue }
            addresses.append(in_addr(s_addr: broadcast))
        }
        return addresses
    }
    #else
    private static func broadcast(timeout: TimeInterval) -> [DiscoveredServer] { [] }
    #endif

    // MARK: - Payload

    /// Raw announcement. Jellyfin versions differ: some send a ready
    /// `Address`, older ones split it into `Address` + `HttpPort`/`HttpsPort`.
    private struct Announcement: Decodable {
        let address: String?
        let endpointAddress: String?
        let id: String?
        let name: String?
        let httpPort: Int?
        let httpsPort: Int?

        enum CodingKeys: String, CodingKey {
            case address = "Address"
            case endpointAddress = "EndpointAddress"
            case id = "Id"
            case name = "Name"
            case httpPort = "HttpPort"
            case httpsPort = "HttpsPort"
        }
    }

    /// Parse one UDP announcement. Internal for tests.
    static func decode(_ data: Data) -> DiscoveredServer? {
        guard let payload = try? JSONDecoder().decode(Announcement.self, from: data) else {
            return nil
        }
        guard let announced = payload.address ?? payload.endpointAddress, !announced.isEmpty else {
            return nil
        }
        var raw = announced
        if !raw.contains("://") { raw = "http://" + raw }

        guard var components = URLComponents(string: raw) else { return nil }
        if components.port == nil {
            // Prefer the secure port only when the announcement says the
            // address itself is https.
            let secure = components.scheme?.lowercased() == "https"
            components.port = secure ? (payload.httpsPort ?? payload.httpPort) : (payload.httpPort ?? payload.httpsPort)
        }
        components.path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = components.url else { return nil }

        let name = payload.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        return DiscoveredServer(
            id: payload.id ?? url.absoluteString,
            name: (name?.isEmpty == false ? name! : (url.host ?? "Servidor Jellyfin")),
            url: url
        )
    }
}
