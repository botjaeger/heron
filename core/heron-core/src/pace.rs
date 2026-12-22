//! Pace, severity and the urgency ranking for AI limits (`AIPriority`).

use serde::{Deserialize, Serialize};

use crate::models::{Account, Metric, MetricValue, Unit};
use crate::parse::int;
use crate::time::{DAY, Zone, text};

#[derive(Clone, Copy, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub enum Status {
    Ahead,
    OnTrack,
    Behind,
}

#[derive(Clone, Copy, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Pace {
    pub status: Status,
    /// Share of the window elapsed (0...1).
    pub share: f64,
    /// Projected used at reset as a share of the limit (1 = exactly the limit).
    pub projected_fraction: f64,
    /// Seconds until it runs out at this pace; infinite (null in JSON) when nothing is used.
    pub runway: f64,
}

/// Pace for a bounded limit with a window, or none (no window, too early, fresh session).
pub fn evaluate(
    used: f64,
    limit: f64,
    resets_at: Option<f64>,
    period: Option<f64>,
    now: f64,
) -> Option<Pace> {
    let (resets_at, period) = (resets_at?, period?);
    if limit <= 0.0 || period <= 0.0 {
        return None;
    }
    let elapsed = now - (resets_at - period);
    if elapsed < (period * 0.01).max(60.0) || now >= resets_at {
        return None;
    }
    let share = elapsed / period;
    let projected = used / share;
    let status = if used >= limit {
        Status::Behind
    } else if projected <= 0.9 * limit {
        Status::Ahead
    } else if projected <= limit {
        Status::OnTrack
    } else {
        Status::Behind
    };
    if status != Status::Ahead && used / limit < 0.05 {
        return None;
    }
    let fraction = projected / limit;
    let runway = if fraction > 0.0 {
        (1.0 - used / limit).max(0.0) * period / fraction
    } else {
        f64::INFINITY
    };
    Some(Pace {
        status,
        share,
        projected_fraction: fraction,
        runway,
    })
}

impl Pace {
    /// "~12% left at reset", "~96% used at reset", "~40% over limit at reset".
    pub fn tooltip(&self) -> String {
        let p = self.projected_fraction * 100.0;
        let whole = |v: f64| int(v.round()).unwrap_or(0);
        match self.status {
            Status::Ahead => format!("~{}% left at reset", whole(100.0 - p)),
            Status::OnTrack => format!("~{}% used at reset", whole(p)),
            Status::Behind => format!("~{}% over limit at reset", whole(p - 100.0)),
        }
    }
}

#[derive(Deserialize)]
struct RawThresholds {
    warning: i64,
    critical: i64,
}

/// Warning and critical thresholds, in % left.
#[derive(Clone, Copy, Deserialize, Serialize)]
#[serde(from = "RawThresholds")]
pub struct Thresholds {
    pub warning: i64,
    pub critical: i64,
}

impl From<RawThresholds> for Thresholds {
    fn from(t: RawThresholds) -> Self {
        let warning = t.warning.clamp(20, 70);
        let critical = t.critical.clamp(5, 25).min(warning - 5);
        Self { warning, critical }
    }
}

impl Default for Thresholds {
    fn default() -> Self {
        Self {
            warning: 30,
            critical: 10,
        }
    }
}

#[derive(Clone, Copy, Deserialize, Serialize, PartialEq)]
#[serde(rename_all = "lowercase")]
pub enum Severity {
    Normal,
    Warning,
    Critical,
}

/// The limit's numbers; every one is none for a metric that is not a limit.
impl Metric {
    pub fn resets_at(&self) -> Option<f64> {
        match self.value {
            MetricValue::Limit { resets_at, .. } => resets_at,
            _ => None,
        }
    }
    pub fn period(&self) -> Option<f64> {
        match self.value {
            MetricValue::Limit { period, .. } => period,
            _ => None,
        }
    }
    /// The unit of a limit: none also says that it is not a limit.
    pub fn unit(&self) -> Option<Unit> {
        match self.value {
            MetricValue::Limit { unit, .. } => Some(unit),
            _ => None,
        }
    }
    pub fn remaining_fraction(&self) -> Option<f64> {
        match self.value {
            MetricValue::Limit { used, limit, .. } if limit > 0.0 => {
                Some((1.0 - used / limit).max(0.0))
            }
            _ => None,
        }
    }
    pub fn percent_left(&self) -> Option<i64> {
        int((self.remaining_fraction()? * 100.0).round())
    }
    pub fn pace(&self, now: f64) -> Option<Pace> {
        let MetricValue::Limit { used, limit, .. } = self.value else {
            return None;
        };
        evaluate(used, limit, self.resets_at(), self.period(), now)
    }
    pub fn severity(&self, t: &Thresholds) -> Severity {
        match self.percent_left() {
            Some(left) if left <= t.critical => Severity::Critical,
            Some(left) if left <= t.warning => Severity::Warning,
            _ => Severity::Normal,
        }
    }
    pub fn is_used_up(&self) -> bool {
        self.percent_left().is_some_and(|left| left <= 0)
    }
    /// Seconds until it runs out at this pace, when that is before it resets.
    pub fn runs_out_in(&self, now: f64) -> Option<f64> {
        let (p, resets_at) = (self.pace(now)?, self.resets_at()?);
        (p.status != Status::Ahead && p.runway < resets_at - now).then_some(p.runway)
    }
    /// The same for a limit that still has some left: it is burning fast.
    pub fn burning_fast(&self, now: f64) -> Option<f64> {
        self.runs_out_in(now).filter(|_| !self.is_used_up())
    }
    /// Resets within 24 h with over half left; never a window of a day or less, never money.
    pub fn is_use_it_or_lose_it(&self, now: f64) -> bool {
        let (Some(period), Some(at), Some(left)) =
            (self.period(), self.resets_at(), self.percent_left())
        else {
            return false;
        };
        let until = at - now;
        period > DAY && self.unit() != Some(Unit::Usd) && until > 0.0 && until <= DAY && left > 50
    }
}

/// One limit of one account, ready to rank.
#[derive(Deserialize)]
pub struct Line {
    pub account: Account,
    pub metric: Metric,
}

impl Line {
    pub fn id(&self) -> String {
        format!("{}/{}", self.account.id, self.metric.key)
    }
}

#[derive(Clone, Copy, Serialize)]
#[serde(
    tag = "type",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
pub enum Reason {
    Low {
        severity: Severity,
        remaining: f64,
        runway: Option<f64>,
    },
    BurningFast {
        runway: f64,
    },
    UsedUp {
        resets_at: Option<f64>,
    },
    UseItOrLoseIt {
        resets_at: f64,
    },
}

impl Reason {
    /// The section's place on the board, then the place in it.
    fn rank(&self) -> (u8, f64) {
        match *self {
            Self::Low {
                runway: Some(runway),
                ..
            }
            | Self::BurningFast { runway } => (0, runway),
            Self::Low { remaining, .. } => (1, remaining),
            Self::UsedUp { resets_at } => (2, resets_at.unwrap_or(f64::INFINITY)),
            Self::UseItOrLoseIt { resets_at } => (3, resets_at),
        }
    }
    /// "Out in 1h 8m" for a limit burning fast, "Resets in 18h" for use it or lose it, else none.
    fn note(&self, now: f64, zone: &Zone) -> Option<String> {
        match *self {
            Self::Low {
                runway: Some(runway),
                ..
            }
            | Self::BurningFast { runway } => {
                text(now, now + runway, zone).map(|t| format!("Out in {t}"))
            }
            Self::UseItOrLoseIt { resets_at } => {
                text(now, resets_at, zone).map(|t| format!("Resets in {t}"))
            }
            _ => None,
        }
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct Options {
    pub thresholds: Thresholds,
    pub burning_fast: bool,
    pub use_it_or_lose_it: bool,
}

impl Default for Options {
    fn default() -> Self {
        Self {
            thresholds: Thresholds::default(),
            burning_fast: true,
            use_it_or_lose_it: true,
        }
    }
}

fn reason(m: &Metric, o: &Options, now: f64) -> Option<Reason> {
    let remaining = m.remaining_fraction()?;
    if m.is_used_up() {
        let resets_at = m.resets_at();
        return Some(Reason::UsedUp { resets_at });
    }
    let severity = m.severity(&o.thresholds);
    let runway = m.burning_fast(now).filter(|_| o.burning_fast);
    if severity != Severity::Normal {
        return Some(Reason::Low {
            severity,
            remaining,
            runway,
        });
    }
    if let Some(runway) = runway {
        return Some(Reason::BurningFast { runway });
    }
    let resets_at = m.resets_at()?;
    (o.use_it_or_lose_it && m.is_use_it_or_lose_it(now))
        .then_some(Reason::UseItOrLoseIt { resets_at })
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Entry {
    /// "accountID/metricKey".
    id: String,
    reason: Option<Reason>,
    note: Option<String>,
    percent_left: Option<i64>,
    severity: Severity,
}

#[derive(Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Board {
    pinned: Vec<Entry>,
    running_out: Vec<Entry>,
    use_it_or_lose_it: Vec<Entry>,
    used_up: Vec<Entry>,
    /// The ids the menu bar shows in "most urgent": running out only, or (always show) every
    /// section in order: pinned, running out, use it or lose it, used up.
    menu_bar: Vec<String>,
}

/// Ranks every line (lines come in the user's account and metric order, which breaks ties).
pub fn board(lines: &[Line], o: &Options, always_show: bool, now: f64, zone: &Zone) -> Board {
    let mut b = Board::default();
    let mut ranked: Vec<(Reason, Entry)> = Vec::new();
    for l in lines {
        let m = &l.metric;
        if l.account.hidden.contains(&m.key) {
            continue;
        }
        let reason = reason(m, o, now);
        let entry = Entry {
            id: l.id(),
            reason,
            note: reason.and_then(|r| r.note(now, zone)),
            percent_left: m.percent_left(),
            severity: m.severity(&o.thresholds),
        };
        let used_up = matches!(reason, Some(Reason::UsedUp { .. }));
        if l.account.pinned.contains(&m.key) && m.unit().is_some() && !used_up {
            b.pinned.push(entry);
        } else if let Some(reason) = reason {
            ranked.push((reason, entry));
        }
    }
    ranked.sort_by(|(a, _), (b, _)| {
        let (a, b) = (a.rank(), b.rank());
        a.0.cmp(&b.0).then(a.1.total_cmp(&b.1))
    });
    for (reason, entry) in ranked {
        match reason {
            Reason::Low { .. } | Reason::BurningFast { .. } => b.running_out.push(entry),
            Reason::UsedUp { .. } => b.used_up.push(entry),
            Reason::UseItOrLoseIt { .. } => b.use_it_or_lose_it.push(entry),
        }
    }
    let sections: &[&Vec<Entry>] = if always_show {
        &[&b.pinned, &b.running_out, &b.use_it_or_lose_it, &b.used_up]
    } else {
        &[&b.running_out]
    };
    let ids = sections.iter().flat_map(|s| s.iter().map(|e| e.id.clone()));
    b.menu_bar = ids.collect();
    b
}
