//! Every number Heron shows (`Format`), so units look the same everywhere. A number too large for
//! an i64 stops at its end.

use serde::Deserialize;

#[derive(Clone, Copy, Default, Deserialize, PartialEq)]
#[serde(rename_all = "lowercase")]
pub enum TemperatureUnit {
    #[default]
    Celsius,
    Fahrenheit,
}

/// 0.234 -> "23%"
pub fn percent(fraction: f64) -> String {
    format!("{}%", (fraction.clamp(0.0, 1.0) * 100.0).round() as i64)
}

/// 19_537_000_000 -> "18.2 GB" (binary units).
pub fn bytes(value: u64) -> String {
    let value = value as f64;
    let gb = value / 1_073_741_824.0;
    if gb >= 1000.0 {
        return format!("{:.1} TB", gb / 1024.0);
    }
    if gb >= 100.0 {
        return format!("{gb:.0} GB");
    }
    if gb >= 1.0 {
        return format!("{gb:.1} GB");
    }
    let mb = value / 1_048_576.0;
    if mb >= 1.0 {
        return format!("{mb:.0} MB");
    }
    format!("{:.0} KB", value / 1024.0)
}

/// Disk sizes use decimal units ("994 GB").
pub fn disk_bytes(value: u64) -> String {
    let gb = value as f64 / 1e9;
    if gb >= 1000.0 {
        return format!("{:.1} TB", gb / 1000.0);
    }
    format!("{gb:.0} GB")
}

/// Throughput: "8.4 MB/s", "312 KB/s". With `bits`, "67 Mb/s".
pub fn rate(bytes_per_second: f64, bits: bool) -> String {
    let (value, unit) = if bits {
        (bytes_per_second * 8.0, "b/s")
    } else {
        (bytes_per_second, "B/s")
    };
    if value < 1e3 {
        format!("{value:.0} {unit}")
    } else if value < 1e6 {
        format!("{:.0} K{unit}", value / 1e3)
    } else if value < 1e7 {
        format!("{:.1} M{unit}", value / 1e6)
    } else if value < 1e9 {
        format!("{:.0} M{unit}", value / 1e6)
    } else {
        format!("{:.1} G{unit}", value / 1e9)
    }
}

pub fn temperature(celsius: f64, unit: TemperatureUnit) -> String {
    format!("{}°", converted(celsius, unit).round() as i64)
}

/// °C to the display unit. Every stored temperature is in °C.
pub fn converted(celsius: f64, to: TemperatureUnit) -> f64 {
    match to {
        TemperatureUnit::Celsius => celsius,
        TemperatureUnit::Fahrenheit => celsius * 9.0 / 5.0 + 32.0,
    }
}

/// The display unit to °C, for values the user types.
pub fn celsius(value: f64, from: TemperatureUnit) -> f64 {
    match from {
        TemperatureUnit::Celsius => value,
        TemperatureUnit::Fahrenheit => (value - 32.0) * 5.0 / 9.0,
    }
}

pub fn watts(value: f64) -> String {
    if value.abs() >= 10.0 {
        format!("{value:.0} W")
    } else {
        format!("{value:.1} W")
    }
}

/// 2400 -> "2,400 rpm". A comma, not a space: "Fans 4 351 rpm" read as four fans.
pub fn rpm(value: f64) -> String {
    let s = (value.round() as i64).max(0).to_string();
    match s.len() {
        ..=3 => format!("{s} rpm"),
        n => format!("{},{} rpm", &s[..n - 3], &s[n - 3..]),
    }
}

/// 310 -> "5h 10m"
pub fn minutes(value: i64) -> String {
    if value >= 60 {
        format!("{}h {}m", value / 60, value % 60)
    } else {
        format!("{value}m")
    }
}

pub fn uptime(since: f64, now: f64) -> String {
    let total = ((now - since) / 60.0) as i64;
    let (days, hours, mins) = (total / 1440, total % 1440 / 60, total % 60);
    if days > 0 {
        format!("{days}d {hours}h")
    } else if hours > 0 {
        format!("{hours}h {mins}m")
    } else {
        format!("{mins}m")
    }
}

pub fn gigahertz(mhz: f64) -> String {
    format!("{:.1} GHz", mhz / 1000.0)
}
