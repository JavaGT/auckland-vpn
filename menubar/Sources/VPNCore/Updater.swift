import CryptoKit
import Foundation

// MARK: - GitHub Releases

public struct GitHubAsset: Decodable, Sendable {
    public let name: String
    public let browser_download_url: String

    public init(name: String, browser_download_url: String) {
        self.name = name
        self.browser_download_url = browser_download_url
    }
}

public struct GitHubRelease: Decodable, Sendable {
    public let tag_name: String
    public let html_url: String
    public let body: String?
    public let published_at: String?
    public let prerelease: Bool?
    public let draft: Bool?
    public let assets: [GitHubAsset]

    public init(
        tag_name: String, html_url: String, body: String? = nil,
        published_at: String? = nil, prerelease: Bool? = nil,
        draft: Bool? = nil, assets: [GitHubAsset] = []
    ) {
        self.tag_name = tag_name
        self.html_url = html_url
        self.body = body
        self.published_at = published_at
        self.prerelease = prerelease
        self.draft = draft
        self.assets = assets
    }
}

public struct AppUpdate: Sendable {
    public let version: String
    public let notes: String
    public let assetURL: URL
    public let pageURL: URL
    public let checksumURL: URL?

    public init(
        version: String,
        notes: String,
        assetURL: URL,
        pageURL: URL,
        checksumURL: URL? = nil
    ) {
        self.version = version
        self.notes = notes
        self.assetURL = assetURL
        self.pageURL = pageURL
        self.checksumURL = checksumURL
    }
}

public enum UpdateError: Error, LocalizedError {
    case noReleases
    case downloadFailed(URL)
    case noAppInArchive
    case invalidStage(String)
    case checksumMismatch(expected: String, actual: String)
    case invalidChecksumFile
    case codeSignatureInvalid(String)
    case bundleNotWritable(String)

    public var errorDescription: String? {
        switch self {
        case .noReleases:
            return "No releases found on GitHub."
        case .downloadFailed(let url):
            return "Download failed: \(url.absoluteString)"
        case .noAppInArchive:
            return "Downloaded archive did not contain an .app bundle."
        case .invalidStage(let detail):
            return "Unexpected stage-sudo output: \(detail)"
        case .checksumMismatch(let expected, let actual):
            return "Update checksum mismatch (expected \(expected), got \(actual))."
        case .invalidChecksumFile:
            return "Downloaded checksum file did not contain a valid SHA-256 digest."
        case .codeSignatureInvalid(let detail):
            return "Downloaded app failed code signature verification: \(detail)"
        case .bundleNotWritable(let dir):
            return "Cannot update app because \(dir) is not writable."
        }
    }
}

/// Compute lowercase hex SHA-256 digest of a file on disk.
public func sha256Hex(of url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hasher = SHA256()
    while true {
        guard let chunk = try handle.read(upToCount: 65_536), !chunk.isEmpty else {
            break
        }
        hasher.update(data: chunk)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

/// Numeric dotted-version comparison ("1.10" > "1.9", "1.0" == "1.0.0").
/// Strips any `-prerelease` or `+build` suffix before comparing numeric segments.
public func compareVersions(_ a: String, _ b: String) -> ComparisonResult {
    func parseSegments(_ version: String) -> [Int] {
        let withoutPre = version.split(separator: "-", maxSplits: 1).first ?? Substring(version)
        let core = withoutPre.split(separator: "+", maxSplits: 1).first ?? withoutPre
        return core.split(separator: ".").map { Int($0) ?? 0 }
    }
    let pa = parseSegments(a)
    let pb = parseSegments(b)
    let count = max(pa.count, pb.count)
    for i in 0 ..< count {
        let x = i < pa.count ? pa[i] : 0
        let y = i < pb.count ? pb[i] : 0
        if x < y { return .orderedAscending }
        if x > y { return .orderedDescending }
    }
    return .orderedSame
}

/// Pick the newest release matching `tagPrefix` and return an `AppUpdate`
/// when it is newer than `currentVersion` and carries `assetName`.
public func selectAppUpdate(
    releases: [GitHubRelease],
    tagPrefix: String,
    assetName: String,
    currentVersion: String
) -> AppUpdate? {
    var best: (version: String, release: GitHubRelease, asset: GitHubAsset)?
    for release in releases {
        if release.draft == true || release.prerelease == true { continue }
        guard release.tag_name.hasPrefix(tagPrefix) else { continue }
        let version = String(release.tag_name.dropFirst(tagPrefix.count))
        guard !version.isEmpty else { continue }
        // A release without the downloadable asset can't be installed —
        // skip it rather than letting it shadow an older good release.
        guard let asset = release.assets.first(where: { $0.name == assetName }) else { continue }
        if let current = best {
            if compareVersions(version, current.version) == .orderedDescending {
                best = (version, release, asset)
            }
        } else {
            best = (version, release, asset)
        }
    }
    guard let best,
          compareVersions(best.version, currentVersion) == .orderedDescending,
          let assetURL = URL(string: best.asset.browser_download_url),
          let pageURL = URL(string: best.release.html_url)
    else { return nil }
    let checksumAssetName = "\(assetName).sha256"
    let checksumURL = best.release.assets
        .first(where: { $0.name == checksumAssetName })
        .flatMap { URL(string: $0.browser_download_url) }
    return AppUpdate(
        version: best.version,
        notes: best.release.body ?? "",
        assetURL: assetURL,
        pageURL: pageURL,
        checksumURL: checksumURL
    )
}

/// Fetch releases from the GitHub API and select an update, if any.
public func checkForAppUpdate(
    repo: String = VPNPaths.githubRepo,
    tagPrefix: String = VPNPaths.releaseTagPrefix,
    assetName: String = VPNPaths.releaseAssetName,
    currentVersion: String
) async throws -> AppUpdate? {
    let url = VPNPaths.releasesAPIURL(for: repo)
    var request = URLRequest(url: url)
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    let (data, response) = try await URLSession.shared.data(for: request)
    guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) else {
        throw UpdateError.downloadFailed(url)
    }
    let releases = try JSONDecoder().decode([GitHubRelease].self, from: data)
    return selectAppUpdate(
        releases: releases,
        tagPrefix: tagPrefix,
        assetName: assetName,
        currentVersion: currentVersion
    )
}

// MARK: - Backbone script update

/// Download the latest backbone script text from GitHub.
public func fetchLatestBackbone() async throws -> String {
    let (data, response) = try await URLSession.shared.data(from: VPNPaths.backboneRawURL)
    guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode),
          let text = String(data: data, encoding: .utf8), !text.isEmpty
    else {
        throw UpdateError.downloadFailed(VPNPaths.backboneRawURL)
    }
    return text
}

/// Syntax-check `text` with `bash -n`, then install it at `path` (mode 755).
/// Returns true when the installed copy actually changed.
public func installBackboneScript(text: String, to path: String) async throws -> Bool {
    let dir = (path as NSString).deletingLastPathComponent
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let tmp = dir + "/.auckland-vpn.new-\(ProcessInfo.processInfo.processIdentifier)"
    try text.write(toFile: tmp, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(atPath: tmp) }
    let check = try await run("/bin/bash", ["-n", tmp])
    if check.exitCode != 0 {
        throw ShellError.nonZero(command: "bash -n (downloaded script)", exitCode: check.exitCode, output: check.stderr)
    }
    if FileManager.default.fileExists(atPath: path),
       FileManager.default.contentsEqual(atPath: tmp, andPath: path)
    {
        return false
    }
    let nextPath = path + ".next"
    try? FileManager.default.removeItem(atPath: nextPath)
    defer { try? FileManager.default.removeItem(atPath: nextPath) }
    try FileManager.default.copyItem(atPath: tmp, toPath: nextPath)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: nextPath)
    if FileManager.default.fileExists(atPath: path) {
        _ = try FileManager.default.replaceItemAt(URL(fileURLWithPath: path), withItemAt: URL(fileURLWithPath: nextPath))
    } else {
        try FileManager.default.moveItem(atPath: nextPath, toPath: path)
    }
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
    return true
}

// MARK: - stage-sudo output

/// Files staged by the backbone's hidden `stage-sudo` command.
public struct SudoStage: Sendable {
    public let stageDir: String
    public let installScript: String
    public let helperSrc: String
    public let sudoersSrc: String
    public let helperBin: String
    public let sudoersFile: String
    public let logFile: String?

    public init(
        stageDir: String,
        installScript: String,
        helperSrc: String,
        sudoersSrc: String,
        helperBin: String,
        sudoersFile: String,
        logFile: String? = nil
    ) {
        self.stageDir = stageDir
        self.installScript = installScript
        self.helperSrc = helperSrc
        self.sudoersSrc = sudoersSrc
        self.helperBin = helperBin
        self.sudoersFile = sudoersFile
        self.logFile = logFile
    }
}

/// Parse `stage-sudo` KEY=value output, validating that every path is
/// absolute and the staged files really live under the stage dir.
public func parseStageOutput(_ output: String) throws -> SudoStage {
    var values: [String: String] = [:]
    for line in output.split(separator: "\n") {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { continue }
        let parts = trimmed.split(separator: "=", maxSplits: 1).map(String.init)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else {
            throw UpdateError.invalidStage("malformed line: \(trimmed)")
        }
        values[parts[0]] = parts[1]
    }
    func need(_ key: String) throws -> String {
        guard let value = values[key], value.hasPrefix("/") else {
            throw UpdateError.invalidStage("missing or non-absolute \(key)")
        }
        return value
    }
    let logFile: String?
    if let rawLogFile = values["LOG_FILE"] {
        guard rawLogFile.hasPrefix("/") else {
            throw UpdateError.invalidStage("non-absolute LOG_FILE")
        }
        logFile = rawLogFile
    } else {
        logFile = nil
    }
    let stage = SudoStage(
        stageDir: try need("STAGE_DIR"),
        installScript: try need("INSTALL_SCRIPT"),
        helperSrc: try need("HELPER_SRC"),
        sudoersSrc: try need("SUDOERS_SRC"),
        helperBin: try need("HELPER_BIN"),
        sudoersFile: try need("SUDOERS_FILE"),
        logFile: logFile
    )
    for staged in [stage.installScript, stage.helperSrc, stage.sudoersSrc] {
        guard staged.hasPrefix(stage.stageDir + "/") else {
            throw UpdateError.invalidStage("staged file outside stage dir: \(staged)")
        }
        guard FileManager.default.fileExists(atPath: staged) else {
            throw UpdateError.invalidStage("staged file missing: \(staged)")
        }
    }
    return stage
}
