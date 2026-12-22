//! Reads loosely typed JSON the way the Swift app's `as?` casts do. A reply is a server's, so a
//! value of another type is a missing value and never an error.

use serde_json::{Map, Value};

pub type Object = Map<String, Value>;

pub fn object(v: Option<&Value>) -> Option<&Object> {
    v?.as_object()
}

pub fn text(v: Option<&Value>) -> Option<&str> {
    v?.as_str()
}

/// Swift reads the numbers 1 and 0 as a Bool too; any other number is not one.
pub fn flag(v: Option<&Value>) -> Option<bool> {
    match v? {
        Value::Bool(b) => Some(*b),
        Value::Number(n) if n.as_f64() == Some(1.0) => Some(true),
        Value::Number(n) if n.as_f64() == Some(0.0) => Some(false),
        _ => None,
    }
}

/// The objects of a list; an entry of another type is left out and hides no other. None when `v` is
/// no list, or has entries and none is an object: that is a broken reply, not an empty one.
pub fn objects(v: Option<&Value>) -> Option<Vec<&Object>> {
    let list = v?.as_array()?;
    let objects: Vec<&Object> = list.iter().filter_map(Value::as_object).collect();
    (!objects.is_empty() || list.is_empty()).then_some(objects)
}

/// A list of strings: one entry of another type and the whole cast fails, as in Swift.
pub fn texts(v: Option<&Value>) -> Option<Vec<&str>> {
    v?.as_array()?.iter().map(Value::as_str).collect()
}
