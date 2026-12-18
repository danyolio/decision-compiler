import Foundation

enum ContextSourceKind: String, Codable, Sendable {
    case markdownFile
    case localFolder
    case githubRepo

    var displayName: String {
        switch self {
        case .markdownFile: return "Markdown / File"
        case .localFolder: return "Local Repo / Folder"
        case .githubRepo: return "GitHub Repo"
        }
    }

    var systemImage: String {
        switch self {
        case .markdownFile: return "doc.text.fill"
        case .localFolder: return "folder.fill"
        case .githubRepo: return "chevron.left.forwardslash.chevron.right"
        }
    }
}

struct ContextSource: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let kind: ContextSourceKind
    let title: String
    let subtitle: String
    let locator: String
    let content: String
    let characterCount: Int
    let loadedAt: Date
    let sourceModificationDate: Date?

    var estimatedTokens: Int {
        max(1, (characterCount + 3) / 4)
    }

    var tokenLabel: String {
        let tokens = estimatedTokens
        if tokens >= 1000 {
            return String(format: "~%.1fk tok", Double(tokens) / 1000.0)
        }
        return "~\(tokens) tok"
    }

    var isLocalSource: Bool {
        kind == .markdownFile || kind == .localFolder
    }
}

struct CompiledContext: Equatable, Sendable {
    let sources: [ContextSource]
    let combinedText: String
    let totalEstimatedTokens: Int

    var isEmpty: Bool {
        sources.isEmpty || combinedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func build(from sources: [ContextSource], maxTotalCharacters: Int = 44_000) -> CompiledContext? {
        let nonEmpty = sources.filter { !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !nonEmpty.isEmpty else { return nil }

        let budgetPerSource = max(3_500, maxTotalCharacters / nonEmpty.count)
        var sections: [String] = []
        var totalChars = 0

        for source in nonEmpty {
            let remaining = maxTotalCharacters - totalChars
            guard remaining > 400 else { break }

            let header = "=== CONTEXT SOURCE: \(source.title) (\(source.kind.displayName)) ===\nLocation: \(source.locator)\n"
            let allowedBody = min(budgetPerSource, remaining - header.count)
            guard allowedBody > 200 else { continue }

            let body = truncateCleanly(source.content, maxCharacters: allowedBody)
            let section = header + body
            sections.append(section)
            totalChars += section.count + 2
        }

        let combined = sections.joined(separator: "\n\n")
        guard !combined.isEmpty else { return nil }

        let tokens = max(1, (combined.count + 3) / 4)
        return CompiledContext(
            sources: nonEmpty,
            combinedText: combined,
            totalEstimatedTokens: tokens
        )
    }

    fileprivate static func truncateCleanly(_ text: String, maxCharacters: Int) -> String {
        guard text.count > maxCharacters else { return text }
        guard maxCharacters > 40 else { return String(text.prefix(maxCharacters)) }
        let slice = text.prefix(maxCharacters - 28)
        if let lastNewline = slice.lastIndex(of: "\n"), slice.distance(from: slice.startIndex, to: lastNewline) > maxCharacters / 2 {
            return String(slice[..<lastNewline]) + "\n… [truncated for budget]"
        }
        return String(slice) + "\n… [truncated for budget]"
    }
}

enum ContextSecretRedactor {
    private static let patterns: [String] = [
        #"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----"#,
        #"\bAIza[0-9A-Za-z_-]{20,}\b"#,
        #"\bAQ\.[0-9A-Za-z_-]{20,}\b"#,
        #"\bsk-(?:proj-|ant-[a-z0-9-]+-)?[0-9A-Za-z_-]{18,}\b"#,
        #"\b(?:ghp|gho|ghu|ghs|ghr)_[0-9A-Za-z]{20,}\b"#,
        #"\bgithub_pat_[0-9A-Za-z_]{20,}\b"#,
        #"\bAKIA[0-9A-Z]{16}\b"#
    ]

    private static let compiledRegexes: [NSRegularExpression] = {
        patterns.compactMap { try? NSRegularExpression(pattern: $0, options: []) }
    }()

    static func redact(_ text: String) -> String {
        var result = text
        for regex in compiledRegexes {
            let fullRange = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: fullRange, withTemplate: "[REDACTED_SECRET]")
        }
        return result
    }
}

struct GitHubSpec: Equatable, Sendable {
    let owner: String
    let repo: String
    let branch: String?
    let subpath: String?
    let isBlob: Bool

    var canonicalLocator: String {
        if let branch, let subpath, !subpath.isEmpty {
            let mode = isBlob ? "blob" : "tree"
            return "https://github.com/\(owner)/\(repo)/\(mode)/\(branch)/\(subpath)"
        }
        if let branch {
            return "https://github.com/\(owner)/\(repo)/tree/\(branch)"
        }
        return "https://github.com/\(owner)/\(repo)"
    }

    static func parse(_ rawInput: String) -> GitHubSpec? {
        var trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }

        if trimmed.hasPrefix("git@github.com:") {
            trimmed = "https://github.com/" + trimmed.dropFirst("git@github.com:".count)
        } else if trimmed.lowercased().hasPrefix("github.com/") {
            trimmed = "https://" + trimmed
        } else if !trimmed.contains("://") {
            let clean = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let parts = clean.split(separator: "/").map(String.init)
            guard parts.count == 2, isValidSlug(parts[0]), isValidRepoSlug(parts[1]) else {
                return nil
            }
            let repoName = stripGitSuffix(parts[1])
            return GitHubSpec(owner: parts[0], repo: repoName, branch: nil, subpath: nil, isBlob: false)
        }

        guard let url = URL(string: trimmed),
              let host = url.host?.lowercased(),
              host == "github.com" || host == "www.github.com" else {
            return nil
        }

        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 2 else { return nil }
        let owner = parts[0]
        let repo = stripGitSuffix(parts[1])
        guard isValidSlug(owner), isValidSlug(repo) else { return nil }

        if parts.count >= 4 && (parts[2] == "tree" || parts[2] == "blob") {
            let isBlob = parts[2] == "blob"
            let branch = parts[3]
            let subpathParts = parts.dropFirst(4)
            let subpath = subpathParts.isEmpty ? nil : subpathParts.joined(separator: "/")
            return GitHubSpec(owner: owner, repo: repo, branch: branch, subpath: subpath, isBlob: isBlob)
        }

        return GitHubSpec(owner: owner, repo: repo, branch: nil, subpath: nil, isBlob: false)
    }

    private static func stripGitSuffix(_ name: String) -> String {
        name.hasSuffix(".git") ? String(name.dropLast(4)) : name
    }

    private static func isValidSlug(_ segment: String) -> Bool {
        !segment.isEmpty && !segment.contains("..") && segment.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil
    }

    private static func isValidRepoSlug(_ segment: String) -> Bool {
        isValidSlug(stripGitSuffix(segment))
    }
}

enum ContextFilePrioritizer {
    static let ignoredDirectoryNames: Set<String> = [
        ".git", "node_modules", ".build", ".swiftpm", "build", "dist",
        ".next", ".nuxt", "target", "deriveddata", "pods", "vendor",
        ".venv", "venv", "__pycache__", ".cache", "coverage", ".turbo",
        ".idea", ".vscode", ".gradle", "out"
    ]

    private static let highValueDocs: Set<String> = [
        "readme.md", "claude.md", "agents.md", "prd.md", "spec.md",
        "architecture.md", "design.md", "overview.md", "context.md",
        "contributing.md", "decisions.md"
    ]

    private static let manifestNames: Set<String> = [
        "package.swift", "package.json", "pyproject.toml", "cargo.toml",
        "go.mod", "tsconfig.json", "gemfile", "composer.json", "pom.xml",
        "build.gradle", "build.gradle.kts", "makefile", "dockerfile"
    ]

    private static let lockfileNames: Set<String> = [
        "package-lock.json", "yarn.lock", "pnpm-lock.yaml", "podfile.lock",
        "cargo.lock", "package.resolved", "poetry.lock", "gemfile.lock",
        "composer.lock"
    ]

    private static let textExtensions: Set<String> = [
        "md", "markdown", "mdx", "txt", "rst", "adoc",
        "swift", "ts", "tsx", "js", "jsx", "mjs", "cjs",
        "py", "rb", "go", "rs", "java", "kt", "kts", "c", "cc", "cpp", "h", "hpp", "cs", "php",
        "json", "yaml", "yml", "toml", "xml", "plist", "sql", "graphql", "gql", "proto",
        "html", "css", "scss", "sass", "sh", "zsh", "bash", "env.example", "example"
    ]

    static func shouldIgnoreDirectory(_ name: String) -> Bool {
        ignoredDirectoryNames.contains(name.lowercased())
    }

    static func shouldIgnoreFile(_ relativePath: String) -> Bool {
        let lowerPath = relativePath.lowercased()
        let components = lowerPath.split(separator: "/").map(String.init)
        if components.dropLast().contains(where: { ignoredDirectoryNames.contains($0) }) {
            return true
        }

        let filename = components.last ?? lowerPath
        if lockfileNames.contains(filename) {
            return true
        }
        if filename == ".ds_store" || filename == "config.swift" {
            return true
        }
        if filename == ".env" || (filename.hasPrefix(".env.") && !filename.hasSuffix(".example")) {
            return true
        }
        if filename.hasSuffix(".pem") || filename.hasSuffix(".key") || filename.hasSuffix(".p12") ||
            filename.hasSuffix(".mobileprovision") || filename.hasPrefix("id_rsa") || filename.hasPrefix("id_ed25519") {
            return true
        }
        if filename.contains("credentials") || (filename.contains("secret") && !filename.hasSuffix(".md")) {
            return true
        }
        return false
    }

    static func priorityScore(for relativePath: String) -> Int {
        guard !shouldIgnoreFile(relativePath) else { return 0 }

        let lowerPath = relativePath.lowercased()
        let filename = (lowerPath as NSString).lastPathComponent
        let ext = (filename as NSString).pathExtension
        let depth = lowerPath.split(separator: "/").count - 1

        if !ext.isEmpty && !textExtensions.contains(ext) && !manifestNames.contains(filename) {
            return 0
        }

        if depth == 0 && highValueDocs.contains(filename) {
            return 1000
        }
        if highValueDocs.contains(filename) {
            return 850
        }
        if depth <= 1 && manifestNames.contains(filename) {
            return 800
        }
        if ext == "md" || ext == "markdown" || ext == "mdx" || ext == "txt" {
            return max(500, 720 - depth * 40)
        }
        if lowerPath.contains("test") || lowerPath.contains("spec/") || filename.hasSuffix("tests.swift") || filename.contains(".test.") || filename.contains(".spec.") {
            return 120
        }
        if ext == "swift" || ext == "ts" || ext == "tsx" || ext == "py" || ext == "go" || ext == "rs" || ext == "js" || ext == "jsx" || ext == "kt" || ext == "java" {
            return max(260, 480 - depth * 35)
        }
        if ext == "json" || ext == "yaml" || ext == "yml" || ext == "toml" || ext == "sql" || ext == "graphql" || ext == "proto" {
            return max(180, 340 - depth * 30)
        }
        return 100
    }
}

enum ContextLoaderError: LocalizedError, Equatable, Sendable {
    case unreadableFile(String)
    case emptyContent(String)
    case invalidGitHubReference
    case githubRateLimited
    case githubNotFound(String)
    case githubHTTP(statusCode: Int, message: String)
    case networkError(String)

    var errorDescription: String? {
        switch self {
        case let .unreadableFile(name):
            return "Could not read UTF-8 text from '\(name)'."
        case let .emptyContent(name):
            return "'\(name)' has no readable text files to attach."
        case .invalidGitHubReference:
            return "Enter a GitHub URL or 'owner/repo' (e.g., https://github.com/vercel/ai)."
        case .githubRateLimited:
            return "GitHub API rate limit reached — sign in with `gh auth login` or set `GITHUB_TOKEN`."
        case let .githubNotFound(repo):
            return "Could not find '\(repo)'. If it's a private repo, run `gh auth login` or attach a local folder."
        case let .githubHTTP(statusCode, message):
            let clean = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? "GitHub returned HTTP \(statusCode)." : "GitHub HTTP \(statusCode): \(clean.prefix(120))"
        case let .networkError(reason):
            return "Network error loading GitHub repo: \(reason)"
        }
    }
}

enum ContextLoader {
    private static let githubSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 18
        config.timeoutIntervalForResource = 30
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    static func deterministicID(for locator: String, kind: ContextSourceKind) -> String {
        "\(kind.rawValue):\(locator)"
    }

    static func loadLocalURL(
        _ url: URL,
        perSourceCharLimit: Int = 22_000,
        fileManager: FileManager = .default
    ) throws -> ContextSource {
        let standardized = url.standardizedFileURL
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: standardized.path, isDirectory: &isDirectory) else {
            throw ContextLoaderError.unreadableFile(standardized.lastPathComponent)
        }

        if isDirectory.boolValue {
            return try loadLocalDirectory(standardized, perSourceCharLimit: perSourceCharLimit, fileManager: fileManager)
        } else {
            return try loadLocalFile(standardized, perSourceCharLimit: perSourceCharLimit, fileManager: fileManager)
        }
    }

    private static func loadLocalFile(
        _ url: URL,
        perSourceCharLimit: Int,
        fileManager: FileManager
    ) throws -> ContextSource {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let rawText = decodeUTF8(data) else {
            throw ContextLoaderError.unreadableFile(url.lastPathComponent)
        }

        let redacted = ContextSecretRedactor.redact(rawText)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !redacted.isEmpty else {
            throw ContextLoaderError.emptyContent(url.lastPathComponent)
        }

        let bounded = CompiledContext.truncateCleanly(redacted, maxCharacters: perSourceCharLimit)
        let modDate = (try? fileManager.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
        let locator = url.path

        return ContextSource(
            id: deterministicID(for: locator, kind: .markdownFile),
            kind: .markdownFile,
            title: url.lastPathComponent,
            subtitle: abbreviatedPath(url.deletingLastPathComponent().path),
            locator: locator,
            content: bounded,
            characterCount: bounded.count,
            loadedAt: Date(),
            sourceModificationDate: modDate
        )
    }

    private static func loadLocalDirectory(
        _ rootURL: URL,
        perSourceCharLimit: Int,
        fileManager: FileManager
    ) throws -> ContextSource {
        let basePath = rootURL.path
        var candidates: [(relativePath: String, url: URL, score: Int)] = []
        var treeLines: [String] = []
        var scannedCount = 0
        let maxFilesToScan = 1_200

        if let enumerator = fileManager.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey],
            options: [.skipsPackageDescendants]
        ) {
            while let item = enumerator.nextObject() as? URL {
                let name = item.lastPathComponent
                let resourceValues = try? item.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey])
                if resourceValues?.isDirectory == true {
                    if ContextFilePrioritizer.shouldIgnoreDirectory(name) {
                        enumerator.skipDescendants()
                    }
                    continue
                }

                guard resourceValues?.isRegularFile == true else { continue }
                let fileSize = resourceValues?.fileSize ?? 0
                guard fileSize > 0, fileSize <= 512_000 else { continue }

                let relPath = relativePath(of: item.path, base: basePath)
                let score = ContextFilePrioritizer.priorityScore(for: relPath)
                guard score > 0 else { continue }

                scannedCount += 1
                if treeLines.count < 85 {
                    treeLines.append(relPath)
                }
                candidates.append((relPath, item, score))
                if scannedCount >= maxFilesToScan {
                    break
                }
            }
        }

        guard !candidates.isEmpty else {
            throw ContextLoaderError.emptyContent(rootURL.lastPathComponent)
        }

        let sorted = candidates.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
        }

        var parts: [String] = []
        parts.append("REPO TREE (\(candidates.count) indexed files):\n" + treeLines.sorted().joined(separator: "\n"))
        var currentChars = parts[0].count
        let perFileCap = 4_500

        for entry in sorted.prefix(14) {
            guard currentChars < perSourceCharLimit - 300 else { break }
            guard let data = try? Data(contentsOf: entry.url, options: .mappedIfSafe),
                  let rawText = decodeUTF8(data) else { continue }

            let redacted = ContextSecretRedactor.redact(rawText)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !redacted.isEmpty else { continue }

            let remaining = perSourceCharLimit - currentChars
            let excerptBudget = min(perFileCap, max(300, remaining - 80))
            let excerpt = CompiledContext.truncateCleanly(redacted, maxCharacters: excerptBudget)
            let block = "--- FILE: \(entry.relativePath) ---\n\(excerpt)"
            parts.append(block)
            currentChars += block.count + 2
        }

        let combined = CompiledContext.truncateCleanly(parts.joined(separator: "\n\n"), maxCharacters: perSourceCharLimit)
        let modDate = (try? fileManager.attributesOfItem(atPath: rootURL.path)[.modificationDate]) as? Date

        return ContextSource(
            id: deterministicID(for: basePath, kind: .localFolder),
            kind: .localFolder,
            title: rootURL.lastPathComponent,
            subtitle: "\(candidates.count) files · \(abbreviatedPath(basePath))",
            locator: basePath,
            content: combined,
            characterCount: combined.count,
            loadedAt: Date(),
            sourceModificationDate: modDate
        )
    }

    static func resolveGitHubToken(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) -> String? {
        for key in ["GITHUB_TOKEN", "GH_TOKEN"] {
            if let token = environment[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
                return token
            }
        }

        let home = fileManager.homeDirectoryForCurrentUser.path
        var candidates = [
            "/opt/homebrew/bin/gh",
            "/usr/local/bin/gh",
            "\(home)/.local/bin/gh",
            "/usr/bin/gh"
        ]
        if let pathEnv = environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = "\(dir)/gh"
                if !candidates.contains(candidate) {
                    candidates.append(candidate)
                }
            }
        }

        guard let ghPath = candidates.first(where: { fileManager.isExecutableFile(atPath: $0) }) else {
            return nil
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: ghPath)
        process.arguments = ["auth", "token"]
        process.environment = SubscriptionCLIService.augmentedEnvironment(base: environment, fileManager: fileManager)

        let stdoutPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = Pipe()

        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            done.signal()
        }

        do {
            try process.run()
        } catch {
            return nil
        }

        if done.wait(timeout: .now() + 1.5) == .timedOut {
            if process.isRunning {
                process.terminate()
            }
            return nil
        }

        guard process.terminationStatus == 0 else { return nil }
        let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let token = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return token.isEmpty ? nil : token
    }

    static func loadGitHub(
        _ input: String,
        token: String? = nil,
        perSourceCharLimit: Int = 22_000
    ) async throws -> ContextSource {
        guard let spec = GitHubSpec.parse(input) else {
            throw ContextLoaderError.invalidGitHubReference
        }

        let authToken = token ?? resolveGitHubToken()
        let repoTitle = "\(spec.owner)/\(spec.repo)"

        // Fetch repository metadata for default branch & description
        let repoMeta: GitHubRepoResponse = try await githubJSON(
            path: "/repos/\(spec.owner)/\(spec.repo)",
            token: authToken,
            repoLabel: repoTitle
        )
        let targetBranch = spec.branch ?? repoMeta.default_branch ?? "main"

        // Single blob file URL
        if spec.isBlob, let subpath = spec.subpath, !subpath.isEmpty {
            let content = try await fetchGitHubFileContent(
                owner: spec.owner,
                repo: spec.repo,
                path: subpath,
                branch: targetBranch,
                token: authToken
            )
            let redacted = ContextSecretRedactor.redact(content).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !redacted.isEmpty else {
                throw ContextLoaderError.emptyContent(subpath)
            }
            let bounded = CompiledContext.truncateCleanly(redacted, maxCharacters: perSourceCharLimit)
            let filename = (subpath as NSString).lastPathComponent
            return ContextSource(
                id: deterministicID(for: spec.canonicalLocator, kind: .githubRepo),
                kind: .githubRepo,
                title: "\(repoTitle)/\(filename)",
                subtitle: "\(targetBranch) · \(subpath)",
                locator: spec.canonicalLocator,
                content: bounded,
                characterCount: bounded.count,
                loadedAt: Date(),
                sourceModificationDate: nil
            )
        }

        // Repository (or /tree/ subpath) recursive tree
        let encodedBranch = targetBranch.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? targetBranch
        let treeResponse: GitHubTreeResponse = try await githubJSON(
            path: "/repos/\(spec.owner)/\(spec.repo)/git/trees/\(encodedBranch)?recursive=1",
            token: authToken,
            repoLabel: repoTitle
        )

        let prefixFilter = spec.subpath?.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let candidates: [(path: String, score: Int, size: Int)] = treeResponse.tree.compactMap { entry in
            guard entry.type == "blob" else { return nil }
            let size = entry.size ?? 0
            guard size > 0, size <= 450_000 else { return nil }
            if let prefixFilter, !prefixFilter.isEmpty {
                guard entry.path == prefixFilter || entry.path.hasPrefix(prefixFilter + "/") else {
                    return nil
                }
            }
            let score = ContextFilePrioritizer.priorityScore(for: entry.path)
            guard score > 0 else { return nil }
            return (entry.path, score, size)
        }

        guard !candidates.isEmpty else {
            throw ContextLoaderError.emptyContent(repoTitle)
        }

        let sorted = candidates.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }

        let topPaths = Array(sorted.prefix(10).map(\.path))
        let fetchedFiles = await withTaskGroup(of: (String, String?).self) { group in
            for path in topPaths {
                group.addTask {
                    let text = try? await fetchGitHubFileContent(
                        owner: spec.owner,
                        repo: spec.repo,
                        path: path,
                        branch: targetBranch,
                        token: authToken
                    )
                    return (path, text)
                }
            }

            var results: [String: String] = [:]
            for await (path, text) in group {
                if let text {
                    results[path] = text
                }
            }
            return results
        }

        var parts: [String] = []
        var headerLines = ["GITHUB REPO: \(repoTitle) (branch: \(targetBranch))"]
        if let desc = repoMeta.description?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
            headerLines.append("Description: \(desc)")
        }
        let treeSummary = sorted.prefix(90).map(\.path).sorted().joined(separator: "\n")
        headerLines.append("KEY FILES (\(candidates.count) indexed):\n\(treeSummary)")
        parts.append(headerLines.joined(separator: "\n"))

        var currentChars = parts[0].count
        let perFileCap = 4_500

        for path in topPaths {
            guard currentChars < perSourceCharLimit - 300 else { break }
            guard let rawText = fetchedFiles[path] else { continue }
            let redacted = ContextSecretRedactor.redact(rawText).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !redacted.isEmpty else { continue }

            let remaining = perSourceCharLimit - currentChars
            let excerptBudget = min(perFileCap, max(300, remaining - 80))
            let excerpt = CompiledContext.truncateCleanly(redacted, maxCharacters: excerptBudget)
            let block = "--- FILE: \(path) ---\n\(excerpt)"
            parts.append(block)
            currentChars += block.count + 2
        }

        let combined = CompiledContext.truncateCleanly(parts.joined(separator: "\n\n"), maxCharacters: perSourceCharLimit)
        let title = prefixFilter.flatMap { $0.isEmpty ? nil : "\(repoTitle)/\($0)" } ?? repoTitle
        let subtitle = "\(targetBranch) · \(candidates.count) files indexed"

        return ContextSource(
            id: deterministicID(for: spec.canonicalLocator, kind: .githubRepo),
            kind: .githubRepo,
            title: title,
            subtitle: subtitle,
            locator: spec.canonicalLocator,
            content: combined,
            characterCount: combined.count,
            loadedAt: Date(),
            sourceModificationDate: nil
        )
    }

    static func refresh(_ source: ContextSource) async throws -> ContextSource {
        switch source.kind {
        case .markdownFile, .localFolder:
            return try loadLocalURL(URL(fileURLWithPath: source.locator))
        case .githubRepo:
            return try await loadGitHub(source.locator)
        }
    }

    // MARK: - GitHub HTTP Helpers

    private static func githubJSON<T: Decodable>(
        path: String,
        token: String?,
        repoLabel: String
    ) async throws -> T {
        guard let url = URL(string: "https://api.github.com\(path)") else {
            throw ContextLoaderError.invalidGitHubReference
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 18
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("DecisionCompiler-macOS", forHTTPHeaderField: "User-Agent")
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await githubSession.data(for: request)
        } catch {
            throw ContextLoaderError.networkError(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw ContextLoaderError.networkError("Unexpected non-HTTP response from GitHub.")
        }

        guard (200...299).contains(http.statusCode) else {
            if http.statusCode == 404 {
                throw ContextLoaderError.githubNotFound(repoLabel)
            }
            if http.statusCode == 403 || http.statusCode == 429 {
                let bodyText = String(data: data, encoding: .utf8) ?? ""
                if bodyText.lowercased().contains("rate limit") {
                    throw ContextLoaderError.githubRateLimited
                }
            }
            let message = (try? JSONDecoder().decode(GitHubErrorEnvelope.self, from: data))?.message
                ?? String(data: data, encoding: .utf8)
                ?? ""
            throw ContextLoaderError.githubHTTP(statusCode: http.statusCode, message: message)
        }

        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw ContextLoaderError.networkError("Could not parse GitHub metadata.")
        }
    }

    private static func fetchGitHubFileContent(
        owner: String,
        repo: String,
        path: String,
        branch: String,
        token: String?
    ) async throws -> String {
        let encodedPath = path
            .split(separator: "/")
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
        let encodedBranch = branch.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? branch
        let response: GitHubContentsResponse = try await githubJSON(
            path: "/repos/\(owner)/\(repo)/contents/\(encodedPath)?ref=\(encodedBranch)",
            token: token,
            repoLabel: "\(owner)/\(repo)"
        )

        if let base64 = response.content {
            let cleaned = base64.replacingOccurrences(of: "\n", with: "")
            if let decodedData = Data(base64Encoded: cleaned),
               let text = decodeUTF8(decodedData) {
                return text
            }
        }

        if let downloadURLString = response.download_url,
           let downloadURL = URL(string: downloadURLString) {
            var req = URLRequest(url: downloadURL)
            req.timeoutInterval = 15
            if let token, !token.isEmpty {
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            let (rawData, _) = try await githubSession.data(for: req)
            if let text = decodeUTF8(rawData) {
                return text
            }
        }

        throw ContextLoaderError.unreadableFile(path)
    }

    // MARK: - Utilities

    private static func decodeUTF8(_ data: Data) -> String? {
        guard !data.contains(0) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func relativePath(of fullPath: String, base: String) -> String {
        let prefix = base.hasSuffix("/") ? base : base + "/"
        if fullPath.hasPrefix(prefix) {
            return String(fullPath.dropFirst(prefix.count))
        }
        return (fullPath as NSString).lastPathComponent
    }

    private static func abbreviatedPath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}

private struct GitHubRepoResponse: Decodable {
    let default_branch: String?
    let description: String?
}

private struct GitHubTreeResponse: Decodable {
    struct Entry: Decodable {
        let path: String
        let type: String
        let size: Int?
    }

    let tree: [Entry]
}

private struct GitHubContentsResponse: Decodable {
    let content: String?
    let download_url: String?
}

private struct GitHubErrorEnvelope: Decodable {
    let message: String?
}

enum ContextPromptBuilder {
    static func systemPrompt(base: String, hasContext: Bool) -> String {
        guard hasContext else { return base }
        return base + """


        ATTACHED CONTEXT RULES (CRITICAL):
        - Ground every decision in the attached repository, spec, or Markdown document.
        - Surface genuinely nuanced architectural, product, scope, or trade-off forks that depend on the real files/sections provided (reference exact module names, components, APIs, constraints, or doc sections when relevant).
        - NEVER re-ask questions already answered by the attached context (e.g., stack, framework, language, or stated goals).
        - Keep `q` crisp (4–8 words), option `label` 1–3 words Title Case, and `frag` concrete and implementation-ready (6–12 words).
        """
    }

    static func userPrompt(transcript: String, context: CompiledContext?) -> String {
        guard let context, !context.isEmpty else { return transcript }
        return """
        ATTACHED CONTEXT (\(context.sources.count) source\(context.sources.count == 1 ? "" : "s")):
        \(context.combinedText)

        USER REQUEST:
        \(transcript)
        """
    }

    static func deeperUserPrompt(
        rawTranscript: String,
        currentPrompt: String,
        alreadyDecidedCategories: [String],
        depth: Int,
        context: CompiledContext?
    ) -> String {
        let decidedList = alreadyDecidedCategories.isEmpty ? "None" : alreadyDecidedCategories.joined(separator: ", ")
        var sections: [String] = []
        if let context, !context.isEmpty {
            sections.append("""
            ATTACHED CONTEXT (\(context.sources.count) source\(context.sources.count == 1 ? "" : "s")):
            \(context.combinedText)
            """)
        }
        sections.append("""
        DEPTH LEVEL: \(depth)
        ORIGINAL REQUEST: \(rawTranscript)
        ALREADY DECIDED CATEGORIES (DO NOT REPEAT): \(decidedList)

        CURRENT LOCKED BRIEF:
        \(currentPrompt)
        """)
        return sections.joined(separator: "\n\n")
    }
}
