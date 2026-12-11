import CryptoKit
import Darwin
import Foundation

// Homebrew remains responsible for dependency resolution, installation and its
// own checksum checks. Only public, checksum-pinned archives are prepared here.
enum HomebrewArchiveDownload {
    struct Artifact: Sendable {
        let name: String
        let url: URL
        let sha256: String
        let destination: URL
        let usesGitHubRegistry: Bool

        nonisolated var cacheKey: String { HomebrewArchiveDownload.digest(Data(url.absoluteString.utf8)) }
    }

    struct Response: Equatable, Sendable {
        let status: Int
        let length: Int64?
        let rangeStart: Int64?
        let rangeEnd: Int64?
        let rangeTotal: Int64?
    }

    struct Transfer: Sendable {
        let response: Response?
        let completed: Bool
        var failure: BrewError? = nil
    }

    private struct Info: Decodable {
        struct Archive: Decodable {
            let url: String
            let sha256: String
        }
        struct Cask: Decodable {
            let token: String
            let tap: String?
            let url: String?
            let sha256: String?
            let url_specs: [String: AnyKey]?

            // Only the keys of this object matter. Any nonempty specs are left to brew.
            struct AnyKey: Decodable {
                init(from decoder: Decoder) throws {}
            }
        }
        struct Formula: Decodable {
            struct Bottle: Decodable {
                struct Stable: Decodable { let files: [String: Archive] }
                let stable: Stable?
            }
            let name: String
            let tap: String?
            let bottle: Bottle?
        }
        let formulae: [Formula]
        let casks: [Cask]
    }

    static func artifacts(info: String, cacheLocations: String, cache: URL) -> [Artifact] {
        guard let info = try? JSONDecoder().decode(Info.self, from: Data(info.utf8)) else { return [] }
        let downloads = cache.appendingPathComponent("downloads", isDirectory: true).standardizedFileURL
        let locations = cacheLocations.split(separator: "\n").compactMap { line -> URL? in
            guard line.hasPrefix("/") else { return nil }
            let url = URL(fileURLWithPath: String(line)).standardizedFileURL
            guard url.deletingLastPathComponent().path == downloads.path,
                  !url.lastPathComponent.hasSuffix(".incomplete") else { return nil }
            return url
        }

        func match(name: String, source: String, sha256: String, registry: Bool) -> Artifact? {
            guard sha256.range(of: #"^[a-f0-9]{64}$"#, options: .regularExpression) != nil,
                  let url = URL(string: source), url.scheme == "https", url.host != nil,
                  url.user == nil, url.password == nil else { return nil }
            let key = digest(Data(url.absoluteString.utf8))
            guard let destination = locations.first(where: { $0.lastPathComponent.hasPrefix("\(key)--") }) else { return nil }
            return Artifact(name: name, url: url, sha256: sha256, destination: destination, usesGitHubRegistry: registry)
        }

        var matched = info.casks.compactMap { cask -> Artifact? in
            guard cask.tap == "homebrew/cask", cask.url_specs?.isEmpty == true,
                  let url = cask.url, let sha = cask.sha256 else { return nil }
            return match(name: cask.token, source: url, sha256: sha, registry: false)
        }
        for formula in info.formulae where formula.tap == "homebrew/core" {
            guard let bottles = formula.bottle?.stable?.files else { continue }
            for bottle in bottles.values {
                guard bottle.url.hasPrefix("https://ghcr.io/v2/homebrew/core/"),
                      bottle.url.hasSuffix("/blobs/sha256:\(bottle.sha256)"),
                      let artifact = match(name: formula.name, source: bottle.url, sha256: bottle.sha256, registry: true) else { continue }
                matched.append(artifact)
                break
            }
        }
        var seen = Set<URL>()
        return matched.filter { seen.insert($0.destination).inserted }
    }

    nonisolated static func prepareDownloads(
        executable: String, selector: String, names: [String], environment: [String: String],
        log: @escaping @Sendable (String) -> Void
    ) async throws -> [String: String] {
        guard !names.isEmpty else { return [:] }
        let effective = HomebrewDownloadEvidenceMonitor.effectiveEnvironment(overrides: environment)
        let transportSettings: Set<String> = ["HOMEBREW_CURLRC", "HOMEBREW_CURL_PATH", "HOMEBREW_ARTIFACT_DOMAIN",
                                              "HOMEBREW_BOTTLE_DOMAIN", "HOMEBREW_FORCE_BREWED_CURL",
                                              "HOMEBREW_FORCE_BREWED_CA_CERTIFICATES"]
        guard transportSettings.allSatisfy({ effective[$0]?.isEmpty != false }) else { return [:] }

        let artifacts: [HomebrewArchiveDownload.Artifact]
        let cache: URL
        let prefix: URL
        do {
            async let info = ShellService.runSynchronous(executable: executable,
                args: ["info", "--json=v2", selector, "--"] + names, environment: environment, timeoutSeconds: 30)
            async let paths = ShellService.runSynchronous(executable: executable,
                args: ["--cache", selector, "--"] + names, environment: environment, timeoutSeconds: 30)
            async let root = ShellService.runSynchronous(executable: executable,
                args: ["--cache"], environment: environment, timeoutSeconds: 5)
            async let prefixPath = ShellService.runSynchronous(executable: executable,
                args: ["--prefix"], environment: environment, timeoutSeconds: 5)
            let (metadata, locations, cachePath, brewPrefix) = try await (info, paths, root, prefixPath)
            guard cachePath.hasPrefix("/"), brewPrefix.hasPrefix("/"),
                  !cachePath.contains("\n"), !brewPrefix.contains("\n") else { return [:] }
            cache = URL(fileURLWithPath: cachePath, isDirectory: true).standardizedFileURL
            prefix = URL(fileURLWithPath: brewPrefix, isDirectory: true)
            artifacts = await HomebrewArchiveDownload.artifacts(info: metadata, cacheLocations: locations, cache: cache)
        } catch {
            try Task.checkCancellation()
            log("未能读取 Homebrew 的下载与校验信息，本次由 Homebrew 处理软件包下载。")
            return [:]
        }

        guard !artifacts.isEmpty, !hasCustomBrewTransport(prefix: prefix, environment: effective, settings: transportSettings) else { return [:] }
        log(HomebrewExplicitProxyState.make(environment: environment).logLine)
        let locks = prefix.appendingPathComponent("var/homebrew/locks", isDirectory: true)
        var failures: [String: String] = [:]
        for artifact in artifacts {
            let args = HomebrewArchiveDownload.curlArguments(for: artifact)
            do {
                try await HomebrewArchiveDownload.prepare(artifact, cache: cache, brewLocks: locks, requestLength: {
                    let headers = try? await ShellService.runSynchronous(executable: "/usr/bin/curl",
                        args: args + ["--head", "--max-time", "20", artifact.url.absoluteString], environment: environment,
                        timeoutSeconds: 25, commandDisplay: "查询 \(artifact.name) 下载长度")
                    try Task.checkCancellation()
                    guard let headers, let response = HomebrewArchiveDownload.response(headers: headers), response.status == 200 else { return nil }
                    return response.length
                }, transfer: { target, offset in
                    try await runCurl(artifact, arguments: args, to: target, offset: offset, environment: environment, log: log)
                }, log: log)
            } catch let error as POSIXError where [.EACCES, .EPERM, .EROFS].contains(error.code) {
                try Task.checkCancellation()
                log("\(artifact.name)：缓存路径不可安全接管，本次由 Homebrew 处理下载。")
            } catch {
                try Task.checkCancellation()
                let reason = "\(artifact.name) 下载准备失败：\(error.localizedDescription)"
                log(reason)
                failures[artifact.name] = reason
            }
        }
        return failures
    }

    nonisolated private static func hasCustomBrewTransport(prefix: URL, environment: [String: String], settings: Set<String>) -> Bool {
        var files = [URL(fileURLWithPath: "/etc/homebrew/brew.env"), prefix.appendingPathComponent("etc/homebrew/brew.env")]
        let home = URL(fileURLWithPath: environment["HOME"] ?? NSHomeDirectory(), isDirectory: true)
        let lastPath = environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            .map { $0.appendingPathComponent("homebrew") }
            ?? environment["HOMEBREW_XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent(".homebrew")
        files.append(lastPath.appendingPathComponent("brew.env"))
        let keys = settings.union(["http_proxy", "https_proxy", "all_proxy", "no_proxy"])
        // Brew reads these config files itself. Defer to its transport if the
        // effective settings could differ from the environment passed to curl.
        return files.contains { file in
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { return false }
            return text.split(whereSeparator: \.isNewline).contains { line in
                let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                return parts.count == 2 && keys.contains(parts[0].trimmingCharacters(in: .whitespaces))
            }
        }
    }

    @MainActor
    private static func runCurl(
        _ artifact: Artifact, arguments: [String], to target: URL, offset: Int64,
        environment: [String: String], log: @Sendable (String) -> Void
    ) async throws -> Transfer {
        let directory = target.deletingLastPathComponent()
        let headers = directory.appendingPathComponent("headers-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: headers) }
        var curlArguments = arguments + ["--dump-header", headers.path, "--output", target.path]
        if offset > 0 { curlArguments += ["--continue-at", "-"] }
        curlArguments.append(artifact.url.absoluteString)
        let completion = ShellProcessCompletion()
        let monitor = HomebrewDownloadEvidenceMonitor(directories: [directory.path], targetTokens: [target.lastPathComponent])
        var downloadFailure: BrewError?
        do {
            for try await line in ShellService.stream(executable: "/usr/bin/curl", args: curlArguments,
                environment: environment, idleTimeoutSeconds: 180, commandDisplay: "下载 \(artifact.name)",
                downloadMonitor: monitor, completion: completion) {
                log(line.trimmingCharacters(in: .newlines))
            }
        } catch {
            // Cancellation can end the stream before curl releases the partial.
            await completion.wait()
            try Task.checkCancellation()
            guard let brewError = error as? BrewError else { throw error }
            downloadFailure = brewError
        }
        let headerText = try? String(contentsOf: headers, encoding: .utf8)
        return Transfer(response: headerText.flatMap(response(headers:)), completed: downloadFailure == nil, failure: downloadFailure)
    }

    nonisolated static func response(headers: String) -> Response? {
        let lines = headers.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard let start = lines.lastIndex(where: { $0.hasPrefix("HTTP/") && !$0.lowercased().contains("connection established") }),
              let statusText = lines[start].split(separator: " ").dropFirst().first,
              let status = Int(statusText) else { return nil }
        var fields: [String: String] = [:]
        for line in lines.dropFirst(start + 1).prefix(while: { !$0.isEmpty }) {
            guard let split = line.firstIndex(of: ":") else { continue }
            fields[String(line[..<split]).lowercased()] = line[line.index(after: split)...].trimmingCharacters(in: .whitespaces)
        }
        let range = fields["content-range"]?.lowercased().split(whereSeparator: { " -/".contains($0) }) ?? []
        let hasRange = range.count == 4 && range[0] == "bytes"
        return Response(status: status, length: fields["content-length"].flatMap(Int64.init),
                        rangeStart: hasRange ? Int64(range[1]) : nil, rangeEnd: hasRange ? Int64(range[2]) : nil,
                        rangeTotal: hasRange ? Int64(range[3]) : nil)
    }

    // The private partial and brew's destination must share a filesystem for atomic publication.
    // Each operation holds its own lock while curl is running, and brew's locks only while
    // examining or changing paths that brew itself uses.
    nonisolated static func prepare(
        _ artifact: Artifact,
        cache: URL,
        brewLocks: URL,
        requestLength: () async throws -> Int64?,
        transfer: (URL, Int64) async throws -> Transfer,
        log: (String) -> Void
    ) async throws {
        let staging = cache.appendingPathComponent(".cellar-downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try checkDirectory(staging, privateToUser: true)
        let downloads = artifact.destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        try checkDirectory(downloads, privateToUser: false)
        let key = "\(artifact.cacheKey)-\(artifact.sha256)"
        let partial = staging.appendingPathComponent("\(key).incomplete")
        let privateLock = try Lock(staging.appendingPathComponent("\(key).lock"))
        defer { privateLock.release() }
        let brewPartials = [downloads.appendingPathComponent("\(artifact.cacheKey).incomplete"),
                            artifact.destination.appendingPathExtension("incomplete")]
        let lockPaths = brewPartials.map { brewLocks.appendingPathComponent("\($0.lastPathComponent).download.lock") }
        if try withLocks(lockPaths, { try matches(artifact.destination, artifact.sha256) }) {
            try removeArchive(partial)
            return
        }
        var expectedSize = try await requestLength().flatMap { $0 > 0 ? $0 : nil }
        try Task.checkCancellation()

        let alreadyVerified = try withLocks(lockPaths) {
            if try matches(artifact.destination, artifact.sha256) { return true }
            if let size = try checkedSize(artifact.destination) {
                if let expectedSize, size > 0, (size < expectedSize), size > (try checkedSize(partial) ?? 0) {
                    try moveArchive(artifact.destination, to: partial, replacing: true)
                    log("\(artifact.name)：保留正式缓存中的 \(size) 字节截断包，等待续传和完整校验。")
                } else {
                    try removeArchive(artifact.destination)
                    log("\(artifact.name)：已清除 SHA-256 不匹配的正式缓存。")
                }
            }
            for legacy in brewPartials {
                if let size = try checkedSize(legacy), size > (try checkedSize(partial) ?? 0),
                   expectedSize.map({ size <= $0 }) ?? true {
                    try moveArchive(legacy, to: partial, replacing: true)
                }
            }
            return false
        }
        if alreadyVerified {
            try removeArchive(partial)
            return
        }

        for attempt in 1...3 {
            try Task.checkCancellation()
            var offset = try checkedSize(partial) ?? 0
            if offset > 0, expectedSize.map({ offset >= $0 }) ?? (attempt == 1) {
                if try matches(partial, artifact.sha256) { break }
                if let expectedSize, offset >= expectedSize {
                    try removeArchive(partial)
                    log("\(artifact.name)：已清除长度达到整包但 SHA-256 不匹配的临时文件。")
                    offset = 0
                }
            }
            log(offset > 0 ? "\(artifact.name)：从 \(offset) 字节请求续传。" : "\(artifact.name)：开始下载并校验软件包。")
            let result = try await transfer(partial, offset)
            try Task.checkCancellation()
            let size = try checkedSize(partial) ?? 0
            let response = result.response

            if offset > 0, response?.status == 200 || response?.status == 416 {
                try removeArchive(partial)
                log("\(artifact.name)：服务器未接受当前断点，下一次从头下载。")
            } else if offset > 0, response?.status == 206 {
                guard response?.rangeStart == offset, let end = response?.rangeEnd,
                      let total = response?.rangeTotal, offset <= end, end < total,
                      size >= offset, size <= end + 1 else {
                    try removeArchive(partial)
                    throw failure(artifact, "服务器返回了与断点不一致的 Content-Range，已清除该临时文件。")
                }
                expectedSize = total
                if size == total, try matches(partial, artifact.sha256) { break }
                if size == total {
                    try removeArchive(partial)
                    log("\(artifact.name)：续传后的整包 SHA-256 不匹配，已清除临时文件。")
                }
            } else if offset == 0, response?.status == 200 {
                if expectedSize == nil { expectedSize = response?.length.flatMap { $0 > 0 ? $0 : nil } }
                if size > 0, (result.completed || expectedSize.map { size >= $0 } == true),
                   try matches(partial, artifact.sha256) { break }
                if size > 0, expectedSize.map({ size >= $0 }) ?? result.completed {
                    try removeArchive(partial)
                    log("\(artifact.name)：下载文件的 SHA-256 不匹配，已清除临时文件。")
                }
            } else if size != offset {
                try removeArchive(partial)
                throw failure(artifact, "响应无法验证，已清除本次写入的临时文件。")
            }

            if attempt == 3 {
                let retained = try checkedSize(partial) ?? 0
                let reason = result.failure.map { "\($0.localizedDescription) " } ?? ""
                throw failure(artifact, "\(reason)三次传输后仍未取得通过 SHA-256 校验的整包，保留断点 \(retained) 字节。")
            }
            if let retained = try checkedSize(partial), retained > 0 {
                log("\(artifact.name)：保留 \(retained) 字节，下一次尝试续传。")
            }
            try await SuspendingClock().sleep(for: .seconds(attempt))
        }

        try withLocks(lockPaths) {
            if try matches(artifact.destination, artifact.sha256) {
                try removeArchive(partial)
            } else {
                try removeArchive(artifact.destination)
                try moveArchive(partial, to: artifact.destination, replacing: false)
            }
        }
        log("\(artifact.name)：SHA-256 校验通过，已交给 Homebrew 使用。")
    }

    nonisolated static func curlArguments(for artifact: Artifact) -> [String] {
        var args = ["--disable", "--fail", "--silent", "--show-error", "--location",
                    "--proto", "=https", "--proto-redir", "=https", "--connect-timeout", "15", "--max-redirs", "10"]
        if artifact.usesGitHubRegistry { args += ["--header", "Authorization: Bearer QQ=="] }
        return args
    }

    nonisolated private static func withLocks<T>(_ paths: [URL], _ body: () throws -> T) throws -> T {
        var locks: [Lock] = []
        defer { for lock in locks.reversed() { lock.release() } }
        for path in paths.sorted(by: { $0.path < $1.path }) { try locks.append(Lock(path)) }
        return try body()
    }

    private struct Lock {
        let descriptor: Int32

        nonisolated init(_ path: URL) throws {
            let fd = open(path.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            guard flock(fd, LOCK_EX | LOCK_NB) == 0,
                  HomebrewArchiveDownload.matchesDescriptor(fd, path) else {
                close(fd)
                throw POSIXError(.EBUSY)
            }
            descriptor = fd
        }

        nonisolated func release() { close(descriptor) }
    }

    nonisolated private static func checkDirectory(_ url: URL, privateToUser: Bool) throws {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              !privateToUser || (info.st_uid == geteuid() && info.st_mode & 0o077 == 0) else {
            throw POSIXError(.EPERM)
        }
    }

    nonisolated static func checkedSize(_ url: URL) throws -> Int64? {
        var info = stat()
        if lstat(url.path, &info) != 0 {
            if errno == ENOENT { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(), info.st_nlink == 1 else { throw POSIXError(.EPERM) }
        return info.st_size
    }

    nonisolated private static func matchesDescriptor(_ fd: Int32, _ url: URL) -> Bool {
        var opened = stat(), named = stat()
        return fstat(fd, &opened) == 0 && lstat(url.path, &named) == 0 && named.st_mode & S_IFMT == S_IFREG
            && opened.st_dev == named.st_dev && opened.st_ino == named.st_ino
    }

    nonisolated private static func matches(_ url: URL, _ expected: String) throws -> Bool {
        guard try checkedSize(url) != nil else { return false }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var before = stat()
        guard fstat(fd, &before) == 0, matchesDescriptor(fd, url) else { throw POSIXError(.EBUSY) }
        var sha = SHA256()
        while let bytes = try file.read(upToCount: 1_048_576), !bytes.isEmpty {
            try Task.checkCancellation()
            sha.update(data: bytes)
        }
        var after = stat()
        guard fstat(fd, &after) == 0, matchesDescriptor(fd, url), before.st_size == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else { throw POSIXError(.EBUSY) }
        return sha.finalize().map { String(format: "%02x", $0) }.joined() == expected
    }

    nonisolated private static func removeArchive(_ url: URL) throws {
        if try checkedSize(url) != nil, unlink(url.path) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    nonisolated private static func moveArchive(_ from: URL, to: URL, replacing: Bool) throws {
        guard try checkedSize(from) != nil else { throw POSIXError(.ENOENT) }
        _ = try checkedSize(to)
        guard renamex_np(from.path, to.path, replacing ? 0 : UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    nonisolated static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func failure(_ artifact: Artifact, _ message: String) -> BrewError {
        .executionFailed(code: 1, message: "\(artifact.name)：\(message)")
    }
}
