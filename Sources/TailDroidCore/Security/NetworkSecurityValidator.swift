import Darwin
import Foundation

/// Validates IP addresses, hostnames, and ADB targets against TailDroid's network security policy.
///
/// Remote ADB (port 5555 or wireless debugging ports) is restricted to Tailscale CGNAT/ULA addresses
/// or RFC 1918 / link-local private LAN IPv4 addresses. Public IP addresses and non-Tailscale
/// hostnames are rejected to prevent accidental exposure of ADB over the public internet.
public enum NetworkSecurityValidator {
    /// Returns `true` if `ip` is an IPv4 address within Tailscale's CGNAT range (`100.64.0.0/10`:
    /// first octet `100`, second octet `64...127`).
    public static func isTailscaleIPv4(_ ip: String) -> Bool {
        guard let octets = parseIPv4Octets(ip) else {
            return false
        }
        return octets.0 == 100 && (64...127).contains(octets.1)
    }

    /// Returns `true` if `ip` is an IPv6 address within Tailscale's ULA prefix (`fd7a:115c:a1e0::/48`).
    public static func isTailscaleIPv6(_ ip: String) -> Bool {
        guard let bytes = parseIPv6Bytes(ip) else {
            return false
        }
        return bytes[0] == 0xfd
            && bytes[1] == 0x7a
            && bytes[2] == 0x11
            && bytes[3] == 0x5c
            && bytes[4] == 0xa1
            && bytes[5] == 0xe0
    }

    /// Returns `true` if `ip` is a private LAN or link-local IPv4 address:
    /// `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, or `169.254.0.0/16`.
    public static func isPrivateLANIPv4(_ ip: String) -> Bool {
        guard let octets = parseIPv4Octets(ip) else {
            return false
        }
        switch octets.0 {
        case 10:
            return true
        case 172:
            return (16...31).contains(octets.1)
        case 192:
            return octets.1 == 168
        case 169:
            return octets.1 == 254
        default:
            return false
        }
    }

    /// Returns `true` if `ip` is an IPv4 loopback address (`127.0.0.0/8`) or IPv6 loopback (`::1`).
    public static func isLoopback(_ ip: String) -> Bool {
        if let octets = parseIPv4Octets(ip) {
            return octets.0 == 127
        }
        if let bytes = parseIPv6Bytes(ip) {
            return bytes[0..<15].allSatisfy { $0 == 0 } && bytes[15] == 1
        }
        return false
    }

    /// Validates an ADB target host (with optional `:port` suffix) for the given connection mode.
    ///
    /// - `.tailscale`: Allows only Tailscale IPv4 (`100.64.0.0/10`) or Tailscale IPv6 (`fd7a:115c:a1e0::/48`) addresses.
    /// - `.localWiFi`: Allows only private LAN IPv4 addresses (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, `169.254.0.0/16`).
    /// - `.usb`: Allows USB serial identifiers (rejects IPv4/IPv6 network addresses and `host:port` targets).
    /// - `.disconnected`: Always throws `TailDroidError.invalidInput`.
    public static func validateRemoteADBHost(_ host: String, mode: ConnectionMode) throws {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw TailDroidError.invalidInput(field: "host", reason: "Host cannot be empty.")
        }

        switch mode {
        case .disconnected:
            throw TailDroidError.invalidInput(
                field: "mode",
                reason: "Cannot validate an ADB host when connection mode is disconnected."
            )

        case .usb:
            if trimmed.contains(":") || parseIPv4Octets(trimmed) != nil || parseIPv6Bytes(trimmed) != nil {
                throw TailDroidError.invalidInput(
                    field: "host",
                    reason: "USB mode requires a device serial, not a network address '\(trimmed)'."
                )
            }
            return

        case .tailscale:
            let (extractedHost, port) = try splitHostAndPort(trimmed)
            if let port, !(1...65535).contains(port) {
                throw TailDroidError.invalidInput(
                    field: "port",
                    reason: "Port \(port) is out of valid range (1...65535)."
                )
            }
            guard isTailscaleIPv4(extractedHost) || isTailscaleIPv6(extractedHost) else {
                throw TailDroidError.invalidInput(
                    field: "host",
                    reason: "Host '\(extractedHost)' is not a valid Tailscale IPv4 (100.64.0.0/10) or IPv6 (fd7a:115c:a1e0::/48) address."
                )
            }

        case .localWiFi:
            let (extractedHost, port) = try splitHostAndPort(trimmed)
            if let port, !(1...65535).contains(port) {
                throw TailDroidError.invalidInput(
                    field: "port",
                    reason: "Port \(port) is out of valid range (1...65535)."
                )
            }
            guard isPrivateLANIPv4(extractedHost) else {
                throw TailDroidError.invalidInput(
                    field: "host",
                    reason: "Host '\(extractedHost)' is not a private LAN IPv4 address."
                )
            }
        }
    }

    // MARK: - Private Helpers

    private static func splitHostAndPort(_ value: String) throws -> (host: String, port: Int?) {
        // Bracketed IPv6, e.g. "[fd7a:115c:a1e0::1]:5555" or "[fd7a:115c:a1e0::1]"
        if value.hasPrefix("[") {
            guard let closeBracket = value.firstIndex(of: "]") else {
                throw TailDroidError.invalidInput(field: "host", reason: "Malformed bracketed IPv6 host '\(value)'.")
            }
            let inner = String(value[value.index(after: value.startIndex)..<closeBracket])
            let remainder = value[value.index(after: closeBracket)...]
            if remainder.isEmpty {
                return (inner, nil)
            }
            guard remainder.hasPrefix(":") else {
                throw TailDroidError.invalidInput(field: "host", reason: "Unexpected characters after ']' in '\(value)'.")
            }
            let portString = String(remainder.dropFirst())
            guard let port = Int(portString) else {
                throw TailDroidError.invalidInput(field: "port", reason: "Invalid port '\(portString)' in '\(value)'.")
            }
            return (inner, port)
        }

        // Bare IPv6 has two or more colons; single colon indicates host:port
        let colonCount = value.reduce(into: 0) { count, char in
            if char == ":" { count += 1 }
        }
        if colonCount == 1, let colonIndex = value.firstIndex(of: ":") {
            let hostPart = String(value[..<colonIndex])
            let portString = String(value[value.index(after: colonIndex)...])
            guard !hostPart.isEmpty, let port = Int(portString) else {
                throw TailDroidError.invalidInput(field: "host", reason: "Malformed host:port '\(value)'.")
            }
            return (hostPart, port)
        }

        return (value, nil)
    }

    private static func parseIPv4Octets(_ ip: String) -> (UInt8, UInt8, UInt8, UInt8)? {
        let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var addr = in_addr()
        let result = trimmed.withCString { cStr in
            inet_pton(AF_INET, cStr, &addr)
        }
        guard result == 1 else { return nil }
        let value = UInt32(bigEndian: addr.s_addr)
        let b0 = UInt8((value >> 24) & 0xff)
        let b1 = UInt8((value >> 16) & 0xff)
        let b2 = UInt8((value >> 8) & 0xff)
        let b3 = UInt8(value & 0xff)
        return (b0, b1, b2, b3)
    }

    private static func parseIPv6Bytes(_ ip: String) -> [UInt8]? {
        let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("%") else { return nil }
        var addr = in6_addr()
        let result = trimmed.withCString { cStr in
            inet_pton(AF_INET6, cStr, &addr)
        }
        guard result == 1 else { return nil }
        return withUnsafeBytes(of: &addr) { Array($0) }
    }
}
