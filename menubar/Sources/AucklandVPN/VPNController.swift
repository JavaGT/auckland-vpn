import AppKit
import Foundation
import Security
import ServiceManagement
import VPNCore

/// knobs stored in UserDefaults.
enum Prefs {
    static let autoCheckUpdates = "autoCheckUpdates"
    static let lastUpdateCheck = "lastUpdateCheck"
}

/// Bridges the SwiftUI app and the `auckland-vpn` backbone script.
@MainActor
final class VPNController: ObservableObject {
    @Published var status: VPNStatus = .disconnected(lastError: nil)
    @Published var busy = false
    @Published var busyMessage = ""
    @Published var lastError: String?
    @Published var notice: String?
    @Published var doctorChecks: [DoctorCheck] = []
    @Published var helperInstalled = false
    @Published var scriptPath: String = ""
    @Published var scriptSource = ""
    @Published var appUpdate: AppUpdate?
    @Published var scriptUpToDate: Bool?
    @Published var checkingUpdates = false
    @Published var launchAtLogin: Bool = false

    private nonisolated(unsafe) var pollTask: Task<Void, Never>?
    private nonisolated(unsafe) var wakeNotificationCenter: NotificationCenter?
    private nonisolated(unsafe) var wakeObserver: NSObjectProtocol?

    init() {
        let resolved = Self.resolveScript()
        scriptPath = resolved.path
        scriptSource = resolved.source
        launchAtLogin = (SMAppService.mainApp.status == .enabled)
        checkHelper()

        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, let self else { break }
                await self.refresh()
            }
        }

        let center = NSWorkspace.shared.notificationCenter
        wakeNotificationCenter = center
        wakeObserver = center.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refresh()
            }
        }
    }

    deinit {
        pollTask?.cancel()
        if let wakeObserver {
            wakeNotificationCenter?.removeObserver(wakeObserver)
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            lastError = "Launch at Login failed: \(error.localizedDescription)"
        }
    }

    // MARK: - Script resolution

    struct ResolvedScript {
        let path: String
        let source: String
    }

    /// Prefer the app-maintained copy (seeded from the bundle so updates
    /// never touch the signed app); fall back to a system-installed copy.
    static func resolveScript() -> ResolvedScript {
        let maintained = VPNPaths.maintainedScript
        if FileManager.default.isExecutableFile(atPath: maintained) {
            return ResolvedScript(path: maintained, source: "app copy")
        }
        if let seeded = seedMaintainedScript() {
            return ResolvedScript(path: seeded, source: "app copy")
        }
        for candidate in VPNPaths.scriptCandidates {
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return ResolvedScript(path: candidate, source: "system install")
            }
        }
        return ResolvedScript(path: maintained, source: "missing")
    }

    /// Copy the bundled script into Application Support. Returns the path,
    /// or nil when the bundle has no seed (e.g. raw `swift run`).
    @discardableResult
    static func seedMaintainedScript() -> String? {
        guard let seed = Bundle.main.url(forResource: "auckland-vpn", withExtension: nil)?.path
        else { return nil }
        let dest = VPNPaths.maintainedScript
        do {
            try FileManager.default.createDirectory(
                atPath: VPNPaths.appSupportDir, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            if !FileManager.default.fileExists(atPath: dest) {
                try FileManager.default.copyItem(atPath: seed, toPath: dest)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dest)
            }
            return dest
        } catch {
            return nil
        }
    }

    /// Overwrite the maintained copy with the bundled seed.
    func restoreBundledScript() throws {
        guard let seed = Bundle.main.url(forResource: "auckland-vpn", withExtension: nil)?.path
        else { throw UpdateError.downloadFailed(VPNPaths.backboneRawURL) }
        try FileManager.default.createDirectory(
            atPath: VPNPaths.appSupportDir, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        if FileManager.default.fileExists(atPath: VPNPaths.maintainedScript) {
            try FileManager.default.removeItem(atPath: VPNPaths.maintainedScript)
        }
        try FileManager.default.copyItem(atPath: seed, toPath: VPNPaths.maintainedScript)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: VPNPaths.maintainedScript)
        let resolved = Self.resolveScript()
        scriptPath = resolved.path
        scriptSource = resolved.source
    }

    // MARK: - Running the backbone

    func runScript(_ args: [String]) async throws -> String {
        guard FileManager.default.isExecutableFile(atPath: scriptPath) else {
            throw ShellError.launchFailed(
                executable: scriptPath,
                underlying: "Backbone script not found. Reinstall the app or run the installer one-liner."
            )
        }
        return try await runChecked(scriptPath, args)
    }

    // MARK: - Status

    func refresh() async {
        do {
            let out = try await runScript(["status"])
            let parsed = VPNStatus.parse(out)
            status = parsed
            if parsed.isConnected {
                lastError = nil
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    func checkHelper() {
        guard FileManager.default.isExecutableFile(atPath: VPNPaths.helperBin) else {
            helperInstalled = false
            return
        }
        // Verify the sudoers rule actually allows it (mirrors `doctor`).
        Task.detached(priority: .utility) {
            let result = try? await run(
                "/usr/bin/sudo",
                ["-n", "-l", VPNPaths.helperBin, "start"]
            )
            let ok = result?.exitCode == 0
            await MainActor.run { self.helperInstalled = ok }
        }
    }

    // MARK: - Connect / disconnect

    func connect() async {
        guard !busy else { return }
        busy = true
        busyMessage = "Connecting…"
        lastError = nil
        notice = nil
        defer { busy = false; busyMessage = "" }
        do {
            _ = try await runScript(["start"])
            notice = "Connected."
        } catch {
            lastError = error.localizedDescription
        }
        await refresh()
    }

    func disconnect(adminFallback: Bool = true) async {
        guard !busy else { return }
        busy = true
        busyMessage = "Disconnecting…"
        lastError = nil
        defer { busy = false; busyMessage = "" }
        do {
            _ = try await runScript(["stop"])
            notice = "Disconnected."
        } catch {
            // Without the helper, never run the whole script as root:
            // terminate only the openconnect process via admin dialog.
            if adminFallback, !helperInstalled {
                do {
                    _ = try await runAsAdministrator("/usr/bin/pkill -f '[o]penconnect.*connectvpn.auckland.ac.nz'")
                    notice = "Disconnected. Install the privileged helper in Setup for passwordless disconnect."
                } catch {
                    lastError = error.localizedDescription
                }
            } else {
                lastError = error.localizedDescription
            }
        }
        await refresh()
    }

    func restart() async {
        guard !busy else { return }
        busy = true
        busyMessage = "Restarting…"
        lastError = nil
        defer { busy = false; busyMessage = "" }
        do {
            _ = try await runScript(["restart"])
            notice = "Reconnected."
        } catch {
            lastError = error.localizedDescription
        }
        await refresh()
    }

    // MARK: - Doctor

    func runDoctor() async {
        guard FileManager.default.isExecutableFile(atPath: scriptPath) else {
            lastError = ShellError.launchFailed(
                executable: scriptPath,
                underlying: "Backbone script not found. Reinstall the app or run the installer one-liner."
            ).localizedDescription
            return
        }
        do {
            let result = try await run(scriptPath, ["doctor"])
            doctorChecks = DoctorCheck.parse(result.stdout)
            if result.exitCode != 0,
               result.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                let errText = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                lastError = errText.isEmpty ? "Doctor failed (exit \(result.exitCode))." : errText
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Setup

    func ensureConfigDir() throws {
        try FileManager.default.createDirectory(
            atPath: VPNPaths.configDir, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: VPNPaths.configDir)
    }

    func currentUsername() -> String {
        guard let data = try? String(contentsOfFile: VPNPaths.configFile, encoding: .utf8) else { return "" }
        for line in data.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("VPN_USER=") {
                var v = String(t.dropFirst("VPN_USER=".count)).trimmingCharacters(in: .whitespaces)
                if (v.hasPrefix("\"") && v.hasSuffix("\"")) || (v.hasPrefix("'") && v.hasSuffix("'")) {
                    v = String(v.dropFirst().dropLast())
                }
                return v
            }
        }
        return ""
    }

    func saveUsername(_ name: String) throws {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw SetupError.emptyUsername }
        guard value.range(of: #"^[A-Za-z0-9@._-]+$"#, options: .regularExpression) != nil else {
            throw SetupError.badUsername
        }
        try ensureConfigDir()
        var kept: [String] = []
        if let existing = try? String(contentsOfFile: VPNPaths.configFile, encoding: .utf8) {
            kept = existing.split(separator: "\n", omittingEmptySubsequences: false).map(String.init).filter {
                let t = $0.trimmingCharacters(in: .whitespaces)
                return !t.hasPrefix("VPN_USER=")
            }
        }
        kept.append("VPN_USER=\(value)")
        let text = kept.joined(separator: "\n") + "\n"
        try text.write(toFile: VPNPaths.configFile, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: VPNPaths.configFile)
    }

    private func saveKeychainItem(service: String, account: String, secret: String) throws {
        guard let secretData = secret.data(using: .utf8) else {
            throw SetupError.passwordNotStored
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]

        let existingStatus = SecItemCopyMatching(query as CFDictionary, nil)
        let writeStatus: OSStatus
        if existingStatus == errSecSuccess {
            let attributesToUpdate: [String: Any] = [
                kSecValueData as String: secretData,
            ]
            writeStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        } else if existingStatus == errSecItemNotFound {
            var newItem = query
            newItem[kSecValueData as String] = secretData
            writeStatus = SecItemAdd(newItem as CFDictionary, nil)
        } else {
            writeStatus = existingStatus
        }

        guard writeStatus == errSecSuccess else {
            throw SetupError.keychainFailed(writeStatus)
        }

        // Confirm the item is present in Keychain before removing any stale fallback file.
        let verifyStatus = SecItemCopyMatching(query as CFDictionary, nil)
        guard verifyStatus == errSecSuccess else {
            throw SetupError.passwordNotStored
        }
    }

    func saveSecret(username: String, raw: String) throws {
        let stripped = raw.filter { !$0.isWhitespace }
        guard !stripped.isEmpty else { throw SetupError.emptySecret }
        let secret: String
        if stripped.hasPrefix("otpauth://") {
            secret = stripped
        } else {
            secret = "base32:" + stripped.replacingOccurrences(of: "^base32:", with: "", options: .regularExpression)
        }
        try saveKeychainItem(service: VPNPaths.keychainTOTPService, account: username, secret: secret)
        // Keychain wins: remove any stale fallback file only after Keychain write succeeds.
        try? FileManager.default.removeItem(atPath: VPNPaths.secretFile)
    }

    func savePassword(username: String, password: String) async throws {
        guard !password.isEmpty else { throw SetupError.emptyPassword }
        try saveKeychainItem(service: VPNPaths.keychainService, account: username, secret: password)
        // Same semantics as the backbone: Keychain wins, so drop any stale file only after Keychain write succeeds.
        try? FileManager.default.removeItem(atPath: VPNPaths.passwordFile)
    }

    /// Install the privileged helper: stage files via the backbone, run the
    /// staged installer as root through the native admin dialog, clean up,
    /// then verify passwordless sudo works.
    func installHelper() async throws -> String {
        let stageOut = try await runScript(["stage-sudo"])
        let stage = try parseStageOutput(stageOut)
        do {
            let adminOut = try await runAsAdministrator("/bin/sh \(shellEscape(stage.installScript))")
            try? FileManager.default.removeItem(atPath: stage.stageDir)
            let verify = try await run("/usr/bin/sudo", ["-n", "-l", VPNPaths.helperBin, "start"])
            guard verify.exitCode == 0 else {
                throw SetupError.helperVerifyFailed
            }
            checkHelper()
            return adminOut
        } catch {
            try? FileManager.default.removeItem(atPath: stage.stageDir)
            throw error
        }
    }

    // MARK: - App self-update

    var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    func checkForAppUpdate(manual: Bool = false) async {
        checkingUpdates = manual
        defer { checkingUpdates = false }
        do {
            appUpdate = try await VPNCore.checkForAppUpdate(currentVersion: appVersion)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Prefs.lastUpdateCheck)
            if manual, appUpdate == nil {
                notice = "You're on the latest version (\(appVersion))."
            }
        } catch {
            if manual {
                lastError = "Update check failed: \(error.localizedDescription)"
            }
        }
    }

    func maybeAutoCheckForUpdate() async {
        guard UserDefaults.standard.object(forKey: Prefs.autoCheckUpdates) as? Bool ?? true else { return }
        let last = UserDefaults.standard.double(forKey: Prefs.lastUpdateCheck)
        guard Date().timeIntervalSince1970 - last > 24 * 3600 else { return }
        await checkForAppUpdate()
    }

    /// Download the update asset, verify checksum and signature, swap bundles safely, and relaunch.
    func installAppUpdate(_ update: AppUpdate) async throws {
        let current = Bundle.main.bundleURL
        let parentDir = current.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parentDir.path) else {
            throw UpdateError.bundleNotWritable(parentDir.path)
        }

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AucklandVPN-update-\(ProcessInfo.processInfo.processIdentifier)")
        try? FileManager.default.removeItem(at: workDir)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        var handoffStarted = false
        defer {
            if !handoffStarted {
                try? FileManager.default.removeItem(at: workDir)
            }
        }

        let zipURL = workDir.appendingPathComponent("update.zip")
        let (tmpURL, response) = try await URLSession.shared.download(from: update.assetURL)
        guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) else {
            throw UpdateError.downloadFailed(update.assetURL)
        }
        try FileManager.default.moveItem(at: tmpURL, to: zipURL)

        if let checksumURL = update.checksumURL {
            let (csData, csResponse) = try await URLSession.shared.data(from: checksumURL)
            guard let csHTTP = csResponse as? HTTPURLResponse, (200 ..< 300).contains(csHTTP.statusCode),
                  let csText = String(data: csData, encoding: .utf8)
            else {
                throw UpdateError.downloadFailed(checksumURL)
            }
            let expected = csText
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .split(whereSeparator: { $0.isWhitespace })
                .first
                .map { String($0).lowercased() } ?? ""
            let isHex64 = expected.count == 64 && expected.allSatisfy { $0.isHexDigit }
            guard isHex64 else {
                throw UpdateError.invalidChecksumFile
            }
            let actual = try sha256Hex(of: zipURL)
            guard actual == expected else {
                throw UpdateError.checksumMismatch(expected: expected, actual: actual)
            }
        }

        let extractDir = workDir.appendingPathComponent("extracted")
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
        let ditto = try await run("/usr/bin/ditto", ["-x", "-k", zipURL.path, extractDir.path])
        guard ditto.exitCode == 0 else {
            throw UpdateError.downloadFailed(update.assetURL)
        }
        guard let newApp = try FileManager.default.contentsOfDirectory(
            at: extractDir, includingPropertiesForKeys: nil
        ).first(where: { $0.pathExtension == "app" }) else {
            throw UpdateError.noAppInArchive
        }
        // Clear quarantine so Gatekeeper doesn't block the relaunch.
        _ = try? await run("/usr/bin/xattr", ["-cr", newApp.path])

        // Verify the extracted app bundle's code signature before replacing the running app.
        let verify = try await run("/usr/bin/codesign", ["--verify", "--deep", "--strict", newApp.path])
        guard verify.exitCode == 0 else {
            let detail = (verify.stdout + "\n" + verify.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
            throw UpdateError.codeSignatureInvalid(detail)
        }

        guard FileManager.default.isWritableFile(atPath: parentDir.path) else {
            throw UpdateError.bundleNotWritable(parentDir.path)
        }

        let pid = ProcessInfo.processInfo.processIdentifier
        let currentPath = shellEscape(current.path)
        let backupPath = shellEscape(current.path + ".bak")
        let newAppPath = shellEscape(newApp.path)
        let workDirPath = shellEscape(workDir.path)
        let relaunch = """
        #!/bin/sh
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
        sleep 0.3
        rm -rf \(backupPath)
        if mv \(currentPath) \(backupPath); then
            if mv \(newAppPath) \(currentPath); then
                rm -rf \(backupPath)
                open \(currentPath)
            else
                mv \(backupPath) \(currentPath)
                open \(currentPath)
            fi
        fi
        rm -rf \(workDirPath)
        """
        let scriptURL = workDir.appendingPathComponent("relaunch.sh")
        try relaunch.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
        launcher.arguments = [scriptURL.path]
        try launcher.run()
        handoffStarted = true
        NSApp.terminate(nil)
    }

    // MARK: - Backbone script update

    func updateBackboneScript() async throws -> Bool {
        let text = try await fetchLatestBackbone()
        let changed = try await installBackboneScript(text: text, to: scriptPath)
        scriptUpToDate = !changed
        let resolved = Self.resolveScript()
        scriptPath = resolved.path
        scriptSource = resolved.source
        return changed
    }
}

enum SetupError: Error, LocalizedError {
    case emptyUsername
    case badUsername
    case emptySecret
    case emptyPassword
    case passwordNotStored
    case keychainFailed(OSStatus)
    case helperVerifyFailed

    var errorDescription: String? {
        switch self {
        case .emptyUsername: return "Enter your University username."
        case .badUsername: return "Username may only contain letters, digits, @ . _ -"
        case .emptySecret: return "Paste the TOTP secret from the MFA enrolment page."
        case .emptyPassword: return "Enter your University password."
        case .passwordNotStored: return "Could not store the password in Keychain."
        case .keychainFailed(let status):
            let msg = (SecCopyErrorMessageString(status, nil) as String?) ?? "OSStatus \(status)"
            return "Could not store password in Keychain: \(msg)"
        case .helperVerifyFailed: return "Helper installed, but passwordless sudo is not working. Try again."
        }
    }
}
