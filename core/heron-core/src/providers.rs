//! What each provider's reply means (`AIProviders`): Claude, ChatGPT (Codex), OpenCode and
//! Antigravity.

use std::collections::{BTreeMap, HashSet};

use crate::json::{Object, flag, object, objects, text, texts};
use crate::models::{Grant, MONTH, Metric, MetricValue, ResetKind, SESSION, Unit, WEEK};
use crate::parse::{clamp_percent, date, int, number, title_cased};
use crate::time::{DAY, DISTANT_FUTURE, utc_day};

fn resets_row(count: i64, expiries: Vec<f64>) -> Metric {
    let value = MetricValue::Resets { count, expiries };
    Metric::new("resets", "Limit resets", value)
}

pub mod claude {
    use super::*;

    fn window(body: &Object, field: &str, key: &str, title: &str, period: f64) -> Option<Metric> {
        let o = object(body.get(field))?;
        let used = clamp_percent(number(o.get("utilization"))?);
        let resets_at = date(o.get("resets_at"));
        Some(Metric::percent(key, title, used, resets_at, period))
    }

    /// Rows from /api/oauth/usage: 5 hours, Weekly, Sonnet, Fable (scoped weekly), Extra usage.
    pub fn usage(body: &Object, plan: Option<&str>) -> Vec<Metric> {
        let mut m: Vec<Metric> = [
            window(body, "five_hour", "session", "5 hours", SESSION),
            window(body, "seven_day", "weekly", "Weekly", WEEK),
            window(body, "seven_day_sonnet", "sonnet", "Sonnet", WEEK),
        ]
        .into_iter()
        .flatten()
        .collect();
        // A set: a search of the rows for each entry took seconds on a very long list.
        let mut keys: HashSet<String> = m.iter().map(|x| x.key.clone()).collect();
        for l in objects(body.get("limits")).unwrap_or_default() {
            if text(l.get("kind")) != Some("weekly_scoped") {
                continue;
            }
            let model = object(l.get("scope")).and_then(|s| object(s.get("model")));
            let name = model.and_then(|m| text(m.get("display_name")));
            let (Some(name), Some(used)) = (name, number(l.get("percent"))) else {
                continue;
            };
            // Letter by letter, as Swift does (no special end-of-word sigma).
            let key: String = name.chars().flat_map(char::to_lowercase).collect();
            if !keys.insert(key.clone()) {
                continue;
            }
            let (used, resets_at) = (clamp_percent(used), date(l.get("resets_at")));
            m.push(Metric::percent(&key, name, used, resets_at, WEEK));
        }
        if let Some(e) = object(body.get("extra_usage"))
            && flag(e.get("is_enabled")) == Some(true)
        {
            // Whole places from 0 to 6: an absurd count made the amounts NaN or infinite.
            let places = number(e.get("decimal_places")).and_then(|p| int(p.round()));
            let minor = 10f64.powi(places.unwrap_or(2).clamp(0, 6) as i32);
            let used = number(e.get("used_credits")).unwrap_or(0.0).round() / minor;
            let enterprise = plan.is_some_and(|p| p.starts_with("Enterprise"));
            let title = if enterprise { "Spend" } else { "Extra usage" };
            let value = match number(e.get("monthly_limit")).filter(|cap| *cap > 0.0) {
                Some(cap) => MetricValue::Limit {
                    used,
                    limit: cap.round() / minor,
                    unit: Unit::Usd,
                    resets_at: None,
                    period: None,
                },
                None => MetricValue::Amount {
                    amount: used,
                    unit: Unit::Usd,
                    label: "spent".into(),
                },
            };
            m.push(Metric::new("extraUsage", title, value));
        }
        m
    }

    /// "Pro", "Max", "Ultra" (Max at 20x), "Pro 5x"…, from the profile's organization.
    pub fn plan(profile: &Object) -> Option<String> {
        let org = object(profile.get("organization"))?;
        let kind = text(org.get("organization_type"))?;
        let tier = text(org.get("rate_limit_tier"));
        let tier = tier.unwrap_or("").to_lowercase();
        let base = title_cased(kind.strip_prefix("claude_").unwrap_or(kind));
        if base == "Ultra" || (base == "Max" && (tier.contains("ultra") || tier.contains("20x"))) {
            return Some("Ultra".into());
        }
        if base == "Max" {
            return Some(base);
        }
        Some(match multiplier(&tier) {
            Some(times) => format!("{base} {times}"),
            None => base,
        })
    }

    /// The first "5x" in a tier's name.
    fn multiplier(tier: &str) -> Option<&str> {
        tier.match_indices('x').find_map(|(end, _)| {
            let before = tier[..end].trim_end_matches(|c: char| c.is_ascii_digit());
            (before.len() < end).then(|| &tier[before.len()..=end])
        })
    }

    /// Reset grants (cedar_ember): the count row and the grants that can be spent.
    pub fn grants(body: &Object, now: f64) -> (Option<Metric>, Vec<Grant>) {
        let list = object(body.get("cedar_ember"))
            .filter(|ce| flag(ce.get("eligible")) == Some(true))
            .and_then(|ce| objects(ce.get("grants")));
        let (mut expiries, mut grants) = (Vec::new(), Vec::new());
        for g in list.unwrap_or_default() {
            // A grant without an id cannot be spent; skip it, keep the others.
            let Some(id) = text(g.get("id")) else {
                continue;
            };
            // More than 1000 resets left is not a real count (it would fill `expiries`).
            let left = number(g.get("resets_left")).and_then(|n| int(n.floor()));
            let left = left.unwrap_or(0).min(1000);
            let ends = date(g.get("ends_at"));
            if left < 1 || ends.is_some_and(|at| at <= now) {
                continue;
            }
            // And no more than 1000 in all: a list of a thousand such grants would hold a million dates.
            let room = (left as usize).min(1000 - expiries.len());
            expiries.extend(std::iter::repeat_n(ends.unwrap_or(DISTANT_FUTURE), room));
            let usable =
                flag(g.get("usable_now")) == Some(true) && flag(g.get("paused")) != Some(true);
            let clears = texts(g.get("clears")).unwrap_or_default();
            let gives_back = flag(g.get("gives_back_weekly")) == Some(true);
            let kind = kind(text(g.get("type")), &clears, gives_back);
            grants.push(Grant {
                id: id.into(),
                expires_at: ends,
                usable_now: usable,
                detail: detail(&clears, gives_back),
                kind,
                count: left,
                refills: refills(&clears).unwrap_or_else(|| kind.refills()),
            });
        }
        if expiries.is_empty() {
            return (None, Vec::new());
        }
        expiries.sort_by(f64::total_cmp);
        (Some(resets_row(expiries.len() as i64, expiries)), grants)
    }

    /// Giving back weekly use makes a grant Fable; else its `type`; else what it `clears`.
    fn kind(kind: Option<&str>, clears: &[&str], gives_back_weekly: bool) -> ResetKind {
        if gives_back_weekly {
            return ResetKind::Fable;
        }
        match kind {
            Some("session") => return ResetKind::FiveHour,
            Some("weekly") => return ResetKind::Weekly,
            Some("full") => return ResetKind::Full,
            _ => {}
        }
        let session = clears.contains(&"five_hour");
        let other = clears.iter().any(|c| *c != "five_hour");
        match (session, other) {
            (true, false) => ResetKind::FiveHour,
            (false, true) => ResetKind::Weekly,
            _ => ResetKind::Full,
        }
    }

    /// `clears` in other words; none when it is empty or has a window Heron does not know.
    fn known(clears: &[&str], names: [&'static str; 3]) -> Option<Vec<&'static str>> {
        let windows = ["five_hour", "seven_day", "seven_day_overage_included"];
        let name = |c: &&str| windows.iter().position(|w| w == c).map(|i| names[i]);
        let all: Option<Vec<&str>> = clears.iter().map(name).collect();
        all.filter(|a| !a.is_empty())
    }

    fn refills(clears: &[&str]) -> Option<Vec<String>> {
        let keys = known(clears, ["session", "weekly", "fable"])?;
        Some(keys.into_iter().map(String::from).collect())
    }

    fn detail(clears: &[&str], gives_back_weekly: bool) -> String {
        let Some(parts) = known(clears, ["5-hour", "weekly", "Fable"]) else {
            return "Immediately reset your usage limits. This can't be undone.".into();
        };
        let plural = if parts.len() == 1 { "" } else { "s" };
        let list = crate::parse::list(&parts);
        let mut s = format!("Refills your {list} limit{plural} now");
        if gives_back_weekly && !clears.contains(&"seven_day") {
            s += " and gives back what Fable used of your weekly limit";
        }
        s + ". This can't be undone."
    }
}

pub mod codex {
    use super::*;

    const CREDIT_USD: f64 = 0.04;

    struct Window {
        used: f64,
        seconds: Option<f64>,
        reset: Option<f64>,
    }

    fn window(rate: Option<&Object>, field: &str, now: f64) -> Option<Window> {
        let w = object(rate?.get(field))?;
        let after = || number(w.get("reset_after_seconds")).map(|s| now + s);
        Some(Window {
            used: clamp_percent(number(w.get("used_percent"))?),
            seconds: number(w.get("limit_window_seconds")),
            reset: date(w.get("reset_at")).or_else(after),
        })
    }

    /// Pairs windows with the 5-hour and weekly rows by their length, in either slot.
    fn meters(rate: Option<&Object>, rows: [(&str, &str); 2], now: f64) -> Vec<Metric> {
        let mut ws: Vec<Window> = ["primary_window", "secondary_window"]
            .iter()
            .filter_map(|field| window(rate, field, now))
            .collect();
        let mut out = Vec::new();
        for ((key, title), period) in rows.into_iter().zip([SESSION, WEEK]) {
            let exact = ws.iter().position(|w| w.seconds == Some(period));
            let unknown = |w: &Window| w.seconds.is_none_or(|s| s != SESSION && s != WEEK);
            if let Some(i) = exact.or_else(|| ws.iter().position(unknown)) {
                let w = ws.remove(i);
                let period = w.seconds.unwrap_or(period);
                out.push(Metric::percent(key, title, w.used, w.reset, period));
            }
        }
        out
    }

    pub fn usage(body: &Object, now: f64) -> Vec<Metric> {
        let rows = [("session", "5 hours"), ("weekly", "Weekly")];
        let mut m = meters(object(body.get("rate_limit")), rows, now);
        let extra = objects(body.get("additional_rate_limits")).unwrap_or_default();
        let spark = extra.into_iter().find(|l| {
            let name = text(l.get("limit_name")).or_else(|| text(l.get("metered_feature")));
            name.unwrap_or("").to_lowercase().contains("spark")
        });
        if let Some(spark) = spark {
            let rows = [("spark", "Spark"), ("sparkWeekly", "Spark weekly")];
            m.extend(meters(object(spark.get("rate_limit")), rows, now));
        }
        if let Some(c) = object(body.get("credits"))
            && flag(c.get("has_credits")) != Some(false)
            && let Some(balance) = number(c.get("balance"))
        {
            let value = MetricValue::Amount {
                amount: balance.floor() * CREDIT_USD,
                unit: Unit::Usd,
                label: "left".into(),
            };
            m.push(Metric::new("extraUsage", "Extra usage", value));
        }
        if let Some(lim) =
            object(body.get("spend_control")).and_then(|s| object(s.get("individual_limit")))
            && let Some(used) = number(lim.get("used"))
            && let Some(limit) = number(lim.get("limit")).filter(|cap| *cap > 0.0)
        {
            let value = MetricValue::Limit {
                used,
                limit,
                unit: Unit::Credits,
                resets_at: date(lim.get("reset_at")),
                period: None,
            };
            m.push(Metric::new("creditLimit", "Credit limit", value));
        }
        m
    }

    /// "Plus", "Pro 200", "Business Premium"…
    pub fn plan(raw: Option<&str>) -> Option<String> {
        Some(match raw? {
            "" => return None,
            "prolite" => "Pro 100".into(),
            "pro" => "Pro 200".into(),
            "promax" => "Pro 500".into(),
            "self_serve_business_prolite" => "Business Premium".into(),
            other => title_cased(other),
        })
    }

    /// The reset-credit count from the usage body, with expiries from the credits list when it agrees.
    pub fn resets(usage: &Object, list: Option<&Object>) -> (Option<Metric>, Vec<Grant>) {
        let embedded = object(usage.get("rate_limit_reset_credits"));
        let available = |o: Option<&Object>| number(o?.get("available_count"));
        let whole = |n: f64| int(n.trunc());
        let count = available(embedded).or_else(|| available(list));
        let count = count.and_then(whole).unwrap_or(0);
        if count <= 0 {
            return (None, Vec::new());
        }
        let agrees = available(list).and_then(whole) == Some(count);
        let source = if agrees { list } else { embedded };
        let credits = source.and_then(|s| objects(s.get("credits")));
        let grants: Vec<Grant> = credits
            .unwrap_or_default()
            .into_iter()
            .filter(|c| text(c.get("status")).is_none_or(|s| s == "available"))
            .filter_map(|c| {
                // A ChatGPT credit has no type: it always refills the 5-hour and weekly limits.
                let detail = "Refills your 5-hour and weekly limits now. This can't be undone.";
                Some(Grant {
                    id: text(c.get("id"))?.into(),
                    expires_at: date(c.get("expires_at")),
                    usable_now: true,
                    detail: detail.into(),
                    kind: ResetKind::Full,
                    count: 1,
                    refills: ResetKind::Full.refills(),
                })
            })
            .collect();
        let mut expiries: Vec<f64> = grants.iter().filter_map(|g| g.expires_at).collect();
        expiries.sort_by(f64::total_cmp);
        (Some(resets_row(count, expiries)), grants)
    }

    /// Daily token counts (UTC days): `yyyy-MM-dd` to tokens. An entry without a date or turns is
    /// skipped; none when the reply has days and none of them reads.
    pub fn daily_tokens(body: &Object) -> Option<BTreeMap<String, i64>> {
        let data = objects(body.get("data"))?;
        let mut out = BTreeMap::new();
        for d in &data {
            let (Some(date), Some(totals)) = (text(d.get("date")), object(d.get("totals"))) else {
                continue;
            };
            if number(totals.get("turns")).is_none() {
                continue;
            }
            let n = number(totals.get("text_total_tokens")).and_then(|n| int(n.trunc()));
            let day: &mut i64 = out.entry(date.chars().take(10).collect()).or_insert(0);
            *day = day.saturating_add(n.unwrap_or(0));
        }
        (!out.is_empty() || data.is_empty()).then_some(out)
    }

    /// The Last 30 days token row (missing days count as 0).
    pub fn token_rows(days: &BTreeMap<String, i64>, now: f64) -> Vec<Metric> {
        let tokens = (0..30)
            .filter_map(|back| days.get(&utc_day(now - f64::from(back) * DAY)))
            .fold(0i64, |sum, n| sum.saturating_add(*n));
        let value = MetricValue::Tokens { tokens };
        vec![Metric::new("last30", "Last 30 days", value)]
    }
}

pub mod opencode {
    use super::*;

    /// Session (rolling 5 h), Weekly and Monthly. A session at 0% resetting exactly 5 h from now has
    /// not started. A window without a percent or reset time is skipped; none when windows came and
    /// none reads.
    pub fn usage(body: &Object, now: f64) -> Option<Vec<Metric>> {
        let u = object(body.get("usage"))?;
        let (mut out, mut sent) = (Vec::new(), 0);
        for (field, key, title, period) in [
            ("rolling", "session", "5 hours", SESSION),
            ("weekly", "weekly", "Weekly", WEEK),
            ("monthly", "monthly", "Monthly", MONTH),
        ] {
            let Some(w) = object(u.get(field)) else {
                continue;
            };
            sent += 1;
            let (Some(p), Some(reset)) = (number(w.get("percent")), date(w.get("resetsAt"))) else {
                continue;
            };
            let used = clamp_percent(p);
            let not_started =
                key == "session" && used == 0.0 && (reset - now - SESSION).abs() <= 2.0;
            let resets_at = (!not_started).then_some(reset);
            out.push(Metric::percent(key, title, used, resets_at, period));
        }
        (!out.is_empty() || sent == 0).then_some(out)
    }

    pub fn plan(status: &Object) -> Option<&'static str> {
        match text(status.get("product"))? {
            "go" => Some("Go"),
            "go-plus" => Some("Go Plus"),
            "go-teams" => Some("Go Teams"),
            _ => None,
        }
    }

    pub fn is_no_subscription(status: i64, body: &Object) -> bool {
        let error = object(body.get("error")).and_then(|e| text(e.get("type")));
        status == 403 && error == Some("EntitlementError")
    }
}

pub mod antigravity {
    use super::*;

    /// Each model group's weekly and 5-hour limits, from the report `agy usage --json` prints. A
    /// limit without a remaining fraction is skipped: unknown is not used up. None when the report
    /// has no groups, or limits came and none reads.
    pub fn usage(body: &Object, now: f64) -> Option<Vec<Metric>> {
        let data = object(body.get("command")).and_then(|c| object(c.get("data")))?;
        let (mut out, mut sent) = (Vec::new(), 0);
        let mut keys = HashSet::new();
        for g in objects(data.get("groups"))? {
            let family = family(text(g.get("name")).unwrap_or_default());
            for b in objects(g.get("buckets")).unwrap_or_default() {
                sent += 1;
                let Some(left) = number(b.get("remaining_fraction")) else {
                    continue;
                };
                let (window, used) = (window(b), clamp_percent((1.0 - left) * 100.0));
                let name = window.map_or(text(b.get("name")).unwrap_or_default(), |w| w.0);
                let title = [family, name]
                    .into_iter()
                    .filter(|part| !part.is_empty())
                    .collect::<Vec<_>>()
                    .join(" ");
                let key = text(b.get("id")).map_or_else(|| title.to_lowercase(), str::to_owned);
                if title.is_empty() || !keys.insert(key.clone()) {
                    continue;
                }
                let period = window.map(|w| w.1);
                // A date at or before 1970 stands for no reset. Nothing used and a whole 5 hours
                // ahead (the CLI takes some seconds): not started.
                let resets_at = date(b.get("reset_time")).filter(|at| {
                    let not_started = period == Some(SESSION)
                        && used == 0.0
                        && (at - now - SESSION).abs() <= 60.0;
                    *at > 0.0 && !not_started
                });
                let value = MetricValue::Limit {
                    used,
                    limit: 100.0,
                    unit: Unit::Percent,
                    resets_at,
                    period,
                };
                out.push(Metric::new(&key, &title, value));
            }
        }
        (!out.is_empty() || sent == 0).then_some(out)
    }

    /// "Gemini Models" is "Gemini".
    fn family(name: &str) -> &str {
        name.strip_suffix(" Models")
            .or_else(|| name.strip_suffix(" models"))
            .unwrap_or(name)
    }

    /// The window a limit's `window`, id or name says; none for one Heron does not know.
    fn window(bucket: &Object) -> Option<(&'static str, f64)> {
        let words = ["window", "id", "name"]
            .into_iter()
            .filter_map(|field| text(bucket.get(field)))
            .collect::<Vec<_>>()
            .join(" ")
            .to_lowercase();
        if words.contains("week") {
            return Some(("weekly", WEEK));
        }
        ["5h", "5-hour", "5 hour", "five", "session"]
            .iter()
            .any(|w| words.contains(w))
            .then_some(("5 hours", SESSION))
    }
}
