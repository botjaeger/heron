//! The C header and the built library agree. Unix only: it calls the system's `cc` and `nm`. On
//! Windows the C# test loads the library.
#![cfg(unix)]

use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::OnceLock;

/// The library, built here: `cargo test` alone builds only what a Rust test links. Built once: each
/// build replaces the file, and the two tests run at the same time.
fn library() -> &'static Path {
    static LIBRARY: OnceLock<PathBuf> = OnceLock::new();
    LIBRARY.get_or_init(|| {
        let target = Path::new(env!("CARGO_TARGET_TMPDIR")).parent().unwrap();
        run(Command::new(env!("CARGO"))
            .args(["build", "--locked", "--lib", "--manifest-path"])
            .arg(concat!(env!("CARGO_MANIFEST_DIR"), "/Cargo.toml"))
            .arg("--target-dir")
            .arg(target));
        target.join("debug").join(if cfg!(target_os = "macos") {
            "libheron_core.dylib"
        } else {
            "libheron_core.so"
        })
    })
}

fn run(command: &mut Command) -> String {
    let out = command.output().unwrap();
    let error = String::from_utf8_lossy(&out.stderr);
    assert!(out.status.success(), "{command:?}: {error}");
    String::from_utf8(out.stdout).unwrap()
}

#[test]
fn the_header_compiles_in_c_and_links() {
    let here = Path::new(env!("CARGO_MANIFEST_DIR"));
    let library = library();
    let folder = library.parent().unwrap();
    let program = Path::new(env!("CARGO_TARGET_TMPDIR")).join("header-test");
    run(Command::new("cc")
        .args(["-std=c99", "-Wall", "-Wextra", "-Werror", "-pedantic", "-I"])
        .arg(here.join("include"))
        .arg(here.join("tests/header.c"))
        .arg(library)
        .arg(format!("-Wl,-rpath,{}", folder.display()))
        .arg("-o")
        .arg(&program));
    let said = run(&mut Command::new(&program));
    assert_eq!(
        said,
        format!("{} {{\"ok\":\"23%\"}}\n", env!("CARGO_PKG_VERSION"))
    );
}

#[test]
fn only_the_three_functions_are_exported() {
    let dynamic = if cfg!(target_os = "macos") {
        "-U"
    } else {
        "-D"
    };
    let listed = run(Command::new("nm")
        .args(["-g", "--defined-only", dynamic])
        .arg(library()));
    let mut names: Vec<&str> = listed
        .lines()
        .filter_map(|l| l.split_whitespace().last())
        .map(|n| n.strip_prefix('_').unwrap_or(n))
        .collect();
    names.sort_unstable();
    assert_eq!(
        names,
        ["heron_core_call", "heron_core_free", "heron_core_version"]
    );
}
