//! Local days, calendar months and the two ways Heron writes a time (`AIDuration`).
//! A date is seconds since 1970, as a double.

use std::sync::OnceLock;

use jiff::civil::Date;
use jiff::tz::{TimeZone, TimeZoneDatabase};
use jiff::{Span, Timestamp, ToSpan, ZonedDateTime};
use serde::Deserialize;

pub const DAY: f64 = 86400.0;
/// Swift's `Date.distantFuture` (1 January 4001).
pub const DISTANT_FUTURE: f64 = 64_092_211_200.0;

pub const MONTHS: [&str; 12] = [
    "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
];
const WEEKDAYS: [&str; 7] = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];

/// The Gregorian calendar repeats every 400 years (a whole number of weeks). jiff stops at the
/// year 9999, and a server can send a later date: those are moved by whole cycles, never refused.
const CYCLE: i64 = 146_097 * 86400;
const JIFF_SAFE: std::ops::Range<i64> = -62_000_000_000..220_000_000_000;
/// 2000-01-01, where moved dates land.
const CYCLE_START: i64 = 946_684_800;
/// No date is further away than this; it keeps every sum here inside an i64.
const FARTHEST: f64 = 1e16;

/// Midnight UTC of a day as seconds since 1970; none when there is no such day.
pub fn utc_seconds(year: i64, month: i64, day: i64) -> Option<i64> {
    let date = Date::new(
        year.try_into().ok()?,
        month.try_into().ok()?,
        day.try_into().ok()?,
    )
    .ok()?;
    Some(
        date.to_zoned_datetime(TimeZone::UTC)
            .ok()?
            .timestamp()
            .as_second(),
    )
}

/// "yyyy-MM-dd" in UTC (ChatGPT's analytics days).
pub fn utc_day(at: f64) -> String {
    let m = Zone(TimeZone::UTC).moment(at);
    let d = m.local.date();
    format!("{:04}-{:02}-{:02}", m.year(), d.month(), d.day())
}

/// A date in a time zone: `local` is it, moved by whole calendar cycles into the years jiff knows.
struct Moment {
    local: ZonedDateTime,
    cycles: i64,
    fraction: f64,
}

impl Moment {
    fn seconds(&self) -> f64 {
        (self.local.timestamp().as_second() + self.cycles * CYCLE) as f64 + self.fraction
    }
    fn year(&self) -> i64 {
        i64::from(self.local.year()) + 400 * self.cycles
    }
    fn is_same_day(&self, other: &Moment) -> bool {
        self.cycles == other.cycles && self.local.date() == other.local.date()
    }
    /// The same wall clock time later; a time the clocks skip moves on by the skipped hour.
    fn adding(&self, span: Span, cycles: i64) -> Moment {
        Moment {
            local: self
                .local
                .checked_add(span)
                .unwrap_or_else(|_| self.local.clone()),
            cycles: self.cycles + cycles,
            fraction: self.fraction,
        }
    }
    fn adding_months(&self, months: i64) -> Moment {
        self.adding((months % 4800).months(), months / 4800)
    }
}

#[derive(Clone, Debug, Deserialize)]
#[serde(try_from = "String")]
pub struct Zone(TimeZone);

impl TryFrom<String> for Zone {
    type Error = String;
    fn try_from(name: String) -> Result<Self, String> {
        // The database compiled into this library, never the computer's files.
        static BUNDLED: OnceLock<TimeZoneDatabase> = OnceLock::new();
        let zones = BUNDLED.get_or_init(TimeZoneDatabase::bundled);
        zones
            .get(&name)
            .map(Zone)
            .map_err(|_| format!("unknown time zone `{name}`"))
    }
}

impl Zone {
    fn moment(&self, at: f64) -> Moment {
        let at = at.clamp(-FARTHEST, FARTHEST);
        let seconds = at.floor() as i64;
        let cycles = if JIFF_SAFE.contains(&seconds) {
            0
        } else {
            (seconds - CYCLE_START).div_euclid(CYCLE)
        };
        Moment {
            local: Timestamp::from_second(seconds - cycles * CYCLE)
                .unwrap_or(Timestamp::UNIX_EPOCH)
                .to_zoned_datetime(self.0.clone()),
            cycles,
            fraction: at - at.floor(),
        }
    }

    pub fn start_of_day(&self, at: f64) -> f64 {
        let m = self.moment(at);
        let local = m.local.start_of_day().unwrap_or(m.local);
        Moment {
            local,
            cycles: m.cycles,
            fraction: 0.0,
        }
        .seconds()
    }

    pub fn next_day(&self, start: f64) -> f64 {
        self.moment(start).adding(1.day(), 0).seconds()
    }

    /// Whole calendar days between two midnights.
    pub fn days_between(&self, from: f64, to: f64) -> i64 {
        let (a, b) = (self.moment(from), self.moment(to));
        let whole = |m: &Moment| {
            let day = m.local.date().to_zoned_datetime(TimeZone::UTC);
            day.map_or(0, |d| d.timestamp().as_second()) / 86400 + m.cycles * (CYCLE / 86400)
        };
        whole(&b) - whole(&a)
    }
}

/// How the user writes a time and a day. The words are always English.
#[derive(Clone, Copy, Deserialize, PartialEq)]
pub enum Clock {
    #[serde(rename = "24h")]
    H24,
    #[serde(rename = "12h")]
    H12,
}

#[derive(Clone, Copy, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub enum Dates {
    MonthDay,
    DayMonth,
}

#[derive(Clone, Deserialize)]
pub struct Style {
    pub zone: Zone,
    pub clock: Clock,
    pub dates: Dates,
}

/// The countdown: the two largest units, rounded up to the minute ("4h 12m", "2d 5h", "3mo 17d").
pub fn text(from: f64, to: f64, zone: &Zone) -> Option<String> {
    let seconds = to - from;
    if !seconds.is_finite() || seconds <= 0.0 {
        return None;
    }
    let end = from + (seconds / 60.0).ceil() * 60.0;
    let start = zone.moment(from);
    // Whole years first, then months from there, as Swift's Calendar counts them (it matters from
    // 29 February). Each estimate from the dates is at most one too many.
    let last = zone.moment(end);
    let mut years = last.year() - start.year();
    while years > 0 && start.adding_months(years * 12).seconds() > end {
        years -= 1;
    }
    let after_years = start.adding_months(years * 12);
    let month = |m: &Moment| m.year() * 12 + i64::from(m.local.month());
    let mut months = month(&last) - month(&after_years);
    while months > 0 && after_years.adding_months(months).seconds() > end {
        months -= 1;
    }
    let months_end = after_years.adding_months(months).seconds();
    let minutes = ((end - months_end) / 60.0).round() as i64;
    let parts = [
        (years, "y"),
        (months, "mo"),
        (minutes / 1440, "d"),
        (minutes % 1440 / 60, "h"),
        (minutes % 60, "m"),
    ];
    let first = parts.iter().position(|p| p.0 > 0)?;
    let shown: Vec<String> = parts[first..]
        .iter()
        .take(2)
        .filter(|p| p.0 > 0)
        .map(|p| format!("{}{}", p.0, p.1))
        .collect();
    Some(shown.join(" "))
}

/// A row's reset text: the countdown ("4d 18h"), or the clock ("16:00", "Wed 16:00", "Nov 30");
/// "soon" once passed.
pub fn reset(at: f64, absolute: bool, now: f64, style: &Style) -> Option<String> {
    if at <= now + 5.0 * 60.0 {
        return Some("soon".into());
    }
    if !absolute {
        return text(now, at, &style.zone);
    }
    let m = style.zone.moment(at);
    let clock = clock_text(&m.local, style);
    Some(if m.is_same_day(&style.zone.moment(now)) {
        clock
    } else if at - now < 7.0 * DAY {
        let day = m.local.weekday().to_monday_zero_offset();
        format!("{} {clock}", WEEKDAYS[day as usize])
    } else {
        let (month, day) = (MONTHS[m.local.month() as usize - 1], m.local.day());
        match style.dates {
            Dates::MonthDay => format!("{month} {day}"),
            Dates::DayMonth => format!("{day} {month}"),
        }
    })
}

fn clock_text(t: &ZonedDateTime, style: &Style) -> String {
    let (hour, minute) = (t.hour(), t.minute());
    if style.clock == Clock::H24 {
        return format!("{hour:02}:{minute:02}");
    }
    let half = match (hour < 12, style.dates) {
        (true, Dates::MonthDay) => "AM",
        (false, Dates::MonthDay) => "PM",
        (true, Dates::DayMonth) => "am",
        (false, Dates::DayMonth) => "pm",
    };
    // A narrow no-break space, as macOS writes it.
    format!("{}:{minute:02}\u{202f}{half}", (hour + 11) % 12 + 1)
}
