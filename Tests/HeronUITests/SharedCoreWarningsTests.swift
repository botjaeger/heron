import Foundation
import Testing

@testable import HeronCore
@testable import HeronUI

/// core/fixtures/warnings.json, which the Rust core and its C# test run too: `Warnings` is the
/// source of truth. `HERON_WRITE_FIXTURES=1 swift test --filter SharedCoreWarningsTests` writes each
/// case's `expected` from it. The other fixtures have their test in HeronCoreTests.
@Suite struct SharedCoreWarningsTests {
    typealias JSON = [String: Any]
    let environment = ProcessInfo.processInfo.environment
    var file: URL {
        URL(fileURLWithPath: environment["HERON_FIXTURES"] ?? "\(#filePath)/../../../core/fixtures").standardizedFileURL.appendingPathComponent("warnings.json")
    }

    static let ops: [String: (JSON) throws -> Any] = [
        "warnings.thresholds": { _ in
            [
                "hotCelsius": Warnings.hotCelsius, "nearlyFullBytes": Warnings.nearlyFullBytes, "nearlyFullUsed": Warnings.nearlyFullUsed,
                "busyLoad": Warnings.busyLoad, "fansNearMax": Warnings.fansNearMax, "fansIdleBelow": Warnings.fansIdleBelow, "lowBattery": Warnings.lowBattery,
                "resetSoon": Warnings.resetSoon, "barScaleCelsius": Warnings.barScaleCelsius,
            ] as JSON
        },
        "warnings.isHot": { Warnings.isHot(try number($0, "celsius")) },
        "warnings.isNearlyFull": {
            Warnings.isNearlyFull(
                VolumeReading(name: "", path: "/", total: try get($0, "total"), available: try get($0, "available"), isInternal: true, format: ""))
        },
        "warnings.nearlyFullFraction": { Warnings.nearlyFullFraction(total: try get($0, "total")) },
        "warnings.isBusy": { Warnings.isBusy(lowestLastMinute: ($0["lowestLastMinute"] as? NSNumber)?.doubleValue) },
        "warnings.fansAtMax": { Warnings.fansAtMax(try fans($0)) },
        "warnings.fansIdle": { Warnings.fansIdle(try fans($0)) },
        "warnings.isLow": {
            Warnings.isLow(BatteryReading(present: try get($0, "present"), percent: try number($0, "percent"), isCharging: false, onAC: try get($0, "onAC")))
        },
        "warnings.isResetExpiringSoon": {
            let date = ($0["date"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            return Warnings.isResetExpiringSoon(date, now: Date(timeIntervalSince1970: try number($0, "now")))
        },
    ]

    static func get<T>(_ input: JSON, _ key: String) throws -> T { try #require(input[key] as? T, "no \(key)") }
    static func number(_ input: JSON, _ key: String) throws -> Double { try (get(input, key) as NSNumber).doubleValue }
    static func fans(_ input: JSON) throws -> [Fan] {
        try (get(input, "fans") as [JSON]).enumerated().map { i, f in
            Fan(id: i, name: "", rpm: try number(f, "rpm"), minRPM: 0, maxRPM: try number(f, "maxRPM"))
        }
    }

    /// One text for equal values: these are flags and constants, so nothing is rounded.
    func line(_ v: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: v, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]), as: UTF8.self)
    }

    @Test func everyCaseGivesWhatHeronGives() throws {
        let read = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [JSON]
        let cases = try #require(read)
        #expect(Set(cases.compactMap { $0["op"] as? String }) == Set(Self.ops.keys), "every op has a case, and every case an op")
        var written: [String] = []
        for c in cases {
            let name: String = try Self.get(c, "name"), op: String = try Self.get(c, "op"), input: JSON = try Self.get(c, "input")
            let run = try #require(Self.ops[op], "\(name): no op \(op)")
            let result = try line(run(input))
            written.append("  {\n    \"name\": \(try line(name)),\n    \"op\": \(try line(op)),\n    \"input\": \(try line(input)),\n    \"expected\": \(result)\n  }")
            if environment["HERON_WRITE_FIXTURES"] == nil { #expect(try line(c["expected"] ?? "missing") == result, "\(name)") }
        }
        if environment["HERON_WRITE_FIXTURES"] == "1" {
            try "[\n\(written.joined(separator: ",\n"))\n]\n".write(to: file, atomically: true, encoding: .utf8)
        }
    }
}
