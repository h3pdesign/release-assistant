import SwiftUI
import AppKit

@main
struct ReleaseAssistantApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .defaultSize(width: 1280, height: 860)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
        .commands {
            ReleaseCommands()
        }
    }
}

struct ReleaseCommands: Commands {
    @FocusedValue(\.releaseActions) private var actions

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Open Repository…") { actions?.chooseRepository() }
                .keyboardShortcut("o")
                .disabled(actions == nil || actions?.isRunning == true)
        }

        CommandMenu("Release") {
            Button("Run Dry-Run") { actions?.runDryRun() }
                .keyboardShortcut("r")
                .disabled(actions == nil || actions?.isRunning == true)
            Button("Run Release") { actions?.runRelease() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(actions?.canRunRelease != true)
            Button("Stop") { actions?.stop() }
                .keyboardShortcut(".")
                .disabled(actions?.isRunning != true)
            Divider()
            Button("Refresh Project") { actions?.refresh() }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(actions == nil || actions?.isRunning == true)
        }

        CommandGroup(replacing: .help) {
            Button("Release Assistant Help") { actions?.openHelp() }
                .keyboardShortcut("?")
                .disabled(actions == nil)
        }
    }
}
