import Foundation

/// Paths mirroring the auckland-vpn backbone script, plus app-owned locations.
/// The backbone remains the single source of truth for VPN behaviour; this
/// just tells the GUI where the script keeps things.
public enum VPNPaths {
    public static var home: String { NSHomeDirectory() }

    public static var configDir: String { home + "/.config/auckland-vpn" }
    public static var configFile: String { configDir + "/config" }
    public static var secretFile: String { configDir + "/totp-secret" }
    public static var passwordFile: String { configDir + "/vpn-password" }

    public static var keychainService: String { "auckland-vpn" }
    public static var keychainTOTPService: String { "auckland-vpn-totp" }

    public static var stateDir: String {
        if let xdg = ProcessInfo.processInfo.environment["XDG_STATE_HOME"],
           !xdg.isEmpty
        {
            return xdg + "/auckland-vpn"
        }
        return home + "/.local/state/auckland-vpn"
    }

    public static var logFile: String { "/private/var/log/auckland-vpn/auckland-vpn.log" }

    public static var helperBin: String { "/private/etc/auckland-vpn/helper" }

    public static var brewCandidates: [String] {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
    }

    public static var openconnectCandidates: [String] {
        ["/opt/homebrew/bin/openconnect", "/usr/local/bin/openconnect"]
    }

    public static var scriptCandidates: [String] {
        ["/opt/homebrew/bin/auckland-vpn", "/usr/local/bin/auckland-vpn"]
    }

    // MARK: - App-owned locations

    public static var appSupportDir: String {
        home + "/Library/Application Support/Auckland VPN"
    }

    /// The script copy this app maintains (seeded from the bundle, updated
    /// from GitHub). Lives outside the signed bundle so updates never
    /// invalidate the app signature.
    public static var maintainedScript: String {
        appSupportDir + "/auckland-vpn"
    }

    // MARK: - GitHub

    public static var githubRepo: String { "JavaGT/auckland-vpn" }

    public static var backboneRawURL: URL {
        URL(string: "https://raw.githubusercontent.com/\(githubRepo)/main/auckland-vpn")!
    }

    public static func releasesAPIURL(for repo: String) -> URL {
        URL(string: "https://api.github.com/repos/\(repo)/releases?per_page=30")!
    }

    public static var releasesAPIURL: URL {
        releasesAPIURL(for: githubRepo)
    }

    public static var releaseTagPrefix: String { "menubar-v" }
    public static var releaseAssetName: String { "AucklandVPN.zip" }
}
