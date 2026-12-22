//! The C interface of `heron_core::call` (include/heron_core.h).

use std::ffi::{CStr, CString, c_char};
use std::panic::{AssertUnwindSafe, catch_unwind};

const VERSION: &CStr =
    match CStr::from_bytes_with_nul(concat!(env!("CARGO_PKG_VERSION"), "\0").as_bytes()) {
        Ok(version) => version,
        Err(_) => unreachable!(),
    };

/// Answers a request (see `heron_core::call`). Never NULL; the caller gives the answer back to
/// `heron_core_free`.
///
/// # Safety
/// `request_utf8` is NULL or a NUL-terminated string that stays valid during the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn heron_core_call(request_utf8: *const c_char) -> *mut c_char {
    let answer = guarded(|| {
        if request_utf8.is_null() {
            return error("the request is NULL");
        }
        // SAFETY: not NULL, and the caller promises a NUL-terminated string.
        match unsafe { CStr::from_ptr(request_utf8) }.to_str() {
            Ok(request) => call(request),
            Err(_) => error("the request is not UTF-8"),
        }
    });
    // JSON escapes a NUL character, so an answer never holds one.
    CString::new(answer).unwrap_or_default().into_raw()
}

/// Frees an answer of `heron_core_call`. NULL is allowed.
///
/// # Safety
/// `response` is NULL or an answer of `heron_core_call` that was not freed before.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn heron_core_free(response: *mut c_char) {
    if !response.is_null() {
        // SAFETY: `heron_core_call` made it with `into_raw`, and the caller frees it once.
        drop(unsafe { CString::from_raw(response) });
    }
}

/// The library's version ("0.1.0"). Static: not freed.
#[unsafe(no_mangle)]
pub extern "C" fn heron_core_version() -> *const c_char {
    VERSION.as_ptr()
}

fn call(request: &str) -> String {
    #[cfg(any(test, feature = "panic-test"))]
    if request.contains("\"test.panic\"") {
        panic!("a test asked for it");
    }
    logic::call(request)
}

fn error(text: &str) -> String {
    format!("{{\"error\":\"{text}\"}}")
}

/// A panic is a defect in Heron, and must not unwind into a caller that is not Rust.
fn guarded(work: impl FnOnce() -> String) -> String {
    catch_unwind(AssertUnwindSafe(work)).unwrap_or_else(|_| error("a panic inside heron_core"))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ask(request: *const c_char) -> String {
        // SAFETY: every test gives NULL or a C string literal, and frees the answer once.
        unsafe {
            let answer = heron_core_call(request);
            assert!(!answer.is_null());
            let text = CStr::from_ptr(answer).to_str().unwrap().to_owned();
            heron_core_free(answer);
            text
        }
    }

    #[test]
    fn a_request_is_answered() {
        let request = c"{\"op\":\"format.percent\",\"input\":{\"fraction\":0.234}}";
        assert_eq!(ask(request.as_ptr()), r#"{"ok":"23%"}"#);
    }

    #[test]
    fn null_bad_utf8_and_empty_are_errors() {
        assert_eq!(ask(std::ptr::null()), r#"{"error":"the request is NULL"}"#);
        assert_eq!(
            ask(c"\xff\xfe".as_ptr()),
            r#"{"error":"the request is not UTF-8"}"#
        );
        assert!(ask(c"".as_ptr()).starts_with(r#"{"error":"bad request"#));
        // SAFETY: NULL is allowed.
        unsafe { heron_core_free(std::ptr::null_mut()) };
    }

    #[test]
    fn a_panic_is_an_error_answer() {
        assert_eq!(
            ask(c"{\"op\":\"test.panic\"}".as_ptr()),
            r#"{"error":"a panic inside heron_core"}"#
        );
    }
}
