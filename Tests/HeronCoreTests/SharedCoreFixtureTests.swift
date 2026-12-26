import Foundation
import Testing

@testable import HeronCore

/// The cases in core/fixtures, which the Rust core and its C# test run too. Heron's own code is the
/// source of truth: `HERON_WRITE_FIXTURES=1 swift test --filter SharedCoreFixtureTests` writes each
/// case's `expected` from it (the inputs are written by hand). `Warnings` has its own file and test
/// in HeronUITests.
@Suite struct SharedCoreFixtureTests {
    static let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HERON_FIXTURES"] ?? "\(#filePath)/../../../core/fixtures").standardizedFileURL
    static let writes = ProcessInfo.processInfo.environment["HERON_WRITE_FIXTURES"] == "1"

    static func files() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" && $0.lastPathComponent != "warnings.json" }
            .sorted { $0.path < $1.path }
    }

    @Test func everyCaseGivesWhatHeronGives() throws {
        for file in try Self.files() {
            var cases = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [JSON], "\(file.lastPathComponent) is not a list of cases")
            for i in cases.indices {
                let name = "\(file.lastPathComponent): \(cases[i]["name"] ?? "a case without a name")"
                let op = try #require(cases[i]["op"] as? String, "\(name)")
                let run = try #require(SharedCoreOps.all[op], "\(name): no op \(op)")
                let steps = cases[i]["steps"] as? [JSON]
                var results: [Any] = []
                let session = SharedCoreOps.Session()
                for step in steps ?? [cases[i]] {
                    results.append(try run(Input(#require(step["input"] as? JSON, "\(name)")), session))
                }
                if Self.writes {
                    if var steps {
                        for (j, result) in results.enumerated() { steps[j]["expected"] = result }
                        cases[i]["steps"] = steps
                    } else {
                        cases[i]["expected"] = results[0]
                    }
                    continue
                }
                for (j, step) in (steps ?? [cases[i]]).enumerated() {
                    let place = difference(results[j], step["expected"], at: steps == nil ? "expected" : "step \(j + 1)")
                    #expect(place == nil, "\(name) differs: \(place ?? "")")
                }
            }
            if Self.writes { try write(cases, to: file) }
        }
    }

    /// Every op is one the fixtures use, and the other way round, so the Rust core (whose test asks
    /// the same) cannot have one Heron does not check.
    @Test func everyOpHasACase() throws {
        var used: Set<String> = []
        for file in try Self.files() {
            let cases = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [JSON] ?? []
            used.formUnion(cases.compactMap { $0["op"] as? String })
        }
        #expect(Set(SharedCoreOps.all.keys).symmetricDifference(used).isEmpty)
    }

    /// One line per field, so a changed case is a short diff.
    func write(_ cases: [JSON], to file: URL) throws {
        func line(_ v: Any) throws -> String {
            String(decoding: try JSONSerialization.data(withJSONObject: v, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]), as: UTF8.self)
        }
        func fields(_ o: JSON, _ keys: [String], _ indent: String) throws -> String {
            try keys.filter { o[$0] != nil }.map { "\(indent)\(try line($0)): \(try line(o[$0] ?? NSNull()))" }.joined(separator: ",\n")
        }
        let text = try cases.map { c in
            var body = try fields(c, ["name", "op", "input", "expected"], "    ")
            if let steps = c["steps"] as? [JSON] {
                body += ",\n    \"steps\": [\n" + (try steps.map { "      {\n\(try fields($0, ["input", "expected"], "        "))\n      }" }.joined(separator: ",\n")) + "\n    ]"
            }
            return "  {\n\(body)\n  }"
        }.joined(separator: ",\n")
        try "[\n\(text)\n]\n".write(to: file, atomically: true, encoding: .utf8)
    }
}

typealias JSON = [String: Any]

/// Where two JSON values differ, or nil. Text is compared exactly. Numbers may differ by a millionth
/// of their size; from 1e8 on they are dates, and may differ by a millisecond.
private func difference(_ got: Any, _ want: Any?, at path: String) -> String? {
    let differs = "\(path) is \(want ?? "missing"), Heron gives \(got)"
    switch (got, want) {
    case (is NSNull, is NSNull): return nil
    case (let a as String, let b as String): return Array(a.utf8) == Array(b.utf8) ? nil : differs
    case (let a as [Any], let b as [Any]):
        guard a.count == b.count else { return "\(path) has \(b.count) entries, Heron gives \(a.count)" }
        return zip(a, b).enumerated().lazy.compactMap { difference($1.0, $1.1, at: "\(path)[\($0)]") }.first
    case (let a as JSON, let b as JSON):
        guard Set(a.keys) == Set(b.keys) else { return "\(path) has \(b.keys.sorted()), Heron gives \(a.keys.sorted())" }
        return a.keys.sorted().lazy.compactMap { difference(a[$0] ?? NSNull(), b[$0], at: "\(path).\($0)") }.first
    case (let a as NSNumber, let b as NSNumber):
        let boolean = CFBooleanGetTypeID()
        guard (CFGetTypeID(a) == boolean) == (CFGetTypeID(b) == boolean) else { return differs }
        if a == b { return nil }
        let size = max(abs(a.doubleValue), abs(b.doubleValue))
        return abs(a.doubleValue - b.doubleValue) <= (size >= 1e8 ? 0.001 : size * 1e-6) ? nil : differs
    default: return differs
    }
}

/// A case's input, read by name.
private struct Input {
    let json: JSON
    init(_ json: JSON) { self.json = json }

    func has(_ key: String) -> Bool { json[key].map { !($0 is NSNull) } ?? false }
    func get<T>(_ key: String, _ type: T.Type = T.self) throws -> T { try #require(json[key] as? T, "no \(key)") }
    func number(_ key: String) throws -> Double { try get(key, NSNumber.self).doubleValue }
    func optional(_ key: String) -> Double? { (json[key] as? NSNumber)?.doubleValue }
    func date(_ key: String = "now") throws -> Date { Date(timeIntervalSince1970: try number(key)) }
    func optionalDate(_ key: String) -> Date? { optional(key).map { Date(timeIntervalSince1970: $0) } }
    func flag(_ key: String, _ other: Bool = false) -> Bool { json[key] as? Bool ?? other }
    func list(_ key: String) throws -> [Input] { try get(key, [JSON].self).map(Input.init) }

    func calendar() throws -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = try #require(TimeZone(identifier: get("zone")))
        return c
    }
    /// The Mac languages that write times and days as `clock` and `dates` say.
    func locale() throws -> Locale {
        let ids = ["24h monthDay": "en_US@hours=h23", "12h monthDay": "en_US", "24h dayMonth": "en_GB", "12h dayMonth": "en_GB@hours=h12"]
        return Locale(identifier: try #require(ids["\(try get("clock", String.self)) \(try get("dates", String.self))"]))
    }
    func thresholds() throws -> AIThresholds {
        guard has("thresholds") else { return .standard }
        let t = Input(try get("thresholds"))
        return AIThresholds(warning: try t.get("warning"), critical: try t.get("critical"))
    }

    func account() throws -> AIAccount {
        AIAccount(
            id: try get("id"), provider: try #require(AIProvider(rawValue: get("provider"))), label: try get("label"), signIn: .oauth,
            hidden: Set(json["hidden"] as? [String] ?? []), pinned: Set(json["pinned"] as? [String] ?? []), order: json["order"] as? [String] ?? [])
    }
    func metric() throws -> AIMetric {
        let v = Input(try get("value")), value: AIMetricValue
        switch try v.get("type", String.self) {
        case "limit":
            value = .limit(
                used: try v.number("used"), limit: try v.number("limit"), unit: try #require(AIUnit(rawValue: v.get("unit"))),
                resetsAt: v.optionalDate("resetsAt"), period: v.optional("period"))
        case "amount": value = .amount(try v.number("amount"), unit: try #require(AIUnit(rawValue: v.get("unit"))), label: try v.get("label"))
        case "resets": value = .resets(count: try v.get("count"), expiries: try v.get("expiries", [Double].self).map(Date.init(timeIntervalSince1970:)))
        default: value = .tokens(try v.get("tokens"))
        }
        return AIMetric(key: try get("key"), title: try get("title"), value: value)
    }
    func grant() throws -> AIResetGrant {
        AIResetGrant(
            id: try get("id"), expiresAt: optionalDate("expiresAt"), usableNow: try get("usableNow"), detail: try get("detail"),
            kind: (json["kind"] as? String).flatMap(AIResetKind.init) ?? .full, count: json["count"] as? Int ?? 1, refills: json["refills"] as? [String])
    }
    func lines() throws -> [AILimitLine] {
        try list("lines").map { AILimitLine(account: try Input($0.get("account")).account(), metric: try Input($0.get("metric")).metric()) }
    }
    func plan() throws -> AIResetPlan {
        var reading: AIReading?
        if has("reading") {
            let r = Input(try get("reading"))
            reading = AIReading(metrics: try r.list("metrics").map { try $0.metric() }, grants: try r.list("grants").map { try $0.grant() })
        }
        return AIResetPlan.make(
            account: try Input(get("account")).account(), reading: reading, soon: try number("soon"), now: try date(), calendar: try calendar(), locale: try locale())
    }
}

// MARK: - Results as JSON

private func orNull(_ v: Any?) -> Any { v ?? NSNull() }
private func json(_ d: Date?) -> Any { orNull(d?.timeIntervalSince1970) }
/// JSON has no infinity: a runway without an end is null.
private func json(seconds: Double?) -> Any { orNull(seconds.flatMap { $0.isFinite ? $0 : nil }) }

private func json(_ m: AIMetric) -> JSON {
    let value: JSON
    switch m.value {
    case .limit(let used, let limit, let unit, let resetsAt, let period):
        value = ["type": "limit", "used": used, "limit": limit, "unit": unit.rawValue, "resetsAt": json(resetsAt), "period": orNull(period)]
    case .amount(let amount, let unit, let label): value = ["type": "amount", "amount": amount, "unit": unit.rawValue, "label": label]
    case .resets(let count, let expiries): value = ["type": "resets", "count": count, "expiries": expiries.map(json)]
    case .tokens(let tokens): value = ["type": "tokens", "tokens": tokens]
    }
    return ["key": m.key, "title": m.title, "value": value]
}

private func json(_ g: AIResetGrant) -> JSON {
    [
        "id": g.id, "expiresAt": json(g.expiresAt), "usableNow": g.usableNow, "detail": g.detail, "kind": g.kind.rawValue, "count": g.count,
        "refills": g.refills,
    ]
}

private func json(_ r: (AIMetric?, [AIResetGrant])) -> JSON { ["metric": orNull(r.0.map(json)), "grants": r.1.map(json)] }

private func json(_ e: AIPriorityBoard.Entry, _ thresholds: AIThresholds, _ now: Date) -> JSON {
    var reason: JSON?
    switch e.reason {
    case .low(let severity, let remaining, let runway): reason = ["type": "low", "severity": "\(severity)", "remaining": remaining, "runway": orNull(runway)]
    case .burningFast(let runway): reason = ["type": "burningFast", "runway": runway]
    case .usedUp(let at): reason = ["type": "usedUp", "resetsAt": json(at)]
    case .useItOrLoseIt(let at): reason = ["type": "useItOrLoseIt", "resetsAt": json(at)]
    case nil: break
    }
    return [
        "id": e.id, "reason": orNull(reason), "note": orNull(e.note(now: now)), "percentLeft": orNull(e.line.percentLeft),
        "severity": "\(e.line.severity(thresholds))",
    ]
}

private func json(_ p: AIResetPlan) -> JSON {
    [
        "now": json(p.now), "expiries": p.expiries.map(json), "later": p.later.map(json), "count": p.count, "usableNow": p.usableNow,
        "firstExpiry": json(p.firstExpiry), "advice": orNull(p.advice.map { ["text": $0.text, "urgent": $0.urgent] as JSON }),
        "beyond": p.beyond.map { ["kind": $0.kind.rawValue, "count": $0.count, "date": json($0.date)] as JSON },
        "lanes": p.lanes.map { l -> JSON in
            [
                "key": l.key, "title": l.title, "left": l.left, "refills": l.refills.map(json), "period": orNull(l.period), "unused": orNull(l.unused),
                "out": orNull(l.out.map { ["lowerBound": json($0.lowerBound), "upperBound": json($0.upperBound)] }),
            ]
        },
        "kinds": p.kinds.map { k -> JSON in
            ["kind": k.kind.rawValue, "count": k.count, "expiries": k.expiries.map(json), "usable": orNull(k.usable.map(json)), "gains": k.gains.map(\.key)]
        },
    ]
}

private func json(_ d: AIResetPlan.Day) -> JSON {
    let items = d.items.map { item -> JSON in
        switch item {
        case .expires(let kind, let at): return ["type": "expires", "kind": kind.rawValue, "at": json(at)]
        case .refills(let title, let at): return ["type": "refills", "title": title, "at": json(at)]
        case .refillsEvery(let title, let period): return ["type": "refillsEvery", "title": title, "period": period]
        case .out(let title, let from, let until, let back): return ["type": "out", "title": title, "from": json(from), "until": json(until), "back": json(back)]
        }
    }
    return ["start": json(d.start), "end": json(d.end), "daysAway": d.daysAway, "items": items]
}

// MARK: - The ops

/// Heron's code behind each op of the shared core.
private enum SharedCoreOps {
    /// What one case keeps from step to step (the Rust core gives its state to the caller instead).
    final class Session { var alerts = AIAlertEngine() }
    typealias Op = (Input, Session) throws -> Any

    static var all: [String: Op] { providers.merging(limits) { a, _ in a }.merging(formats) { a, _ in a } }

    static var providers: [String: Op] {
        [
            "claude.usage": { i, _ in ClaudeAPI.map(usage: try i.get("body"), plan: i.json["plan"] as? String).map(json) },
            "claude.plan": { i, _ in orNull(ClaudeAPI.plan(profile: try i.get("profile"))) },
            "claude.grants": { i, _ in json(ClaudeAPI.grants(try i.get("body"), now: try i.date())) },
            "codex.usage": { i, _ in CodexAPI.map(usage: try i.get("body"), now: try i.date()).map(json) },
            "codex.plan": { i, _ in orNull(CodexAPI.plan(i.json["raw"] as? String)) },
            "codex.resets": { i, _ in json(CodexAPI.resets(usage: try i.get("usage"), list: i.json["list"] as? JSON)) },
            "codex.dailyTokens": { i, _ in orNull(CodexAPI.dailyTokens(try i.get("body"))) },
            "codex.tokenRows": { i, _ in CodexAPI.tokenRows(try i.get("days"), now: try i.date()).map(json) },
            "opencode.usage": { i, _ in orNull(OpenCodeAPI.map(usage: try i.get("body"), capturedAt: try i.date())?.map(json)) },
            "opencode.plan": { i, _ in orNull(OpenCodeAPI.plan(status: try i.get("body"))) },
            "opencode.noSubscription": { i, _ in OpenCodeAPI.isNoSubscription(status: try i.get("status"), body: try i.get("body")) },
            "antigravity.usage": { i, _ in orNull(AntigravityAPI.map(usage: try i.get("body"), now: try i.date())?.map(json)) },
            "parse.retryAfter": { i, _ in orNull(AIParse.retryAfter(i.json["value"] as? String, now: try i.date())) },
            "parse.date": { i, _ in json(AIParse.date(i.json["value"])) },
            "parse.number": { i, _ in orNull(AIParse.number(i.json["value"])) },
        ]
    }

    static var limits: [String: Op] {
        [
            "ai.thresholds": { i, _ in
                let t = AIThresholds(warning: try i.get("warning"), critical: try i.get("critical"))
                return ["warning": t.warning, "critical": t.critical]
            },
            "ai.pace": { i, _ in
                let r = AIPace.evaluate(
                    used: try i.number("used"), limit: try i.number("limit"), resetsAt: i.optionalDate("resetsAt"), period: i.optional("period"), now: try i.date())
                return orNull(
                    r.map {
                        [
                            "status": "\($0.status)", "share": $0.share, "projectedFraction": $0.projectedFraction, "runway": json(seconds: $0.runway),
                            "tooltip": AIPace.tooltip($0),
                        ] as JSON
                    })
            },
            "ai.board": { i, _ in
                let o = Input(i.json["options"] as? JSON ?? [:]), now = try i.date(), thresholds = try o.thresholds()
                let b = AIPriorityBoard(
                    lines: try i.lines(), options: .init(thresholds: thresholds, burningFast: o.flag("burningFast", true), useItOrLoseIt: o.flag("useItOrLoseIt", true)),
                    now: now)
                let section = { (entries: [AIPriorityBoard.Entry]) in entries.map { json($0, thresholds, now) } }
                return [
                    "pinned": section(b.pinned), "runningOut": section(b.runningOut), "useItOrLoseIt": section(b.useItOrLoseIt), "usedUp": section(b.usedUp),
                ] as JSON
            },
            "ai.duration": { i, _ in orNull(AIDuration.text(from: try i.date("from"), to: try i.date("to"), calendar: try i.calendar())) },
            "ai.resetTime": { i, _ in
                orNull(AIDuration.reset(i.optionalDate("at"), absolute: try i.get("absolute"), now: try i.date(), calendar: try i.calendar(), locale: try i.locale()))
            },
            "ai.resetKinds": { _, _ in
                AIResetKind.allCases.map {
                    ["kind": $0.rawValue, "title": $0.title, "freeTitle": $0.freeTitle, "freeName": $0.freeName, "summary": $0.summary, "refills": $0.refills] as JSON
                }
            },
            "ai.resetPlan": { i, _ in json(try i.plan()) },
            "ai.resetDay": { i, _ in json(try i.plan().day(at: try i.date("date"), calendar: try i.calendar())) },
            "ai.alerts": { i, session in
                let fired = session.alerts.evaluate(
                    try i.lines(), thresholds: try i.thresholds(), enabled: Set(try i.get("enabled", [String].self).compactMap(AIAlertKind.init)),
                    hideLabels: i.flag("hideLabels"), now: try i.date())
                let alerts = fired.map {
                    ["kind": $0.kind.rawValue, "lineID": $0.lineID, "title": $0.title, "body": $0.body, "keptTitle": $0.keptTitle, "keptBody": $0.keptBody]
                }
                return ["fired": alerts]
            },
        ]
    }

    static var formats: [String: Op] {
        func unit(_ i: Input, _ key: String) -> Format.TemperatureUnit { (i.json[key] as? String).flatMap(Format.TemperatureUnit.init) ?? .celsius }
        return [
            "format.percent": { i, _ in Format.percent(try i.number("fraction")) },
            "format.bytes": { i, _ in Format.bytes(try i.get("value")) },
            "format.diskBytes": { i, _ in Format.diskBytes(try i.get("value")) },
            "format.rate": { i, _ in Format.rate(try i.number("bytesPerSecond"), bits: i.flag("bits")) },
            "format.temperature": { i, _ in Format.temperature(try i.number("celsius"), unit: unit(i, "unit")) },
            "format.converted": { i, _ in Format.converted(try i.number("celsius"), to: unit(i, "to")) },
            "format.celsius": { i, _ in Format.celsius(try i.number("value"), from: unit(i, "from")) },
            "format.watts": { i, _ in Format.watts(try i.number("value")) },
            "format.rpm": { i, _ in Format.rpm(try i.number("value")) },
            "format.minutes": { i, _ in Format.minutes(try i.get("value")) },
            "format.uptime": { i, _ in Format.uptime(since: try i.date("since"), now: try i.date()) },
            "format.gigahertz": { i, _ in Format.gigahertz(try i.number("mhz")) },
        ]
    }
}
