//! Runs core/fixtures, whose `expected` values the Swift app wrote.

use std::collections::BTreeSet;
use std::path::PathBuf;

use serde_json::{Value, json};

/// `HERON_FIXTURES` gives another folder.
fn cases() -> Vec<(String, Value)> {
    let folder = std::env::var("HERON_FIXTURES").map_or_else(
        |_| PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../fixtures"),
        PathBuf::from,
    );
    let mut all = Vec::new();
    for entry in std::fs::read_dir(folder).unwrap() {
        let path = entry.unwrap().path();
        if path.extension().is_none_or(|e| e != "json") {
            continue;
        }
        let file = path.file_name().unwrap().to_str().unwrap();
        let text = std::fs::read_to_string(&path).unwrap();
        let list: Vec<Value> = serde_json::from_str(&text).unwrap();
        all.extend(
            list.into_iter()
                .map(|c| (format!("{file}: {}", c["name"]), c)),
        );
    }
    assert!(!all.is_empty(), "no fixtures");
    all
}

/// Where two JSON values differ. Text is compared exactly. Numbers may differ by a millionth of
/// their size; from 1e8 on they are dates, and may differ by a millisecond.
fn difference(got: &Value, want: &Value, path: &str) -> Option<String> {
    let differs = || Some(format!("{path} is {want}, Rust gives {got}"));
    match (got, want) {
        (Value::Number(a), Value::Number(b)) => {
            let (a, b) = (a.as_f64().unwrap(), b.as_f64().unwrap());
            let size = a.abs().max(b.abs());
            let most = if size >= 1e8 { 0.001 } else { size * 1e-6 };
            if (a - b).abs() <= most {
                None
            } else {
                differs()
            }
        }
        (Value::Array(a), Value::Array(b)) if a.len() == b.len() => a
            .iter()
            .zip(b)
            .enumerate()
            .find_map(|(i, (a, b))| difference(a, b, &format!("{path}[{i}]"))),
        (Value::Object(a), Value::Object(b)) if a.keys().eq(b.keys()) => a
            .iter()
            .find_map(|(k, a)| difference(a, &b[k], &format!("{path}.{k}"))),
        _ if got == want => None,
        _ => differs(),
    }
}

fn ask(op: &Value, input: Value) -> Value {
    let request = json!({ "op": op, "input": input }).to_string();
    let answer: Value = serde_json::from_str(&heron_core::call(&request)).unwrap();
    // An error stays whole, so it shows as a difference.
    answer.get("ok").cloned().unwrap_or(answer)
}

#[test]
fn every_case_gives_what_heron_gives() {
    let mut failures = Vec::new();
    for (name, case) in cases() {
        let mut check = |got: &Value, want: &Value, place: &str| {
            if let Some(d) = difference(got, want, place) {
                failures.push(format!("{name}: {d}"));
            }
        };
        let Some(steps) = case["steps"].as_array() else {
            let got = ask(&case["op"], case["input"].clone());
            check(&got, &case["expected"], "expected");
            continue;
        };
        let mut state = Value::Null;
        for (i, step) in steps.iter().enumerate() {
            let mut input = step["input"].clone();
            input["state"] = state;
            let mut got = ask(&case["op"], input);
            state = got["state"].take();
            if let Some(o) = got.as_object_mut() {
                o.remove("state");
            }
            check(&got, &step["expected"], &format!("step {}", i + 1));
        }
    }
    assert!(failures.is_empty(), "\n{}", failures.join("\n"));
}

#[test]
fn every_op_has_a_case() {
    let used: BTreeSet<String> = cases()
        .iter()
        .map(|(_, c)| c["op"].as_str().unwrap().to_owned())
        .collect();
    let known: BTreeSet<String> = heron_core::names().map(String::from).collect();
    assert_eq!(known, used);
}
