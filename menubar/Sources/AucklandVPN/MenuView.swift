import SwiftUI
import VPNCore

struct MenuView: View {
    @EnvironmentObject var controller: VPNController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            statusHeader

            if controller.busy {
                HStack {
                    ProgressView()
                        .controlSize(.small)
                    Text(controller.busyMessage)
                        .foregroundStyle(.secondary)
                }
            } else {
                mainButton
            }

            if !controller.helperInstalled {
                helperWarning
            }

            if let error = controller.lastError {
                errorBox(error)
            } else if let notice = controller.notice {
                noticeBox(notice)
            }

            Divider()

            if let update = controller.appUpdate {
                Button {
                    Task { await installUpdate(update) }
                } label: {
                    Label("Update to \(update.version)", systemImage: "arrow.down.circle.fill")
                }
            }

            HStack {
                Button("Setup…") {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "setup")
                }
                Button("Log") {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "log")
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.link)

            Text("Auckland VPN \(controller.appVersion) · \(controller.scriptSource)")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .frame(width: 320)
        .task {
            await controller.refresh()
            await controller.maybeAutoCheckForUpdate()
        }
    }

    // MARK: - Sections

    private var statusHeader: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(statusColor)
                .frame(width: 12, height: 12)
            VStack(alignment: .leading, spacing: 1) {
                Text(controller.status.title)
                    .font(.headline)
                if let detail = controller.status.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospaced()
                        .lineLimit(2)
                }
            }
            Spacer()
            Button {
                Task { await controller.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Refresh status")
        }
    }

    private var statusColor: Color {
        switch controller.status {
        case .connected: return .green
        case .failedAuthentication: return .red
        case .connecting: return .orange
        case .disconnected: return .gray
        }
    }

    @ViewBuilder
    private var mainButton: some View {
        if controller.status.isConnected {
            HStack {
                Button("Disconnect") {
                    Task { await controller.disconnect() }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                Button("Restart") {
                    Task { await controller.restart() }
                }
                .buttonStyle(.bordered)
            }
        } else {
            Button {
                Task { await controller.connect() }
            } label: {
                Label("Connect", systemImage: "bolt.shield.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!controller.helperInstalled || controller.status.isConnecting)
        }
    }

    private var helperWarning: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text("One-click connect isn't set up yet.")
                    .font(.callout)
                Button("Finish setup…") {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "setup")
                }
                    .buttonStyle(.link)
            }
        }
        .padding(8)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private func errorBox(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "xmark.octagon.fill")
                .foregroundStyle(.red)
            Text(text)
                .font(.caption)
                .lineLimit(6)
        }
        .padding(8)
        .background(.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
    }

    private func noticeBox(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text(text)
                .font(.caption)
        }
    }

    private func installUpdate(_ update: AppUpdate) async {
        controller.busy = true
        controller.busyMessage = "Installing update…"
        defer {
            controller.busy = false
            controller.busyMessage = ""
        }
        do {
            try await controller.installAppUpdate(update)
        } catch {
            controller.lastError = "Update failed: \(error.localizedDescription)"
        }
    }
}
