import Foundation
import Testing

@testable import HeronCore

/// The Antigravity CLI as a source: what each of its endings means, and the account it becomes.
/// Stand-in scripts take the CLI's place, so no test asks the real one.
@MainActor @Suite(.serialized) struct AntigravityTests {
    static let report =
        #"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","window":"weekly","remaining_fraction":0.75,"reset_time":"2099-01-01T00:00:00Z"}]}]}}}"#

    /// Runs `body` (zsh) as the CLI.
    func answer(_ body: String, timeout: TimeInterval = 20) async throws -> AntigravityCLI.Answer {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("heron-test-agy-\(UUID().uuidString)")
        try Data("#!/bin/zsh -f\n\(body)\n".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        defer { try? FileManager.default.removeItem(at: file) }
        return await AntigravityCLI.usage(cli: file, timeout: timeout)
    }

    @Test func itAsksForTheUsageReportOnlyAndNeverUpdatesTheCLI() async throws {
        let a = try await answer(#"print -rn -- "$*|$AGY_CLI_DISABLE_AUTO_UPDATE|$(cat)|${PWD:t}""#)
        guard case .usage(let data) = a else { Issue.record("was \(a)"); return }
        let said = String(decoding: data, as: UTF8.self)
        #expect(said.hasPrefix("usage --json|true||heron-agy-"))
        // Its folder is gone again.
        let folder = String(said.split(separator: "|").last ?? "")
        #expect(!FileManager.default.fileExists(atPath: FileManager.default.temporaryDirectory.appendingPathComponent(folder).path))
    }

    @Test func eachEndingSaysWhatHappened() async throws {
        #expect(await AntigravityCLI.usage(cli: nil) == .missing)
        #expect(await AntigravityCLI.usage(cli: URL(fileURLWithPath: "/nonexistent/agy")) == .failed)
        #expect(try await answer("print -u2 'Error: Please sign in to view account usage. Launch the CLI without arguments to sign in.'; exit 1") == .signedOut)
        #expect(try await answer("print -u2 'unknown command \"usage\"'; exit 1") == .failed)
        // More than any report: not read.
        #expect(try await answer("head -c 1100000 /dev/zero") == .failed)
    }

    @Test func aCLIThatHangsIsEnded() async throws {
        let start = Date()
        #expect(try await answer("exec sleep 20", timeout: 0.5) == .failed)
        #expect(Date().timeIntervalSince(start) < 10)
    }

    @Test func aCancelledReadEndsTheCLI() async throws {
        let start = Date()
        let t = Task { try await answer("exec sleep 20") }
        try await Task.sleep(nanoseconds: 300_000_000)
        t.cancel()
        #expect(try await t.value == .failed)
        #expect(Date().timeIntervalSince(start) < 10)
    }

    func service(_ tag: String, _ answer: AntigravityCLI.Answer) -> AIUsageService {
        let s = AIUsageService(defaults: scratchDefaults("antigravity-\(tag)"), tokens: MemoryTokenStore())
        s.antigravityUsage = { answer }
        return s
    }

    @Test func addingItKeepsOneReadOnlyAccountWithItsLimits() async throws {
        let s = service("add", .usage(Data(Self.report.utf8)))
        let f = AISignInFlow(service: s, openURL: { _ in Issue.record("opened a browser") })
        for _ in 0..<2 {
            f.start(.antigravity)
            #expect(f.step == .checking(.antigravity))
            await wait { f.step == .done("Antigravity CLI") }
            #expect(f.step == .done("Antigravity CLI"))
        }
        let a = try #require(s.accounts.first)
        #expect(s.accounts.count == 1 && a.signIn == .borrowed && a.provider == .antigravity)
        await wait { s.readings[a.id] != nil }
        #expect(s.readings[a.id]?.problem == nil)
        #expect(s.readings[a.id]?.metrics.map(\.title) == ["Gemini weekly"])
    }

    @Test func aSignedOutOrMissingCLIAddsNothingAndSaysWhatToDo() async {
        for (tag, answer, words) in [("out", AntigravityCLI.Answer.signedOut, "agy login"), ("missing", .missing, "not installed"), ("failed", .failed, "agy usage")] {
            let s = service(tag, answer)
            let f = AISignInFlow(service: s, openURL: { _ in })
            f.borrow(.antigravity)
            await wait { f.step != .checking(.antigravity) }
            guard case .failed(let message) = f.step else { Issue.record("\(tag) was \(f.step)"); continue }
            #expect(message.contains(words), "\(tag)")
            #expect(s.accounts.isEmpty)
        }
    }

    /// The last limits stay beside each problem, and signing in again in Terminal clears it.
    @Test func aProblemKeepsTheLastLimitsUntilTheCLIAnswersAgain() async throws {
        let s = service("problem", .usage(Data(Self.report.utf8)))
        let a = AIAccount(id: "agy", provider: .antigravity, label: "Mine", signIn: .borrowed, extras: ["identity": "borrowed:antigravity"])
        s.setPreview(accounts: [a], readings: [:])
        await s.refresh(a, force: true)
        let cases: [(AntigravityCLI.Answer, AIProblem)] = [
            (.signedOut, .signInExpired), (.missing, .tool(AntigravityCLI.notInstalled)), (.failed, .tool(AntigravityCLI.noAnswer)), (.usage(Data("<html>".utf8)), .unreadable),
        ]
        for (answer, problem) in cases {
            s.antigravityUsage = { answer }
            await s.refresh(a, force: true)
            #expect(s.readings[a.id]?.problem == problem)
            #expect(s.readings[a.id]?.metrics.count == 1)
        }
        s.antigravityUsage = { .usage(Data(Self.report.utf8)) }
        let f = AISignInFlow(service: s, openURL: { _ in })
        f.renew(a)
        await wait { f.step == .renewed("Mine") }
        #expect(f.step == .renewed("Mine"))
        await wait { s.readings[a.id]?.problem == nil }
        #expect(s.readings[a.id]?.problem == nil && s.accounts.count == 1)
    }

    func wait(_ done: () -> Bool) async {
        for _ in 0..<300 where !done() { try? await Task.sleep(nanoseconds: 10_000_000) }
    }
}
