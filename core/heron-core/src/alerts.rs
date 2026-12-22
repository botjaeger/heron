//! AI usage notifications (`AIAlertEngine`): each limit notifies once on the way INTO a state,
//! never while it stays there. The caller keeps the state and gives it back with the next reading.

use std::collections::{BTreeMap, HashMap, HashSet};

use serde::{Deserialize, Serialize};

use crate::models::{Metric, Provider};
use crate::pace::{Line, Severity, Status, Thresholds};
use crate::time::{Zone, text};

#[derive(Clone, Copy, Deserialize, Serialize, PartialEq, Eq, Hash)]
#[serde(rename_all = "camelCase")]
pub enum AlertKind {
    Warning,
    Critical,
    BurningFast,
    UseItOrLoseIt,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Fired {
    kind: AlertKind,
    /// "accountID/metricKey".
    #[serde(rename = "lineID")]
    line_id: String,
    title: String,
    body: String,
    /// The same text without the account's label (often an email): the one to keep on disk.
    kept_title: String,
    kept_body: String,
}

/// What one limit was at its last reading.
#[derive(Clone, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Memory {
    resets_at: Option<f64>,
    severity: Severity,
    /// Burning fast notifies again only once the pace has eased back to ahead.
    burning_armed: bool,
    use_it_sent: bool,
}

pub type State = BTreeMap<String, Memory>;

/// A reset date this much later than the last one is a new window, not drift between reads.
const WINDOW_STEP: f64 = 15.0 * 60.0;

pub struct Settings {
    pub thresholds: Thresholds,
    pub enabled: HashSet<AlertKind>,
    pub hide_labels: bool,
}

/// Feeds one refresh's limits; returns the notifications to send now. A limit seen for the first
/// time only primes (no burst at launch or when an account is added). Every state is tracked
/// whether or not its notification is on, so turning one on never fires at once.
pub fn evaluate(
    state: &mut State,
    lines: &[Line],
    settings: &Settings,
    now: f64,
    zone: &Zone,
) -> Vec<Fired> {
    let mut fired = Vec::new();
    let mut accounts: HashMap<Provider, HashSet<&str>> = HashMap::new();
    for l in lines {
        let ids = accounts.entry(l.account.provider).or_default();
        ids.insert(&l.account.id);
    }
    for line in lines {
        let metric = &line.metric;
        if metric.percent_left().is_none() {
            continue;
        }
        let id = line.id();
        let resets_at = metric.resets_at();
        let severity = metric.severity(&settings.thresholds);
        let burning = metric.burning_fast(now).is_some();
        let ahead = metric.pace(now).is_some_and(|p| p.status == Status::Ahead);
        let use_it = metric.is_use_it_or_lose_it(now);
        let Some(m) = state.get_mut(&id) else {
            let first = Memory {
                resets_at,
                severity,
                burning_armed: !burning,
                use_it_sent: use_it,
            };
            state.insert(id, first);
            continue;
        };
        if let (Some(new), Some(old)) = (resets_at, m.resets_at)
            && new > old + WINDOW_STEP
        {
            // A new window: everything re-arms.
            *m = Memory {
                resets_at,
                severity: Severity::Normal,
                burning_armed: true,
                use_it_sent: false,
            };
        } else if m.resets_at.is_none() {
            m.resets_at = resets_at;
        }
        let mut kinds = Vec::new();
        match severity {
            Severity::Critical if m.severity != Severity::Critical => {
                kinds.push(AlertKind::Critical);
            }
            Severity::Warning if m.severity == Severity::Normal => kinds.push(AlertKind::Warning),
            _ => {}
        }
        m.severity = severity;
        if burning && m.burning_armed {
            kinds.push(AlertKind::BurningFast);
            m.burning_armed = false;
        } else if ahead {
            m.burning_armed = true;
        }
        if use_it && !m.use_it_sent {
            kinds.push(AlertKind::UseItOrLoseIt);
            m.use_it_sent = true;
        }
        let provider = line.account.provider;
        let several = accounts.get(&provider).is_some_and(|ids| ids.len() > 1);
        let kept_name = format!("{} {}", provider.name(), metric.title);
        let name = if several && !settings.hide_labels {
            let label = &line.account.label;
            format!("{} {label} {}", provider.name(), metric.title)
        } else {
            kept_name.clone()
        };
        for kind in kinds {
            if !settings.enabled.contains(&kind) {
                continue;
            }
            let t = &settings.thresholds;
            let (title, body) = words(kind, &name, metric, t, now, zone);
            let (kept_title, kept_body) = words(kind, &kept_name, metric, t, now, zone);
            fired.push(Fired {
                kind,
                line_id: id.clone(),
                title,
                body,
                kept_title,
                kept_body,
            });
        }
    }
    // Forget limits that are gone (removed account, metric no longer reported).
    let live: HashSet<String> = lines.iter().map(Line::id).collect();
    state.retain(|id, _| live.contains(id));
    fired
}

/// Title and text: "ChatGPT 5 hours: 8% left, out in 1h 8m" over "Below your critical level (10%
/// left). Resets in 3h 25m."
fn words(
    kind: AlertKind,
    name: &str,
    metric: &Metric,
    t: &Thresholds,
    now: f64,
    zone: &Zone,
) -> (String, String) {
    let left = format!("{}% left", metric.percent_left().unwrap_or(0));
    let resets_in = metric.resets_at().and_then(|at| text(now, at, zone));
    // "out in …" only when it runs out before the reset at this pace.
    let runs = metric.runs_out_in(now);
    let out = runs
        .and_then(|seconds| text(now, now + seconds, zone))
        .map_or(String::new(), |t| format!(", out in {t}"));
    let and_resets = |s: String| match &resets_in {
        Some(t) => format!("{s} Resets in {t}."),
        None => s,
    };
    match kind {
        AlertKind::Critical => (
            format!("{name}: {left}{out}"),
            and_resets(format!("Below your critical level ({}% left).", t.critical)),
        ),
        AlertKind::Warning => (
            format!("{name}: {left}{out}"),
            and_resets(format!("Below your warning level ({}% left).", t.warning)),
        ),
        AlertKind::BurningFast => (
            format!("{name}: burning fast{out}"),
            and_resets(format!(
                "{left}; at this pace it runs out before it resets."
            )),
        ),
        AlertKind::UseItOrLoseIt => {
            let soon = resets_in.map_or(String::new(), |t| format!(", resets in {t}"));
            (
                format!("{name}: {left}{soon}"),
                "Use it or lose it: what is left is gone at the reset.".into(),
            )
        }
    }
}
