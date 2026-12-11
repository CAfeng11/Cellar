import XCTest
@testable import Cellar

final class HomebrewArchiveDownloadTests: XCTestCase {
    @MainActor
    func testShortSuccessfulResponseIsResumedBeforePublishing() async throws {
        let body = Data("abcdefghij".utf8)
        let fixture = try Fixture(body: body)
        defer { fixture.remove() }
        var offsets: [Int64] = []
        try await HomebrewArchiveDownload.prepare(fixture.artifact, cache: fixture.cache, brewLocks: fixture.locks,
            requestLength: { 10 }, transfer: { file, offset in
                offsets.append(offset)
                XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.artifact.destination.path))
                if offset == 0 {
                    try Data(body.prefix(4)).write(to: file)
                    return Self.transfer("HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\n")
                }
                try Self.append(Data(body.dropFirst(4)), to: file)
                return Self.transfer("HTTP/2 206\r\nContent-Range: bytes 4-9/10\r\n\r\n")
            }, log: { _ in })
        XCTAssertEqual(offsets, [0, 4])
        XCTAssertEqual(try Data(contentsOf: fixture.artifact.destination), body)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.partial.path))
    }

    @MainActor
    func testLegacyTruncatedFinalArchiveIsRecoveredWithoutReplacingGoodCache() async throws {
        let body = Data("abcdefghij".utf8)
        let fixture = try Fixture(body: body)
        defer { fixture.remove() }
        try Data(body.prefix(4)).write(to: fixture.artifact.destination)
        try await HomebrewArchiveDownload.prepare(fixture.artifact, cache: fixture.cache, brewLocks: fixture.locks,
            requestLength: { 10 }, transfer: { file, offset in
                XCTAssertEqual(offset, 4)
                XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.artifact.destination.path))
                try Self.append(Data(body.dropFirst(4)), to: file)
                return Self.transfer("HTTP/2 206\r\nContent-Range: bytes 4-9/10\r\n\r\n")
            }, log: { _ in })
        try await HomebrewArchiveDownload.prepare(fixture.artifact, cache: fixture.cache, brewLocks: fixture.locks,
            requestLength: { XCTFail("a verified cache entry requires no network"); return nil },
            transfer: { _, _ in XCTFail("a verified cache entry requires no network"); return Self.transfer("") }, log: { _ in })
        XCTAssertEqual(try Data(contentsOf: fixture.artifact.destination), body)
    }

    @MainActor
    func testChecksumFailureClearsOnlyThatArchiveAndRestartsAtZero() async throws {
        let body = Data("abcdefghij".utf8)
        let fixture = try Fixture(body: body)
        defer { fixture.remove() }
        let wrong = Data(repeating: 0, count: body.count)
        try wrong.write(to: fixture.artifact.destination)
        let unrelated = fixture.artifact.destination.deletingLastPathComponent().appendingPathComponent("preserve-me")
        try wrong.write(to: unrelated)
        var offsets: [Int64] = []
        try await HomebrewArchiveDownload.prepare(fixture.artifact, cache: fixture.cache, brewLocks: fixture.locks,
            requestLength: { 10 }, transfer: { file, offset in
                offsets.append(offset)
                XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.artifact.destination.path))
                XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
                try (offsets.count == 1 ? wrong : body).write(to: file)
                return Self.transfer("HTTP/2 200\r\nContent-Length: 10\r\n\r\n")
            }, log: { _ in })
        XCTAssertEqual(offsets, [0, 0])
        XCTAssertEqual(try Data(contentsOf: fixture.artifact.destination), body)
        XCTAssertEqual(try Data(contentsOf: unrelated), wrong)
    }

    @MainActor
    func testBodylessSuccessDoesNotOverwriteCheckpointOrPublish() async throws {
        let body = Data("abcdefghij".utf8)
        let fixture = try Fixture(body: body)
        defer { fixture.remove() }
        let legacy = fixture.artifact.destination.appendingPathExtension("incomplete")
        try Data(body.prefix(4)).write(to: legacy)
        var offsets: [Int64] = []
        do {
            try await HomebrewArchiveDownload.prepare(fixture.artifact, cache: fixture.cache, brewLocks: fixture.locks,
                requestLength: { 10 }, transfer: { _, offset in
                    offsets.append(offset)
                    return Self.transfer("HTTP/2 304\r\n\r\n")
                }, log: { _ in })
            XCTFail("a bodyless response cannot complete the archive")
        } catch {
            XCTAssertNotNil(error as? BrewError)
        }
        XCTAssertEqual(offsets, [4, 4, 4])
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.artifact.destination.path))
        XCTAssertEqual(try Data(contentsOf: fixture.partial), Data(body.prefix(4)))
    }

    @MainActor
    func testInterruptedOperationLeavesCheckpointForNextUpgrade() async throws {
        let body = Data("abcdefghij".utf8)
        let fixture = try Fixture(body: body)
        defer { fixture.remove() }
        do {
            try await HomebrewArchiveDownload.prepare(fixture.artifact, cache: fixture.cache, brewLocks: fixture.locks,
                requestLength: { 10 }, transfer: { file, offset in
                    XCTAssertEqual(offset, 0)
                    try Data(body.prefix(4)).write(to: file)
                    throw CancellationError()
                }, log: { _ in })
            XCTFail("interrupted download should throw")
        } catch is CancellationError { }
        XCTAssertEqual(try Data(contentsOf: fixture.partial), Data(body.prefix(4)))
        try await HomebrewArchiveDownload.prepare(fixture.artifact, cache: fixture.cache, brewLocks: fixture.locks,
            requestLength: { 10 }, transfer: { file, offset in
                XCTAssertEqual(offset, 4)
                try Self.append(Data(body.dropFirst(4)), to: file)
                return Self.transfer("HTTP/2 206\r\nContent-Range: bytes 4-9/10\r\n\r\n")
            }, log: { _ in })
        XCTAssertEqual(try Data(contentsOf: fixture.artifact.destination), body)
    }

    @MainActor
    func testBadRangeCannotBePublished() async throws {
        let body = Data("abcdefghij".utf8)
        let fixture = try Fixture(body: body)
        defer { fixture.remove() }
        try Data(body.prefix(4)).write(to: fixture.artifact.destination.appendingPathExtension("incomplete"))
        do {
            try await HomebrewArchiveDownload.prepare(fixture.artifact, cache: fixture.cache, brewLocks: fixture.locks,
                requestLength: { 10 }, transfer: { file, offset in
                    XCTAssertEqual(offset, 4)
                    try Self.append(Data(body.dropFirst(4)), to: file)
                    return Self.transfer("HTTP/2 206\r\nContent-Range: bytes 2-9/10\r\n\r\n")
                }, log: { _ in })
            XCTFail("an incompatible Content-Range cannot complete the archive")
        } catch {
            XCTAssertNotNil(error as? BrewError)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.artifact.destination.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.partial.path))
    }

    @MainActor
    func testBatchFiltersFailedDownloadAndPreservesOtherTargetsAndOptions() {
        XCTAssertEqual(BrewCommand.upgrade(["--cask", "--greedy", "gcc-arm-embedded", "vlc"])
            .excludingUnavailableDownloads(["gcc-arm-embedded"])?.args, ["upgrade", "--cask", "--greedy", "vlc"])
        XCTAssertEqual(BrewCommand.upgrade(["homebrew/core/dotnet", "node"])
            .excludingUnavailableDownloads(["dotnet"])?.args, ["upgrade", "node"])
        XCTAssertNil(BrewCommand.upgrade(["dotnet"]).excludingUnavailableDownloads(["dotnet"]))
    }

    @MainActor
    func testMetadataMatchesOnlyHomebrewCachePathsTiedToSelectedURL() throws {
        let body = Data("abcdefghij".utf8)
        let fixture = try Fixture(body: body)
        defer { fixture.remove() }
        let caskURL = fixture.artifact.url.absoluteString
        let checksum = fixture.artifact.sha256
        let bottleURL = "https://ghcr.io/v2/homebrew/core/fixture/blobs/sha256:\(checksum)"
        let bottleKey = HomebrewArchiveDownload.digest(Data(bottleURL.utf8))
        let bottlePath = fixture.artifact.destination.deletingLastPathComponent().appendingPathComponent("\(bottleKey)--fixture.bottle.tar.gz")
        let info = """
        {"formulae":[{"name":"fixture", "tap":"homebrew/core", "bottle":{"stable":{"files":{"arm64_macos":
          {"url":"\(bottleURL)","sha256":"\(checksum)"}}}}}],
        "casks":[{"token":"fixture-cask","tap":"homebrew/cask","url":"\(caskURL)","sha256":"\(checksum)","url_specs":{}}]}
        """
        let selected = HomebrewArchiveDownload.artifacts(info: info,
            cacheLocations: "\(fixture.artifact.destination.path)\n\(bottlePath.path)", cache: fixture.cache)
        XCTAssertEqual(selected.map(\.destination), [fixture.artifact.destination, bottlePath])
        XCTAssertEqual(selected.map(\.usesGitHubRegistry), [false, true])
        XCTAssertTrue(HomebrewArchiveDownload.artifacts(info: info, cacheLocations: "/other/\(bottleKey)--fixture.bottle.tar.gz",
                                                       cache: fixture.cache).isEmpty)
    }

    private static func transfer(_ headers: String) -> HomebrewArchiveDownload.Transfer {
        HomebrewArchiveDownload.Transfer(response: HomebrewArchiveDownload.response(headers: headers), completed: true)
    }

    private static func append(_ bytes: Data, to file: URL) throws {
        let writer = try FileHandle(forWritingTo: file)
        defer { try? writer.close() }
        try writer.seekToEnd()
        try writer.write(contentsOf: bytes)
    }

    private struct Fixture {
        let cache: URL
        let locks: URL
        let partial: URL
        let artifact: HomebrewArchiveDownload.Artifact

        init(body: Data) throws {
            cache = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cellar-download-\(UUID().uuidString)")
            locks = cache.appendingPathComponent("locks")
            let downloads = cache.appendingPathComponent("downloads")
            try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: locks, withIntermediateDirectories: true)
            let url = URL(string: "https://example.org/fixture.pkg")!
            let key = HomebrewArchiveDownload.digest(Data(url.absoluteString.utf8))
            let sha = HomebrewArchiveDownload.digest(body)
            let destination = downloads.appendingPathComponent("\(key)--fixture.pkg")
            artifact = HomebrewArchiveDownload.Artifact(name: "fixture", url: url, sha256: sha, destination: destination,
                                                        usesGitHubRegistry: false)
            partial = cache.appendingPathComponent(".cellar-downloads").appendingPathComponent("\(key)-\(sha).incomplete")
        }

        func remove() { try? FileManager.default.removeItem(at: cache) }
    }
}
