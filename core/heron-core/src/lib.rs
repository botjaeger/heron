//! Heron's logic: provider replies, pace, the urgency board, limit resets, alerts and number
//! formatting. Pure: no network, no files, no clock and no environment; the caller gives the time
//! and the time zone. The Swift app (Sources/HeronCore) is the source of truth for every rule.
#![forbid(unsafe_code)]

mod alerts;
mod format;
mod json;
mod models;
mod ops;
mod pace;
mod parse;
mod providers;
mod reset_plan;
mod time;
mod warnings;

pub use ops::{call, names};
