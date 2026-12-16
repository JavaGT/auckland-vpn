import Foundation

/// Connection state, parsed from `auckland-vpn status` output. The backbone
/// script prints exactly one of:
///   "Not connected." (+ optional "Last attempt failed: ...")
///   "Failed: authentication loop (pid 123, repeated token challenges, no tunnel) — run: auckland-vpn stop"
///   "Connecting... (pid 123)"
///   "Connected as user (pid 123)." / "Connected as user (pid 123, IP 1.2.3.4)."
public enum VPNStatus: Sendable, Equatable {
    case disconnected(lastError: String?)
    case failedAuthentication(pid: Int)
    case connecting(pid: Int)
    case connected(user: String, pid: Int, ip: String?)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    public var isConnecting: Bool {
        if case .connecting = self { return true }
        return false
    }

    public var title: String {
        switch self {
        case .disconnected: return "Not connected"
        case .failedAuthentication: return "Failed (auth loop)"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        }
    }

    public var detail: String? {
        switch self {
        case .disconnected(let lastError):
            return lastError
        case .failedAuthentication(let pid):
            return "pid \(pid) · repeated token challenges — check password/TOTP secret"
        case .connecting(let pid):
            return "pid \(pid)"
        case .connected(let user, let pid, let ip):
            if let ip {
                return "\(user) · \(ip) · pid \(pid)"
            }
            return "\(user) · pid \(pid)"
        }
    }

    public static func parse(_ output: String) -> VPNStatus {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("Not connected.") {
            var lastError: String?
            for line in text.split(separator: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("Last attempt failed:") {
                    lastError = String(trimmed.dropFirst("Last attempt failed:".count))
                        .trimmingCharacters(in: .whitespaces)
                }
            }
            return .disconnected(lastError: lastError?.isEmpty == true ? nil : lastError)
        }
        if let match = firstMatch(pattern: #"Failed: authentication loop \(pid (\d+),"#, in: text),
           let pid = Int(match)
        {
            return .failedAuthentication(pid: pid)
        }
        if let match = firstMatch(pattern: #"Connecting\.\.\. \(pid (\d+)\)"#, in: text),
           let pid = Int(match)
        {
            return .connecting(pid: pid)
        }
        if let groups = groupsMatch(
            pattern: #"Connected as (\S+) \(pid (\d+)(?:, IP ([\d.]+))?\)"#,
            in: text
        ), let pid = Int(groups[1]) {
            let ip = groups[2].isEmpty ? nil : groups[2]
            return .connected(user: groups[0], pid: pid, ip: ip)
        }
        // Unknown output: safest to report disconnected with the raw text.
        let firstLine = text.split(separator: "\n").first.map(String.init)
        return .disconnected(lastError: firstLine)
    }

    private static func firstMatch(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              m.numberOfRanges >= 2,
              let r = Range(m.range(at: 1), in: text)
        else { return nil }
        return String(text[r])
    }

    private static func groupsMatch(pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        else { return nil }
        var out: [String] = []
        for i in 1 ..< m.numberOfRanges {
            let r = m.range(at: i)
            if r.location == NSNotFound {
                out.append("")
            } else if let swiftRange = Range(r, in: text) {
                out.append(String(text[swiftRange]))
            } else {
                out.append("")
            }
        }
        return out
    }
}

/// One line of `auckland-vpn doctor` output.
public struct DoctorCheck: Sendable, Identifiable {
    public enum Kind: Sendable, Equatable {
        case ok
        case fix
        case info
    }

    public let id = UUID()
    public let kind: Kind
    public let text: String

    public init(kind: Kind, text: String) {
        self.kind = kind
        self.text = text
    }

    /// Parse full doctor output into checks.
    public static func parse(_ output: String) -> [DoctorCheck] {
        var checks: [DoctorCheck] = []
        for rawLine in output.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("OK ") {
                checks.append(DoctorCheck(kind: .ok, text: String(line.dropFirst(3))))
            } else if line.hasPrefix("FIX ") {
                checks.append(DoctorCheck(kind: .fix, text: String(line.dropFirst(4))))
            } else if line.hasPrefix("INFO ") {
                checks.append(DoctorCheck(kind: .info, text: String(line.dropFirst(5))))
            }
        }
        return checks
    }
}
