//! The one entry point: a request names an op and gives its input, the answer is its result.

use serde::de::DeserializeOwned;
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::alerts::{self, AlertKind, Settings, State};
use crate::format::{self, TemperatureUnit};
use crate::json::Object;
use crate::models::{Account, Reading, ResetKind};
use crate::pace::{self, Line, Options, Pace, Thresholds};
use crate::parse;
use crate::providers::{antigravity, claude, codex, opencode};
use crate::reset_plan;
use crate::time::{self, Style, Zone};
use crate::warnings;

/// Answers `{"op": "...", "input": {...}}` with `{"ok": <result>}` or `{"error": "<text>"}`.
pub fn call(request: &str) -> String {
    match answer(request) {
        Ok(result) => format!("{{\"ok\":{result}}}"),
        Err(error) => serde_json::json!({ "error": error }).to_string(),
    }
}

/// Every op's name.
pub fn names() -> impl Iterator<Item = &'static str> {
    OPS.iter().map(|(name, _)| *name)
}

fn answer(request: &str) -> Result<String, String> {
    #[derive(Deserialize)]
    struct Request {
        op: String,
        input: Value,
    }
    let r: Request = serde_json::from_str(request).map_err(|e| format!("bad request: {e}"))?;
    let (_, op) = OPS
        .iter()
        .find(|(name, _)| *name == r.op)
        .ok_or_else(|| format!("unknown op `{}`", r.op))?;
    op(r.input).map_err(|e| format!("{}: {e}", r.op))
}

/// Reads the input, runs the logic and writes the result.
fn run<I: DeserializeOwned, O: Serialize>(
    input: Value,
    logic: impl FnOnce(I) -> O,
) -> Result<String, String> {
    try_run(input, |i| Ok(logic(i)))
}

fn try_run<I: DeserializeOwned, O: Serialize>(
    input: Value,
    logic: impl FnOnce(I) -> Result<O, String>,
) -> Result<String, String> {
    let input = serde_json::from_value(input).map_err(|e| e.to_string())?;
    serde_json::to_string(&logic(input)?).map_err(|e| e.to_string())
}

type Op = fn(Value) -> Result<String, String>;

const OPS: &[(&str, Op)] = &[
    ("claude.usage", |v| {
        run(v, |i: Usage| claude::usage(&i.body, i.plan.as_deref()))
    }),
    ("claude.plan", |v| {
        run(v, |i: Profile| claude::plan(&i.profile))
    }),
    ("claude.grants", |v| {
        run(v, |i: Timed| Resets::from(claude::grants(&i.body, i.now)))
    }),
    ("codex.usage", |v| {
        run(v, |i: Timed| codex::usage(&i.body, i.now))
    }),
    ("codex.plan", |v| {
        run(v, |i: Raw| codex::plan(i.raw.as_deref()))
    }),
    ("codex.resets", |v| {
        run(v, |i: Credits| {
            Resets::from(codex::resets(&i.usage, i.list.as_ref()))
        })
    }),
    ("codex.dailyTokens", |v| {
        run(v, |i: Body| codex::daily_tokens(&i.body))
    }),
    ("codex.tokenRows", |v| {
        run(v, |i: Days| codex::token_rows(&i.days, i.now))
    }),
    ("opencode.usage", |v| {
        run(v, |i: Timed| opencode::usage(&i.body, i.now))
    }),
    ("opencode.plan", |v| {
        run(v, |i: Body| opencode::plan(&i.body))
    }),
    ("opencode.noSubscription", |v| {
        run(v, |i: Status| {
            opencode::is_no_subscription(i.status, &i.body)
        })
    }),
    ("antigravity.usage", |v| {
        run(v, |i: Timed| antigravity::usage(&i.body, i.now))
    }),
    ("parse.retryAfter", |v| {
        run(v, |i: Header| parse::retry_after(i.value.as_deref(), i.now))
    }),
    ("parse.date", |v| {
        run(v, |i: Any| parse::date(i.value.as_ref()))
    }),
    ("parse.number", |v| {
        run(v, |i: Any| parse::number(i.value.as_ref()))
    }),
    ("ai.thresholds", |v| run(v, |i: Thresholds| i)),
    ("ai.pace", |v| {
        run(v, |i: PaceInput| {
            pace::evaluate(i.used, i.limit, i.resets_at, i.period, i.now).map(|pace| PaceAnswer {
                tooltip: pace.tooltip(),
                pace,
            })
        })
    }),
    ("ai.board", |v| {
        run(v, |i: BoardInput| {
            pace::board(&i.lines, &i.options, i.now, &i.zone)
        })
    }),
    ("ai.duration", |v| {
        run(v, |i: Span| time::text(i.from, i.to, &i.zone))
    }),
    ("ai.resetTime", |v| {
        run(v, |i: ResetTime| {
            time::reset(i.at?, i.absolute, i.now, &i.style)
        })
    }),
    ("ai.resetKinds", |v| {
        run(v, |_: Object| ResetKind::ALL.map(KindWords::from))
    }),
    ("ai.resetPlan", |v| {
        try_run(v, |i: PlanInput| i.plan().map(|(plan, _)| plan))
    }),
    ("ai.resetDay", |v| {
        try_run(v, |i: DayInput| {
            let (plan, zone) = i.plan.plan()?;
            Ok(plan.day(i.date, &zone))
        })
    }),
    ("ai.alerts", |v| {
        run(v, |i: AlertsInput| {
            let mut state = i.state.unwrap_or_default();
            let settings = Settings {
                thresholds: i.thresholds,
                enabled: i.enabled.into_iter().collect(),
                hide_labels: i.hide_labels,
            };
            let fired = alerts::evaluate(&mut state, &i.lines, &settings, i.now, &i.zone);
            AlertsAnswer { fired, state }
        })
    }),
    ("format.percent", |v| {
        run(v, |i: Fraction| format::percent(i.fraction))
    }),
    ("format.bytes", |v| {
        run(v, |i: Count| format::bytes(i.value))
    }),
    ("format.diskBytes", |v| {
        run(v, |i: Count| format::disk_bytes(i.value))
    }),
    ("format.rate", |v| {
        run(v, |i: Rate| format::rate(i.bytes_per_second, i.bits))
    }),
    ("format.temperature", |v| {
        run(v, |i: Temperature| format::temperature(i.celsius, i.unit))
    }),
    ("format.converted", |v| {
        run(v, |i: Converted| format::converted(i.celsius, i.to))
    }),
    ("format.celsius", |v| {
        run(v, |i: Typed| format::celsius(i.value, i.from))
    }),
    ("format.watts", |v| {
        run(v, |i: Number| format::watts(i.value))
    }),
    ("format.rpm", |v| run(v, |i: Number| format::rpm(i.value))),
    ("format.minutes", |v| {
        run(v, |i: Whole| format::minutes(i.value))
    }),
    ("format.uptime", |v| {
        run(v, |i: Uptime| format::uptime(i.since, i.now))
    }),
    ("format.gigahertz", |v| {
        run(v, |i: Clock| format::gigahertz(i.mhz))
    }),
    ("warnings.thresholds", |v| {
        run(v, |_: Object| warnings::THRESHOLDS)
    }),
    ("warnings.isHot", |v| {
        run(v, |i: Celsius| warnings::is_hot(i.celsius))
    }),
    ("warnings.isNearlyFull", |v| {
        run(v, |i: Volume| {
            warnings::is_nearly_full(i.total, i.available)
        })
    }),
    ("warnings.nearlyFullFraction", |v| {
        run(v, |i: Total| warnings::nearly_full_fraction(i.total))
    }),
    ("warnings.isBusy", |v| {
        run(v, |i: Load| warnings::is_busy(i.lowest_last_minute))
    }),
    ("warnings.fansAtMax", |v| {
        run(v, |i: Fans| warnings::fans_at_max(&i.fans))
    }),
    ("warnings.fansIdle", |v| {
        run(v, |i: Fans| warnings::fans_idle(&i.fans))
    }),
    ("warnings.isLow", |v| {
        run(v, |i: Battery| {
            warnings::is_low(i.present, i.on_ac, i.percent)
        })
    }),
    ("warnings.isResetExpiringSoon", |v| {
        run(v, |i: Expiry| {
            warnings::is_reset_expiring_soon(i.date, i.now)
        })
    }),
];

/// Declares the inputs: plain structs with the Swift names.
macro_rules! inputs {
    ($($name:ident { $($(#[$attr:meta])* $field:ident: $type:ty),* $(,)? })*) => {
        $(
            #[derive(Deserialize)]
            #[serde(rename_all = "camelCase")]
            struct $name { $($(#[$attr])* $field: $type),* }
        )*
    };
}

inputs! {
    Usage { body: Object, plan: Option<String> }
    Profile { profile: Object }
    Body { body: Object }
    Timed { body: Object, now: f64 }
    Raw { raw: Option<String> }
    Credits { usage: Object, list: Option<Object> }
    Days { days: std::collections::BTreeMap<String, i64>, now: f64 }
    Status { status: i64, body: Object }
    Header { value: Option<String>, now: f64 }
    Any { value: Option<Value> }
    PaceInput { used: f64, limit: f64, resets_at: Option<f64>, period: Option<f64>, now: f64 }
    BoardInput {
        lines: Vec<Line>,
        #[serde(default)] options: Options,
        now: f64,
        zone: Zone,
    }
    Span { from: f64, to: f64, zone: Zone }
    ResetTime { at: Option<f64>, absolute: bool, now: f64, #[serde(flatten)] style: Style }
    PlanInput {
        account: Account,
        reading: Option<Reading>,
        soon: f64,
        now: f64,
        #[serde(flatten)] style: Style,
    }
    DayInput { date: f64, #[serde(flatten)] plan: PlanInput }
    AlertsInput {
        lines: Vec<Line>,
        #[serde(default)] thresholds: Thresholds,
        enabled: Vec<AlertKind>,
        #[serde(default)] hide_labels: bool,
        now: f64,
        zone: Zone,
        state: Option<State>,
    }
    Fraction { fraction: f64 }
    Count { value: u64 }
    Rate { bytes_per_second: f64, #[serde(default)] bits: bool }
    Temperature { celsius: f64, #[serde(default)] unit: TemperatureUnit }
    Converted { celsius: f64, to: TemperatureUnit }
    Typed { value: f64, from: TemperatureUnit }
    Number { value: f64 }
    Whole { value: i64 }
    Uptime { since: f64, now: f64 }
    Clock { mhz: f64 }
    Celsius { celsius: f64 }
    Volume { total: u64, available: u64 }
    Total { total: u64 }
    Load { lowest_last_minute: Option<f64> }
    Fans { fans: Vec<warnings::Fan> }
    Battery { present: bool, #[serde(rename = "onAC")] on_ac: bool, percent: f64 }
    Expiry { date: Option<f64>, now: f64 }
}

impl PlanInput {
    fn plan(self) -> Result<(reset_plan::Plan, Zone), String> {
        let plan = reset_plan::make(
            &self.account,
            self.reading,
            self.soon,
            self.now,
            &self.style,
        )?;
        Ok((plan, self.style.zone))
    }
}

#[derive(Serialize)]
struct Resets {
    metric: Option<crate::models::Metric>,
    grants: Vec<crate::models::Grant>,
}

impl From<(Option<crate::models::Metric>, Vec<crate::models::Grant>)> for Resets {
    fn from((metric, grants): (Option<crate::models::Metric>, Vec<crate::models::Grant>)) -> Self {
        Self { metric, grants }
    }
}

#[derive(Serialize)]
struct PaceAnswer {
    #[serde(flatten)]
    pace: Pace,
    tooltip: String,
}

#[derive(Serialize)]
struct AlertsAnswer {
    fired: Vec<alerts::Fired>,
    state: State,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct KindWords {
    kind: ResetKind,
    title: &'static str,
    free_title: String,
    free_name: &'static str,
    summary: &'static str,
    refills: Vec<String>,
}

impl From<ResetKind> for KindWords {
    fn from(kind: ResetKind) -> Self {
        Self {
            kind,
            title: kind.title(),
            free_title: kind.free_title(),
            free_name: kind.free_name(),
            summary: kind.summary(),
            refills: kind.refills(),
        }
    }
}
