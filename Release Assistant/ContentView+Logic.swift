import SwiftUI
import Foundation
#if os(macOS)
import AppKit
#endif
#if canImport(FoundationModels)
import FoundationModels
#endif

extension ContentView {
    // MARK: - Help

    func openHelpDocumentation() {
        let fm = FileManager.default
        let candidates = [
            Bundle.main.path(forResource: "README", ofType: "md") ?? "",
            "\(repoPath)/README.md"
        ].filter { !$0.isEmpty }
        guard let path = candidates.first(where: { fm.fileExists(atPath: $0) }) else {
            alertMessage = "Help documentation is unavailable. Reinstall Release Assistant or see the project README."
            showAlert = true
            return
        }
#if os(macOS)
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
#endif
    }

    // MARK: - Release actions

    func normalizedReleaseTag() -> String {
        let trimmed = releaseTag.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") {
            return trimmed
        }
        return "v\(trimmed)"
    }

    /// The inspection is read in the background; commands must not start from data of another repository.
    func ensureInspectionIsCurrent() -> Bool {
        if inspection.repo == trimmedRepoPath, !trimmedRepoPath.isEmpty {
            return true
        }
        alertMessage = trimmedRepoPath.isEmpty
            ? "Select a repository first."
            : "Still reading the repository. Try again in a moment."
        showAlert = true
        return false
    }

    func runReleasePipeline(dryRunOverride: Bool?) {
        guard !isRunning, ensureInspectionIsCurrent() else { return }
        let tag = normalizedReleaseTag()
        if tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || tag == "v" {
            alertMessage = "Release tag is required."
            showAlert = true
            return
        }

        let effectiveDryRun = dryRunOverride ?? dryRunOnly
        let enterprise = isGitHubEnterpriseEnvironment()
        let security = releaseSecurityStatus(
            effectiveDryRun: effectiveDryRun,
            triggerNotarized: triggerNotarized,
            useGitHubHostedNotarized: useGitHubHostedNotarized,
            enterpriseEnvironment: enterprise,
            executionMode: releaseExecutionMode
        )
        if !security.isSecure {
            alertMessage = "Security guard blocked release:\n\n" + security.issues.joined(separator: "\n")
            showAlert = true
            return
        }

        if releaseExecutionMode == .githubRemote {
            runRemoteReleaseWorkflow(effectiveDryRun: effectiveDryRun)
            return
        }

        guard inspection.hasReleaseAllScript else {
            alertMessage = "Missing scripts/release_all.sh in the selected repository. Add the release script or switch the runner to GitHub remote workflow."
            showAlert = true
            return
        }

        let missingWorkflowFiles = missingRequiredWorkflowFiles(
            effectiveDryRun: effectiveDryRun,
            triggerNotarized: triggerNotarized,
            useGitHubHostedNotarized: useGitHubHostedNotarized,
            enterpriseEnvironment: enterprise
        )
        if !missingWorkflowFiles.isEmpty {
            let missingList = missingWorkflowFiles.map { "- \($0)" }.joined(separator: "\n")
            let installHint: String
            if inspection.hasSetupScript {
                installHint = """
                Install templates with:
                ./scripts/setup_release_workflows.sh --target "\(repoPath)" --commit
                """
            } else {
                installHint = """
                Add these workflow files under `.github/workflows` from your release templates.
                """
            }

            alertMessage = """
            Missing required GitHub workflow files for this mode:
            \(missingList)

            \(installHint)
            """
            showAlert = true
            return
        }

        let trimmedDate = releaseDate.trimmingCharacters(in: .whitespacesAndNewlines)
        var args: [String] = ["./scripts/release_all.sh", tag]
        if !trimmedDate.isEmpty { args += ["--date", trimmedDate] }
        if effectiveDryRun {
            args.append("--dry-run")
        } else {
            if !triggerNotarized {
                args.append("--skip-notarized")
            } else if useGitHubHostedNotarized {
                args.append("--github-hosted")
            } else if enterprise {
                args.append("--enterprise-selfhosted")
            } else {
                args.append("--self-hosted")
            }
        }

        runProcessCommand(
            executable: "/usr/bin/env",
            arguments: ["bash"] + args,
            workingDirectory: trimmedRepoPath
        )
    }

    func runRemoteReleaseWorkflow(effectiveDryRun: Bool) {
        guard let githubCLI = githubCLIExecutablePath() else {
            showGitHubCLIUnavailableAlert()
            return
        }
        guard let plan = inspection.remotePlan else {
            alertMessage = "No remote release workflow found. Expected a `.github/workflows/*.yml` file with `workflow_dispatch` and a tag input."
            showAlert = true
            return
        }
        if effectiveDryRun && plan.dryRunInput == nil {
            alertMessage = "Selected remote workflow does not declare a dry-run input. Use full remote release or add a `dry_run` workflow_dispatch input."
            showAlert = true
            return
        }

        let trimmedDate = releaseDate.trimmingCharacters(in: .whitespacesAndNewlines)
        var args = ["workflow", "run", plan.fileName]
        if let repoSelector = githubRepoSelector(), !repoSelector.isEmpty {
            args += ["--repo", repoSelector]
        }
        args += ["-f", "\(plan.tagInput)=\(normalizedReleaseTag())"]
        if let dateInput = plan.dateInput, !trimmedDate.isEmpty {
            args += ["-f", "\(dateInput)=\(trimmedDate)"]
        }
        if let dryRunInput = plan.dryRunInput {
            args += ["-f", "\(dryRunInput)=\(effectiveDryRun ? "true" : "false")"]
        }

        runProcessCommand(
            executable: githubCLI,
            arguments: args,
            workingDirectory: trimmedRepoPath,
            successMessage: "Workflow \(plan.fileName) dispatched. Use Workflows to follow the run on GitHub."
        )
    }

    func runPreflightOnly() {
        guard !isRunning, ensureInspectionIsCurrent() else { return }
        guard inspection.hasPreflightScript else {
            alertMessage = "Missing scripts/ci/release_preflight.sh in the selected repository."
            showAlert = true
            return
        }
        runProcessCommand(
            executable: "/usr/bin/env",
            arguments: ["bash", "./scripts/ci/release_preflight.sh", normalizedReleaseTag()],
            workingDirectory: trimmedRepoPath
        )
    }

    func installWorkflowTemplates() {
        guard !isRunning, ensureInspectionIsCurrent() else { return }
        guard inspection.hasSetupScript else {
            if releaseExecutionMode == .githubRemote, let plan = inspection.remotePlan {
                alertMessage = "Remote workflow is already available: .github/workflows/\(plan.fileName)"
            } else {
                alertMessage = "Missing executable installer: scripts/setup_release_workflows.sh"
            }
            showAlert = true
            return
        }

        var args = ["bash", "./scripts/setup_release_workflows.sh", "--target", trimmedRepoPath, "--commit"]
        if isGitHubEnterpriseEnvironment(), setupScriptSupportsFlag("--enterprise-selfhosted") {
            args.insert("--enterprise-selfhosted", at: args.count - 1)
        }
        if releaseExecutionMode == .githubRemote, let remoteFlag = supportedRemoteSetupFlag() {
            args.insert(remoteFlag, at: args.count - 1)
        }
        runProcessCommand(executable: "/usr/bin/env", arguments: args, workingDirectory: trimmedRepoPath)
    }

    func updateCask() {
        guard !isRunning, ensureInspectionIsCurrent() else { return }
        let shaValue = sha256.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !shaValue.isEmpty else {
            alertMessage = "SHA256 is required to update the cask. Enter it in Release Metadata or use Compute."
            showAlert = true
            return
        }
        guard let caskPath = inspection.caskPath else {
            alertMessage = "No cask file found. Expected a single cask (or one named after the product) under homebrew-tap/Casks."
            showAlert = true
            return
        }
        let escapedVersion = escapeForPerlDoubleQuotedReplacement(version.trimmingCharacters(in: .whitespacesAndNewlines))
        let escapedSha = escapeForPerlDoubleQuotedReplacement(shaValue)
        let script = "s/version \\\"[^\\\"]+\\\"/version \\\"\(escapedVersion)\\\"/g; s/sha256 \\\"[^\\\"]+\\\"/sha256 \\\"\(escapedSha)\\\"/g"
        runProcessCommand(
            executable: "/usr/bin/perl",
            arguments: ["-0pi", "-e", script, caskPath],
            workingDirectory: trimmedRepoPath
        )
    }

    func createManualRelease() {
        guard !isRunning, ensureInspectionIsCurrent() else { return }
        guard let githubCLI = githubCLIExecutablePath() else {
            showGitHubCLIUnavailableAlert()
            return
        }
        let tag = normalizedReleaseTag()
        let title = productName.isEmpty ? tag : "\(productName) \(tag)"
        runProcessCommand(
            executable: githubCLI,
            arguments: [
                "release", "create", tag,
                "--title", title,
                "--notes", notes,
                zipPath.trimmingCharacters(in: .whitespacesAndNewlines)
            ],
            workingDirectory: trimmedRepoPath
        )
    }

    func resolvedZipPath() -> String {
        let zip = zipPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !zip.isEmpty else { return "" }
        return zip.hasPrefix("/") ? zip : "\(trimmedRepoPath)/\(zip)"
    }

    func computeSHA256() {
        let path = resolvedZipPath()
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else {
            alertMessage = "Zip file not found. Check Zip Path in Release Metadata (relative to the repository or absolute)."
            showAlert = true
            return
        }
        statusMessage = "Computing SHA256..."
        Task {
            let out = await Task.detached(priority: .userInitiated) {
                ReleaseShell.capture("/usr/bin/shasum", ["-a", "256", path])
            }.value
            let hash = out.split(separator: " ").first.map(String.init) ?? ""
            if hash.count == 64 {
                sha256 = hash
                statusMessage = "SHA256 computed for \(URL(fileURLWithPath: path).lastPathComponent)."
            } else {
                statusMessage = "Could not compute SHA256."
            }
        }
    }

    // MARK: - Setup and workflow status (derived from the cached inspection, no disk access)

    func firstTimeSetupStatus() -> String {
        guard !trimmedRepoPath.isEmpty else { return "Select a repository first." }
        guard inspection.repo == trimmedRepoPath else { return "Checking..." }
        let setupScript = inspection.hasSetupScript ? "installer ready" : "installer missing"
        switch releaseExecutionMode {
        case .localScripts:
            let releaseScript = inspection.hasReleaseAllScript ? "release_all ready" : "release_all missing"
            return "\(releaseScript), \(setupScript)"
        case .githubRemote:
            if let plan = inspection.remotePlan {
                return "remote workflow ready: \(plan.fileName), \(setupScript)"
            }
            return "remote workflow missing, \(setupScript)"
        }
    }

    func setupScriptSupportsFlag(_ flag: String) -> Bool {
        inspection.setupScriptContent.contains(flag)
    }

    func supportedRemoteSetupFlag() -> String? {
        ["--remote-release", "--remote", "--github-remote"].first(where: setupScriptSupportsFlag)
    }

    func githubRepoSelector() -> String? {
        RepoInspector.repoSelector(host: detectedGitHubHost, slug: detectedGitHubRepo)
    }

    func requiredWorkflowFiles(
        effectiveDryRun: Bool,
        triggerNotarized: Bool,
        useGitHubHostedNotarized: Bool,
        enterpriseEnvironment: Bool
    ) -> [String] {
        if effectiveDryRun {
            return []
        }
        var files = ["pre-release-ci.yml"]
        if triggerNotarized {
            if useGitHubHostedNotarized && !enterpriseEnvironment {
                files.append("release-notarized.yml")
            } else {
                files.append("release-notarized-selfhosted.yml")
            }
        }
        return files
    }

    func missingRequiredWorkflowFiles(
        effectiveDryRun: Bool,
        triggerNotarized: Bool,
        useGitHubHostedNotarized: Bool,
        enterpriseEnvironment: Bool
    ) -> [String] {
        requiredWorkflowFiles(
            effectiveDryRun: effectiveDryRun,
            triggerNotarized: triggerNotarized,
            useGitHubHostedNotarized: useGitHubHostedNotarized,
            enterpriseEnvironment: enterpriseEnvironment
        )
            .filter { !inspection.workflowFiles.contains($0) }
    }

    func releaseSecurityStatus(
        effectiveDryRun: Bool,
        triggerNotarized: Bool,
        useGitHubHostedNotarized: Bool,
        enterpriseEnvironment: Bool,
        executionMode: ReleaseExecutionMode
    ) -> (isSecure: Bool, issues: [String], warnings: [String]) {
        var issues: [String] = []
        var warnings: [String] = []
        let fm = FileManager.default
        let trimmedTag = normalizedReleaseTag().trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDate = releaseDate.trimmingCharacters(in: .whitespacesAndNewlines)

        var isDir: ObjCBool = false
        if trimmedRepoPath.isEmpty || !fm.fileExists(atPath: trimmedRepoPath, isDirectory: &isDir) || !isDir.boolValue {
            issues.append("Repository path is missing or not a directory.")
        }
        if !isSafeShellValue(trimmedRepoPath) {
            issues.append("Repository path contains unsafe shell characters.")
        }
        if !isSafeShellValue(trimmedTag) || trimmedTag == "v" {
            issues.append("Release tag is invalid or contains unsafe shell characters.")
        }
        if !trimmedDate.isEmpty {
            if trimmedDate.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) == nil {
                issues.append("Release date must use YYYY-MM-DD.")
            }
            if !isSafeShellValue(trimmedDate) {
                issues.append("Release date contains unsafe shell characters.")
            }
        }

        if triggerNotarized || executionMode == .githubRemote {
            if !inspection.isGitHubAuthenticated {
                issues.append("GitHub CLI is not authenticated (`gh auth status` failed).")
            }
        }

        if triggerNotarized {
            if enterpriseEnvironment && useGitHubHostedNotarized {
                issues.append("Enterprise host detected: disable GitHub-hosted notarized workflow.")
            }
            if !useGitHubHostedNotarized {
                let visibility = detectedRepoVisibility.lowercased()
                if visibility == "public" {
                    issues.append("Self-hosted releases are blocked for public repositories.")
                } else if visibility.isEmpty {
                    warnings.append("Repository visibility is unknown; self-hosted policy could not be verified.")
                }
            }
        }

        if enterpriseEnvironment && !triggerNotarized && !effectiveDryRun {
            warnings.append("Enterprise mode without notarized workflow selected.")
        }

        return (issues.isEmpty, issues, warnings)
    }

    // MARK: - GitHub

    func githubCLIExecutablePath() -> String? {
        ReleaseShell.githubCLIPath()
    }

    func showGitHubCLIUnavailableAlert() {
        alertMessage = "GitHub CLI (`gh`) was not found. Install it with Homebrew (`brew install gh`) or set RELEASE_ASSISTANT_GH_PATH to its executable path."
        showAlert = true
    }

    func connectGitHub() {
        guard !isRunning else { return }
        guard let githubCLI = githubCLIExecutablePath() else {
            showGitHubCLIUnavailableAlert()
            return
        }
        let host = detectedGitHubHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let loginHost = host.isEmpty ? "github.com" : host
#if os(macOS)
        guard let loginURL = URL(string: "https://\(loginHost)/login/device"), NSWorkspace.shared.open(loginURL) else {
            alertMessage = "Unable to open the GitHub sign-in page. Open https://\(loginHost)/login/device and use the code shown in Output."
            showAlert = true
            return
        }
#endif
        githubConnectionStatus = "Complete sign-in in browser..."
        var args = ["auth", "login", "--web", "--scopes", "repo,workflow"]
        if !host.isEmpty, host.lowercased() != "github.com" {
            args += ["--hostname", host]
        }
        runProcessCommand(executable: githubCLI, arguments: args, workingDirectory: githubCommandWorkingDirectory)
    }

    func openGitHubWorkflows() {
        guard let selector = githubRepoSelector(), !selector.isEmpty else {
            alertMessage = "GitHub repository could not be detected."
            showAlert = true
            return
        }
        let parts = selector.split(separator: "/", maxSplits: 2).map(String.init)
        let urlString: String
        if parts.count == 3 {
            urlString = "https://\(parts[0])/\(parts[1])/\(parts[2])/actions"
        } else {
            urlString = "https://github.com/\(selector)/actions"
        }
#if os(macOS)
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
#endif
    }

    func isSafeShellValue(_ value: String) -> Bool {
        if value.isEmpty { return false }
        return value.range(of: #"[^A-Za-z0-9._/@:+\- ]"#, options: .regularExpression) == nil
    }

    func workflowGuidelineText() -> String {
        let host = detectedGitHubHost.isEmpty ? "unknown" : detectedGitHubHost
        if releaseExecutionMode == .githubRemote {
            return "Guideline: Remote release uses a workflow_dispatch release workflow through `gh workflow run` on \(host)."
        }
        if isGitHubEnterpriseEnvironment() {
            return "Guideline: GitHub Enterprise (\(host)) should use self-hosted release workflows (`pre-release-ci.yml` + `release-notarized-selfhosted.yml`) and authenticated `gh` access."
        }
        return "Guideline: GitHub private/public on github.com should use hosted workflows by default (`pre-release-ci.yml` + `release-notarized.yml`) with `gh` authenticated."
    }

    func isGitHubEnterpriseEnvironment() -> Bool {
        guard !detectedGitHubHost.isEmpty else { return false }
        return detectedGitHubHost.lowercased() != "github.com"
    }

    // MARK: - Project selection

    func refreshProjectOptions() {
        let fm = FileManager.default
        var discovered: [ProjectOption] = []
        var readableBaseCount = 0
        let currentRepo = trimmedRepoPath
        let defaultBase = "/Users/\(NSUserName())/Coding/XCode Projects"
        let legacyBase = "/Users/h3p/Coding/XCode Projects"
        let dynamicBase = currentRepo.isEmpty ? "" : URL(fileURLWithPath: currentRepo).deletingLastPathComponent().path
        var basePaths: [String] = [dynamicBase, defaultBase, legacyBase]
        basePaths = Array(Set(basePaths.filter { !$0.isEmpty })).sorted()

        for basePath in basePaths {
            guard let entries = try? fm.contentsOfDirectory(atPath: basePath) else { continue }
            readableBaseCount += 1
            for entry in entries.sorted() {
                let fullPath = "\(basePath)/\(entry)"
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: fullPath, isDirectory: &isDir), isDir.boolValue else { continue }

                if repoLooksLikeReleaseProject(fullPath) {
                    discovered.append(ProjectOption(id: fullPath, name: entry, path: fullPath))
                }
            }
        }

        // A repository the user picked stays selectable even when it has no release scripts yet
        // (for example a project that only uses a remote workflow).
        var currentIsDirectory: ObjCBool = false
        let currentExists = !currentRepo.isEmpty
            && fm.fileExists(atPath: currentRepo, isDirectory: &currentIsDirectory)
            && currentIsDirectory.boolValue
        if currentExists {
            let fallbackName = URL(fileURLWithPath: currentRepo).lastPathComponent
            discovered.append(ProjectOption(id: currentRepo, name: fallbackName.isEmpty ? "Selected Repo" : fallbackName, path: currentRepo))
        }

        projectOptions = Array(Set(discovered)).sorted { $0.name.lowercased() < $1.name.lowercased() }
        if projectOptions.contains(where: { $0.path == currentRepo }) {
            selectedProjectPath = currentRepo
        } else if !currentExists, let first = projectOptions.first {
            repoPath = first.path
            selectedProjectPath = first.path
        } else {
            selectedProjectPath = ""
        }

        if projectOptions.isEmpty {
            statusMessage = readableBaseCount == 0
                ? "Auto-detect has no folder access. Choose a repository folder."
                : "No release projects found. Choose a repository folder."
        }
    }

    func chooseRepoPath() {
#if os(macOS)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Select"
        panel.message = "Select your release repository folder."

        if panel.runModal() == .OK, let url = panel.url {
            repoPath = url.path
            refreshProjectOptions()
            statusMessage = "Repository selected: \(url.lastPathComponent)"
        }
#endif
    }

    /// Re-reads the project list and the selected repository without changing edited metadata.
    func refreshProject() {
        refreshProjectOptions()
        reloadProject(applyDefaults: true, force: false)
    }

    func repoLooksLikeReleaseProject(_ path: String) -> Bool {
        let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPath.isEmpty else { return false }
        let fm = FileManager.default
        if fm.fileExists(atPath: "\(trimmedPath)/scripts/release_all.sh")
            || fm.fileExists(atPath: "\(trimmedPath)/scripts/release_prep.sh") {
            return true
        }
        let workflows = (try? fm.contentsOfDirectory(atPath: "\(trimmedPath)/.github/workflows")) ?? []
        return workflows.contains { $0.lowercased().contains("release") }
    }

    func resetReleaseMetadata() {
        version = ""
        releaseTag = ""
        releaseDate = ""
        zipPath = ""
        sha256 = ""
        productName = ""
    }

    // MARK: - Background inspection

    /// Reads the repository off the main thread, then applies the result. A newer request cancels an older one.
    func reloadProject(applyDefaults: Bool, force: Bool, debounce: Bool = false) {
        let repo = trimmedRepoPath
        inspectionTask?.cancel()
        guard !repo.isEmpty else {
            isInspecting = false
            applyInspection(RepoInspection(), applyDefaults: false, force: false)
            return
        }

        let request = RepoInspectionRequest(
            repo: repo,
            contextSource: selectedContextSource,
            currentTag: releaseTag,
            wantsGitHubWorkflowLookup: releaseExecutionMode == .githubRemote
        )
        isInspecting = true
        rebuildPreflightChecklist()
        inspectionTask = Task {
            if debounce {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
            }
            let result = await Task.detached(priority: .userInitiated) {
                RepoInspector.inspect(request)
            }.value
            guard !Task.isCancelled else { return }
            isInspecting = false
            applyInspection(result, applyDefaults: applyDefaults, force: force)
        }
    }

    func applyInspection(_ result: RepoInspection, applyDefaults: Bool, force: Bool) {
        guard result.repo == trimmedRepoPath else { return }
        inspection = result

        hasXcodeWorkspace = result.xcodeProjectPath != nil
        hasVSCodeWorkspace = result.vscodeConfigPath != nil
        detectedXcodeProjectPath = result.xcodeProjectPath ?? ""
        detectedVSCodeConfigPath = result.vscodeConfigPath ?? ""
        detectedGitRemoteURL = result.remoteURL
        hasGitHubWorkspace = result.slug != nil || result.host != nil
        detectedGitHubHost = result.host ?? ""
        detectedGitHubRepo = result.slug ?? ""
        detectedRepoVisibility = result.visibility ?? ""

        if result.githubCLIPath == nil {
            githubConnectionStatus = "GitHub CLI not installed"
        } else {
            let displayHost = detectedGitHubHost.isEmpty ? "github.com" : detectedGitHubHost
            githubConnectionStatus = result.isGitHubAuthenticated
                ? "Connected to \(displayHost)"
                : "Not connected to \(displayHost)"
        }

        guard !result.repo.isEmpty else {
            activeWorkspaceSource = "Auto"
            rebuildPreflightChecklist()
            return
        }

        // Prevent selecting context sources that are unavailable for this repo.
        if selectedContextSource != .auto, !isContextSourceAvailable(selectedContextSource) {
            alertMessage = "\(selectedContextSource.rawValue) is not available for this repository."
            showAlert = true
            selectedContextSource = .auto
            return
        }

        let defaults = result.defaults
        if productName.isEmpty || force {
            productName = defaults.productName ?? URL(fileURLWithPath: result.repo).lastPathComponent
        }

        if applyDefaults {
            var loadedSources: [String] = []
            let sourceLabel = defaults.sourceLabel.isEmpty ? "Project" : defaults.sourceLabel
            let tagIsEmpty = releaseTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

            if let detectedVersion = defaults.version, !detectedVersion.isEmpty {
                version = detectedVersion
                if force || tagIsEmpty {
                    releaseTag = defaults.releaseTag ?? "v\(detectedVersion)"
                }
                loadedSources.append(sourceLabel)
            } else if let detectedTag = defaults.releaseTag, !detectedTag.isEmpty, force || tagIsEmpty {
                releaseTag = detectedTag
            }

            if let detectedZip = defaults.zipPath, !detectedZip.isEmpty,
               force || zipPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                zipPath = detectedZip
                loadedSources.append(sourceLabel)
            }

            if let detectedReleaseDate = defaults.releaseDate, !detectedReleaseDate.isEmpty,
               force || releaseDate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                releaseDate = detectedReleaseDate
                if let source = defaults.releaseDateSourceLabel, !source.isEmpty {
                    loadedSources.append(source)
                }
            }

            if result.slug != nil {
                loadedSources.append("GitHub")
            }

            if !loadedSources.isEmpty {
                let unique = Array(Set(loadedSources)).sorted().joined(separator: ", ")
                statusMessage = "Loaded defaults from \(unique)."
            } else if selectedContextSource != .auto {
                statusMessage = "No defaults found for \(selectedContextSource.rawValue)."
            }
        }

        switch selectedContextSource {
        case .auto:
            if defaults.sourceLabel.isEmpty || !isWorkspaceLabelAvailable(defaults.sourceLabel) {
                activeWorkspaceSource = preferredAvailableWorkspaceSource(preferred: result.slug == nil ? "Auto" : "GitHub")
            } else {
                activeWorkspaceSource = defaults.sourceLabel
            }
        case .xcode:
            activeWorkspaceSource = preferredAvailableWorkspaceSource(preferred: "Xcode")
        case .vscode:
            activeWorkspaceSource = preferredAvailableWorkspaceSource(preferred: "VS Code")
        case .github:
            activeWorkspaceSource = preferredAvailableWorkspaceSource(preferred: "GitHub")
        }

        rebuildPreflightChecklist()
    }

    func isContextSourceAvailable(_ source: ProjectContextSource) -> Bool {
        switch source {
        case .auto:
            return true
        case .xcode:
            return hasXcodeWorkspace
        case .vscode:
            return hasVSCodeWorkspace
        case .github:
            return hasGitHubWorkspace
        }
    }

    func isWorkspaceLabelAvailable(_ label: String) -> Bool {
        switch label {
        case "Xcode":
            return hasXcodeWorkspace
        case "VS Code":
            return hasVSCodeWorkspace
        case "GitHub":
            return hasGitHubWorkspace
        case "Auto":
            return true
        default:
            return false
        }
    }

    func preferredAvailableWorkspaceSource(preferred: String) -> String {
        if isWorkspaceLabelAvailable(preferred) {
            return preferred
        }
        if hasXcodeWorkspace { return "Xcode" }
        if hasVSCodeWorkspace { return "VS Code" }
        if hasGitHubWorkspace { return "GitHub" }
        return "Auto"
    }

    func escapeForPerlDoubleQuotedReplacement(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "$", with: "\\$")
            .replacingOccurrences(of: "@", with: "\\@")
            .replacingOccurrences(of: "/", with: "\\/")
    }

    // MARK: - Preflight checklist (pure, derived from the cached inspection)

    func rebuildPreflightChecklist() {
        let repo = trimmedRepoPath
        guard !repo.isEmpty else {
            preflightChecklist = .init(items: [
                .init(id: "repo", title: "Repository selected", detail: "Set a repo path before running release.", isGood: false)
            ])
            return
        }
        guard inspection.repo == repo else {
            preflightChecklist = .init(items: [
                .init(id: "repo", title: "Reading repository", detail: "Checking git state, changelog and workflows...", isGood: false)
            ])
            return
        }
        guard inspection.isDirectory else {
            preflightChecklist = .init(items: [
                .init(id: "repo", title: "Repository folder", detail: "The path does not exist or is not a folder.", isGood: false)
            ])
            return
        }

        let trimmedTag = normalizedReleaseTag().trimmingCharacters(in: .whitespacesAndNewlines)
        let tagIsMissing = trimmedTag.isEmpty || trimmedTag == "v"
        let tagExists = inspection.existingTags.contains(trimmedTag)
        let hasTagSection = RepoInspector.hasChangelogSection(in: inspection.changelog, tag: trimmedTag)
        let enterprise = isGitHubEnterpriseEnvironment()
        let isRemote = releaseExecutionMode == .githubRemote
        let missingWorkflows = isRemote
            ? []
            : missingRequiredWorkflowFiles(
                effectiveDryRun: dryRunOnly,
                triggerNotarized: triggerNotarized,
                useGitHubHostedNotarized: useGitHubHostedNotarized,
                enterpriseEnvironment: enterprise
            )
        let remotePlan = inspection.remotePlan

        let gitDetail: String
        if !inspection.isGitRepo {
            gitDetail = "The selected folder is not a Git repository."
        } else if inspection.isGitClean {
            gitDetail = "No unstaged or uncommitted changes."
        } else {
            gitDetail = "Working tree has changes. Commit/stash before full release."
        }

        let tagDetail: String
        if tagIsMissing {
            tagDetail = "Set a valid release tag first."
        } else if tagExists {
            tagDetail = "Tag \(trimmedTag) already exists."
        } else {
            tagDetail = "Tag \(trimmedTag) is available."
        }

        let workflowDetail: String
        if isRemote {
            workflowDetail = remotePlan.map { "Dispatch workflow ready: \($0.fileName)." } ?? "Missing workflow_dispatch release workflow."
        } else if missingWorkflows.isEmpty {
            workflowDetail = dryRunOnly ? "Dry-run mode: workflow files optional." : "Required workflow files are present."
        } else {
            workflowDetail = "Missing: \(missingWorkflows.joined(separator: ", "))"
        }

        preflightChecklist = .init(items: [
            .init(
                id: "clean_git",
                title: "Clean git tree",
                detail: gitDetail,
                isGood: inspection.isGitRepo && inspection.isGitClean
            ),
            .init(
                id: "tag_absent",
                title: "Tag absent",
                detail: tagDetail,
                isGood: inspection.isGitRepo && !tagIsMissing && !tagExists
            ),
            .init(
                id: "changelog_entry",
                title: "CHANGELOG entry",
                detail: hasTagSection
                    ? "Found a changelog section for \(trimmedTag)."
                    : "Missing CHANGELOG section for \(tagIsMissing ? "the release tag" : trimmedTag).",
                isGood: hasTagSection
            ),
            .init(
                id: "workflow_files",
                title: isRemote ? "Remote workflow" : "Workflow files",
                detail: workflowDetail,
                isGood: isRemote ? remotePlan != nil : missingWorkflows.isEmpty
            )
        ])
    }

    func contextDiagnosticsText() -> String {
        let repo = trimmedRepoPath
        let xcodeHit = detectedXcodeProjectPath.isEmpty ? "none" : detectedXcodeProjectPath
        let vscodeHit = detectedVSCodeConfigPath.isEmpty ? "none" : detectedVSCodeConfigPath
        let remoteValue = detectedGitRemoteURL.isEmpty ? "none" : detectedGitRemoteURL
        let visibilityCommand: String
        if detectedGitHubRepo.isEmpty {
            visibilityCommand = "skipped (repo slug unavailable)"
        } else if detectedGitHubHost.isEmpty || detectedGitHubHost.lowercased() == "github.com" {
            visibilityCommand = "gh repo view \"\(detectedGitHubRepo)\" --json visibility --jq .visibility"
        } else {
            visibilityCommand = "gh repo view \"\(detectedGitHubRepo)\" --hostname \"\(detectedGitHubHost)\" --json visibility --jq .visibility"
        }

        return """
        Xcode check:
          scan: \(repo)/**/*.xcodeproj/project.pbxproj
          hit: \(xcodeHit)
        VS Code checks:
          file: \(repo)/.vscode/release-assistant.json
          file: \(repo)/.vscode/settings.json
          hit: \(vscodeHit)
        GitHub checks:
          cmd: /usr/bin/git -C "\(repo)" remote get-url origin
          remote: \(remoteValue)
          parsed host: \(detectedGitHubHost.isEmpty ? "none" : detectedGitHubHost)
          parsed slug: \(detectedGitHubRepo.isEmpty ? "none" : detectedGitHubRepo)
          visibility cmd: \(visibilityCommand)
        """
    }

    // MARK: - Running commands

    func runProcessCommand(executable: String, arguments: [String], workingDirectory: String, successMessage: String? = nil) {
        guard !isRunning else { return }
        isRunning = true
        output = releaseAuditHeader(for: displayCommand(executable: executable, arguments: arguments, workingDirectory: workingDirectory))
        statusMessage = "Running command..."
        lastRunSucceeded = nil
        workflowProgress = 0.03
        workflowStage = "Starting command..."
        if aiMonitorEnabled {
            aiStatus = "Monitoring workflow output..."
            aiAdvice = "Waiting for workflow logs."
        } else {
            aiStatus = "Monitoring disabled."
        }
        isAIAnalyzing = false

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: workingDirectory)
        process.environment = ReleaseShell.environment()

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        // Output is collected off the main thread and appended in batches, so chatty scripts do not stall the UI.
        let buffer = ProcessOutputBuffer()
        let readHandle = pipe.fileHandleForReading
        readHandle.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            if buffer.append(data) {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(80))
                    appendOutputChunk(buffer.drain())
                }
            }
        }

        process.terminationHandler = { finished in
            let status = finished.terminationStatus
            let wasStopped = finished.terminationReason == .uncaughtSignal
            Task { @MainActor in
                // Give the pipe a moment to deliver the last lines before closing the run.
                try? await Task.sleep(for: .milliseconds(150))
                readHandle.readabilityHandler = nil
                appendOutputChunk(buffer.drain(final: true))
                finishCommand(status: status, wasStopped: wasStopped, successMessage: successMessage)
            }
        }

        do {
            try process.run()
            runningProcess = process
        } catch {
            readHandle.readabilityHandler = nil
            isRunning = false
            runningProcess = nil
            lastRunSucceeded = false
            workflowProgress = 0
            workflowStage = "Failed to start."
            statusMessage = "Command could not be started."
            alertMessage = "Failed to run command: \(error.localizedDescription)"
            showAlert = true
        }
    }

    func finishCommand(status: Int32, wasStopped: Bool, successMessage: String?) {
        isRunning = false
        runningProcess = nil
        let succeeded = status == 0 && !wasStopped
        lastRunSucceeded = succeeded
        if wasStopped {
            statusMessage = "Command stopped."
            workflowStage = "Stopped."
            aiStatus = aiMonitorEnabled ? "Run stopped." : aiStatus
        } else if succeeded {
            statusMessage = successMessage ?? "Command completed successfully."
            workflowProgress = 1.0
            workflowStage = "Completed successfully."
            if aiMonitorEnabled {
                aiStatus = "No critical issues detected."
            }
        } else {
            statusMessage = "Command failed with exit code \(status)."
            workflowProgress = max(workflowProgress, 0.92)
            workflowStage = "Failed."
            if aiMonitorEnabled {
                Task {
                    await analyzeOutputWithAI(
                        trigger: "Command finished with failure. Diagnose root cause and provide next steps.",
                        final: true
                    )
                }
            }
        }
        // Commands change git state, workflow files and sign-in status.
        reloadProject(applyDefaults: false, force: false)
    }

    func stopRunningCommand() {
        guard isRunning, let process = runningProcess, process.isRunning else { return }
        statusMessage = "Stopping..."
        process.terminate()
    }

    func displayCommand(executable: String, arguments: [String], workingDirectory: String) -> String {
        let joinedArgs = arguments.map { quoteShellForDisplay($0) }.joined(separator: " ")
        return "cd \(quoteShellForDisplay(workingDirectory)) && \(quoteShellForDisplay(executable)) \(joinedArgs)"
    }

    func quoteShellForDisplay(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }

    func releaseAuditHeader(for command: String) -> String {
        let ts = ISO8601DateFormatter().string(from: Date())
        let mode = command.contains("--dry-run") || command.contains("dry_run=true") || command.contains("dry-run=true") ? "dry-run" : "full-release"
        let host = detectedGitHubHost.isEmpty ? "unknown" : detectedGitHubHost
        let publisher: String
        if releaseExecutionMode == .githubRemote {
            publisher = "github-remote-workflow"
        } else if !triggerNotarized {
            publisher = "notarization-disabled"
        } else if useGitHubHostedNotarized {
            publisher = "github-hosted"
        } else if isGitHubEnterpriseEnvironment() {
            publisher = "enterprise-self-hosted"
        } else {
            publisher = "self-hosted"
        }
        let commandLine = command.replacingOccurrences(of: "\n", with: " ")
        return """
        === Release Assistant Audit ===
        timestamp: \(ts)
        repo: \(repoPath)
        host: \(host)
        tag: \(normalizedReleaseTag())
        mode: \(mode)
        publisher: \(publisher)
        command: \(commandLine)
        =================================

        """
    }

    func appendOutputChunk(_ text: String) {
        guard !text.isEmpty else { return }
        output += text
        // Keep the console responsive on very long runs: only the most recent output stays on screen.
        let limit = 200_000
        if output.utf8.count > limit {
            output = "[earlier output trimmed]\n" + String(output.suffix(limit * 3 / 4))
        }

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            updateWorkflowProgress(with: line)
            maybeTriggerAIMonitor(for: line)
        }
    }

    func maybeTriggerAIMonitor(for line: String) {
        guard aiMonitorEnabled, isRunning, !isAIAnalyzing else { return }
        let lower = line.lowercased()
        let looksBad = lower.contains("error")
            || lower.contains("failed")
            || lower.contains("exit code")
            || lower.contains("missing")
            || lower.contains("timed out")
        guard looksBad else { return }

        let now = Date()
        guard now.timeIntervalSince(lastAIMonitorAt) > 8 else { return }
        lastAIMonitorAt = now

        Task {
            await analyzeOutputWithAI(
                trigger: "Potential failure signal detected while workflow is running.",
                final: false
            )
        }
    }

    func updateWorkflowProgress(with line: String) {
        let text = line.lowercased()
        if text.contains("running release preflight") {
            setProgress(0.12, "Running release preflight")
        } else if text.contains("preflight checks passed") {
            setProgress(0.28, "Preflight checks passed")
        } else if text.contains("running release prep") {
            setProgress(0.42, "Preparing release docs/tag")
        } else if text.contains("created tag") || text.contains("tag push completed") {
            setProgress(0.60, "Tag prepared/pushed")
        } else if text.contains("waiting for pre-release ci") {
            setProgress(0.70, "Waiting for pre-release CI")
        } else if text.contains("pre-release ci passed") {
            setProgress(0.78, "Pre-release CI passed")
        } else if text.contains("triggering notarized workflow") {
            setProgress(0.86, "Triggering notarized workflow")
        } else if text.contains("waiting for release-notarized") || text.contains("gh run watch") {
            setProgress(0.90, "Waiting for workflow completion")
        } else if text.contains("verify published release asset payload") || text.contains("verify release asset") {
            setProgress(0.96, "Verifying published release asset")
        } else if text.contains("done.") {
            setProgress(1.0, "Completed successfully.")
        } else if text.contains("failed") || text.contains("error") {
            workflowStage = "Issue detected in logs..."
        }
    }

    func setProgress(_ value: Double, _ label: String) {
        if value > workflowProgress {
            workflowProgress = value
        }
        workflowStage = label
    }

    // MARK: - AI assistant

    func localFallbackAdvice(for excerpt: String) -> String {
        let lower = excerpt.lowercased()
        if lower.contains("unknown argument: --notarized") {
            return "Use `scripts/release_all.sh <tag>` without `--notarized` (notarized is default)."
        }
        if lower.contains("version mismatch") && lower.contains("marketing_version") {
            return "Update MARKETING_VERSION in project.pbxproj to match the release tag, commit, then rerun release."
        }
        if lower.contains("todo") && lower.contains("changelog") {
            return "Fill the target CHANGELOG section (remove TODO bullets), run docs prep, commit, and rerun."
        }
        if lower.contains("xcode 17+") {
            return "Hosted runner lacks Xcode 17+. Use hosted fallback workflow path or explicit hosted Xcode 16-compatible flow."
        }
        if lower.contains("missing appicon") || lower.contains("iconstack") {
            return "Icon payload check failed. Verify AppIcon assets in the built app and ensure release workflow uses the correct icon fallback path."
        }
        return "Review the last failing step in output, fix the first root-cause error, then rerun the same command."
    }

    func analyzeOutputWithAI(trigger: String, final: Bool) async {
        guard aiMonitorEnabled else { return }
        let excerpt = String(output.suffix(10000))
        guard !excerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        isAIAnalyzing = true
        aiStatus = final ? "Analyzing failure..." : "Monitoring and analyzing..."

#if canImport(FoundationModels)
        let model = SystemLanguageModel.default
        if model.availability == .available {
            do {
                let prompt = """
                You are a release engineering assistant.
                \(trigger)

                Analyze this shell/workflow log excerpt and return:
                1) Root cause (1 sentence)
                2) Exact next command(s) to run
                3) Files/workflows likely involved
                4) One safe retry sequence

                Keep it concise and actionable.

                Log excerpt:
                \(excerpt)
                """
                let response = try await LanguageModelSession().respond(to: prompt)
                let text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                aiAdvice = text.isEmpty ? localFallbackAdvice(for: excerpt) : text
                aiStatus = final ? "Failure analyzed." : "Potential issue analyzed."
                isAIAnalyzing = false
                return
            } catch {
                aiAdvice = "AI analysis failed (\(error.localizedDescription)). " + localFallbackAdvice(for: excerpt)
                aiStatus = "AI unavailable; used local fallback."
                isAIAnalyzing = false
                return
            }
        }
#endif

        aiAdvice = localFallbackAdvice(for: excerpt)
        aiStatus = "AI model unavailable; used local fallback."
        isAIAnalyzing = false
    }
}
