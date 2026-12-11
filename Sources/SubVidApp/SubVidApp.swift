import AppKit
import SwiftData
import SwiftUI

@main
struct SubVidApp: App {
    @MainActor
    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate()
    }

    var body: some Scene {
        WindowGroup("Sub Vid Studio") {
            Text("Sub Vid Studio")
                .frame(minWidth: 900, minHeight: 600)
        }
        .modelContainer(for: SavedDraft.self)
    }
}
