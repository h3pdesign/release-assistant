import Foundation

// MARK: - Value types shared between the UI and the background inspector

struct ProjectDefaults: Sendable {
    var version: String?
    var releaseTag: String?
    var releaseDate: String?
    var zipPath: String?
    var productName: String?
    var githubRepo: String?
    var sourceLabel: String = ""
    var releaseDateSourceLabel: String?
}

struct RemoteWorkflowPlan: Sendable {
    let fileName: String
    let tagInput: String
    let dateInput: String?
    let dryRunInput: String?
}

struct RepoInspectionRequest: Sendable {
    var repo: String
    var contextSource: ContentView.ProjectContextSource
    var currentTag: String
    /// GitHub is only queried for workflows (network) when the remote runner is selected.
    var wantsGitHubWorkflowLookup: Bool
}

/// Everything the UI needs to know about a repository, read in one background pass.
struct RepoInspection: Sendable {
    var repo: String = ""
    var isDirectory = false
    var isGitRepo = false
    var isGitClean = false
    var existingTags: Set<String> = []
    var xcodeProjectPath: String?
    var vscodeConfigPath: String?
    var remoteURL: String = ""
    var host: String?
    var slug: String?
    var visibility: String?
    var githubCLIPath: String?
    var isGitHubAuthenticated = false
    var defaults = ProjectDefaults()
    var hasReleaseAllScript = false
    var isReleaseAllExecutable = false
    var hasPreflightScript = false
    var hasSetupScript = false
    var setupScriptContent: String = ""
    var workflowFiles: Set<String> = []
    var remotePlan: RemoteWorkflowPlan?
    var changelog: String?
    var caskPath: String?
}

// MARK: - Process helpers (safe to call off the main thread)

enum ReleaseShell {
    /// Apps launched from Finder get a minimal PATH, so release scripts would not find Homebrew tools such as `gh`.
    static func environment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let extra = ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin"]
        let current = (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
            .split(separator: ":")
            .map(String.init)
        env["PATH"] = (extra.filter { !current.contains($0) } + current).joined(separator: ":")
        return env
    }

    static func githubCLIPath() -> String? {
        let configuredPath = ProcessInfo.processInfo.environment["RELEASE_ASSISTANT_GH_PATH"]
        let candidates = [
            configuredPath,
            "/opt/homebrew/bin/gh",
            "/usr/local/bin/gh",
            "/usr/bin/gh"
        ].compactMap { $0 }
        return candidates.first(where: FileManager.default.isExecutableFile(atPath:))
    }

    /// Runs a command and returns its exit status and standard output. Returns nil when it cannot be launched.
    static func run(_ executable: String, _ arguments: [String], cwd: String? = nil) -> (status: Int32, output: String)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment()
        if let cwd, !cwd.isEmpty, FileManager.default.fileExists(atPath: cwd) {
            process.currentDirectoryURL = URL(fileURLWithPath: cwd)
        }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        // Drain the pipe before waiting, otherwise output larger than the pipe buffer deadlocks.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    static func capture(_ executable: String, _ arguments: [String], cwd: String? = nil) -> String {
        run(executable, arguments, cwd: cwd)?.output ?? ""
    }
}

/// Collects process output off the main thread so the UI can append it in batches.
final class ProcessOutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = Data()
    private var flushScheduled = false

    /// Returns true when the caller should schedule a flush.
    func append(_ data: Data) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        pending.append(data)
        if flushScheduled { return false }
        flushScheduled = true
        return true
    }

    /// Returns the decoded pending text. Bytes of a split UTF-8 character stay pending unless `final` is set.
    func drain(final: Bool = false) -> String {
        lock.lock()
        defer { lock.unlock() }
        flushScheduled = false
        guard !pending.isEmpty else { return "" }
        if let text = String(data: pending, encoding: .utf8) {
            pending.removeAll(keepingCapacity: true)
            return text
        }
        if !final {
            for cut in 1...3 where pending.count >= cut {
                let head = pending.prefix(pending.count - cut)
                if let text = String(data: head, encoding: .utf8) {
                    pending = Data(pending.suffix(cut))
                    return text
                }
            }
        }
        let text = String(decoding: pending, as: UTF8.self)
        pending.removeAll(keepingCapacity: true)
        return text
    }
}

// MARK: - Repository inspection (disk, git and gh access; never call on the main thread)

enum RepoInspector {
    static let tagAliases = ["release_tag", "tag", "version_tag"]
    static let dateAliases = ["release_date", "date"]
    static let dryRunAliases = ["dry_run", "dry-run"]

    static func inspect(_ request: RepoInspectionRequest) -> RepoInspection {
        let repo = request.repo
        let fm = FileManager.default
        var result = RepoInspection()
        result.repo = repo
        result.githubCLIPath = ReleaseShell.githubCLIPath()

        var isDir: ObjCBool = false
        guard !repo.isEmpty, fm.fileExists(atPath: repo, isDirectory: &isDir), isDir.boolValue else {
            return result
        }
        result.isDirectory = true

        // Git state
        let git = "/usr/bin/git"
        if let inside = ReleaseShell.run(git, ["-C", repo, "rev-parse", "--is-inside-work-tree"]),
           inside.status == 0 {
            result.isGitRepo = true
            if let status = ReleaseShell.run(git, ["-C", repo, "status", "--porcelain"]), status.status == 0 {
                result.isGitClean = status.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            let tags = ReleaseShell.capture(git, ["-C", repo, "tag", "--list"])
            result.existingTags = Set(tags.split(whereSeparator: \.isNewline).map(String.init))
            result.remoteURL = ReleaseShell.capture(git, ["-C", repo, "remote", "get-url", "origin"])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let remote = parseRemote(result.remoteURL)
        result.host = remote.host
        result.slug = remote.slug

        // Project files
        result.xcodeProjectPath = firstXcodeProjectFile(in: repo)
        result.vscodeConfigPath = [
            "\(repo)/.vscode/release-assistant.json",
            "\(repo)/.vscode/settings.json"
        ].first(where: { fm.fileExists(atPath: $0) })
        result.changelog = ["CHANGELOG.md", "Changelog.md", "changelog.md"]
            .map { "\(repo)/\($0)" }
            .first(where: { fm.fileExists(atPath: $0) })
            .flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }

        let releaseAll = "\(repo)/scripts/release_all.sh"
        let setupScript = "\(repo)/scripts/setup_release_workflows.sh"
        result.hasReleaseAllScript = fm.fileExists(atPath: releaseAll)
        result.isReleaseAllExecutable = fm.isExecutableFile(atPath: releaseAll)
        result.hasPreflightScript = fm.fileExists(atPath: "\(repo)/scripts/ci/release_preflight.sh")
        result.hasSetupScript = fm.isExecutableFile(atPath: setupScript)
        result.setupScriptContent = (try? String(contentsOfFile: setupScript, encoding: .utf8)) ?? ""

        // GitHub state (network)
        if let gh = result.githubCLIPath {
            let host = remote.host.flatMap { $0.isEmpty ? nil : $0 } ?? "github.com"
            result.isGitHubAuthenticated = ReleaseShell.run(gh, ["auth", "status", "--hostname", host])?.status == 0
            if let slug = remote.slug, !slug.isEmpty {
                var args = ["repo", "view", slug]
                if host.lowercased() != "github.com" { args += ["--hostname", host] }
                args += ["--json", "visibility", "--jq", ".visibility"]
                let visibility = ReleaseShell.capture(gh, args)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                result.visibility = ["public", "private", "internal"].contains(visibility) ? visibility : nil
            }
        }

        // Workflows
        let workflowDir = "\(repo)/.github/workflows"
        let workflowNames = ((try? fm.contentsOfDirectory(atPath: workflowDir)) ?? [])
            .filter { $0.hasSuffix(".yml") || $0.hasSuffix(".yaml") }
        result.workflowFiles = Set(workflowNames)
        var dispatchable: [String: String] = [:]
        for name in workflowNames {
            guard let content = try? String(contentsOfFile: "\(workflowDir)/\(name)", encoding: .utf8),
                  isDispatchable(content) else { continue }
            dispatchable[name] = content
        }
        result.remotePlan = plan(from: dispatchable)
        if result.remotePlan == nil,
           request.wantsGitHubWorkflowLookup,
           result.isGitHubAuthenticated,
           let gh = result.githubCLIPath {
            result.remotePlan = plan(from: githubDispatchableWorkflows(gh: gh, repo: repo, host: remote.host, slug: remote.slug))
        }

        result.defaults = projectDefaults(
            repo: repo,
            source: request.contextSource,
            currentTag: request.currentTag,
            xcodeProjectPath: result.xcodeProjectPath,
            changelog: result.changelog,
            slug: remote.slug,
            isGitRepo: result.isGitRepo
        )
        result.caskPath = caskPath(in: repo, productName: result.defaults.productName)
        return result
    }

    // MARK: Workflows

    static func isDispatchable(_ content: String) -> Bool {
        content.range(of: #"(?m)^\s*workflow_dispatch\s*:"#, options: .regularExpression) != nil
    }

    static func workflowInputName(in content: String, aliases: [String]) -> String? {
        for alias in aliases {
            let escaped = NSRegularExpression.escapedPattern(for: alias)
            let pattern = #"(?m)^\s{2,}"# + escaped + #"\s*:"#
            if content.range(of: pattern, options: .regularExpression) != nil {
                return alias
            }
        }
        return nil
    }

    static func preferredWorkflowFile(from dispatchable: [String]) -> String? {
        guard !dispatchable.isEmpty else { return nil }
        let preferredNames = [
            "release-remote.yml",
            "release-remote.yaml",
            "remote-release.yml",
            "remote-release.yaml",
            "release.yml",
            "release.yaml",
            "release-notarized.yml",
            "release-notarized.yaml",
            "release-notarized-selfhosted.yml",
            "release-notarized-selfhosted.yaml"
        ]
        if let preferred = preferredNames.first(where: { dispatchable.contains($0) }) {
            return preferred
        }
        return dispatchable.first(where: { $0.lowercased().contains("release") }) ?? dispatchable.first
    }

    static func plan(from dispatchable: [String: String]) -> RemoteWorkflowPlan? {
        guard let fileName = preferredWorkflowFile(from: dispatchable.keys.sorted()),
              let content = dispatchable[fileName],
              let tagInput = workflowInputName(in: content, aliases: tagAliases) else {
            return nil
        }
        return RemoteWorkflowPlan(
            fileName: fileName,
            tagInput: tagInput,
            dateInput: workflowInputName(in: content, aliases: dateAliases),
            dryRunInput: workflowInputName(in: content, aliases: dryRunAliases)
        )
    }

    static func repoSelector(host: String?, slug: String?) -> String? {
        let slug = (slug ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !slug.isEmpty else { return nil }
        let host = (host ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if host.isEmpty || host.lowercased() == "github.com" {
            return slug
        }
        return "\(host)/\(slug)"
    }

    private struct WorkflowListItem: Decodable {
        let path: String
        let state: String
    }

    static func githubDispatchableWorkflows(gh: String, repo: String, host: String?, slug: String?) -> [String: String] {
        let selector = repoSelector(host: host, slug: slug)
        var listArgs = ["workflow", "list", "--all", "--json", "path,state", "--limit", "100"]
        if let selector { listArgs += ["--repo", selector] }
        let out = ReleaseShell.capture(gh, listArgs, cwd: repo)
        guard let data = out.data(using: .utf8),
              let workflows = try? JSONDecoder().decode([WorkflowListItem].self, from: data) else {
            return [:]
        }
        var result: [String: String] = [:]
        let names = workflows
            .filter { $0.state.lowercased() == "active" }
            .map { URL(fileURLWithPath: $0.path).lastPathComponent }
            .filter { $0.hasSuffix(".yml") || $0.hasSuffix(".yaml") }
        for name in names {
            var viewArgs = ["workflow", "view", name, "--yaml"]
            if let selector { viewArgs += ["--repo", selector] }
            let content = ReleaseShell.capture(gh, viewArgs, cwd: repo)
            if isDispatchable(content) {
                result[name] = content
            }
        }
        return result
    }

    // MARK: Project discovery

    static func firstXcodeProjectFile(in repo: String) -> String? {
        let fm = FileManager.default
        let skippedNames: Set<String> = ["node_modules", "Pods", "Carthage", "DerivedData", "build", "vendor"]
        let skippedExtensions: Set<String> = ["xcassets", "app", "framework", "xcworkspace", "bundle", "icon"]
        guard let enumerator = fm.enumerator(atPath: repo) else { return nil }
        while let relativePath = enumerator.nextObject() as? String {
            let name = (relativePath as NSString).lastPathComponent
            let pathExtension = (name as NSString).pathExtension
            // Hidden folders (.git, .build), dependency folders and bundles are never searched.
            if enumerator.level > 4 || name.hasPrefix(".") || skippedNames.contains(name) || skippedExtensions.contains(pathExtension) {
                enumerator.skipDescendants()
                continue
            }
            if pathExtension == "xcodeproj" {
                let pbxproj = "\(repo)/\(relativePath)/project.pbxproj"
                if fm.fileExists(atPath: pbxproj) {
                    return pbxproj
                }
                enumerator.skipDescendants()
            }
        }
        return nil
    }

    static func caskPath(in repo: String, productName: String?) -> String? {
        let relativeDir = "homebrew-tap/Casks"
        let casks = ((try? FileManager.default.contentsOfDirectory(atPath: "\(repo)/\(relativeDir)")) ?? [])
            .filter { $0.hasSuffix(".rb") }
            .sorted()
        guard !casks.isEmpty else { return nil }
        if casks.count == 1 { return "\(relativeDir)/\(casks[0])" }
        let slug = (productName ?? "")
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
        if let match = casks.first(where: { $0 == "\(slug).rb" }) {
            return "\(relativeDir)/\(match)"
        }
        return nil
    }

    // MARK: Defaults

    static func projectDefaults(
        repo: String,
        source: ContentView.ProjectContextSource,
        currentTag: String,
        xcodeProjectPath: String?,
        changelog: String?,
        slug: String?,
        isGitRepo: Bool
    ) -> ProjectDefaults {
        let folderName = URL(fileURLWithPath: repo).lastPathComponent
        let xcode = xcodeDefaults(pbxprojPath: xcodeProjectPath)
        let vscode = vscodeDefaults(in: repo)
        let productName = xcode.productName ?? folderName

        func fallbackDate(for tag: String?) -> (date: String, label: String)? {
            if let changelog, let date = releaseDate(inChangelog: changelog, preferredTag: tag) {
                return (date, "CHANGELOG")
            }
            if isGitRepo, let date = releaseDateFromGitTag(in: repo, preferredTag: tag) {
                return (date, "Git tag")
            }
            return nil
        }

        switch source {
        case .xcode:
            var value = xcode
            value.productName = productName
            value.githubRepo = slug
            value.sourceLabel = "Xcode"
            if let hit = fallbackDate(for: value.releaseTag) {
                value.releaseDate = hit.date
                value.releaseDateSourceLabel = hit.label
            }
            return value
        case .vscode:
            var value = vscode
            value.productName = productName
            value.githubRepo = slug
            value.sourceLabel = "VS Code"
            if value.releaseDate == nil || value.releaseDate?.isEmpty == true {
                if let hit = fallbackDate(for: value.releaseTag) {
                    value.releaseDate = hit.date
                    value.releaseDateSourceLabel = hit.label
                }
            } else {
                value.releaseDateSourceLabel = "VS Code"
            }
            return value
        case .github:
            let tag = currentTag.trimmingCharacters(in: .whitespacesAndNewlines)
            let date = isGitRepo ? releaseDateFromGitTag(in: repo, preferredTag: tag.isEmpty ? nil : tag) : nil
            return ProjectDefaults(
                version: nil,
                releaseTag: nil,
                releaseDate: date,
                zipPath: nil,
                productName: productName,
                githubRepo: slug,
                sourceLabel: "GitHub",
                releaseDateSourceLabel: date == nil ? nil : "Git tag"
            )
        case .auto:
            let combinedVersion = vscode.version ?? xcode.version
            let combinedTag = vscode.releaseTag ?? xcode.releaseTag ?? combinedVersion.map { "v\($0)" }
            var combinedDate = vscode.releaseDate
            var dateLabel: String? = vscode.releaseDate != nil ? "VS Code" : nil
            if combinedDate == nil, let hit = fallbackDate(for: combinedTag) {
                combinedDate = hit.date
                dateLabel = hit.label
            }
            let usesVSCode = vscode.version != nil || vscode.releaseTag != nil || vscode.zipPath != nil
            return ProjectDefaults(
                version: combinedVersion,
                releaseTag: combinedTag,
                releaseDate: combinedDate,
                zipPath: vscode.zipPath ?? xcode.zipPath,
                productName: productName,
                githubRepo: slug,
                sourceLabel: usesVSCode ? "VS Code" : "Xcode",
                releaseDateSourceLabel: dateLabel
            )
        }
    }

    static func xcodeDefaults(pbxprojPath: String?) -> ProjectDefaults {
        guard let path = pbxprojPath,
              let content = try? String(contentsOfFile: path, encoding: .utf8) else {
            return ProjectDefaults()
        }

        let version = firstMatch(in: content, pattern: #"MARKETING_VERSION\s*=\s*([^;]+);"#)
            .map(cleanBuildSettingValue)
        // Skip values such as "$(TARGET_NAME)" and use the first literal product name.
        let product = allMatches(in: content, pattern: #"PRODUCT_NAME\s*=\s*([^;]+);"#)
            .map(cleanBuildSettingValue)
            .first(where: { !$0.isEmpty && !$0.contains("$(") })

        let fallbackName = URL(fileURLWithPath: path).deletingLastPathComponent().deletingPathExtension().lastPathComponent
        let appName = product ?? fallbackName
        let suggestedZip = appName
            .replacingOccurrences(of: " ", with: ".")
            .appending(".app.zip")

        return ProjectDefaults(
            version: version,
            releaseTag: version.map { "v\($0)" },
            zipPath: suggestedZip,
            productName: appName,
            githubRepo: nil
        )
    }

    static func vscodeDefaults(in repo: String) -> ProjectDefaults {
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

    // MARK: Changelog and tags

    static func releaseDate(inChangelog content: String, preferredTag: String?) -> String? {
        if let tag = preferredTag?.trimmingCharacters(in: .whitespacesAndNewlines), !tag.isEmpty {
            let escapedTag = NSRegularExpression.escapedPattern(for: tag)
            let tagPattern = #"(?im)^##\s*\["# + escapedTag + #"\]\s*-\s*(\d{4}-\d{2}-\d{2})"#
            if let match = firstMatch(in: content, pattern: tagPattern) {
                return match
            }
        }
        return firstMatch(in: content, pattern: #"(?im)^##\s*(?:\[[^\]]+\]|[^\n-]+)\s*-\s*(\d{4}-\d{2}-\d{2})"#)
    }

    static func hasChangelogSection(in content: String?, tag: String) -> Bool {
        guard let content else { return false }
        let trimmedTag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTag.isEmpty, trimmedTag != "v" else { return false }

        var candidates = [trimmedTag]
        if trimmedTag.hasPrefix("v"), trimmedTag.count > 1 {
            candidates.append(String(trimmedTag.dropFirst()))
        }
        return candidates.contains { candidate in
            let escaped = NSRegularExpression.escapedPattern(for: candidate)
            let pattern = #"(?im)^##\s*(?:\[\s*"# + escaped + #"\s*\]|"# + escaped + #")\s*-\s*(\d{4}-\d{2}-\d{2})\b"#
            return content.range(of: pattern, options: .regularExpression) != nil
        }
    }

    static func releaseDateFromGitTag(in repo: String, preferredTag: String?) -> String? {
        func dateForTag(_ tag: String) -> String? {
            // Resolve annotated tags to their target commit before reading the commit date.
            let out = ReleaseShell.capture("/usr/bin/git", ["-C", repo, "log", "-1", "--format=%cs", "\(tag)^{}"])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard out.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return nil }
            return out
        }

        if let tag = preferredTag?.trimmingCharacters(in: .whitespacesAndNewlines), !tag.isEmpty {
            if let hit = dateForTag(tag) { return hit }
            if !tag.hasPrefix("v"), let hit = dateForTag("v\(tag)") { return hit }
        }

        let latestTag = ReleaseShell.capture("/usr/bin/git", ["-C", repo, "describe", "--tags", "--abbrev=0"])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !latestTag.isEmpty else { return nil }
        return dateForTag(latestTag)
    }

    // MARK: Parsing helpers

    static func parseRemote(_ raw: String) -> (host: String?, slug: String?) {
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

    static func firstMatch(in text: String, pattern: String) -> String? {
        allMatches(in: text, pattern: pattern, limit: 1).first
    }

    static func allMatches(in text: String, pattern: String, limit: Int = 50) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsText = text as NSString
        let range = NSRange(location: 0, length: nsText.length)
        var results: [String] = []
        regex.enumerateMatches(in: text, options: [], range: range) { match, _, stop in
            guard let match, match.numberOfRanges > 1 else { return }
            results.append(nsText.substring(with: match.range(at: 1)))
            if results.count >= limit { stop.pointee = true }
        }
        return results
    }

    static func cleanBuildSettingValue(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\"", with: "")
    }
}
