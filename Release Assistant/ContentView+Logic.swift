import SwiftUI
import Foundation
#if os(macOS)
import AppKit
#endif
#if canImport(FoundationModels)
import FoundationModels
#endif

extension ContentView {
    func openHelpDocumentation() {
        let fm = FileManager.default
        let candidates = [
            "\(repoPath)/README.md",
            Bundle.main.path(forResource: "README", ofType: "md") ?? ""
        ].filter { !$0.isEmpty }
        guard let path = candidates.first(where: { fm.fileExists(atPath: $0) }) else {
            alertMessage = "Help file not found. Expected README.md in the selected repo."
            showAlert = true
            return
        }
#if os(macOS)
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
#endif
    }

    struct ProjectDefaults {
        var version: String?
        var releaseTag: String?
        var releaseDate: String?
        var zipPath: String?
        var githubRepo: String?
        var sourceLabel: String = ""
        var releaseDateSourceLabel: String?
    }

    func normalizedReleaseTag() -> String {
        let trimmed = releaseTag.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") {
            return trimmed
        }
        return "v\(trimmed)"
    }

    func runReleasePipeline(dryRunOverride: Bool?) {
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
            enterpriseEnvironment: enterprise
        )
        if !security.isSecure {
            alertMessage = "Security guard blocked release:\n\n" + security.issues.joined(separator: "\n")
            showAlert = true
            return
        }
        let missingWorkflowFiles = missingRequiredWorkflowFiles(
            in: repoPath,
            effectiveDryRun: effectiveDryRun,
            triggerNotarized: triggerNotarized,
            useGitHubHostedNotarized: useGitHubHostedNotarized,
            enterpriseEnvironment: enterprise
        )
        if !missingWorkflowFiles.isEmpty {
            let missingList = missingWorkflowFiles.map { "- \($0)" }.joined(separator: "\n")
            let installerPath = "\(repoPath)/scripts/setup_release_workflows.sh"
            let hasInstaller = FileManager.default.isExecutableFile(atPath: installerPath)
            let installHint: String
            if hasInstaller {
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
            workingDirectory: repoPath
        )
    }

    func installWorkflowTemplates() {
        let installerPath = "\(repoPath)/scripts/setup_release_workflows.sh"
        guard FileManager.default.isExecutableFile(atPath: installerPath) else {
            alertMessage = "Missing executable installer: scripts/setup_release_workflows.sh"
            showAlert = true
            return
        }

        let enterpriseFlag = isGitHubEnterpriseEnvironment() ? " --enterprise-selfhosted" : ""
        var args = ["bash", "./scripts/setup_release_workflows.sh", "--target", repoPath, "--commit"]
        if !enterpriseFlag.isEmpty {
            args.insert("--enterprise-selfhosted", at: args.count - 1)
        }
        runProcessCommand(executable: "/usr/bin/env", arguments: args, workingDirectory: repoPath)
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
        in repo: String,
        effectiveDryRun: Bool,
        triggerNotarized: Bool,
        useGitHubHostedNotarized: Bool,
        enterpriseEnvironment: Bool
    ) -> [String] {
        let base = "\(repo)/.github/workflows"
        return requiredWorkflowFiles(
            effectiveDryRun: effectiveDryRun,
            triggerNotarized: triggerNotarized,
            useGitHubHostedNotarized: useGitHubHostedNotarized,
            enterpriseEnvironment: enterpriseEnvironment
        )
            .filter { !FileManager.default.fileExists(atPath: "\(base)/\($0)") }
    }

    func workflowReadinessSummary() -> (isReady: Bool, detail: String) {
        let enterprise = isGitHubEnterpriseEnvironment()
        let missing = missingRequiredWorkflowFiles(
            in: repoPath,
            effectiveDryRun: dryRunOnly,
            triggerNotarized: triggerNotarized,
            useGitHubHostedNotarized: useGitHubHostedNotarized,
            enterpriseEnvironment: enterprise
        )
        if missing.isEmpty {
            if dryRunOnly {
                return (true, "Dry-run selected: workflow files are optional for local validation.")
            }
            if enterprise {
                return (true, "Enterprise mode: required self-hosted workflows are present.")
            }
            return (true, "Required workflows detected for the selected release mode.")
        }

        let detail = "Missing: " + missing.joined(separator: ", ")
        return (false, detail)
    }

    func releaseSecurityStatus(
        effectiveDryRun: Bool,
        triggerNotarized: Bool,
        useGitHubHostedNotarized: Bool,
        enterpriseEnvironment: Bool
    ) -> (isSecure: Bool, issues: [String], warnings: [String]) {
        var issues: [String] = []
        var warnings: [String] = []
        let fm = FileManager.default
        let trimmedRepoPath = repoPath.trimmingCharacters(in: .whitespacesAndNewlines)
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

        if triggerNotarized {
            if !isGitHubAuthenticated(host: detectedGitHubHost) {
                issues.append("GitHub CLI is not authenticated (`gh auth status` failed).")
            }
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

    func isGitHubAuthenticated(host: String) -> Bool {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let status: Int32?
        if trimmedHost.isEmpty || trimmedHost.lowercased() == "github.com" {
            status = runProcessStatus(executable: "/usr/bin/env", arguments: ["gh", "auth", "status"])
        } else {
            status = runProcessStatus(executable: "/usr/bin/env", arguments: ["gh", "auth", "status", "--hostname", trimmedHost])
        }
        return status == 0
    }

    func isSafeShellValue(_ value: String) -> Bool {
        if value.isEmpty { return false }
        return value.range(of: #"[^A-Za-z0-9._/@:+\- ]"#, options: .regularExpression) == nil
    }

    func workflowGuidelineText() -> String {
        let host = detectedGitHubHost.isEmpty ? "unknown" : detectedGitHubHost
        if isGitHubEnterpriseEnvironment() {
            return "Guideline: GitHub Enterprise (\(host)) should use self-hosted release workflows (`pre-release-ci.yml` + `release-notarized-selfhosted.yml`) and authenticated `gh` access."
        }
        return "Guideline: GitHub private/public on github.com should use hosted workflows by default (`pre-release-ci.yml` + `release-notarized.yml`) with `gh` authenticated."
    }

    func isGitHubEnterpriseEnvironment() -> Bool {
        guard !detectedGitHubHost.isEmpty else { return false }
        return detectedGitHubHost.lowercased() != "github.com"
    }

    func refreshProjectOptions() {
        let fm = FileManager.default
        var discovered: [ProjectOption] = []
        var readableBaseCount = 0
        let trimmedRepoPath = repoPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultBase = "/Users/\(NSUserName())/Coding/XCode Projects"
        let legacyBase = "/Users/h3p/Coding/XCode Projects"
        let dynamicBase = trimmedRepoPath.isEmpty ? "" : URL(fileURLWithPath: trimmedRepoPath).deletingLastPathComponent().path
        var basePaths: [String] = [dynamicBase, defaultBase, legacyBase]
        basePaths = Array(Set(basePaths.filter { !$0.isEmpty })).sorted()

        for basePath in basePaths {
            guard let entries = try? fm.contentsOfDirectory(atPath: basePath) else { continue }
            readableBaseCount += 1
            for entry in entries.sorted() {
                let fullPath = "\(basePath)/\(entry)"
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: fullPath, isDirectory: &isDir), isDir.boolValue else { continue }

                if repoContainsReleaseScripts(fullPath) {
                    discovered.append(ProjectOption(id: fullPath, name: entry, path: fullPath))
                }
            }
        }
        if repoContainsReleaseScripts(trimmedRepoPath) {
            let fallbackName = URL(fileURLWithPath: trimmedRepoPath).lastPathComponent
            discovered.append(ProjectOption(id: trimmedRepoPath, name: fallbackName.isEmpty ? "Selected Repo" : fallbackName, path: trimmedRepoPath))
        }
        projectOptions = Array(Set(discovered)).sorted { $0.name.lowercased() < $1.name.lowercased() }
        if projectOptions.contains(where: { $0.path == repoPath }) {
            selectedProjectPath = repoPath
        } else if !projectOptions.isEmpty, !repoContainsReleaseScripts(repoPath) {
            repoPath = projectOptions[0].path
            selectedProjectPath = projectOptions[0].path
        } else if !selectedProjectPath.isEmpty, !projectOptions.contains(where: { $0.path == selectedProjectPath }) {
            selectedProjectPath = ""
        }

        if projectOptions.isEmpty && readableBaseCount == 0 {
            statusMessage = "Auto-detect has no folder access. Choose a repository folder."
        }
    }

    @MainActor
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
            selectedProjectPath = url.path
            refreshProjectOptions()
            applyProjectDefaultsIfNeeded(for: url.path, force: true)
            refreshPreflightChecklist()
            statusMessage = "Repository selected: \(URL(fileURLWithPath: url.path).lastPathComponent)"
        } else {
            statusMessage = "No repository selected."
        }
#endif
    }

    @MainActor
    func refreshProjectOptionsInteractive() {
        refreshProjectOptions()
        if projectOptions.isEmpty || !repoContainsReleaseScripts(repoPath) {
            chooseRepoPath()
        } else {
            statusMessage = "Detected \(projectOptions.count) release project(s)."
        }
    }

    func repoContainsReleaseScripts(_ path: String) -> Bool {
        let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPath.isEmpty else { return false }
        let fm = FileManager.default
        let releaseAll = "\(trimmedPath)/scripts/release_all.sh"
        let releasePrep = "\(trimmedPath)/scripts/release_prep.sh"
        return fm.fileExists(atPath: releaseAll) || fm.fileExists(atPath: releasePrep)
    }

    func applyProjectDefaultsIfNeeded(for path: String, force: Bool) {
        let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPath.isEmpty else { return }
        guard !isApplyingProjectDefaults else { return }

        isApplyingProjectDefaults = true
        defer { isApplyingProjectDefaults = false }

        hasXcodeWorkspace = hasXcodeProject(in: trimmedPath)
        hasVSCodeWorkspace = hasVSCodeProject(in: trimmedPath)
        detectedXcodeProjectPath = firstXcodeProjectFilePath(in: trimmedPath) ?? ""
        detectedVSCodeConfigPath = firstVSCodeConfigPath(in: trimmedPath) ?? ""
        detectedGitRemoteURL = loadGitRemoteURL(in: trimmedPath)
        let remote = loadGitRemoteInfo(in: trimmedPath)
        hasGitHubWorkspace = remote.slug != nil || remote.host != nil
        detectedGitHubHost = remote.host ?? ""
        detectedRepoVisibility = loadGitHubRepoVisibility(slug: remote.slug, host: remote.host) ?? ""

        // Prevent selecting context sources that are unavailable for this repo.
        if selectedContextSource != .auto, !isContextSourceAvailable(selectedContextSource) {
            alertMessage = "Source is not available."
            showAlert = true
            selectedContextSource = .auto
        }

        let defaults = loadProjectDefaults(from: trimmedPath)
        var loadedSources: [String] = []

        if let detectedVersion = defaults.version, !detectedVersion.isEmpty {
            let previousTag = normalizedReleaseTag()
            version = detectedVersion
            let autoTag = "v\(detectedVersion)"
            if force || releaseTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || releaseTag == previousTag {
                releaseTag = defaults.releaseTag ?? autoTag
            }
            loadedSources.append(defaults.sourceLabel.isEmpty ? "Project" : defaults.sourceLabel)
        } else if let detectedTag = defaults.releaseTag, !detectedTag.isEmpty, (force || releaseTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
            releaseTag = detectedTag
        }

        if let detectedZip = defaults.zipPath, !detectedZip.isEmpty, (force || zipPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || zipPath == "Neon.Vision.Editor.app.zip") {
            zipPath = detectedZip
            loadedSources.append(defaults.sourceLabel.isEmpty ? "Project" : defaults.sourceLabel)
        }

        if let detectedReleaseDate = defaults.releaseDate,
           !detectedReleaseDate.isEmpty,
           (force || releaseDate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
            releaseDate = detectedReleaseDate
            if let source = defaults.releaseDateSourceLabel, !source.isEmpty {
                loadedSources.append(source)
            }
        }

        if let repo = defaults.githubRepo {
            detectedGitHubRepo = repo
            loadedSources.append("GitHub")
        } else {
            detectedGitHubRepo = ""
        }

        switch selectedContextSource {
        case .auto:
            if defaults.sourceLabel.isEmpty || !isWorkspaceLabelAvailable(defaults.sourceLabel) {
                activeWorkspaceSource = preferredAvailableWorkspaceSource(preferred: defaults.githubRepo == nil ? "Auto" : "GitHub")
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

        if !loadedSources.isEmpty {
            let unique = Array(Set(loadedSources)).sorted().joined(separator: ", ")
            statusMessage = "Loaded defaults from \(unique)."
        } else if selectedContextSource != .auto {
            statusMessage = "No defaults found for \(selectedContextSource.rawValue)."
        }

        refreshPreflightChecklist()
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

    func loadProjectDefaults(from repo: String) -> ProjectDefaults {
        let xcodeDefaults = loadDefaultsFromXcodeProject(in: repo)
        let vscodeOverrides = loadDefaultsFromVSCode(in: repo)
        let githubRepo = loadGitRemoteInfo(in: repo).slug
        switch selectedContextSource {
        case .xcode:
            var value = xcodeDefaults
            value.githubRepo = githubRepo
            value.sourceLabel = "Xcode"
            if let date = loadReleaseDateFromChangelog(in: repo, preferredTag: value.releaseTag) {
                value.releaseDate = date
                value.releaseDateSourceLabel = "CHANGELOG"
            } else if let date = loadReleaseDateFromGitTag(in: repo, preferredTag: value.releaseTag) {
                value.releaseDate = date
                value.releaseDateSourceLabel = "Git tag"
            }
            return value
        case .vscode:
            var value = vscodeOverrides
            value.githubRepo = githubRepo
            value.sourceLabel = "VS Code"
            if value.releaseDate == nil || value.releaseDate?.isEmpty == true {
                if let date = loadReleaseDateFromChangelog(in: repo, preferredTag: value.releaseTag) {
                    value.releaseDate = date
                    value.releaseDateSourceLabel = "CHANGELOG"
                } else if let date = loadReleaseDateFromGitTag(in: repo, preferredTag: value.releaseTag) {
                    value.releaseDate = date
                    value.releaseDateSourceLabel = "Git tag"
                }
            } else {
                value.releaseDateSourceLabel = "VS Code"
            }
            return value
        case .github:
            let tag = releaseTag.trimmingCharacters(in: .whitespacesAndNewlines)
            let date = loadReleaseDateFromGitTag(in: repo, preferredTag: tag.isEmpty ? nil : tag)
            return ProjectDefaults(
                version: nil,
                releaseTag: nil,
                releaseDate: date,
                zipPath: nil,
                githubRepo: githubRepo,
                sourceLabel: "GitHub",
                releaseDateSourceLabel: date == nil ? nil : "Git tag"
            )
        case .auto:
            let combinedVersion = vscodeOverrides.version ?? xcodeDefaults.version
            let combinedTag = vscodeOverrides.releaseTag ?? xcodeDefaults.releaseTag ?? combinedVersion.map { "v\($0)" }
            let combinedDate = vscodeOverrides.releaseDate
                ?? loadReleaseDateFromChangelog(in: repo, preferredTag: combinedTag)
                ?? loadReleaseDateFromGitTag(in: repo, preferredTag: combinedTag)
            let combinedZip = vscodeOverrides.zipPath ?? xcodeDefaults.zipPath

            return ProjectDefaults(
                version: combinedVersion,
                releaseTag: combinedTag,
                releaseDate: combinedDate,
                zipPath: combinedZip,
                githubRepo: githubRepo,
                sourceLabel: (vscodeOverrides.version != nil || vscodeOverrides.releaseTag != nil || vscodeOverrides.zipPath != nil) ? "VS Code" : "Xcode",
                releaseDateSourceLabel: vscodeOverrides.releaseDate != nil ? "VS Code" : (combinedDate == nil ? nil : (loadReleaseDateFromChangelog(in: repo, preferredTag: combinedTag) != nil ? "CHANGELOG" : "Git tag"))
            )
        }
    }

    func loadDefaultsFromXcodeProject(in repo: String) -> ProjectDefaults {
        guard let path = firstXcodeProjectFilePath(in: repo),
              let content = try? String(contentsOfFile: path, encoding: .utf8) else {
            return ProjectDefaults()
        }

        let version = firstMatch(in: content, pattern: #"MARKETING_VERSION\s*=\s*([^;]+);"#)
            .map(cleanBuildSettingValue)
        var product = firstMatch(in: content, pattern: #"PRODUCT_NAME\s*=\s*([^;]+);"#)
            .map(cleanBuildSettingValue)
        if let value = product, value.contains("$(") {
            product = nil
        }

        let fallbackName = URL(fileURLWithPath: path).deletingLastPathComponent().deletingPathExtension().lastPathComponent
        let appName = (product?.isEmpty == false ? product! : fallbackName)
        let suggestedZip = appName
            .replacingOccurrences(of: " ", with: ".")
            .appending(".app.zip")

        return ProjectDefaults(
            version: version,
            releaseTag: version.map { "v\($0)" },
            zipPath: suggestedZip,
            githubRepo: nil
        )
    }

    func loadDefaultsFromVSCode(in repo: String) -> ProjectDefaults {
        let candidates = [
            "\(repo)/.vscode/release-assistant.json",
            "\(repo)/.vscode/settings.json"
        ]

        for file in candidates {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: file)),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }

            let version = (json["releaseAssistant.version"] as? String)
                ?? (json["version"] as? String)
            let releaseTag = (json["releaseAssistant.releaseTag"] as? String)
                ?? (json["releaseTag"] as? String)
            let releaseDate = (json["releaseAssistant.releaseDate"] as? String)
                ?? (json["releaseDate"] as? String)
            let zipPath = (json["releaseAssistant.zipPath"] as? String)
                ?? (json["zipPath"] as? String)

            if version != nil || releaseTag != nil || releaseDate != nil || zipPath != nil {
                return ProjectDefaults(version: version, releaseTag: releaseTag, releaseDate: releaseDate, zipPath: zipPath, githubRepo: nil, sourceLabel: "VS Code")
            }
        }

        return ProjectDefaults()
    }

    func hasXcodeProject(in repo: String) -> Bool {
        firstXcodeProjectFilePath(in: repo) != nil
    }

    func hasVSCodeProject(in repo: String) -> Bool {
        firstVSCodeConfigPath(in: repo) != nil
    }

    func firstXcodeProjectFilePath(in repo: String) -> String? {
        guard let enumerator = FileManager.default.enumerator(atPath: repo) else { return nil }
        while let next = enumerator.nextObject() as? String {
            if next.hasSuffix(".xcodeproj/project.pbxproj") {
                return "\(repo)/\(next)"
            }
        }
        return nil
    }

    func firstVSCodeConfigPath(in repo: String) -> String? {
        let candidates = [
            "\(repo)/.vscode/release-assistant.json",
            "\(repo)/.vscode/settings.json"
        ]
        return candidates.first(where: { FileManager.default.fileExists(atPath: $0) })
    }

    func loadGitRemoteURL(in repo: String) -> String {
        runCaptureProcess(
            executable: "/usr/bin/git",
            arguments: ["-C", repo, "remote", "get-url", "origin"]
        ).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func loadReleaseDateFromChangelog(in repo: String, preferredTag: String?) -> String? {
        let candidates = ["CHANGELOG.md", "Changelog.md", "changelog.md"]
            .map { "\(repo)/\($0)" }
        guard let file = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }),
              let content = try? String(contentsOfFile: file, encoding: .utf8) else {
            return nil
        }

        if let tag = preferredTag?.trimmingCharacters(in: .whitespacesAndNewlines), !tag.isEmpty {
            let escapedTag = NSRegularExpression.escapedPattern(for: tag)
            let tagPattern = #"(?im)^##\s*\[\#(escapedTag)\]\s*-\s*(\d{4}-\d{2}-\d{2})"#
                .replacingOccurrences(of: "#(escapedTag)", with: escapedTag)
            if let match = firstMatch(in: content, pattern: tagPattern) {
                return match
            }
        }

        return firstMatch(in: content, pattern: #"(?im)^##\s*(?:\[[^\]]+\]|[^\n-]+)\s*-\s*(\d{4}-\d{2}-\d{2})"#)
    }

    func loadReleaseDateFromGitTag(in repo: String, preferredTag: String?) -> String? {
        func dateForTag(_ tag: String) -> String? {
            // Resolve annotated tags to their target commit before reading the commit date.
            let out = runCaptureProcess(
                executable: "/usr/bin/git",
                arguments: ["-C", repo, "log", "-1", "--format=%cs", "\(tag)^{}"]
            )
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard out.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return nil }
            return out
        }

        if let tag = preferredTag?.trimmingCharacters(in: .whitespacesAndNewlines), !tag.isEmpty {
            if let hit = dateForTag(tag) { return hit }
            if !tag.hasPrefix("v"), let hit = dateForTag("v\(tag)") { return hit }
        }

        let latestTag = runCaptureProcess(
            executable: "/usr/bin/git",
            arguments: ["-C", repo, "describe", "--tags", "--abbrev=0"]
        )
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !latestTag.isEmpty else { return nil }
        return dateForTag(latestTag)
    }

    func loadGitRemoteInfo(in repo: String) -> (host: String?, slug: String?) {
        let raw = loadGitRemoteURL(in: repo)
        guard !raw.isEmpty else { return (nil, nil) }

        let patterns = [
            #"^(?:https?://|ssh://git@)([^/:]+)[:/](.+?)(?:\.git)?$"#,
            #"^git@([^:]+):(.+?)(?:\.git)?$"#
        ]
        let nsRaw = raw as NSString
        let fullRange = NSRange(location: 0, length: nsRaw.length)
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            guard let match = regex.firstMatch(in: raw, options: [], range: fullRange), match.numberOfRanges >= 3 else { continue }
            let host = nsRaw.substring(with: match.range(at: 1))
            let slug = nsRaw.substring(with: match.range(at: 2))
            if !host.isEmpty, !slug.isEmpty {
                return (host, slug)
            }
        }
        return (nil, nil)
    }

    func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let nsText = text as NSString
        let range = NSRange(location: 0, length: nsText.length)
        guard let match = regex.firstMatch(in: text, options: [], range: range), match.numberOfRanges > 1 else { return nil }
        return nsText.substring(with: match.range(at: 1))
    }

    func cleanBuildSettingValue(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\"", with: "")
    }

    func escapeForPerlDoubleQuotedReplacement(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "$", with: "\\$")
    }

    func refreshPreflightChecklist() {
        let trimmedRepo = repoPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedRepo.isEmpty else {
            preflightChecklist = .init(items: [
                .init(id: "repo", title: "Repository selected", detail: "Set a repo path before running release.", isGood: false)
            ])
            return
        }

        let trimmedTag = normalizedReleaseTag().trimmingCharacters(in: .whitespacesAndNewlines)

        let gitStatus = runCaptureProcess(
            executable: "/usr/bin/git",
            arguments: ["-C", trimmedRepo, "status", "--porcelain"]
        )
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let isGitClean = gitStatus.isEmpty

        let tagExists: Bool
        if trimmedTag.isEmpty || trimmedTag == "v" {
            tagExists = true
        } else {
            let existing = runCaptureProcess(
                executable: "/usr/bin/git",
                arguments: ["-C", trimmedRepo, "rev-parse", "-q", "--verify", "refs/tags/\(trimmedTag)"]
            )
                .trimmingCharacters(in: .whitespacesAndNewlines)
            tagExists = !existing.isEmpty
        }

        let hasTagSection = hasChangelogSection(in: trimmedRepo, tag: trimmedTag)
        let enterprise = isGitHubEnterpriseEnvironment()
        let missingWorkflows = missingRequiredWorkflowFiles(
            in: trimmedRepo,
            effectiveDryRun: dryRunOnly,
            triggerNotarized: triggerNotarized,
            useGitHubHostedNotarized: useGitHubHostedNotarized,
            enterpriseEnvironment: enterprise
        )

        preflightChecklist = .init(items: [
            .init(
                id: "clean_git",
                title: "Clean git tree",
                detail: isGitClean ? "No unstaged or uncommitted changes." : "Working tree has changes. Commit/stash before full release.",
                isGood: isGitClean
            ),
            .init(
                id: "tag_absent",
                title: "Tag absent",
                detail: (trimmedTag.isEmpty || trimmedTag == "v")
                    ? "Set a valid release tag first."
                    : (tagExists ? "Tag \(trimmedTag) already exists." : "Tag \(trimmedTag) is available."),
                isGood: !(trimmedTag.isEmpty || trimmedTag == "v") && !tagExists
            ),
            .init(
                id: "changelog_entry",
                title: "CHANGELOG entry",
                detail: hasTagSection
                    ? "Found a changelog section for \(trimmedTag)."
                    : "Missing CHANGELOG section for \(trimmedTag).",
                isGood: hasTagSection
            ),
            .init(
                id: "workflow_files",
                title: "Workflow files",
                detail: missingWorkflows.isEmpty
                    ? (dryRunOnly ? "Dry-run mode: workflow files optional." : "Required workflow files are present.")
                    : "Missing: \(missingWorkflows.joined(separator: ", "))",
                isGood: missingWorkflows.isEmpty
            )
        ])
    }

    func hasChangelogSection(in repo: String, tag: String) -> Bool {
        let candidates = ["CHANGELOG.md", "Changelog.md", "changelog.md"]
            .map { "\(repo)/\($0)" }
        guard let path = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }),
              let content = try? String(contentsOfFile: path, encoding: .utf8) else {
            return false
        }
        let trimmedTag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTag.isEmpty, trimmedTag != "v" else { return false }

        var patterns: [String] = []
        let escapedTag = NSRegularExpression.escapedPattern(for: trimmedTag)
        patterns.append(#"(?im)^##\s*(?:\[\s*#(tag)\s*\]|#(tag))\s*-\s*(\d{4}-\d{2}-\d{2})\b"#.replacingOccurrences(of: "#(tag)", with: escapedTag))
        if trimmedTag.hasPrefix("v"), trimmedTag.count > 1 {
            let noV = String(trimmedTag.dropFirst())
            let escapedNoV = NSRegularExpression.escapedPattern(for: noV)
            patterns.append(#"(?im)^##\s*(?:\[\s*#(tag)\s*\]|#(tag))\s*-\s*(\d{4}-\d{2}-\d{2})\b"#.replacingOccurrences(of: "#(tag)", with: escapedNoV))
        }

        return patterns.contains { pattern in
            content.range(of: pattern, options: .regularExpression) != nil
        }
    }

    func contextDiagnosticsText() -> String {
        let repo = repoPath.trimmingCharacters(in: .whitespacesAndNewlines)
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

    func runCaptureProcess(executable: String, arguments: [String], workingDirectory: String? = nil) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let workingDirectory, !workingDirectory.isEmpty {
            process.currentDirectoryURL = URL(fileURLWithPath: workingDirectory)
        }

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }

    func runProcessStatus(executable: String, arguments: [String], workingDirectory: String? = nil) -> Int32? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let workingDirectory, !workingDirectory.isEmpty {
            process.currentDirectoryURL = URL(fileURLWithPath: workingDirectory)
        }
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        } catch {
            return nil
        }
    }

    func runProcessCommand(executable: String, arguments: [String], workingDirectory: String) {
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

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            guard let self = self else { return }
            let data = handle.availableData
            if data.isEmpty { return }
            if let text = String(data: data, encoding: .utf8) {
                DispatchQueue.main.async {
                    self.appendOutputChunk(text)
                }
            }
        }

        process.terminationHandler = { process in
            DispatchQueue.main.async {
                isRunning = false
                let succeeded = process.terminationStatus == 0
                lastRunSucceeded = succeeded
                statusMessage = succeeded ? "Command completed successfully." : "Command failed with exit code \(process.terminationStatus)."
                workflowProgress = succeeded ? 1.0 : max(workflowProgress, 0.92)
                workflowStage = succeeded ? "Completed successfully." : "Failed."
                if succeeded {
                    if aiMonitorEnabled {
                        aiStatus = "No critical issues detected."
                    }
                } else if aiMonitorEnabled {
                    Task {
                        await analyzeOutputWithAI(
                            trigger: "Command finished with failure. Diagnose root cause and provide next steps.",
                            final: true
                        )
                    }
                }
            }
        }

        do {
            try process.run()
        } catch {
            isRunning = false
            alertMessage = "Failed to run command: \(error.localizedDescription)"
            showAlert = true
        }
    }

    func displayCommand(executable: String, arguments: [String], workingDirectory: String) -> String {
        let joinedArgs = arguments.map { quoteShellForDisplay($0) }.joined(separator: " ")
        return "cd \(quoteShellForDisplay(workingDirectory)) && \(quoteShellForDisplay(executable)) \(joinedArgs)"
    }

    func quoteShellForDisplay(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }

    func loadGitHubRepoVisibility(slug: String?, host: String?) -> String? {
        guard let slug, !slug.isEmpty else { return nil }
        let h = (host ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let out: String
        if h.isEmpty || h.lowercased() == "github.com" {
            out = runCaptureProcess(
                executable: "/usr/bin/env",
                arguments: ["gh", "repo", "view", slug, "--json", "visibility", "--jq", ".visibility"]
            )
        } else {
            out = runCaptureProcess(
                executable: "/usr/bin/env",
                arguments: ["gh", "repo", "view", slug, "--hostname", h, "--json", "visibility", "--jq", ".visibility"]
            )
        }
        let trimmedOut = out.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmedOut.lowercased()
        return ["public", "private", "internal"].contains(normalized) ? normalized : nil
    }

    func releaseAuditHeader(for command: String) -> String {
        let ts = ISO8601DateFormatter().string(from: Date())
        let mode = command.contains("--dry-run") ? "dry-run" : "full-release"
        let host = detectedGitHubHost.isEmpty ? "unknown" : detectedGitHubHost
        let publisher: String
        if !triggerNotarized {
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
        output += text
        outputScrollID += 1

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

        await MainActor.run {
            isAIAnalyzing = true
            aiStatus = final ? "Analyzing failure..." : "Monitoring and analyzing..."
        }

#if canImport(FoundationModels)
        if #available(macOS 15.0, *) {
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
                    await MainActor.run {
                        aiAdvice = text.isEmpty ? localFallbackAdvice(for: excerpt) : text
                        aiStatus = final ? "Failure analyzed." : "Potential issue analyzed."
                        isAIAnalyzing = false
                    }
                    return
                } catch {
                    await MainActor.run {
                        aiAdvice = "AI analysis failed (\(error.localizedDescription)). " + localFallbackAdvice(for: excerpt)
                        aiStatus = "AI unavailable; used local fallback."
                        isAIAnalyzing = false
                    }
                    return
                }
            }
        }
#endif

        await MainActor.run {
            aiAdvice = localFallbackAdvice(for: excerpt)
            aiStatus = "AI model unavailable; used local fallback."
            isAIAnalyzing = false
        }
    }
}
