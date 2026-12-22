//! `AIParse`: numbers and dates from a server.

use serde_json::Value;

use crate::time::utc_seconds;

/// The largest magnitude a server number may have; anything bigger (or NaN, or infinite) is not a
/// reading and is dropped.
const MAX_MAGNITUDE: f64 = 1e15;

/// Swift's `CharacterSet.whitespaces`: no line breaks, and the zero width space counts.
fn is_space(c: char) -> bool {
    matches!(
        c,
        '\t' | ' ' | '\u{a0}' | '\u{1680}' | '\u{2000}'
            ..='\u{200b}' | '\u{202f}' | '\u{205f}' | '\u{3000}'
    )
}

fn in_range(d: f64) -> Option<f64> {
    (d.is_finite() && d.abs() <= MAX_MAGNITUDE).then_some(d)
}

/// A number (not a Bool) or a numeric string; finite and within `MAX_MAGNITUDE`, else none.
pub fn number(v: Option<&Value>) -> Option<f64> {
    match v? {
        Value::Number(n) => in_range(n.as_f64()?),
        Value::String(s) => in_range(s.trim_matches(is_space).parse().ok()?),
        _ => None,
    }
}

/// A whole number from an already rounded one; none for NaN, infinity or a value outside i64.
pub fn int(rounded: f64) -> Option<i64> {
    (rounded > -9.2e18 && rounded < 9.2e18).then_some(rounded as i64)
}

/// A Retry-After value: delta-seconds ("120") or an HTTP-date ("Wed, 21 Oct 2026 07:28:00 GMT").
pub fn retry_after(value: Option<&str>, now: f64) -> Option<f64> {
    let v = value?.trim_matches(is_space);
    if let Ok(seconds) = v.parse::<f64>()
        && seconds.is_finite()
    {
        return Some(seconds.max(0.0));
    }
    http_date(v).map(|at| (at - now).max(0.0))
}

/// ISO 8601 (with or without fractions), or a number of seconds (below 1e10) or milliseconds.
pub fn date(v: Option<&Value>) -> Option<f64> {
    let n = match v? {
        // No trim here: Swift's `Double(" 5")` is nil.
        Value::String(s) => match iso(s) {
            Some(at) => return Some(at),
            None => in_range(s.parse().ok()?)?,
        },
        other => number(Some(other))?,
    };
    Some(if n.abs() < 1e10 { n } else { n / 1000.0 })
}

pub fn clamp_percent(v: f64) -> f64 {
    v.clamp(0.0, 100.0)
}

/// "self_serve" -> "Self Serve".
pub fn title_cased(s: &str) -> String {
    let words: Vec<String> = s
        .split('_')
        .filter(|w| !w.is_empty())
        .map(upper_first)
        .collect();
    words.join(" ")
}

pub fn upper_first(s: &str) -> String {
    let mut rest = s.chars();
    rest.next()
        .map_or(String::new(), |c| c.to_uppercase().chain(rest).collect())
}

/// Reads a text from its start, piece by piece.
struct Scanner<'a>(&'a str);

impl Scanner<'_> {
    /// One to `most` digits.
    fn digits(&mut self, most: usize) -> Option<i64> {
        let n = self
            .0
            .bytes()
            .take(most)
            .take_while(u8::is_ascii_digit)
            .count();
        let (digits, rest) = self.0.split_at(n);
        self.0 = rest;
        digits.parse().ok()
    }

    fn skip(&mut self, c: char) -> Option<()> {
        self.0 = self.0.strip_prefix(c)?;
        Some(())
    }

    fn skip_word(&mut self, word: &str) -> bool {
        let found = self
            .0
            .get(..word.len())
            .is_some_and(|w| w.eq_ignore_ascii_case(word));
        if found {
            self.0 = &self.0[word.len()..];
        }
        found
    }

    /// Hours, minutes and seconds ("07:28:00") as seconds.
    fn clock(&mut self, last_hour: i64) -> Option<i64> {
        let hour = self.digits(2)?;
        self.skip(':')?;
        let minute = self.digits(2)?;
        self.skip(':')?;
        let second = self.digits(2)?;
        (hour <= last_hour && minute <= 59 && second <= 59)
            .then_some(hour * 3600 + minute * 60 + second)
    }

    /// "Z", "GMT", "UTC", "+05:30", "+0530" or "+05", as seconds east of UTC.
    fn zone(&mut self) -> Option<i64> {
        let named = self.skip_word("GMT") || self.skip_word("UTC") || self.skip_word("Z");
        let sign = match self.0.chars().next() {
            Some('+') => 1,
            Some('-') => -1,
            _ => return named.then_some(0),
        };
        self.0 = &self.0[1..];
        let hours = self.digits(2)?;
        let _ = self.skip(':');
        let minutes = self.digits(2).filter(|m| *m <= 59).unwrap_or(0);
        (hours <= 23).then_some(sign * (hours * 3600 + minutes * 60))
    }
}

/// An ISO 8601 date with a time and a zone. As Apple's formatter does: a fraction is cut to
/// milliseconds, "24:00" is the next midnight, and a day its month does not have rolls on
/// (30 February is 2 March).
fn iso(s: &str) -> Option<f64> {
    let mut p = Scanner(s.trim_start_matches(is_space));
    let year = p.digits(4)?;
    p.skip('-')?;
    let month = p.digits(2)?;
    p.skip('-')?;
    let day = p.digits(2)?;
    p.skip('T')?;
    let clock = p.clock(24)?;
    let mut fraction = 0.0;
    if p.skip('.').is_some() {
        let n = p.0.bytes().take_while(u8::is_ascii_digit).count();
        let (digits, rest) = p.0.split_at(n);
        let millis: f64 = digits.get(..3).unwrap_or(digits).parse().ok()?;
        fraction = millis / 10f64.powi(n.min(3) as i32);
        p.0 = rest;
    }
    p.0 = p.0.trim_start_matches(is_space);
    let zone = p.zone()?;
    if !(1..=31).contains(&day) {
        return None;
    }
    let first = utc_seconds(year, month, 1)?;
    Some((first + (day - 1) * 86400 + clock - zone) as f64 + fraction)
}

/// "Wed, 21 Oct 2026 07:28:00 GMT". The weekday is not checked against the date, as in Swift.
fn http_date(s: &str) -> Option<f64> {
    let parts: Vec<&str> = s.split(is_space).filter(|p| !p.is_empty()).collect();
    let [weekday, day, month, year, clock, zone] = parts[..] else {
        return None;
    };
    let weekday = weekday.trim_end_matches(',').to_ascii_lowercase();
    if !["mon", "tue", "wed", "thu", "fri", "sat", "sun"].contains(&weekday.as_str()) {
        return None;
    }
    let month = crate::time::MONTHS
        .iter()
        .position(|m| m.eq_ignore_ascii_case(month))? as i64
        + 1;
    let whole = |s: &str, most: usize| {
        let mut p = Scanner(s);
        p.digits(most).filter(|_| p.0.is_empty())
    };
    let midnight = utc_seconds(whole(year, 4)?, month, whole(day, 2)?)?;
    let (mut clock, mut zone) = (Scanner(clock), Scanner(zone));
    let at = midnight + clock.clock(23)? - zone.zone()?;
    (clock.0.is_empty() && zone.0.is_empty()).then_some(at as f64)
}

/// "Weekly", "5 hours and Weekly", "5 hours, Weekly and Fable".
pub fn list(parts: &[&str]) -> String {
    match parts {
        [] => String::new(),
        [one] => (*one).into(),
        [first @ .., last] => format!("{} and {last}", first.join(", ")),
    }
}
