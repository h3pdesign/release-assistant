import SwiftUI
#if os(macOS)
import AppKit
#endif
#if canImport(FoundationModels)
import FoundationModels
#endif

struct ContentView: View {
    enum ProjectContextSource: String, CaseIterable, Identifiable {
        case auto = "Auto"
        case xcode = "Xcode"
        case vscode = "VS Code"
        case github = "GitHub"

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

    @State var version: String = "0.4.10"
    @State var releaseTag: String = "v0.4.10"
    @State var releaseDate: String = ""
    @State var sha256: String = ""
    @State var notes: String = ""
    @AppStorage("lastRepoPath") var repoPath: String = ""
    @State var zipPath: String = "Neon.Vision.Editor.app.zip"
    @State var useGitHubHostedNotarized: Bool = false
    @State var triggerNotarized: Bool = true
    @State var dryRunOnly: Bool = false

    @State var isRunning: Bool = false
    @State var output: String = ""
    @State var statusMessage: String = ""
    @State var lastRunSucceeded: Bool? = nil
    @State var showAlert: Bool = false
    @State var alertMessage: String = ""
    @State var projectOptions: [ProjectOption] = []
    @State var selectedProjectPath: String = ""
    @State var showAdvancedActions: Bool = false
    @State var outputScrollID: Int = 0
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
    @State var hasXcodeWorkspace: Bool = false
    @State var hasVSCodeWorkspace: Bool = false
    @State var hasGitHubWorkspace: Bool = false
    @State var detectedXcodeProjectPath: String = ""
    @State var detectedVSCodeConfigPath: String = ""
    @State var detectedGitRemoteURL: String = ""
    @State var preflightChecklist: PreflightChecklist = .init()
    @State var activeWorkspaceSource: String = "Auto"
    @State var isApplyingProjectDefaults: Bool = false
    @State var selectedContextSource: ProjectContextSource = .auto
    @State private var currentWindowWidth: CGFloat = 1500
    @Environment(\.colorScheme) var scheme

    struct CardLayoutStyle {
        let verticalPadding: CGFloat
        let horizontalPadding: CGFloat
        let cornerRadius: CGFloat
        let strokeOpacityLight: CGFloat
        let strokeOpacityDark: CGFloat
    }

    enum UI {
        static let space8: CGFloat = 8
        static let space9: CGFloat = 9
        static let space10: CGFloat = 10
        static let space12: CGFloat = 12
        static let space14: CGFloat = 14
        static let space16: CGFloat = 16
        static let labelWidth: CGFloat = 110
        static let fieldHeight: CGFloat = 36
        static let cardHeaderHeight: CGFloat = 18
        static let disclosureLabelHeight: CGFloat = 20
        static let fieldRadius: CGFloat = 12
        static let cardRadius: CGFloat = 14
        static let contentMinWidth: CGFloat = 1460
        static let contentIdealWidth: CGFloat = 1600
        static let contentMinHeight: CGFloat = 940
        static let contentIdealHeight: CGFloat = 1020
        static let releaseContextScrollableHeight: CGFloat = 260
        static let outputHeight: CGFloat = 180
        static let topRowCardMinHeight: CGFloat = 220
        static let middleRowCardMinHeight: CGFloat = 330
        static let notesRowCardMinHeight: CGFloat = 120
        static let columnLeftWidth: CGFloat = 420
        static let columnMiddleWidth: CGFloat = 420
        static let columnRightWidth: CGFloat = 500
    }

    enum Typography {
        static let headerTitle = Font.system(size: 30, weight: .bold, design: .rounded)
        static let headerSubtitle = Font.system(size: 14, weight: .medium, design: .rounded)
        static let sectionTitle = Font.system(size: 12, weight: .semibold, design: .rounded)
        static let fieldLabel = Font.system(size: 12, weight: .semibold, design: .rounded)
        static let body = Font.system(size: 13, weight: .regular, design: .default)
        static let button = Font.system(size: 12, weight: .semibold, design: .rounded)
        static let status = Font.system(size: 12, weight: .semibold, design: .rounded)
        static let mono = Font.system(size: 12, weight: .regular, design: .monospaced)
        static let monoLarge = Font.system(size: 13, weight: .regular, design: .monospaced)
    }

    var isCompactLayout: Bool { currentWindowWidth < 1500 }
    var contentPadding: CGFloat { isCompactLayout ? 22 : 30 }
    var stackSpacing: CGFloat { isCompactLayout ? 12 : UI.space16 }
    var rowSpacing: CGFloat { isCompactLayout ? 12 : UI.space16 }
    var notesMinHeightValue: CGFloat { isCompactLayout ? 140 : 180 }
    var notesMaxHeightValue: CGFloat { isCompactLayout ? 140 : 160 }
    var outputHeightValue: CGFloat { isCompactLayout ? 154 : UI.outputHeight }
    var releaseContextScrollableHeightValue: CGFloat { isCompactLayout ? 200 : UI.releaseContextScrollableHeight }
    var topRowCardHeightValue: CGFloat { UI.topRowCardMinHeight }
    var layoutMinimumWidth: CGFloat {
        let spacingTotal = rowSpacing * 2
        let contentPaddingTotal = contentPadding * 2
        return contentPaddingTotal + spacingTotal + (UI.columnLeftWidth + UI.columnMiddleWidth + UI.columnRightWidth)
    }
    var availableGridWidth: CGFloat {
        max(currentWindowWidth - (contentPadding * 2), layoutMinimumWidth - (contentPadding * 2))
    }
    var adaptiveColumnWidths: (left: CGFloat, middle: CGFloat, right: CGFloat) {
        let spacingTotal = rowSpacing * 2
        let total = max(availableGridWidth - spacingTotal, UI.columnLeftWidth + UI.columnMiddleWidth + UI.columnRightWidth)
        let baseTotal = UI.columnLeftWidth + UI.columnMiddleWidth + UI.columnRightWidth
        let scale = total / baseTotal
        return (
            left: max(360, UI.columnLeftWidth * scale),
            middle: max(360, UI.columnMiddleWidth * scale),
            right: max(420, UI.columnRightWidth * scale)
        )
    }
    var cardStyle: CardLayoutStyle {
        CardLayoutStyle(
            verticalPadding: isCompactLayout ? UI.space12 : UI.space14,
            horizontalPadding: isCompactLayout ? UI.space12 : UI.space14,
            cornerRadius: UI.cardRadius,
            strokeOpacityLight: 0.46,
            strokeOpacityDark: 0.24
        )
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Rectangle()
                    .fill(scheme == .dark ? .ultraThinMaterial : .thinMaterial)
                    .ignoresSafeArea()

                VStack(alignment: .leading, spacing: stackSpacing) {
                    header
                    statusBanner
                    mainGrid
                }
                .padding(contentPadding)
                .frame(
                    minWidth: layoutMinimumWidth,
                    idealWidth: UI.contentIdealWidth,
                    maxWidth: .infinity,
                    minHeight: UI.contentMinHeight,
                    idealHeight: UI.contentIdealHeight
                )
            }
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(scheme == .dark ? 0.18 : 0.24), lineWidth: 1)
                    .ignoresSafeArea()
            )
            .onAppear { currentWindowWidth = proxy.size.width }
            .onChange(of: proxy.size.width) { _, newWidth in
                currentWindowWidth = newWidth
            }
        }
        .alert("Release Assistant", isPresented: $showAlert) {
            Button("OK") { }
        } message: {
            Text(alertMessage)
        }
        .onAppear {
            refreshProjectOptionsInteractive()
            refreshPreflightChecklist()
            applyProjectDefaultsIfNeeded(for: repoPath, force: true)
        }
        .onChange(of: repoPath) { _, newValue in
            applyProjectDefaultsIfNeeded(for: newValue, force: false)
            refreshPreflightChecklist()
        }
        .onChange(of: selectedContextSource) { _, _ in
            applyProjectDefaultsIfNeeded(for: repoPath, force: true)
        }
        .onChange(of: releaseTag) { _, _ in
            refreshPreflightChecklist()
        }
        .onChange(of: dryRunOnly) { _, _ in
            refreshPreflightChecklist()
        }
        .onChange(of: triggerNotarized) { _, _ in
            refreshPreflightChecklist()
        }
        .onChange(of: useGitHubHostedNotarized) { _, _ in
            refreshPreflightChecklist()
        }
    }
}
