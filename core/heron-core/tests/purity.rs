//! The core gets the time, the zone and every value from its caller: a search of its source for
//! the ways to a clock, a file, the network or the environment.

const FORBIDDEN: [&str; 15] = [
    // All of it: `std::time::UNIX_EPOCH.elapsed()` reads the clock, also under another name.
    "std::time",
    "SystemTime",
    "Instant",
    "::fs",
    "::net",
    "::env",
    "::process",
    "::thread",
    "::io",
    // A list of imports would hide the names above.
    "std::{",
    // jiff's own clock, system zone and zone files.
    "::now",
    "::system",
    "TimeZone::get",
    "jiff::tz::db",
    "include_",
];

#[test]
fn the_source_reaches_nothing_outside() {
    let source = concat!(env!("CARGO_MANIFEST_DIR"), "/src");
    let mut files = 0;
    for entry in std::fs::read_dir(source).unwrap() {
        let path = entry.unwrap().path();
        assert!(path.is_file(), "search {} too", path.display());
        files += 1;
        for (i, line) in std::fs::read_to_string(&path).unwrap().lines().enumerate() {
            for word in FORBIDDEN {
                let place = format!("{}:{}", path.display(), i + 1);
                assert!(!line.contains(word), "{place} uses {word}: {line}");
            }
        }
    }
    assert!(files > 5, "only {files} files searched");
}

/// jiff's default features read the system's zone and zone files.
#[test]
fn jiff_keeps_its_system_features_off() {
    let manifest = include_str!("../Cargo.toml");
    let jiff = manifest.lines().find(|l| l.starts_with("jiff = ")).unwrap();
    assert!(jiff.contains("default-features = false"), "{jiff}");
    for feature in ["tz-system", "tzdb-zoneinfo", "tzdb-concatenated"] {
        assert!(!jiff.contains(feature), "{jiff}");
    }
}
