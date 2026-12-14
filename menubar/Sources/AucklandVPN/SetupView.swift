import SwiftUI
import VPNCore

/// First-run and ongoing setup: credentials, helper, health, updates.
struct SetupView: View {
    @EnvironmentObject var controller: VPNController
    @Environment(\.openWindow) private var openWindow

    @State private var username = ""
    @State private var secret = ""
    @State private var password = ""
    @State private var working: String?
    @State private var doneMessage: String?
    @State private var setupError: String?
    @State private var brewWorking = false
    @State private var brewInstalled: Bool?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                credentialsSection
                Divider()
                helperSection
                Divider()
                healthSection
                Divider()
                updatesSection
            }
            .padding(20)
        }
        .frame(width: 480, height: 560)
        .onAppear {
            username = controller.currentUsername()
            Task { await controller.runDoctor() }
            controller.checkHelper()
            Task { await checkBrew() }
        }
    }

    // MARK: - Credentials

    private var credentialsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("University credentials")
                .font(.headline)

            LabeledField(label: "UoA username", placeholder: "e.g. abc123", text: $username, secure: false)
            LabeledField(
                label: "TOTP secret",
                placeholder: "JBSWY3DPEHPK3PXP or otpauth://…",
                text: $secret, secure: true,
                help: "From the University MFA enrolment page — the secret key shown next to the QR code."
            )
            LabeledField(label: "University password", placeholder: "••••••••", text: $password, secure: true)

            HStack {
                Button("Save credentials") {
                    Task { await saveCredentials() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(working != nil)
                if working != nil {
                    ProgressView().controlSize(.small)
                }
                Spacer()
            }
            Text("Both your password and TOTP secret are stored in your macOS Keychain.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func saveCredentials() async {
        working = "Saving…"
        setupError = nil
        doneMessage = nil
        defer { working = nil }
        do {
            if !username.trimmingCharacters(in: .whitespaces).isEmpty {
                try controller.saveUsername(username)
            }
            if !secret.trimmingCharacters(in: .whitespaces).isEmpty {
                let user = controller.currentUsername()
                guard !user.isEmpty else { throw SetupError.emptyUsername }
                try controller.saveSecret(username: user, raw: secret)
                secret = ""
            }
            if !password.isEmpty {
                let user = controller.currentUsername()
                guard !user.isEmpty else { throw SetupError.emptyUsername }
                try await controller.savePassword(username: user, password: password)
                password = ""
            }
            doneMessage = "Credentials saved."
            await controller.runDoctor()
        } catch {
            setupError = error.localizedDescription
        }
    }

    // MARK: - Helper

    private var helperSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("One-click connect")
                .font(.headline)
            HStack(spacing: 8) {
                Image(systemName: controller.helperInstalled ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(controller.helperInstalled ? .green : .secondary)
                Text(controller.helperInstalled
                    ? "Helper installed — connecting won't ask for your Mac password."
                    : "Installs a root-owned helper so connects don't need your Mac password.")
                    .font(.callout)
            }
            HStack {
                Button(controller.helperInstalled ? "Reinstall helper" : "Install helper") {
                    Task { await installHelper() }
                }
                .buttonStyle(.bordered)
                .disabled(working != nil)
                Button("Test connection") {
                    Task { await controller.connect() }
                }
                .buttonStyle(.bordered)
                .disabled(working != nil || !controller.helperInstalled)
                Spacer()
            }
            if let brewInstalled, !brewInstalled {
                brewRow
            }
        }
    }

    private var brewRow: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text("openconnect is missing.")
                .font(.callout)
            Spacer()
            Button(brewWorking ? "Installing…" : "Install via Homebrew") {
                Task { await installBrewPackage() }
            }
            .disabled(brewWorking)
        }
    }

    private func installHelper() async {
        working = "Installing…"
        setupError = nil
        doneMessage = nil
        defer { working = nil }
        do {
            _ = try await controller.installHelper()
            doneMessage = "Helper installed. One-click connect is ready."
            await controller.runDoctor()
        } catch {
            setupError = error.localizedDescription
        }
    }

    private func checkBrew() async {
        if VPNPaths.openconnectCandidates.contains(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            brewInstalled = true
            return
        }
        let result = try? await run("/bin/sh", ["-c", "PATH=/opt/homebrew/bin:/usr/local/bin:$PATH command -v openconnect"])
        brewInstalled = !(result?.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    private func installBrewPackage() async {
        brewWorking = true
        defer { brewWorking = false }
        guard let brew = VPNPaths.brewCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            setupError = "Homebrew is not installed. Install it from https://brew.sh or run the CLI installer."
            return
        }
        do {
            _ = try await runChecked(brew, ["install", "openconnect"])
            await checkBrew()
            await controller.runDoctor()
        } catch {
            setupError = error.localizedDescription
        }
    }

    // MARK: - Health

    private var healthSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Health check")
                    .font(.headline)
                Spacer()
                Button("Re-check") {
                    Task { await controller.runDoctor() }
                }
                .buttonStyle(.link)
            }
            if controller.doctorChecks.isEmpty {
                Text("No checks yet.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(controller.doctorChecks) { check in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: check.kind == .ok ? "checkmark.circle.fill"
                            : check.kind == .fix ? "exclamationmark.circle.fill" : "info.circle.fill")
                            .foregroundStyle(check.kind == .ok ? .green : check.kind == .fix ? .orange : .blue)
                        Text(check.text)
                            .font(.callout)
                            .textSelection(.enabled)
                    }
                }
            }
            HStack {
                Button("View log…") {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "log")
                }
                    .buttonStyle(.link)
                Spacer()
            }
        }
    }

    // MARK: - Updates

    private var updatesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Updates")
                .font(.headline)

            HStack {
                VStack(alignment: .leading) {
                    Text("VPN script (\(controller.scriptSource))")
                        .font(.callout)
                    if controller.scriptUpToDate == true {
                        Text("Up to date.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Update script") {
                    Task { await updateScript() }
                }
                .disabled(working != nil)
                Button("Restore bundled") {
                    Task {
                        do {
                            try controller.restoreBundledScript()
                            doneMessage = "Restored the script shipped with this app."
                        } catch {
                            setupError = error.localizedDescription
                        }
                    }
                }
                .disabled(working != nil)
            }

            HStack {
                VStack(alignment: .leading) {
                    Text("Auckland VPN \(controller.appVersion)")
                        .font(.callout)
                    if let update = controller.appUpdate {
                        Text("Version \(update.version) is available.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if controller.appUpdate != nil {
                    Button("Install update") {
                        Task {
                            if let update = controller.appUpdate {
                                working = "Installing update…"
                                defer { working = nil }
                                do { try await controller.installAppUpdate(update) } catch {
                                    setupError = error.localizedDescription
                                }
                            }
                        }
                    }
                    .disabled(working != nil || controller.busy)
                } else {
                    Button(controller.checkingUpdates ? "Checking…" : "Check now") {
                        Task { await controller.checkForAppUpdate(manual: true) }
                    }
                    .disabled(controller.checkingUpdates)
                }
            }

            Toggle(
                "Check for app updates automatically",
                isOn: Binding(
                    get: { UserDefaults.standard.object(forKey: Prefs.autoCheckUpdates) as? Bool ?? true },
                    set: { UserDefaults.standard.set($0, forKey: Prefs.autoCheckUpdates) }
                )
            )

            Toggle(
                "Launch at login",
                isOn: Binding(
                    get: { controller.launchAtLogin },
                    set: { controller.setLaunchAtLogin($0) }
                )
            )

            if let done = doneMessage {
                HStack {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(done).font(.callout)
                }
            }
            if let err = setupError {
                HStack(alignment: .top) {
                    Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                    Text(err).font(.callout).textSelection(.enabled)
                }
            }
            if let err = controller.lastError {
                HStack(alignment: .top) {
                    Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                    Text(err).font(.callout).textSelection(.enabled)
                }
            }
        }
    }

    private func updateScript() async {
        working = "Updating…"
        setupError = nil
        doneMessage = nil
        defer { working = nil }
        do {
            let changed = try await controller.updateBackboneScript()
            doneMessage = changed
                ? "Script updated. If you use one-click connect, reinstall the helper above."
                : "Script is already up to date."
            await controller.runDoctor()
        } catch {
            setupError = error.localizedDescription
        }
    }
}

private struct LabeledField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    let secure: Bool
    var help: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.subheadline)
            Group {
                if secure {
                    SecureField(placeholder, text: $text)
                } else {
                    TextField(placeholder, text: $text)
                }
            }
            .textFieldStyle(.roundedBorder)
            if let help {
                Text(help)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
