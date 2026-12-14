import AppKit
import SwiftUI
import VPNCore

/// Live view of the backbone connection log.
struct LogView: View {
    @EnvironmentObject var controller: VPNController

    @State private var lines: [String] = []
    @State private var follow = true
    @State private var lastLineFingerprint = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(VPNPaths.logFile)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospaced()
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Toggle("Follow", isOn: $follow)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
                }
                .buttonStyle(.link)
                Button("Reveal") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: VPNPaths.logFile)])
                }
                .buttonStyle(.link)
                Button("Refresh") {
                    Task { await load() }
                }
                .buttonStyle(.link)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(8)
                    .id("logEnd")
                }
                .background(.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(.white)
                .onChange(of: lastLineFingerprint) {
                    if follow {
                        withAnimation {
                            proxy.scrollTo("logEnd", anchor: .bottom)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 620, height: 420)
        .task {
            await load()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                if follow {
                    await load()
                }
            }
        }
    }

    private func load() async {
        let path = VPNPaths.logFile
        let newLines: [String] = await Task.detached(priority: .utility) {
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
                return ["No log yet — connect once to create it."]
            }
            return Array(text.split(separator: "\n", omittingEmptySubsequences: false).suffix(300).map(String.init))
        }.value
        lines = newLines
        // lines.count stays at 300 once capped, so fingerprint the tail
        // content instead; a new last line changes the fingerprint.
        lastLineFingerprint = "\(newLines.count)\n\(newLines.suffix(3).joined(separator: "\n"))"
    }
}
