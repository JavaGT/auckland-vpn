import AppKit
import SwiftUI
import VPNCore

@main
struct AucklandVPNApp: App {
    @StateObject private var controller = VPNController()

    var body: some Scene {
        MenuBarExtra {
            MenuView()
                .environmentObject(controller)
        } label: {
            Label {
                Text(controller.status.title)
            } icon: {
                Image(nsImage: menuImage)
            }
        }
        .menuBarExtraStyle(.window)

        WindowGroup("Auckland VPN Setup", id: "setup") {
            SetupView()
                .environmentObject(controller)
        }
        .windowResizability(.contentSize)

        WindowGroup("Auckland VPN Log", id: "log") {
            LogView()
                .environmentObject(controller)
        }
        .windowResizability(.contentSize)
    }

    private var menuImage: NSImage {
        let symbolName: String
        let paletteColors: [NSColor]
        let isTemplate: Bool
        switch controller.status {
        case .connected:
            symbolName = "checkmark.shield.fill"
            paletteColors = [.systemGreen]
            isTemplate = false
        case .failedAuthentication:
            symbolName = "exclamationmark.shield.fill"
            paletteColors = [.systemRed]
            isTemplate = false
        case .connecting:
            symbolName = "shield.lefthalf.filled"
            paletteColors = [.systemOrange]
            isTemplate = false
        case .disconnected:
            symbolName = "shield"
            paletteColors = [.secondaryLabelColor]
            isTemplate = true
        }
        guard let base = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: controller.status.title
        ) else {
            return NSImage()
        }
        let configuration = NSImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: paletteColors))
        let image = base.withSymbolConfiguration(configuration) ?? base
        image.isTemplate = isTemplate
        return image
    }
}
