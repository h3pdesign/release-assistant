import SwiftUI
#if os(macOS)
import AppKit
#endif

extension ContentView {
    // MARK: - Window content

    var rootContent: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: UI.spacing) {
                statusBanner
                mainGrid
            }
            .padding(20)
            .frame(maxWidth: UI.contentMaxWidth, alignment: .topLeading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            currentWindowWidth = newWidth
        }
        .navigationTitle("Release Assistant")
        .navigationSubtitle(windowSubtitle)
        .toolbar { releaseToolbar }
    }

    var windowSubtitle: String {
        guard !trimmedRepoPath.isEmpty else { return "No repository selected" }
        let name = URL(fileURLWithPath: trimmedRepoPath).lastPathComponent
        let tag = releaseTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : " · \(normalizedReleaseTag())"
        return name + tag
    }

    var isGitHubConnected: Bool {
        githubConnectionStatus.hasPrefix("Connected")
    }

    var runReleaseTitle: String {
        releaseExecutionMode == .githubRemote ? "Run Remote Release" : "Run Release"
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    var releaseToolbar: some ToolbarContent {
        ToolbarItem {
            Picker("Runner", selection: $releaseExecutionMode) {
                ForEach(ReleaseExecutionMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.menu)
            .help("Where the release pipeline runs")
        }

        ToolbarItemGroup {
            Toggle(isOn: $dryRunOnly) {
                Label("Dry-Run", systemImage: "checkmark.shield")
            }
            .labelStyle(.titleAndIcon)
            .help("Validate the pipeline without publishing")
            Toggle(isOn: $triggerNotarized) {
                Label("Notarize", systemImage: "checkmark.seal")
            }
            .labelStyle(.titleAndIcon)
            .help("Publish through the notarized workflow")
            Toggle(isOn: $useGitHubHostedNotarized) {
                Label("Hosted", systemImage: "cloud")
            }
            .disabled(!triggerNotarized)
            .labelStyle(.titleAndIcon)
            .help("Use GitHub-hosted runners for the notarized workflow")
        }

        ToolbarSpacer(.fixed)

        ToolbarItem {
            Menu {
                Button("Connect…", systemImage: "link") { connectGitHub() }
                    .disabled(isRunning)
                Button("Refresh", systemImage: "arrow.clockwise") { reloadProject(applyDefaults: false, force: false) }
                    .disabled(isRunning)
                Button("Open Workflows", systemImage: "arrow.up.right.square") { openGitHubWorkflows() }
                    .disabled(detectedGitHubRepo.isEmpty)
            } label: {
                Label(githubConnectionStatus, systemImage: isGitHubConnected ? "checkmark.circle.fill" : "link.badge.plus")
            }
            .help("GitHub: \(githubConnectionStatus)")
        }

        ToolbarItem {
            Button("Help", systemImage: "questionmark.circle") { openHelpDocumentation() }
                .help("Open the Release Assistant guide")
        }

        ToolbarSpacer(.fixed)

        ToolbarItem(placement: .primaryAction) {
            if isRunning {
                Button("Stop", systemImage: "stop.fill") { stopRunningCommand() }
                    .labelStyle(.titleAndIcon)
                    .help("Stop the running command")
            } else {
                Button(runReleaseTitle, systemImage: "paperplane.fill") {
                    runReleasePipeline(dryRunOverride: nil)
                }
                .labelStyle(.titleAndIcon)
                .buttonStyle(.glassProminent)
                .disabled(!preflightChecklist.isReady)
                .help(preflightChecklist.isReady ? "Run the release with the selected options" : "Resolve the preflight checks in Actions first")
            }
        }
    }

    // MARK: - Layout

    @ViewBuilder
    var mainGrid: some View {
        switch columnCount {
        case 3:
            HStack(alignment: .top, spacing: UI.spacing) {
                column(minWidth: 300, maxWidth: 400) {
                    projectCard
                    releaseMetadataCard
                    aiAssistantCard
                }
                column(minWidth: 420, maxWidth: .infinity) {
                    releaseContextCard
                    outputCard
                }
                column(minWidth: 300, maxWidth: 420) {
                    actionsCard
                    notesCard
                }
            }
        case 2:
            HStack(alignment: .top, spacing: UI.spacing) {
                column(minWidth: 300, maxWidth: 400) {
                    projectCard
                    releaseMetadataCard
                    aiAssistantCard
                    notesCard
                }
                column(minWidth: 420, maxWidth: .infinity) {
                    actionsCard
                    outputCard
                    releaseContextCard
                }
            }
        default:
            column(minWidth: 0, maxWidth: .infinity) {
                projectCard
                releaseMetadataCard
                releaseContextCard
                actionsCard
                outputCard
                aiAssistantCard
                notesCard
            }
        }
    }

    func column<Content: View>(minWidth: CGFloat, maxWidth: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: UI.spacing) {
            content()
        }
        .frame(minWidth: minWidth, maxWidth: maxWidth, alignment: .topLeading)
    }

    // MARK: - Cards

    var projectCard: some View {
        sectionCard("Project", systemImage: "folder") {
            Form {
                LabeledContent("Project") {
                    HStack(spacing: 6) {
                        Picker("Project", selection: Binding(
                            get: { selectedProjectPath.isEmpty ? "__manual__" : selectedProjectPath },
                            set: { newValue in
                                if newValue == "__manual__" {
                                    selectedProjectPath = ""
                                    return
                                }
                                selectedProjectPath = newValue
                                repoPath = newValue
                            }
                        )) {
                            Text("Manual path").tag("__manual__")
                            ForEach(projectOptions) { option in
                                Text(option.name).tag(option.path)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)

                        Button("Refresh Projects", systemImage: "arrow.clockwise") { refreshProject() }
                            .labelStyle(.iconOnly)
                            .help("Rescan projects and re-read the repository")
                        Button("Choose Folder…", systemImage: "folder") { chooseRepoPath() }
                            .labelStyle(.iconOnly)
                            .help("Choose a repository folder")
                    }
                    .disabled(isRunning)
                }
                TextField("Repo Path", text: $repoPath, prompt: Text("/path/to/repository"))
                    .disabled(isRunning)
            }
            .formStyle(.columns)

            if trimmedRepoPath.isEmpty {
                Text("Choose a local Git repository that contains release scripts or a release workflow.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    var releaseMetadataCard: some View {
        sectionCard("Release Metadata", systemImage: "tag") {
            Form {
                LabeledContent("Version") {
                    Text(version.isEmpty ? "Not detected" : version)
                        .foregroundStyle(version.isEmpty ? .secondary : .primary)
                        .textSelection(.enabled)
                }
                TextField("Release Tag", text: $releaseTag, prompt: Text("v1.0.0"))
                TextField("Release Date", text: $releaseDate, prompt: Text("YYYY-MM-DD"))
                TextField("Zip Path", text: $zipPath, prompt: Text("App.Name.app.zip"))
                LabeledContent("SHA256") {
                    HStack(spacing: 6) {
                        TextField("SHA256", text: $sha256, prompt: Text("Needed for Update Cask"))
                            .labelsHidden()
                            .font(.body.monospaced())
                        Button("Compute") { computeSHA256() }
                            .help("Compute the SHA256 of the zip file")
                    }
                }
            }
            .formStyle(.columns)
            .disabled(isRunning)
        }
    }

    var notesCard: some View {
        sectionCard("Notes", systemImage: "note.text") {
            TextEditor(text: $notes)
                .font(.body.monospaced())
                .scrollContentBackground(.hidden)
                .frame(minHeight: UI.notesMinHeight)
                .insetBox()
                .accessibilityLabel("Release notes")
            Text("Used as release notes for Create Release (manual).")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    var releaseContextCard: some View {
        sectionCard("Release Context", systemImage: "scope") {
            Form {
                Picker("Context", selection: $selectedContextSource) {
                    ForEach(ProjectContextSource.allCases) { source in
                        Text(source.rawValue).tag(source)
                    }
                }
                .pickerStyle(.menu)
                .disabled(isRunning)
            }
            .formStyle(.columns)

            VStack(alignment: .leading, spacing: 8) {
                workspaceStatusRow(name: "Xcode", recognized: hasXcodeWorkspace, isUsed: activeWorkspaceSource == "Xcode")
                workspaceStatusRow(name: "VS Code", recognized: hasVSCodeWorkspace, isUsed: activeWorkspaceSource == "VS Code")
                workspaceStatusRow(name: "GitHub", recognized: hasGitHubWorkspace, isUsed: activeWorkspaceSource == "GitHub")
            }
            .insetBox()

            LazyVGrid(columns: [
                GridItem(.flexible(minimum: 160), spacing: UI.cardSpacing),
                GridItem(.flexible(minimum: 160), spacing: UI.cardSpacing)
            ], alignment: .leading, spacing: UI.cardSpacing) {
                compactInfoTile(title: "Normalized Tag", value: releaseTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Not set" : normalizedReleaseTag())
                compactInfoTile(title: "GitHub", value: detectedGitHubRepo.isEmpty ? "Not detected" : detectedGitHubRepo)
                compactInfoTile(title: "Host", value: detectedGitHubHost.isEmpty ? "Not detected" : detectedGitHubHost)
                compactInfoTile(title: "Visibility", value: detectedRepoVisibility.isEmpty ? "Unknown" : detectedRepoVisibility.capitalized)
                compactInfoTile(title: "Setup", value: firstTimeSetupStatus())
                compactInfoTile(title: "Publisher", value: triggerNotarized ? (useGitHubHostedNotarized ? "GitHub-hosted notarized" : "Default notarized flow") : "Notarization disabled")
            }

            githubConnectionRow

            DisclosureGroup("Context Diagnostics") {
                ScrollView {
                    Text(contextDiagnosticsText())
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 64, maxHeight: 140)
                .insetBox()
            }
        }
    }

    var githubConnectionRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                githubStatusLabel
                Spacer(minLength: 8)
                githubConnectionButtons
            }
            VStack(alignment: .leading, spacing: 8) {
                githubStatusLabel
                githubConnectionButtons
            }
        }
        .insetBox()
    }

    var githubStatusLabel: some View {
        Label(githubConnectionStatus, systemImage: isGitHubConnected ? "checkmark.circle.fill" : "exclamationmark.circle")
            .foregroundStyle(isGitHubConnected ? .primary : .secondary)
            .lineLimit(1)
            .truncationMode(.middle)
    }

    var githubConnectionButtons: some View {
        HStack(spacing: 8) {
            Button("Connect", systemImage: "link") { connectGitHub() }
                .disabled(isRunning)
            Button("Refresh", systemImage: "arrow.clockwise") { reloadProject(applyDefaults: false, force: false) }
                .disabled(isRunning)
            Button("Workflows", systemImage: "arrow.up.right.square") { openGitHubWorkflows() }
                .disabled(detectedGitHubRepo.isEmpty)
        }
    }

    var aiAssistantCard: some View {
        sectionCard("AI Workflow Assistant", systemImage: "sparkles") {
            Toggle("Monitor workflow output", isOn: $aiMonitorEnabled)
                .toggleStyle(.switch)
                .controlSize(.small)

            HStack(spacing: 8) {
                if isAIAnalyzing {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(aiStatus)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            ScrollView {
                Text(aiAdvice)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 80, maxHeight: 160, alignment: .topLeading)
            .insetBox()

            HStack {
                Spacer()
                Button("Analyze Output", systemImage: "sparkles") {
                    Task {
                        await analyzeOutputWithAI(
                            trigger: "Manual analysis requested.",
                            final: lastRunSucceeded == false
                        )
                    }
                }
                .disabled(!aiMonitorEnabled || output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isAIAnalyzing)
            }
        }
    }

    var actionsCard: some View {
        sectionCard("Actions", systemImage: "checklist") {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(preflightChecklist.items) { item in
                    preflightRow(item)
                }
                if isInspecting {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Refreshing checks...")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .insetBox()

            HStack(spacing: 8) {
                Button("Apply Recommended", systemImage: "wand.and.stars") {
                    triggerNotarized = true
                    useGitHubHostedNotarized = true
                    dryRunOnly = false
                }
                .help("Select the GitHub-hosted notarized release defaults")
                Button("First-Time Setup", systemImage: "gearshape.2") {
                    installWorkflowTemplates()
                }
                .help("Run the project's scripts/setup_release_workflows.sh installer")
            }
            .disabled(isRunning)

            Text(workflowGuidelineText())
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 8) {
                wideButton(
                    releaseExecutionMode == .githubRemote ? "Run Remote Release" : "Run Automated Release",
                    systemImage: "paperplane.fill",
                    prominent: true
                ) {
                    runReleasePipeline(dryRunOverride: nil)
                }
                .disabled(!preflightChecklist.isReady || isRunning)

                wideButton(
                    releaseExecutionMode == .githubRemote ? "Run Remote Dry-Run" : "Run Pipeline Dry-Run",
                    systemImage: "checkmark.shield"
                ) {
                    runReleasePipeline(dryRunOverride: true)
                }
                .disabled(isRunning)

                wideButton("Preflight Only", systemImage: "checkmark.seal") {
                    runPreflightOnly()
                }
                .disabled(isRunning)

                if isRunning {
                    wideButton("Stop", systemImage: "stop.fill") {
                        stopRunningCommand()
                    }
                }
            }

            DisclosureGroup("Advanced Manual Actions", isExpanded: $showAdvancedActions) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Use these only when the regular release workflow cannot be used.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    wideButton("Update Cask", systemImage: "shippingbox") {
                        updateCask()
                    }
                    wideButton("Create Release (manual)", systemImage: "arrow.up.circle") {
                        createManualRelease()
                    }
                }
                .disabled(isRunning)
                .padding(.top, 8)
            }
        }
    }

    @ViewBuilder
    var statusBanner: some View {
        if let succeeded = lastRunSucceeded {
            HStack(spacing: 10) {
                Image(systemName: succeeded ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .foregroundStyle(succeeded ? Color.green : Color.red)
                    .accessibilityHidden(true)
                Text(statusMessage.isEmpty ? (succeeded ? "Last run completed successfully." : "Last run failed.") : statusMessage)
                    .font(.callout.weight(.medium))
                Spacer(minLength: 8)
                Button("Dismiss", systemImage: "xmark") { lastRunSucceeded = nil }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Dismiss")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background((succeeded ? Color.green : Color.red).opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityElement(children: .combine)
        } else if !statusMessage.isEmpty {
            Label(statusMessage, systemImage: "info.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }
    }

    var outputCard: some View {
        sectionCard("Output", systemImage: "terminal") {
            HStack(spacing: 8) {
                if isRunning {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(workflowStage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button("Copy", systemImage: "doc.on.doc") {
#if os(macOS)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(output, forType: .string)
#endif
                }
                .disabled(output.isEmpty)
                Button("Clear", systemImage: "trash") {
                    output = ""
                }
                .disabled(output.isEmpty || isRunning)
            }

            ProgressView(value: workflowProgress, total: 1.0)
                .progressViewStyle(.linear)
                .accessibilityLabel("Release progress")

            Group {
                if output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ContentUnavailableView(
                        "No Output Yet",
                        systemImage: "terminal",
                        description: Text("Run a dry-run to see each command and its result here.")
                    )
                } else {
                    ScrollView {
                        Text(output)
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    }
                    .defaultScrollAnchor(.bottom)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: UI.consoleHeight)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: UI.insetRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: UI.insetRadius, style: .continuous)
                    .strokeBorder(.separator)
            )
        }
    }

    // MARK: - Building blocks

    func sectionCard<Content: View>(
        _ title: String,
        systemImage: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: UI.cardSpacing) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        } label: {
            Label(title, systemImage: systemImage)
                .font(.headline)
                .padding(.bottom, 2)
        }
    }

    func wideButton(_ title: String, systemImage: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Group {
            if prominent {
                Button(action: action) {
                    Label(title, systemImage: systemImage)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button(action: action) {
                    Label(title, systemImage: systemImage)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
        .controlSize(.large)
    }

    func compactInfoTile(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(value)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .insetBox()
    }

    func preflightRow(_ item: PreflightChecklist.Item) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: item.isGood ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(item.isGood ? Color.green : Color.orange)
                .frame(width: 18)
                .accessibilityLabel(item.isGood ? "Passed" : "Needs attention")
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.callout.weight(.semibold))
                Text(item.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    func workspaceStatusRow(name: String, recognized: Bool, isUsed: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: recognized ? "checkmark.circle.fill" : "minus.circle")
                .foregroundStyle(recognized ? Color.green : Color.secondary)
                .frame(width: 18)
                .accessibilityLabel(recognized ? "Detected" : "Not detected")
            Text(name)
                .font(.callout.weight(.medium))
            Spacer()
            if isUsed {
                Text("Used")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.18), in: Capsule(style: .continuous))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    /// Recessed content area inside a card, matching the system's grouped look.
    func insetBox() -> some View {
        self
            .padding(10)
            .background(.quinary, in: RoundedRectangle(cornerRadius: ContentView.UI.insetRadius, style: .continuous))
    }
}
