import AppKit
import Darwin
import Foundation

struct CellarSudoAuthorization: Sendable {
    nonisolated static let helperArgument = "--cellar-sudo-askpass"

    let state: URL
    let environment: [String: String]

    nonisolated init(purpose: String, bundle: Bundle = .main) throws {
        guard let helper = bundle.url(forResource: "cellar-sudo-askpass", withExtension: nil),
              FileManager.default.isExecutableFile(atPath: helper.path) else {
            throw BrewError.executionFailed(code: 1, message: "无法加载 Cellar 的 Cask 管理员授权助手。")
        }

        var template = FileManager.default.temporaryDirectory
            .appendingPathComponent("cellar-sudo.XXXXXX").path.utf8CString
        let directory = try template.withUnsafeMutableBufferPointer { buffer -> URL in
            guard let base = buffer.baseAddress, let path = mkdtemp(base) else { throw Self.posixError() }
            return URL(fileURLWithPath: String(cString: path), isDirectory: true)
        }
        let state = directory.appendingPathComponent("request")
        let descriptor = open(state.path, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(S_IRUSR | S_IWUSR))
        guard descriptor >= 0 else {
            let error = Self.posixError()
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        close(descriptor)
        // Homebrew keeps SUDO_ASKPASS but can discard the rest of the caller's environment.
        let launchPath = directory.appendingPathComponent("askpass")
        do {
            try purpose.write(to: directory.appendingPathComponent("purpose"), atomically: true, encoding: .utf8)
            try FileManager.default.createSymbolicLink(at: launchPath, withDestinationURL: helper)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        self.state = state
        environment = ["SUDO_ASKPASS": launchPath.path]
    }

    nonisolated var isWaiting: Bool {
        let descriptor = open(state.path, O_RDWR | O_NOFOLLOW)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        return flock(descriptor, LOCK_EX | LOCK_NB) == -1 && errno == EWOULDBLOCK
    }

    nonisolated var wasCancelled: Bool {
        let descriptor = open(state.path, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        return Self.wasCancelled(descriptor)
    }

    nonisolated var lastPromptEnd: TimeInterval? {
        let descriptor = open(state.path, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var nanoseconds: UInt64 = 0
        let size = MemoryLayout<UInt64>.size
        guard pread(descriptor, &nanoseconds, size, 1) == size else { return nil }
        return TimeInterval(nanoseconds) / 1_000_000_000
    }

    nonisolated func finish() {
        try? FileManager.default.removeItem(at: state.deletingLastPathComponent())
    }

    @MainActor static func runHelper(requestDirectory: String) -> Int32 {
        let sudoPID = getppid()
        var output = stat()
        guard isSudo(sudoPID), fstat(STDOUT_FILENO, &output) == 0, (output.st_mode & S_IFMT) == S_IFIFO else { return 1 }

        let directory = URL(fileURLWithPath: requestDirectory, isDirectory: true)
        let path = directory.appendingPathComponent("request").path
        guard let purpose = try? String(contentsOf: directory.appendingPathComponent("purpose"), encoding: .utf8) else { return 1 }

        let descriptor = open(path, O_RDWR | O_NOFOLLOW)
        guard descriptor >= 0 else { return 1 }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0, !wasCancelled(descriptor) else { return 1 }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let passwordField = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 285, height: 24))
        passwordField.placeholderString = "管理员密码"
        passwordField.setAccessibilityLabel("管理员密码")
        let alert = NSAlert()
        alert.messageText = "Cellar 需要管理员授权"
        alert.informativeText = "Homebrew 需要管理员权限来\(purpose)。请输入当前 Mac 账户（\(NSUserName())）的密码。此账户须有管理员权限。"
        alert.accessoryView = passwordField
        alert.addButton(withTitle: "授权")
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = passwordField

        // Close the prompt if the app stops the operation or sudo goes away.
        let timer = Timer(timeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated {
                if getppid() != sudoPID || access(path, F_OK) != 0 { NSApp.abortModal() }
            }
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
        app.activate()
        let response = alert.runModal()
        timer.invalidate()
        defer {
            passwordField.stringValue = ""
            var finishedAt = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            _ = pwrite(descriptor, &finishedAt, MemoryLayout<UInt64>.size, 1)
        }

        guard getppid() == sudoPID, access(path, F_OK) == 0 else { return 1 }
        guard response == .alertFirstButtonReturn else {
            var cancelled: UInt8 = 1
            _ = pwrite(descriptor, &cancelled, 1, 0)
            return 1
        }
        let password = passwordField.stringValue
        guard !password.isEmpty, !password.contains(where: { $0.isNewline || $0 == "\0" }) else { return 1 }
        do {
            // sudo opened this pipe. Brew and Cellar's log stream never receive it.
            try FileHandle.standardOutput.write(contentsOf: Data((password + "\n").utf8))
            return 0
        } catch {
            return 1
        }
    }

    private nonisolated static func wasCancelled(_ descriptor: Int32) -> Bool {
        var cancelled: UInt8 = 0
        return pread(descriptor, &cancelled, 1, 0) == 1 && cancelled == 1
    }

    private nonisolated static func isSudo(_ pid: pid_t) -> Bool {
        guard pid > 1 else { return false }
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        return proc_pidpath(pid, &path, UInt32(path.count)) > 0
            && String(decoding: path.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self) == "/usr/bin/sudo"
    }

    private nonisolated static func posixError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
