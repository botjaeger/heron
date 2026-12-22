//! When a value turns red (`Warnings`). One home for every threshold.

use serde::{Deserialize, Serialize};

use crate::time::DAY;

/// Too hot, in °C.
const HOT_CELSIUS: f64 = 90.0;
/// Under this much free space the system disk is nearly full.
const NEARLY_FULL_BYTES: u64 = 10_000_000_000;
/// Over this share used it is nearly full too.
const NEARLY_FULL_USED: f64 = 0.95;
/// Busy: at or over this load for the whole last minute.
const BUSY_LOAD: f64 = 0.9;
/// Fans near full speed: on average at or over this share of their maximum.
const FANS_NEAR_MAX: f64 = 0.9;
/// Fans idling: on average under this share of their maximum.
const FANS_IDLE_BELOW: f64 = 0.3;
/// Below this and running on the battery.
const LOW_BATTERY: f64 = 0.2;
/// A limit reset that runs out within a week: use it or lose it.
const RESET_SOON: f64 = 7.0 * DAY;
/// The full scale of a temperature's mini bar (a scale, not a warning).
const BAR_SCALE_CELSIUS: f64 = 110.0;

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Thresholds {
    hot_celsius: f64,
    nearly_full_bytes: u64,
    nearly_full_used: f64,
    busy_load: f64,
    fans_near_max: f64,
    fans_idle_below: f64,
    low_battery: f64,
    reset_soon: f64,
    bar_scale_celsius: f64,
}

pub const THRESHOLDS: Thresholds = Thresholds {
    hot_celsius: HOT_CELSIUS,
    nearly_full_bytes: NEARLY_FULL_BYTES,
    nearly_full_used: NEARLY_FULL_USED,
    busy_load: BUSY_LOAD,
    fans_near_max: FANS_NEAR_MAX,
    fans_idle_below: FANS_IDLE_BELOW,
    low_battery: LOW_BATTERY,
    reset_soon: RESET_SOON,
    bar_scale_celsius: BAR_SCALE_CELSIUS,
};

pub fn is_hot(celsius: f64) -> bool {
    celsius >= HOT_CELSIUS
}

/// Over 95% used, or under 10 GB free, whichever comes first.
pub fn is_nearly_full(total: u64, available: u64) -> bool {
    let used = total.saturating_sub(available);
    let share = if total == 0 {
        0.0
    } else {
        used as f64 / total as f64
    };
    share > NEARLY_FULL_USED || available < NEARLY_FULL_BYTES
}

/// Where a volume turns nearly full, as a share used: 95%, or earlier when 10 GB is less.
pub fn nearly_full_fraction(total: u64) -> f64 {
    if total == 0 {
        return NEARLY_FULL_USED;
    }
    // A volume under 10 GB is nearly full from the start: 0, never a negative share.
    (1.0 - NEARLY_FULL_BYTES as f64 / total as f64).clamp(0.0, NEARLY_FULL_USED)
}

pub fn is_busy(lowest_last_minute: Option<f64>) -> bool {
    lowest_last_minute.unwrap_or(0.0) >= BUSY_LOAD
}

#[derive(Deserialize)]
pub struct Fan {
    rpm: f64,
    #[serde(rename = "maxRPM")]
    max_rpm: f64,
}

fn average(values: impl Iterator<Item = f64>) -> Option<f64> {
    let (sum, n) = values.fold((0.0, 0u32), |(sum, n), v| (sum + v, n + 1));
    (n > 0).then(|| sum / f64::from(n))
}

/// Average share of each fan's maximum; none when no fan reports a maximum.
fn fan_fraction(fans: &[Fan]) -> Option<f64> {
    let rated = fans.iter().filter(|f| f.max_rpm > 0.0);
    average(rated.map(|f| f.rpm / f.max_rpm))
}

pub fn fans_at_max(fans: &[Fan]) -> bool {
    fan_fraction(fans).unwrap_or(0.0) >= FANS_NEAR_MAX
}

/// Stopped, or on average under 30% of their maximum. Not a warning.
pub fn fans_idle(fans: &[Fan]) -> bool {
    match average(fans.iter().map(|f| f.rpm)) {
        Some(rpm) if rpm > 0.0 => fan_fraction(fans).is_some_and(|f| f < FANS_IDLE_BELOW),
        _ => true,
    }
}

pub fn is_low(present: bool, on_ac: bool, percent: f64) -> bool {
    present && !on_ac && percent < LOW_BATTERY
}

pub fn is_reset_expiring_soon(date: Option<f64>, now: f64) -> bool {
    date.is_some_and(|d| d - now <= RESET_SOON)
}
