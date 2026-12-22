//! Requests a broken server (or a broken caller) could cause. Each one is answered, quickly.

use std::time::{Duration, Instant};

use serde_json::{Value, json};

const NOW: f64 = 1_800_000_000.0;

fn ask(request: &str) -> Value {
    let start = Instant::now();
    let answer = heron_core::call(request);
    let took = start.elapsed();
    let shown: String = request.chars().take(200).collect();
    assert!(took < Duration::from_secs(1), "{took:?} for {shown}");
    serde_json::from_str(&answer).unwrap()
}

fn ok(op: &str, input: &Value) -> Value {
    let answer = ask(&json!({ "op": op, "input": input }).to_string());
    assert!(answer.get("ok").is_some(), "{op}: {answer}");
    answer["ok"].clone()
}

fn error(request: &str) -> String {
    let answer = ask(request);
    let shown: String = request.chars().take(200).collect();
    assert!(answer.get("ok").is_none(), "{shown} is answered: {answer}");
    answer["error"].as_str().unwrap().to_owned()
}

fn plan(metrics: &Value, grants: &Value) -> Value {
    json!({
        "account": { "id": "a", "provider": "claude", "label": "P" },
        "reading": { "metrics": metrics, "grants": grants },
        "soon": 604_800, "now": NOW, "zone": "UTC", "clock": "24h", "dates": "monthDay"
    })
}

fn weekly(resets_at: f64, period: f64) -> Value {
    json!({ "key": "weekly", "title": "Weekly", "value": {
        "type": "limit", "used": 50, "limit": 100, "unit": "percent",
        "resetsAt": resets_at, "period": period } })
}

#[test]
fn a_bad_request_is_an_error() {
    for bad in ["", "null", "[]", "{", "{}", r#"{"op":3,"input":{}}"#, "\0"] {
        assert!(error(bad).starts_with("bad request"), "{bad}");
    }
    assert!(error(r#"{"op":"ai.pace"}"#).contains("missing field `input`"));
    assert_eq!(error(r#"{"op":"nope","input":{}}"#), "unknown op `nope`");
    let missing = error(r#"{"op":"claude.grants","input":{"body":{}}}"#);
    assert_eq!(missing, "claude.grants: missing field `now`");
    let nested = format!(
        r#"{{"op":"parse.date","input":{{"value":{}"#,
        "[".repeat(1_000_000)
    );
    assert!(error(&nested).contains("recursion limit"));
}

#[test]
fn an_unknown_zone_is_an_error() {
    for zone in ["Mars/Olympus", "", "../../etc/passwd", "EST5EDT4,M3"] {
        let input = json!({ "from": 0, "to": 60, "zone": zone });
        let request = json!({ "op": "ai.duration", "input": input }).to_string();
        assert!(error(&request).contains("unknown time zone"), "{zone}");
    }
}

/// Every op with every kind of wrong value in every field: an answer or an error, never a panic.
#[test]
fn values_of_every_type_never_panic() {
    let junk = [
        json!(null),
        json!(true),
        json!(-1),
        json!(0),
        json!(1e300),
        json!(-1e300),
        json!(1e-300),
        json!(i64::MIN),
        json!(u64::MAX),
        json!("nan"),
        json!("x"),
        json!([]),
        json!([1]),
        json!({}),
    ];
    let fixtures = concat!(env!("CARGO_MANIFEST_DIR"), "/../fixtures");
    for file in std::fs::read_dir(fixtures).unwrap() {
        let text = std::fs::read_to_string(file.unwrap().path()).unwrap();
        let cases: Vec<Value> = serde_json::from_str(&text).unwrap();
        for case in cases.iter().take(60) {
            let input = case.get("input").unwrap_or(&case["steps"][0]["input"]);
            let mut places = Vec::new();
            pointers(input, String::new(), &mut places);
            for place in &places {
                for value in &junk {
                    let mut input = input.clone();
                    *input.pointer_mut(place).unwrap() = value.clone();
                    ask(&json!({ "op": case["op"], "input": input }).to_string());
                }
            }
        }
    }
}

/// Every value inside `v`, but only the first two of a list.
fn pointers(v: &Value, path: String, out: &mut Vec<String>) {
    match v {
        Value::Object(o) => {
            for (k, v) in o {
                pointers(v, format!("{path}/{k}"), out);
            }
        }
        Value::Array(a) => {
            for (i, v) in a.iter().take(2).enumerate() {
                pointers(v, format!("{path}/{i}"), out);
            }
        }
        _ => {}
    }
    if !path.is_empty() {
        out.push(path);
    }
}

#[test]
fn a_thousand_grants_of_a_thousand_resets() {
    let raw: Vec<Value> = (0..1000)
        .map(|i| json!({ "id": format!("g{i}"), "resets_left": 1000, "usable_now": true, "ends_at": NOW + 3e6 + f64::from(i) }))
        .collect();
    let body = json!({ "cedar_ember": { "eligible": true, "grants": raw } });
    let read = ok("claude.grants", &json!({ "body": body, "now": NOW }));
    assert_eq!(read["metric"]["value"]["count"], 1000);
    assert_eq!(read["grants"].as_array().unwrap().len(), 1000);
    // The same grants in the plan: a million resets, a thousand dates.
    let p = ok("ai.resetPlan", &plan(&json!([]), &read["grants"]));
    assert_eq!(p["count"], 1_000_000);
    assert_eq!(p["beyond"].as_array().unwrap().len(), 1000);
}

/// Each limit has its own name: the search for a name already used must not read the whole list.
#[test]
fn eighty_thousand_limits() {
    let limit = |i| json!({ "kind": "weekly_scoped", "percent": 1, "scope": { "model": { "display_name": format!("Model {i}") } } });
    let limits: Vec<Value> = (0..80_000).map(limit).collect();
    let rows = ok("claude.usage", &json!({ "body": { "limits": limits } }));
    assert_eq!(rows.as_array().unwrap().len(), 80_000);
}

#[test]
fn a_count_no_reply_can_give_is_an_error_not_a_full_memory() {
    let grant = json!({ "id": "g", "usableNow": true, "detail": "", "count": i64::MAX });
    let input = plan(&json!([]), &json!([grant, grant]));
    let request = json!({ "op": "ai.resetPlan", "input": input }).to_string();
    assert!(error(&request).contains("more resets than"));
}

#[test]
fn a_window_of_no_length_never_loops() {
    let grants = json!([{ "id": "g", "usableNow": true, "detail": "", "kind": "weekly" }]);
    for period in [1e-10, 1e-300, 59.9, 60.0, 1e300] {
        for resets_at in [NOW - 10.0, NOW + 1.0, 0.0, -1e15, 1e15, 1e300, -1e300] {
            ok(
                "ai.resetPlan",
                &plan(&json!([weekly(resets_at, period)]), &grants),
            );
        }
    }
}

/// Twenty thousand entries of 1e15 tokens on one day: the sum stops at the largest whole number.
#[test]
fn token_sums_stop_at_the_end() {
    let day = json!({ "date": "2026-11-20", "totals": { "turns": 1, "text_total_tokens": 1e15 } });
    let body = json!({ "data": vec![day; 20_000] });
    let days = ok("codex.dailyTokens", &json!({ "body": body }));
    assert_eq!(days["2026-11-20"], i64::MAX);
}
