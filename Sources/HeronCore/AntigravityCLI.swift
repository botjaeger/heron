import Foundation

/// Asks the Antigravity CLI for the plan's limits: `agy usage --json`, Google's own read-only
/// command. Heron never sees the Google sign-in and calls no Google address itself (Google does not
/// let other apps use that sign-in), and it never starts a sign-in.
public enum AntigravityCLI {
    public enum Answer: Equatable, Sendable {
        case usage(Data)
        case missing
        case signedOut
        /// It ran and gave no limits: an older version, no network, or no answer in time.
        case failed
    }

    public static let notInstalled = "The Antigravity CLI is not installed on this Mac."
    public static let noAnswer = "The Antigravity CLI did not give its limits"
    /// The CLI answers in about 3 s.
    static let timeout: TimeInterval = 30
    static let maxBytes = 1024 * 1024

    /// Where the CLI's installer and Homebrew put `agy` (an app's PATH has neither).
    static func find(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        [home.appendingPathComponent(".local/bin/agy"), URL(fileURLWithPath: "/opt/homebrew/bin/agy"), URL(fileURLWithPath: "/usr/local/bin/agy")]
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    public static var isInstalled: Bool { find() != nil }

    public static func usage() async -> Answer { await usage(cli: find()) }

    /// One run in a folder of its own, removed afterwards. Its output goes to files, not pipes: a
    /// long answer never blocks it, and a process it leaves behind never holds the read open.
    static func usage(cli: URL?, timeout: TimeInterval = timeout) async -> Answer {
        guard let cli else { return .missing }
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("heron-agy-\(UUID().uuidString)")
        guard (try? files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil else { return .failed }
        defer { try? files.removeItem(at: folder) }
        let out = folder.appendingPathComponent("out"), err = folder.appendingPathComponent("err")
        guard files.createFile(atPath: out.path, contents: nil), files.createFile(atPath: err.path, contents: nil),
            let outHandle = try? FileHandle(forWritingTo: out), let errHandle = try? FileHandle(forWritingTo: err)
        else { return .failed }
        defer { try? outHandle.close(); try? errHandle.close() }
        let process = Process()
        process.executableURL = cli
        process.arguments = ["usage", "--json"]
        process.currentDirectoryURL = folder
        process.environment = ProcessInfo.processInfo.environment.merging(["AGY_CLI_DISABLE_AUTO_UPDATE": "true"]) { $1 }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outHandle
        process.standardError = errHandle
        guard let status = await Run(process).status(timeout: timeout) else { return .failed }
        let tail = { (url: URL) in String(decoding: ((try? Data(contentsOf: url)) ?? Data()).prefix(4096), as: UTF8.self) }
        guard status == 0 else { return isSignedOut(tail(err)) ? .signedOut : .failed }
        let size = (try? out.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= maxBytes, let data = try? Data(contentsOf: out) else { return .failed }
        return .usage(data)
    }

    /// "Error: Please sign in to view account usage. …" (agy 1.6.1).
    static func isSignedOut(_ message: String) -> Bool { message.lowercased().contains("sign in") }

    /// One process, ended when it takes too long or its task is cancelled.
    /// `@unchecked Sendable`: `Process` is started once, here; ending it is safe from any thread.
    private final class Run: @unchecked Sendable {
        private let process: Process
        init(_ process: Process) { self.process = process }

        /// The exit status; nil when it did not start, or was ended.
        func status(timeout: TimeInterval) async -> Int32? {
            await withTaskCancellationHandler {
                await withCheckedContinuation { (c: CheckedContinuation<Int32?, Never>) in
                    process.terminationHandler = { c.resume(returning: $0.terminationReason == .exit ? $0.terminationStatus : nil) }
                    do { try process.run() } catch {
                        process.terminationHandler = nil
                        c.resume(returning: nil)
                        return
                    }
                    if Task.isCancelled { end() }
                    DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { self.end() }
                }
            } onCancel: {
                end()
            }
        }

        /// Asks it to stop, and stops it 2 s later when it has not.
        private func end() {
            guard process.isRunning else { return }
            process.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [process] in
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }
    }
}
