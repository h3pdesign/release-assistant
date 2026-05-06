import SwiftUI
#if os(macOS)
import AppKit
#endif

extension ContentView {
    var header: some View {
        HStack(spacing: isCompactLayout ? UI.space12 : UI.space16) {
            appBrandIcon

            VStack(alignment: .leading, spacing: UI.space8) {
                HStack(spacing: UI.space10) {
                    Text("Release Assistant")
                        .font(Typography.headerTitle)
                    actionButton(title: "Help", systemImage: "questionmark.circle", style: .secondary) {
                        openHelpDocumentation()
                    }
                }
                Text("Ship Your Project with Confidence")
                    .font(Typography.headerSubtitle)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: UI.space12)

            VStack(alignment: .leading, spacing: UI.space8) {
                Text("Pipeline")
                    .font(Typography.sectionTitle)
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .tracking(0.6)

                Toggle("Trigger notarized workflow", isOn: $triggerNotarized)
                Toggle("Use GitHub-hosted notarized workflow", isOn: $useGitHubHostedNotarized)
                    .disabled(!triggerNotarized)
                Toggle("Dry-run only (no commit/tag/push)", isOn: $dryRunOnly)

            }
            .frame(maxWidth: 420, alignment: .leading)
        }
        .padding(.bottom, UI.space8)
    }

    var projectCard: some View {
        sectionCard(
            title: "Project",
            minHeight: 180,
            maxHeight: 560
        ) {
            projectPickerRow
            fieldRow(title: "Repo Path", text: $repoPath)
        }
    }

    var releaseMetadataCard: some View {
        sectionCard(
            title: "Release Metadata",
            minHeight: 220,
            maxHeight: 560
        ) {
            infoRow(title: "Version", value: version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Not detected" : version)
            infoRow(title: "Release Tag", value: releaseTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Not detected" : normalizedReleaseTag())
            infoRow(title: "Release Date", value: releaseDate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Not detected" : releaseDate)
            infoRow(title: "SHA256", value: sha256.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Not detected" : sha256)
            infoRow(title: "Zip Path", value: zipPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Not detected" : zipPath)
        }
    }

    var notesCard: some View {
        sectionCard(
            title: "Notes",
            minHeight: 220,
            maxHeight: 520
        ) {
            TextEditor(text: $notes)
                .font(Typography.monoLarge)
                .frame(minHeight: notesMinHeightValue, maxHeight: .infinity)
                .padding(UI.space10)
                .background(inputChrome(cornerRadius: UI.cardRadius))
                .scrollContentBackground(.hidden)
                .scrollIndicators(.hidden)
        }
    }

    var releaseContextCard: some View {
        sectionCard(
            title: "Release Context",
            minHeight: 520,
            maxHeight: 1100
        ) {
            HStack(spacing: UI.space12) {
                Text("Context")
                    .font(Typography.fieldLabel)
                    .foregroundStyle(.secondary)
                    .frame(width: UI.labelWidth, alignment: .leading)
                Picker("Context Source", selection: $selectedContextSource) {
                    ForEach(ProjectContextSource.allCases) { source in
                        Text(source.rawValue).tag(source)
                    }
                }
                .pickerStyle(.menu)
                .padding(.vertical, UI.space9)
                .padding(.horizontal, UI.space12)
                .background(inputChrome(cornerRadius: UI.fieldRadius))
            }

            VStack(alignment: .leading, spacing: UI.space8) {
                workspaceStatusRow(name: "Xcode", recognized: hasXcodeWorkspace, isUsed: activeWorkspaceSource == "Xcode")
                workspaceStatusRow(name: "VS Code", recognized: hasVSCodeWorkspace, isUsed: activeWorkspaceSource == "VS Code")
                workspaceStatusRow(name: "GitHub", recognized: hasGitHubWorkspace, isUsed: activeWorkspaceSource == "GitHub")
            }
            .padding(UI.space10)
            .background(inputChrome(cornerRadius: UI.fieldRadius))

            DisclosureGroup("Context Diagnostics") {
                ScrollView {
                    Text(contextDiagnosticsText())
                        .font(Typography.mono)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(UI.space10)
                }
                .scrollIndicators(.hidden)
                .frame(minHeight: 64, maxHeight: 110)
                .background(inputChrome(cornerRadius: UI.fieldRadius))
            }
            .font(Typography.fieldLabel)

            infoRow(title: "Normalized Tag", value: normalizedReleaseTag())
            infoRow(title: "GitHub", value: detectedGitHubRepo.isEmpty ? "Not detected" : detectedGitHubRepo)
            infoRow(title: "Host", value: detectedGitHubHost.isEmpty ? "Not detected" : detectedGitHubHost)
            infoRow(title: "Visibility", value: detectedRepoVisibility.isEmpty ? "Unknown" : detectedRepoVisibility.capitalized)
            infoRow(title: "Publisher", value: triggerNotarized ? (useGitHubHostedNotarized ? "GitHub-hosted notarized" : "Default notarized flow") : "Notarization disabled")
            infoRow(title: "Mode", value: dryRunOnly ? "Dry-run (validation only)" : "Full release")

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: UI.space8) {
                    let workflowReadiness = workflowReadinessSummary()
                    recommendationRow(
                        title: "Tag format",
                        detail: "Use semantic tags like v0.4.12",
                        isGood: normalizedReleaseTag().range(of: #"^v\d+\.\d+\.\d+([-.][A-Za-z0-9.]+)?$"#, options: .regularExpression) != nil
                    )
                    recommendationRow(
                        title: "Version matches tag",
                        detail: "Version should equal tag without leading v",
                        isGood: version.trimmingCharacters(in: .whitespacesAndNewlines) == String(normalizedReleaseTag().dropFirst())
                    )
                    recommendationRow(
                        title: "Hosted notarized",
                        detail: "Recommended when self-hosted runner is not configured",
                        isGood: triggerNotarized && useGitHubHostedNotarized
                    )
                    recommendationRow(
                        title: "Release mode",
                        detail: "Disable dry-run for final publishing",
                        isGood: !dryRunOnly
                    )
                    recommendationRow(
                        title: "Environment mode",
                        detail: isGitHubEnterpriseEnvironment()
                            ? "Enterprise host detected: use self-hosted publisher."
                            : "GitHub.com detected: hosted publisher is recommended.",
                        isGood: isGitHubEnterpriseEnvironment() ? !useGitHubHostedNotarized : useGitHubHostedNotarized
                    )
                    recommendationRow(
                        title: "Workflow readiness",
                        detail: workflowReadiness.detail,
                        isGood: workflowReadiness.isReady
                    )
                    recommendationRow(
                        title: "Input safety",
                        detail: "Repo/tag/date must avoid unsafe shell characters.",
                        isGood: isSafeShellValue(repoPath.trimmingCharacters(in: .whitespacesAndNewlines))
                            && isSafeShellValue(normalizedReleaseTag().trimmingCharacters(in: .whitespacesAndNewlines))
                            && (releaseDate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || releaseDate.trimmingCharacters(in: .whitespacesAndNewlines).range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil)
                    )
                    recommendationRow(
                        title: "Self-hosted policy",
                        detail: !triggerNotarized || useGitHubHostedNotarized
                            ? "Hosted/notarization-disabled mode selected."
                            : (detectedRepoVisibility.lowercased() == "public"
                                ? "Public repo detected: avoid self-hosted runner publishing."
                                : "Private/internal repo: self-hosted can be used with hardened runner labels."),
                        isGood: !triggerNotarized
                            || useGitHubHostedNotarized
                            || detectedRepoVisibility.lowercased() == "private"
                            || detectedRepoVisibility.lowercased() == "internal"
                    )
                }
            }
            .scrollIndicators(.hidden)
            .frame(height: releaseContextScrollableHeightValue)

            Button("Apply Recommended") {
                triggerNotarized = true
                useGitHubHostedNotarized = true
                dryRunOnly = false
            }
            .buttonStyle(.borderedProminent)
            .font(Typography.button)

            actionButton(title: "Install Workflow Templates", systemImage: "square.and.arrow.down.on.square", style: .secondary) {
                installWorkflowTemplates()
            }

            Text(workflowGuidelineText())
                .font(.system(size: 11, weight: .regular, design: .rounded))
                .foregroundStyle(.secondary)
        }
    }

    var aiAssistantCard: some View {
        sectionCard(
            title: "AI Workflow Assistant",
            minHeight: 240,
            maxHeight: 620
        ) {
            Toggle("Monitor workflow output", isOn: $aiMonitorEnabled)
            HStack(spacing: UI.space10) {
                if isAIAnalyzing {
                    ProgressView()
                        .scaleEffect(0.8)
                }
                Text(aiStatus)
                    .font(Typography.status)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ScrollView {
                Text(aiAdvice)
                    .font(Typography.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            .frame(minHeight: 88, maxHeight: 128, alignment: .topLeading)
            .padding(UI.space10)
            .background(inputChrome(cornerRadius: UI.fieldRadius))

            HStack {
                Spacer()
                actionButton(title: "Analyze Output", systemImage: "sparkles", style: .secondary) {
                    Task {
                        await analyzeOutputWithAI(
                            trigger: "Manual analysis requested.",
                            final: lastRunSucceeded == false
                        )
                    }
                }
                .disabled(output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isAIAnalyzing)
            }
        }
    }

    var actionsCard: some View {
        sectionCard(
            title: "Actions",
            minHeight: 180,
            maxHeight: 560
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: UI.space12) {
                    VStack(alignment: .leading, spacing: UI.space8) {
                        ForEach(preflightChecklist.items) { item in
                            preflightRow(item)
                        }
                    }
                    .padding(UI.space10)
                    .background(inputChrome(cornerRadius: UI.fieldRadius))

                    actionButton(title: "Run Automated Release", systemImage: "wand.and.stars", style: .primary) {
                        runReleasePipeline(dryRunOverride: nil)
                    }
                    .disabled(!preflightChecklist.isReady || isRunning)
                    actionButton(title: "Run Pipeline Dry-Run", systemImage: "checkmark.shield", style: .secondary) {
                        runReleasePipeline(dryRunOverride: true)
                    }
                    actionButton(title: "Preflight Only", systemImage: "checkmark.seal", style: .secondary) {
                        let tag = normalizedReleaseTag()
                        runProcessCommand(
                            executable: "/usr/bin/env",
                            arguments: ["bash", "./scripts/ci/release_preflight.sh", tag],
                            workingDirectory: repoPath
                        )
                    }

                    DisclosureGroup(isExpanded: $showAdvancedActions) {
                        VStack(alignment: .leading, spacing: UI.space10) {
                            actionButton(title: "Update Cask", systemImage: "shippingbox.fill", style: .secondary) {
                                guard !sha256.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                                    alertMessage = "SHA256 is required to update the cask."
                                    showAlert = true
                                    return
                                }
                                let versionValue = version.trimmingCharacters(in: .whitespacesAndNewlines)
                                let escapedVersion = escapeForPerlDoubleQuotedReplacement(versionValue)
                                let escapedSha = escapeForPerlDoubleQuotedReplacement(sha256.trimmingCharacters(in: .whitespacesAndNewlines))
                                let script = "s/version \\\"[^\\\"]+\\\"/version \\\"\(escapedVersion)\\\"/g; s/sha256 \\\"[^\\\"]+\\\"/sha256 \\\"\(escapedSha)\\\"/g"
                                runProcessCommand(
                                    executable: "/usr/bin/perl",
                                    arguments: ["-0pi", "-e", script, "homebrew-tap/Casks/neon-vision-editor.rb"],
                                    workingDirectory: repoPath
                                )
                            }

                            actionButton(title: "Create Release (manual)", systemImage: "arrow.up.circle.fill", style: .secondary) {
                                let tag = normalizedReleaseTag()
                                runProcessCommand(
                                    executable: "/usr/bin/env",
                                    arguments: [
                                        "gh", "release", "create", tag,
                                        "--title", "Neon Vision Editor \(tag)",
                                        "--notes", notes,
                                        zipPath
                                    ],
                                    workingDirectory: repoPath
                                )
                            }
                        }
                        .padding(.top, UI.space8)
                    } label: {
                        disclosureLabel("Advanced Manual Actions")
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    @ViewBuilder
    var statusBanner: some View {
        if let succeeded = lastRunSucceeded {
            HStack(spacing: UI.space10) {
                Image(systemName: succeeded ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .foregroundStyle(succeeded ? Color.green : Color.red)
                Text(statusMessage.isEmpty ? (succeeded ? "Last run completed successfully." : "Last run failed.") : statusMessage)
                    .font(Typography.status)
            }
            .padding(.horizontal, UI.space12)
            .padding(.vertical, UI.space10)
            .background(cardChrome(cornerRadius: UI.cardRadius))
        }
    }

    var outputCard: some View {
        VStack(alignment: .leading, spacing: isCompactLayout ? UI.space10 : UI.space12) {
            HStack(spacing: UI.space8) {
                Text("Output")
                    .font(Typography.sectionTitle)
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .tracking(0.6)
                Spacer(minLength: 0)
                actionButton(title: "Clear", systemImage: "trash", style: .secondary) {
                    output = ""
                    outputScrollID += 1
                }
                actionButton(title: "Copy", systemImage: "doc.on.doc", style: .secondary) {
#if os(macOS)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(output, forType: .string)
#endif
                }
            }
            .frame(height: UI.cardHeaderHeight, alignment: .leading)

            VStack(alignment: .leading, spacing: UI.space8) {
                ProgressView(value: workflowProgress, total: 1.0)
                    .progressViewStyle(.linear)
                Text(workflowStage)
                    .font(Typography.status)
                    .foregroundStyle(.secondary)
            }

            if isRunning {
                HStack(spacing: UI.space8) {
                    ProgressView()
                        .scaleEffect(0.8)
                    Text("Running...")
                        .font(Typography.status)
                        .foregroundStyle(.secondary)
                Spacer()
                }
            }

            ScrollViewReader { proxy in
                ScrollView {
                    if output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        HStack(spacing: 3) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .font(.system(size: 9, weight: .semibold))
                            Text("Ready: waiting for output")
                        }
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.accentColor.opacity(scheme == .dark ? 0.16 : 0.10))
                        )
                        .fixedSize(horizontal: true, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, UI.space8)
                        .padding(.vertical, 4)
                        .id("console-text")
                    } else {
                        Text(output)
                            .font(Typography.mono)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(UI.space12)
                            .id("console-text")
                    }
                }
                .scrollIndicators(.hidden)
                .onChange(of: outputScrollID) { _, _ in
                    withAnimation {
                        proxy.scrollTo("console-text", anchor: .bottom)
                    }
                }
            }
            .frame(height: outputHeightValue)
            .background(inputChrome(cornerRadius: UI.cardRadius))
        }
        .padding(.vertical, cardStyle.verticalPadding)
        .padding(.horizontal, cardStyle.horizontalPadding)
        .frame(
            maxWidth: .infinity,
            minHeight: 240,
            maxHeight: 620,
            alignment: .topLeading
        )
        .background(cardChrome(cornerRadius: cardStyle.cornerRadius))
    }

    var appBrandIcon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(scheme == .dark ? 0.08 : 0.42))
            Image(nsImage: preferredBrandIcon())
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 42, height: 42)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(4)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(scheme == .dark ? 0.18 : 0.24), lineWidth: 1)
        )
        .frame(width: 52, height: 52)
    }

    func preferredBrandIcon() -> NSImage {
        if let primaryNamedIcon = NSImage(named: "AppIcon") {
            return primaryNamedIcon
        }
        return NSApp.applicationIconImage
    }

    var mainGrid: some View {
        let columns = adaptiveColumnWidths
        return HStack(alignment: .top, spacing: rowSpacing) {
            VStack(alignment: .leading, spacing: rowSpacing) {
                projectCard
                aiAssistantCard
                releaseMetadataCard
            }
            .frame(width: columns.left, alignment: .topLeading)

            VStack(alignment: .leading, spacing: rowSpacing) {
                releaseContextCard
            }
            .frame(width: columns.middle, alignment: .topLeading)

            VStack(alignment: .leading, spacing: rowSpacing) {
                actionsCard
                outputCard
                notesCard
            }
            .frame(width: columns.right, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var projectPickerRow: some View {
        HStack(spacing: UI.space12) {
            Text("Project")
                .font(Typography.fieldLabel)
                .foregroundStyle(.secondary)
                .frame(width: UI.labelWidth, alignment: .leading)
            Picker("", selection: Binding(
                get: {
                    if selectedProjectPath.isEmpty {
                        return "__manual__"
                    }
                    return selectedProjectPath
                },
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
            .pickerStyle(.menu)
            .padding(.vertical, UI.space9)
            .padding(.horizontal, UI.space12)
            .background(inputChrome(cornerRadius: UI.fieldRadius))
            Button(action: refreshProjectOptionsInteractive) {
                Image(systemName: "arrow.clockwise")
                    .font(Typography.button)
                    .padding(UI.space8)
            }
            .buttonStyle(.plain)
            .disabled(isRunning)
            Button(action: chooseRepoPath) {
                Image(systemName: "folder")
                    .font(Typography.button)
                    .padding(UI.space8)
            }
            .buttonStyle(.plain)
            .disabled(isRunning)
        }
    }

    func fieldRow(title: String, text: Binding<String>, placeholder: String = "") -> some View {
        HStack(spacing: UI.space12) {
            Text(title)
                .font(Typography.fieldLabel)
                .foregroundStyle(.secondary)
                .frame(width: UI.labelWidth, alignment: .leading)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(Typography.body)
                .padding(UI.space10)
                .frame(minHeight: UI.fieldHeight)
                .background(inputChrome(cornerRadius: UI.fieldRadius))
        }
    }

    func infoRow(title: String, value: String) -> some View {
        HStack(alignment: .top, spacing: UI.space12) {
            Text(title)
                .font(Typography.fieldLabel)
                .foregroundStyle(.secondary)
                .frame(width: UI.labelWidth, alignment: .leading)
            Text(value)
                .font(Typography.body)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(UI.space10)
                .background(inputChrome(cornerRadius: UI.fieldRadius))
        }
    }

    func recommendationRow(title: String, detail: String, isGood: Bool) -> some View {
        HStack(alignment: .top, spacing: UI.space10) {
            Image(systemName: isGood ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(isGood ? Color.green : Color.orange)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 16, height: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Typography.fieldLabel)
                Text(detail)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    func preflightRow(_ item: PreflightChecklist.Item) -> some View {
        HStack(alignment: .top, spacing: UI.space10) {
            Image(systemName: item.isGood ? "checkmark.circle.fill" : "xmark.octagon.fill")
                .foregroundStyle(item.isGood ? Color.green : Color.orange)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 16, height: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(Typography.fieldLabel)
                Text(item.detail)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    func workspaceStatusRow(name: String, recognized: Bool, isUsed: Bool) -> some View {
        HStack(spacing: UI.space10) {
            Image(systemName: recognized ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(recognized ? Color.green : Color.red)
                .font(.system(size: 13, weight: .semibold))
            Text(name)
                .font(Typography.fieldLabel)
            Spacer()
            if isUsed {
                Text("Used")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.accentColor.opacity(scheme == .dark ? 0.28 : 0.18))
                    )
            }
        }
    }

    enum ActionButtonStyle {
        case primary
        case secondary
    }

    func actionButton(title: String, systemImage: String, style: ActionButtonStyle, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(Typography.button)
                .padding(.vertical, UI.space9)
                .padding(.horizontal, UI.space12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(style == .primary
                              ? Color.accentColor.opacity(scheme == .dark ? 0.28 : 0.18)
                              : Color.clear)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(style == .primary
                                        ? Color.accentColor.opacity(0.7)
                                        : Color.white.opacity(scheme == .dark ? 0.14 : 0.22), lineWidth: 1)
                        )
                )
        }
        .buttonStyle(.plain)
        .disabled(isRunning)
    }

    func sectionCard<Content: View>(
        title: String,
        minHeight: CGFloat = 160,
        maxHeight: CGFloat = 980,
        @ViewBuilder content: () -> Content
    ) -> some View {
        return VStack(alignment: .leading, spacing: isCompactLayout ? UI.space10 : UI.space12) {
            HStack {
                Text(title)
                    .font(Typography.sectionTitle)
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .tracking(0.6)
                Spacer(minLength: 0)
            }
            .frame(height: UI.cardHeaderHeight, alignment: .leading)
            content()
        }
        .padding(.vertical, cardStyle.verticalPadding)
        .padding(.horizontal, cardStyle.horizontalPadding)
        .frame(
            maxWidth: .infinity,
            minHeight: minHeight,
            maxHeight: maxHeight,
            alignment: .topLeading
        )
        .background(cardChrome(cornerRadius: cardStyle.cornerRadius))
    }

    func cardChrome(cornerRadius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(scheme == .dark ? Color.white.opacity(0.06) : Color.white.opacity(0.54))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.white.opacity(scheme == .dark ? cardStyle.strokeOpacityDark : cardStyle.strokeOpacityLight), lineWidth: 1)
            )
    }

    func inputChrome(cornerRadius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(scheme == .dark ? Color.white.opacity(0.065) : Color.white.opacity(0.52))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.white.opacity(scheme == .dark ? 0.22 : 0.42), lineWidth: 1)
            )
    }

    func disclosureLabel(_ title: String) -> some View {
        HStack {
            Text(title)
                .font(Typography.fieldLabel)
            Spacer(minLength: 0)
        }
        .frame(height: UI.disclosureLabelHeight, alignment: .leading)
    }
}
