//! An account's limit resets laid out for the resets panel (`AIResetPlan`): when each one runs out
//! over the next 30 days, when each limit a reset can refill refills itself and when it is out,
//! what each kind of reset would give back now, and one sentence on what matters most.

use std::collections::{HashMap, HashSet};

use serde::Serialize;

use crate::models::{Account, Grant, Metric, Reading, ResetKind, Unit, expiries};
use crate::pace::Status;
use crate::parse::list;
use crate::time::{DAY, DISTANT_FUTURE, Style, Zone, reset, text};

/// The strip's length: the next 30 days.
const SPAN: f64 = 30.0 * DAY;
/// A reply holds at most a thousand grants of a thousand resets. More is not a reading, and one
/// date for each would fill the memory.
const MOST_RESETS: i64 = 1_000_000;

/// While a limit is out.
#[derive(Clone, Copy, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Out {
    pub lower_bound: f64,
    pub upper_bound: f64,
}

/// A limit some reset refills, drawn as its own line under the resets.
#[derive(Serialize)]
pub struct Lane {
    key: String,
    title: String,
    /// Share left now (0...1).
    left: f64,
    /// When it refills itself within the span, soonest first.
    refills: Vec<f64>,
    /// The window's length ("5 hours" refills too often to draw one by one).
    period: Option<f64>,
    /// From now (used up) or from when this pace runs it out, until it refills.
    out: Option<Out>,
    /// Share this pace leaves unused when it resets (0...1); none when the pace uses it (nearly) up.
    unused: Option<f64>,
}

/// One kind of reset ("Weekly reset × 2").
#[derive(Serialize)]
pub struct Kind {
    kind: ResetKind,
    count: usize,
    /// One per reset of this kind, soonest first (null: no expiry given).
    expiries: Vec<Option<f64>>,
    /// The reset "Use…" spends: one that can be used now, the first to expire.
    usable: Option<Grant>,
    /// The keys of the lanes it refills.
    gains: Vec<String>,
}

impl Kind {
    fn first(&self) -> Option<f64> {
        // The dated ones come first.
        self.expiries.first().copied().flatten()
    }
}

/// The sentence under the strip; `urgent` when waiting loses a reset.
#[derive(Serialize)]
pub struct Advice {
    text: String,
    urgent: bool,
}

/// Resets the strip has no place for: they expire after it, or the provider gives no date.
#[derive(Serialize)]
pub struct Beyond {
    kind: ResetKind,
    count: usize,
    date: Option<f64>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Plan {
    now: f64,
    /// One per reset that runs out within the span, soonest first.
    expiries: Vec<f64>,
    /// Resets that run out after the span, soonest first.
    later: Vec<f64>,
    lanes: Vec<Lane>,
    kinds: Vec<Kind>,
    advice: Option<Advice>,
    count: usize,
    usable_now: usize,
    /// The reset that runs out first.
    first_expiry: Option<f64>,
    beyond: Vec<Beyond>,
}

fn by_date(a: Option<f64>, b: Option<f64>) -> std::cmp::Ordering {
    let end = |d: Option<f64>| d.unwrap_or(DISTANT_FUTURE);
    end(a).total_cmp(&end(b))
}

/// `soon`: how far ahead a reset counts as running out soon, in seconds.
pub fn make(
    account: &Account,
    reading: Option<Reading>,
    soon: f64,
    now: f64,
    style: &Style,
) -> Result<Plan, String> {
    let (metrics, grants) = reading.map_or_else(Default::default, |r| (r.metrics, r.grants));
    let held = grants.iter().map(|g| g.count.max(0));
    if held.fold(0, i64::saturating_add) > MOST_RESETS {
        return Err("more resets than a reading can hold".into());
    }
    let end = now + SPAN;
    let dated: Vec<f64> = expiries(grants.iter()).into_iter().flatten().collect();
    // The weekly limit always has its line: when it resets matters next to any free reset.
    let mut wanted: HashSet<&str> = grants
        .iter()
        .flat_map(|g| &g.refills)
        .map(|k| &**k)
        .collect();
    if !grants.is_empty() {
        wanted.insert("weekly");
    }
    let lanes: Vec<Lane> = account
        .ordered(metrics)
        .iter()
        .filter(|m| wanted.contains(m.key.as_str()))
        .filter_map(|m| lane(m, end, now))
        .collect();

    let mut kinds: Vec<Kind> = ResetKind::ALL
        .into_iter()
        .filter_map(|kind| {
            let of = || grants.iter().filter(move |g| g.kind == kind && g.count > 0);
            of().next()?;
            let expiries = expiries(of());
            let mut gains: Vec<String> = Vec::new();
            for key in of().flat_map(|g| &g.refills) {
                if !gains.contains(key) && lanes.iter().any(|l| l.key == *key) {
                    gains.push(key.clone());
                }
            }
            Some(Kind {
                kind,
                count: expiries.len(),
                expiries,
                usable: of()
                    .filter(|g| g.usable_now)
                    .min_by(|a, b| by_date(a.expires_at, b.expires_at))
                    .cloned(),
                gains,
            })
        })
        .collect();
    kinds.sort_by(|a, b| {
        by_date(a.first(), b.first()).then_with(|| a.kind.title().cmp(b.kind.title()))
    });

    let usable = kinds.iter().filter(|k| k.usable.is_some());
    Ok(Plan {
        now,
        expiries: dated.iter().copied().filter(|d| *d <= end).collect(),
        later: dated.iter().copied().filter(|d| *d > end).collect(),
        advice: Adviser {
            lanes: &lanes,
            kinds: &kinds,
            soon,
            now,
            style,
        }
        .advice(),
        count: kinds.iter().map(|k| k.count).sum(),
        usable_now: usable.map(|k| k.count).sum(),
        first_expiry: kinds.iter().filter_map(Kind::first).min_by(f64::total_cmp),
        beyond: beyond(&kinds, end),
        lanes,
        kinds,
    })
}

fn lane(m: &Metric, end: f64, now: f64) -> Option<Lane> {
    if m.unit() != Some(Unit::Percent) {
        return None;
    }
    let left = m.remaining_fraction()?;
    // A window under a minute is not a real one: a server's 1e-10 s never moved `t` on and looped
    // without end. A reset time long past is moved on in one step, not window by window.
    let period = m.period().filter(|p| *p >= 60.0);
    let mut refills = Vec::new();
    if let Some(mut t) = m.resets_at() {
        if let Some(p) = period
            && t <= now
        {
            t += (((now - t) / p).floor() + 1.0) * p;
        }
        while t <= end {
            if t > now {
                refills.push(t);
            }
            // So far away that a window later is the same number: that looped without end too.
            let Some(next) = period.map(|p| t + p).filter(|next| *next > t) else {
                break;
            };
            t = next;
        }
    }
    let from = if m.is_used_up() {
        Some(now)
    } else {
        m.burning_fast(now).map(|runway| now + runway)
    };
    let out = from.zip(refills.first()).map(|(from, back)| Out {
        lower_bound: from,
        upper_bound: *back,
    });
    let pace = m.pace(now).filter(|p| p.status == Status::Ahead);
    Some(Lane {
        key: m.key.clone(),
        title: m.title.clone(),
        left,
        refills,
        period,
        out,
        unused: pace.map(|p| 1.0 - p.projected_fraction),
    })
}

fn beyond(kinds: &[Kind], end: f64) -> Vec<Beyond> {
    let mut result: Vec<Beyond> = Vec::new();
    let mut places: HashMap<(ResetKind, Option<u64>), usize> = HashMap::new();
    for k in kinds {
        for date in k.expiries.iter().filter(|d| d.is_none_or(|d| d > end)) {
            let place = *places
                .entry((k.kind, date.map(f64::to_bits)))
                .or_insert_with(|| {
                    result.push(Beyond {
                        kind: k.kind,
                        count: 0,
                        date: *date,
                    });
                    result.len() - 1
                });
            result[place].count += 1;
        }
    }
    result
}

/// What happens on a day of the strip.
#[derive(Serialize)]
#[serde(tag = "type", rename_all = "camelCase")]
pub enum Item {
    /// A reset of this kind runs out at this time.
    Expires { kind: ResetKind, at: f64 },
    /// The limit refills itself at this time.
    Refills { title: String, at: f64 },
    /// The limit refills itself every `period` seconds (5 hours: several times a day).
    RefillsEvery { title: String, period: f64 },
    /// The limit is out: from a time this day (null: since before it), until a time this day
    /// (null: past its end), back at `back`.
    Out {
        title: String,
        from: Option<f64>,
        until: Option<f64>,
        back: f64,
    },
}

/// One local day of the strip, for the readout under the pointer.
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Day {
    /// Local midnight that starts it, and the next one.
    start: f64,
    end: f64,
    /// Calendar days from today (0 today, 1 tomorrow).
    days_away: i64,
    items: Vec<Item>,
}

impl Plan {
    /// The local day holding `date`: resets running out on it, then each line's time out and
    /// refills, in the strip's order.
    pub fn day(&self, date: f64, zone: &Zone) -> Day {
        let start = zone.start_of_day(date);
        let end = zone.next_day(start);
        let within = |d: f64| d >= start && d < end;
        let mut seen = HashSet::new();
        let mut lost: Vec<(ResetKind, f64)> = Vec::new();
        for k in &self.kinds {
            for d in k.expiries.iter().flatten().copied() {
                if within(d) && seen.insert((k.kind, d.to_bits())) {
                    lost.push((k.kind, d));
                }
            }
        }
        lost.sort_by(|a, b| a.1.total_cmp(&b.1));
        let mut items: Vec<Item> = lost
            .into_iter()
            .map(|(kind, at)| Item::Expires { kind, at })
            .collect();
        for l in &self.lanes {
            let title = || l.title.clone();
            if let Some(o) = l
                .out
                .filter(|o| o.lower_bound < end && o.upper_bound > start)
            {
                items.push(Item::Out {
                    title: title(),
                    from: Some(o.lower_bound).filter(|d| *d > start),
                    until: Some(o.upper_bound).filter(|d| *d < end),
                    back: o.upper_bound,
                });
            }
            let mut today = l.refills.iter().copied().filter(|d| within(*d));
            if let Some(period) = l.period.filter(|p| *p < DAY) {
                if today.next().is_some() {
                    items.push(Item::RefillsEvery {
                        title: title(),
                        period,
                    });
                }
            } else {
                items.extend(today.map(|at| Item::Refills { title: title(), at }));
            }
        }
        Day {
            start,
            end,
            days_away: zone.days_between(zone.start_of_day(self.now), start),
            items,
        }
    }
}

/// Finds the one sentence that matters most.
struct Adviser<'a> {
    lanes: &'a [Lane],
    kinds: &'a [Kind],
    soon: f64,
    now: f64,
    style: &'a Style,
}

fn calm(text: String) -> Option<Advice> {
    let urgent = false;
    Some(Advice { text, urgent })
}

fn urgent(text: String) -> Option<Advice> {
    let urgent = true;
    Some(Advice { text, urgent })
}

impl<'a> Adviser<'a> {
    fn gains(&self, k: &'a Kind) -> impl Iterator<Item = &'a Lane> {
        let lanes = self.lanes;
        k.gains
            .iter()
            .filter_map(move |key| lanes.iter().find(|l| l.key == *key))
    }
    fn at(&self, date: f64) -> Option<String> {
        reset(date, true, self.now, self.style)
    }

    fn advice(&self) -> Option<Advice> {
        let (now, zone) = (self.now, &self.style.zone);
        let is_soon = |d: f64| d - now <= self.soon;
        let usable: Vec<&Kind> = self.kinds.iter().filter(|k| k.usable.is_some()).collect();
        let dates = self.kinds.iter().flat_map(|k| k.expiries.iter().flatten());
        let soon_count = dates.filter(|d| is_soon(**d)).count();
        let days = (self.soon / DAY).round() as i64;
        let out_now = unique(usable.iter().flat_map(|k| self.gains(k)))
            .into_iter()
            .filter(|l| l.left <= 0.0)
            .collect::<Vec<_>>();

        // Waiting loses a reset.
        if usable.iter().any(|k| k.first().is_some_and(is_soon)) {
            let one = soon_count == 1;
            let lead = if one {
                "A free reset expires".into()
            } else {
                let n = crate::parse::upper_first(&number(soon_count));
                format!("{n} free resets expire")
            };
            if !out_now.is_empty() {
                let titles: Vec<&str> = out_now.iter().map(|l| l.title.as_str()).collect();
                let names = list(&titles);
                let (are, them) = match out_now.len() {
                    1 => ("is", "it"),
                    _ => ("are", "them"),
                };
                return urgent(format!(
                    "{lead} within {days} days, and {names} {are} out now. Using one refills {them} at once."
                ));
            }
            let (them, they_are) = if one {
                ("it", "it is")
            } else {
                ("them", "they are")
            };
            return self.spend_first().or_else(|| {
                urgent(format!(
                    "{lead} within {days} days. Use {them} when a limit runs low, or {they_are} lost."
                ))
            });
        }
        // A limit a usable reset refills is out now.
        if let Some(lane) = out_now.first()
            && let Some(k) = usable.iter().find(|k| k.gains.contains(&lane.key))
        {
            let back = lane.refills.first().and_then(|d| self.at(*d));
            let until = back.map_or(String::new(), |at| format!(" until {at}"));
            let (title, free) = (&lane.title, k.kind.free_name());
            return calm(format!("{title} is out{until}. A {free} refills it now."));
        }
        // A limit a usable reset refills runs out at this pace before it refills.
        for k in &usable {
            for lane in self.gains(k) {
                if let Some(out) = lane.out
                    && let Some(runs) = text(now, out.lower_bound, zone)
                    && let Some(wait) = text(out.lower_bound, out.upper_bound, zone)
                    && let Some(at) = self.at(out.upper_bound)
                {
                    let (title, free) = (&lane.title, k.kind.free_name());
                    return calm(format!(
                        "At this pace {title} runs out in {runs} and stays out {wait}, until {at}. Use the {free} then to skip the wait."
                    ));
                }
            }
        }
        // The weekly limit resets with much of it unused.
        if let Some(lane) = self.lanes.iter().find(|l| l.key == "weekly")
            && let Some(unused) = lane.unused
            && let Some(back) = lane.refills.first()
            && let Some(at) = self.at(*back)
        {
            let mut text = format!(
                "At this pace about {} of {} is unused when it resets {at}. Use it before then: it does not carry over.",
                percent(unused),
                lane.title
            );
            if let Some(k) = usable.first()
                && let Some(end) = k.usable.as_ref().and_then(|g| g.expires_at)
                && end > *back
                && let Some(expires) = self.at(end)
            {
                let free = k.kind.free_name();
                text += &format!(" Keep the {free} for after that; it expires {expires}.");
            }
            return calm(text);
        }
        // Nothing to refill.
        let gains = unique(self.kinds.iter().flat_map(|k| self.gains(k)));
        if !gains.is_empty() && gains.iter().all(|l| l.left >= 0.995) {
            return calm("Every limit a reset refills is full: nothing to refill now.".into());
        }
        // How often it refills itself before the first reset runs out.
        let k = self.kinds.first()?;
        let (first, lane) = (k.first()?, self.gains(k).next()?);
        let times = match lane.refills.iter().filter(|d| **d < first).count() {
            0 => return None,
            1 => "once".into(),
            n => format!("{} times", number(n)),
        };
        let (title, free) = (&lane.title, k.kind.free_name());
        calm(format!(
            "{title} refills itself {times} before your first {free} expires. Keep it for a week you run dry early."
        ))
    }

    /// A free reset expires soon and the limit it refills still has some left: use that up first,
    /// in the order the two dates come. The weekly limit counts first, being the one worth most.
    fn spend_first(&self) -> Option<Advice> {
        self.kinds.iter().find_map(|k| {
            let end = k.usable.as_ref()?.expires_at?;
            if end <= self.now || end - self.now > self.soon {
                return None;
            }
            let lane = self
                .gains(k)
                .find(|l| l.key == "weekly")
                .or_else(|| self.gains(k).find(|l| l.period.is_some_and(|p| p > DAY)))
                .filter(|l| l.left > 0.0)?;
            let back = *lane.refills.first()?;
            let (expires, resets) = (self.at(end)?, self.at(back)?);
            let (title, free) = (&lane.title, k.kind.free_name());
            let rest = if lane.left >= 0.995 {
                format!("all of {title}")
            } else {
                format!("the {} left of {title}", percent(lane.left))
            };
            urgent(if back < end {
                format!(
                    "Use {rest} before it resets {resets}: it does not carry over. Then use the {free} before it expires {expires}."
                )
            } else {
                format!(
                    "Use {rest}, then the {free} before it expires {expires}: it fills {title} back to 100%."
                )
            })
        })
    }
}

/// "75%", never 0%.
fn percent(share: f64) -> String {
    format!("{}%", ((share * 100.0).round() as i64).max(1))
}

fn unique<'a>(lanes: impl Iterator<Item = &'a Lane>) -> Vec<&'a Lane> {
    let mut seen = HashSet::new();
    lanes.filter(|l| seen.insert(&l.key)).collect()
}

/// "two", "three"… up to ten, then digits.
fn number(n: usize) -> String {
    let words = [
        "no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
    ];
    words.get(n).map_or_else(|| n.to_string(), |w| (*w).into())
}
