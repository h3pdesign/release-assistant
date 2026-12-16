import SwiftUI
import Foundation
#if os(macOS)
import AppKit
#endif
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Actions the menu bar commands can trigger on the focused window.
struct ReleaseCommandActions {
    var runDryRun: @MainActor () -> Void
    var runRelease: @MainActor () -> Void
    var stop: @MainActor () -> Void
    var refresh: @MainActor () -> Void
    var chooseRepository: @MainActor () -> Void
    var openHelp: @MainActor () -> Void
    var canRunRelease: Bool
    var isRunning: Bool
}

extension FocusedValues {
    @Entry var releaseActions: ReleaseCommandActions?
}

struct ContentView: View {
    enum ProjectContextSource: String, CaseIterable, Identifiable, Sendable {
        case auto = "Auto"
        case xcode = "Xcode"
        case vscode = "VS Code"
        case github = "GitHub"

        var id: String { rawValue }
    }

    enum ReleaseExecutionMode: String, CaseIterable, Identifiable {
        case localScripts = "Local scripts"
        case githubRemote = "GitHub remote workflow"

        var id: String { rawValue }
    }

    struct ProjectOption: Identifiable, Hashable {
        let id: String
        let name: String
        let path: String
    }

    struct PreflightChecklist {
        struct Item: Identifiable {
            let id: String
            let title: String
            let detail: String
            let isGood: Bool
        }

        var items: [Item] = []
        var isReady: Bool {
            !items.isEmpty && items.allSatisfy { $0.isGood }
        }
    }

    @State var version: String = ""
    @State var releaseTag: String = ""
    @State var releaseDate: String = ""
    @State var sha256: String = ""
    @State var notes: String = ""
    @AppStorage("lastRepoPath") var repoPath: String = ""
    @State var zipPath: String = ""
    @State var productName: String = ""
    @State var useGitHubHostedNotarized: Bool = false
    @State var triggerNotarized: Bool = true
    @State var dryRunOnly: Bool = false
    @State var releaseExecutionMode: ReleaseExecutionMode = .localScripts

    @State var isRunning: Bool = false
    @State var runningProcess: Process?
    @State var output: String = ""
    @State var statusMessage: String = ""
    @State var lastRunSucceeded: Bool?
    @State var showAlert: Bool = false
    @State var alertMessage: String = ""
    @State var projectOptions: [ProjectOption] = []
    @State var selectedProjectPath: String = ""
    @State var showAdvancedActions: Bool = false
    @State var workflowProgress: Double = 0.0
    @State var workflowStage: String = "Idle"
    @State var aiMonitorEnabled: Bool = true
    @State var aiStatus: String = "Idle"
    @State var aiAdvice: String = "AI assistant ready."
    @State var isAIAnalyzing: Bool = false
    @State var lastAIMonitorAt: Date = .distantPast
    @State var detectedGitHubRepo: String = ""
    @State var detectedGitHubHost: String = ""
    @State var detectedRepoVisibility: String = ""
    @State var githubConnectionStatus: String = "Not checked"
    @State var hasXcodeWorkspace: Bool = false
    @State var hasVSCodeWorkspace: Bool = false
    @State var hasGitHubWorkspace: Bool = false
    @State var detectedXcodeProjectPath: String = ""
    @State var detectedVSCodeConfigPath: String = ""
    @State var detectedGitRemoteURL: String = ""
    @State var preflightChecklist: PreflightChecklist = .init()
    @State var activeWorkspaceSource: String = "Auto"
    @State var selectedContextSource: ProjectContextSource = .auto
    @State var currentWindowWidth: CGFloat = 1280

    /// Last background read of the selected repository. All checks are derived from it without touching disk.
    @State var inspection = RepoInspection()
    @State var inspectionTask: Task<Void, Never>?
    @State var isInspecting: Bool = false

    enum UI {
        static let spacing: CGFloat = 16
        static let cardSpacing: CGFloat = 12
        static let insetRadius: CGFloat = 10
        static let contentMaxWidth: CGFloat = 1680
        static let windowMinWidth: CGFloat = 760
        static let windowMinHeight: CGFloat = 560
        static let consoleHeight: CGFloat = 300
        static let notesMinHeight: CGFloat = 150
    }

    var columnCount: Int {
        if currentWindowWidth >= 1180 { return 3 }
        if currentWindowWidth >= 800 { return 2 }
        return 1
    }

    var trimmedRepoPath: String {
        repoPath.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var githubCommandWorkingDirectory: String {
        let path = trimmedRepoPath
        return FileManager.default.fileExists(atPath: path)
            ? path
            : FileManager.default.homeDirectoryForCurrentUser.path
    }

    var commandActions: ReleaseCommandActions {
        ReleaseCommandActions(
            runDryRun: { runReleasePipeline(dryRunOverride: true) },
            runRelease: { runReleasePipeline(dryRunOverride: nil) },
            stop: { stopRunningCommand() },
            refresh: { refreshProject() },
            chooseRepository: { chooseRepoPath() },
            openHelp: { openHelpDocumentation() },
            canRunRelease: preflightChecklist.isReady && !isRunning,
            isRunning: isRunning
        )
    }

    var body: some View {
        rootContent
            .frame(minWidth: UI.windowMinWidth, minHeight: UI.windowMinHeight)
            .focusedSceneValue(\.releaseActions, commandActions)
            .alert("Release Assistant", isPresented: $showAlert) {
                Button("OK") { }
            } message: {
                Text(alertMessage)
            }
            .onAppear {
                refreshProjectOptions()
                reloadProject(applyDefaults: true, force: true)
            }
            .onChange(of: repoPath) { _, _ in
                resetReleaseMetadata()
                reloadProject(applyDefaults: true, force: true, debounce: true)
            }
            .onChange(of: selectedContextSource) { _, _ in
                reloadProject(applyDefaults: true, force: true)
            }
            .onChange(of: releaseExecutionMode) { _, newValue in
                if newValue == .githubRemote, inspection.remotePlan == nil {
                    // The remote lookup needs the network, so it only runs once this runner is selected.
                    reloadProject(applyDefaults: false, force: false)
                } else {
                    rebuildPreflightChecklist()
                }
            }
            .onChange(of: releaseTag) { _, _ in rebuildPreflightChecklist() }
            .onChange(of: dryRunOnly) { _, _ in rebuildPreflightChecklist() }
            .onChange(of: triggerNotarized) { _, _ in rebuildPreflightChecklist() }
            .onChange(of: useGitHubHostedNotarized) { _, _ in rebuildPreflightChecklist() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                // Pick up commits, tags and sign-ins made outside the app.
                if !isRunning {
                    reloadProject(applyDefaults: false, force: false)
                }
            }
    }
}
