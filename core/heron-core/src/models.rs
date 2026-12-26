//! The accounts, limits and reset grants (`AIModels`), with the JSON names Swift gives them.
//! A date is seconds since 1970.

use std::collections::{HashMap, HashSet};

use serde::{Deserialize, Serialize};

use crate::parse::upper_first;
use crate::time::DISTANT_FUTURE;

pub const SESSION: f64 = 5.0 * 3600.0;
pub const WEEK: f64 = 7.0 * 86400.0;
pub const MONTH: f64 = 30.0 * 86400.0;

#[derive(Clone, Copy, Deserialize, PartialEq, Eq, Hash)]
#[serde(rename_all = "lowercase")]
pub enum Provider {
    Claude,
    Codex,
    Opencode,
    Antigravity,
}

impl Provider {
    pub fn name(self) -> &'static str {
        match self {
            Self::Claude => "Claude",
            Self::Codex => "ChatGPT",
            Self::Opencode => "OpenCode",
            Self::Antigravity => "Antigravity",
        }
    }
}

#[derive(Deserialize)]
pub struct Account {
    pub id: String,
    pub provider: Provider,
    pub label: String,
    #[serde(default)]
    pub hidden: HashSet<String>,
    #[serde(default)]
    pub pinned: HashSet<String>,
    /// Metric keys in the order the user dragged them; keys not listed follow in provider order.
    #[serde(default)]
    pub order: Vec<String>,
}

impl Account {
    pub fn ordered(&self, mut metrics: Vec<Metric>) -> Vec<Metric> {
        let rank: HashMap<&str, usize> = self
            .order
            .iter()
            .enumerate()
            .map(|(i, key)| (key.as_str(), i))
            .collect();
        // Stable: keys with no rank keep the provider's order, after the ranked ones.
        metrics.sort_by_key(|m| rank.get(m.key.as_str()).copied().unwrap_or(usize::MAX));
        metrics
    }
}

#[derive(Clone, Copy, Deserialize, Serialize, PartialEq)]
#[serde(rename_all = "lowercase")]
pub enum Unit {
    Percent,
    Usd,
    Credits,
}

#[derive(Clone, Deserialize, Serialize)]
#[serde(
    tag = "type",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
pub enum MetricValue {
    /// A bounded limit: `used` of `limit` (percent limits are used of 100), with its window.
    Limit {
        used: f64,
        limit: f64,
        unit: Unit,
        resets_at: Option<f64>,
        period: Option<f64>,
    },
    /// A value with no limit (a balance, money spent without a cap).
    Amount {
        amount: f64,
        unit: Unit,
        label: String,
    },
    /// Rate-limit resets on hand, one expiry per reset.
    Resets { count: i64, expiries: Vec<f64> },
    /// Tokens used in a time range.
    Tokens { tokens: i64 },
}

#[derive(Clone, Deserialize, Serialize)]
pub struct Metric {
    pub key: String,
    pub title: String,
    pub value: MetricValue,
}

impl Metric {
    pub fn new(key: &str, title: &str, value: MetricValue) -> Self {
        Self {
            key: key.into(),
            title: title.into(),
            value,
        }
    }

    pub fn percent(key: &str, title: &str, used: f64, resets_at: Option<f64>, period: f64) -> Self {
        Self::new(
            key,
            title,
            MetricValue::Limit {
                used,
                limit: 100.0,
                unit: Unit::Percent,
                resets_at,
                period: Some(period),
            },
        )
    }
}

/// What a reset refills.
#[derive(Clone, Copy, Default, Deserialize, Serialize, PartialEq, Eq, Hash)]
#[serde(rename_all = "snake_case")]
pub enum ResetKind {
    Weekly,
    Fable,
    FiveHour,
    #[default]
    Full,
}

impl ResetKind {
    pub const ALL: [Self; 4] = [Self::Weekly, Self::Fable, Self::FiveHour, Self::Full];

    pub fn title(self) -> &'static str {
        match self {
            Self::Weekly => "Weekly reset",
            Self::Fable => "Fable reset",
            Self::FiveHour => "5-hour reset",
            Self::Full => "Full reset",
        }
    }
    /// "Free weekly reset": the reset on hand, never mistaken for the limit's own weekly reset.
    pub fn free_title(self) -> String {
        upper_first(self.free_name())
    }
    /// The same inside a sentence.
    pub fn free_name(self) -> &'static str {
        match self {
            Self::Weekly => "free weekly reset",
            Self::Fable => "free Fable reset",
            Self::FiveHour => "free 5-hour reset",
            Self::Full => "free full reset",
        }
    }
    pub fn summary(self) -> &'static str {
        match self {
            Self::Weekly => "Refills your weekly limit",
            Self::Fable => "Refills Fable and gives back its weekly use",
            Self::FiveHour => "Refills your 5-hour limit",
            Self::Full => "Refills your 5-hour and weekly limits",
        }
    }
    /// The metric keys a reset of this kind refills, when the provider does not list them.
    pub fn refills(self) -> Vec<String> {
        let keys: &[&str] = match self {
            Self::Weekly => &["weekly"],
            Self::Fable => &["fable"],
            Self::FiveHour => &["session"],
            Self::Full => &["session", "weekly"],
        };
        keys.iter().map(|k| (*k).into()).collect()
    }
}

/// A reset grant the user can spend (a Claude cedar_ember grant or a ChatGPT reset credit).
#[derive(Clone, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", from = "SavedGrant")]
pub struct Grant {
    pub id: String,
    pub expires_at: Option<f64>,
    pub usable_now: bool,
    /// What it refills, for the confirmation: "Refills your 5-hour limit now. This can't be undone."
    pub detail: String,
    pub kind: ResetKind,
    /// Resets this grant holds.
    pub count: i64,
    /// The metric keys it refills.
    pub refills: Vec<String>,
}

/// A grant as JSON gives it: no `kind` is Full, no `count` is one, no `refills` is its kind's keys.
#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct SavedGrant {
    id: String,
    expires_at: Option<f64>,
    usable_now: bool,
    detail: String,
    kind: Option<ResetKind>,
    count: Option<i64>,
    refills: Option<Vec<String>>,
}

impl From<SavedGrant> for Grant {
    fn from(g: SavedGrant) -> Self {
        let kind = g.kind.unwrap_or_default();
        Self {
            id: g.id,
            expires_at: g.expires_at,
            usable_now: g.usable_now,
            detail: g.detail,
            kind,
            count: g.count.unwrap_or(1),
            refills: g.refills.unwrap_or_else(|| kind.refills()),
        }
    }
}

/// One expiry per reset on hand (a grant with `count` 3 is three), soonest first; no expiry last.
pub fn expiries<'a>(grants: impl Iterator<Item = &'a Grant>) -> Vec<Option<f64>> {
    let mut all: Vec<Option<f64>> = grants
        .flat_map(|g| std::iter::repeat_n(g.expires_at, usize::try_from(g.count).unwrap_or(0)))
        .collect();
    all.sort_by(|a, b| {
        a.unwrap_or(DISTANT_FUTURE)
            .total_cmp(&b.unwrap_or(DISTANT_FUTURE))
    });
    all
}

#[derive(Deserialize)]
pub struct Reading {
    #[serde(default)]
    pub metrics: Vec<Metric>,
    #[serde(default)]
    pub grants: Vec<Grant>,
}
