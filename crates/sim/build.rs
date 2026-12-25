//! Tells the builds that may share a journey: `SAVE_STAMP` is a hash of all sources the rules are
//! built from, so that a record opens only where it was written by the same ones. Nobody has to
//! number its format. The same everywhere, whatever the profile, the machine or the folder.
use std::collections::BTreeSet;
use std::path::{Path, PathBuf};
use std::{env, fs};

fn main() {
    let own = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap());
    let mut files = BTreeSet::new();
    add_crate(&own, &mut files);
    let root = own.join("../..").canonicalize().unwrap();
    // 128-bit FNV-1a of every path and text, each after its length.
    let mut hash = 0x6c62_272e_07bb_0142_62b8_2175_6295_c58d_u128;
    for file in &files {
        // A new file is only built once one of these names it, so the folders need no watching.
        println!("cargo:rerun-if-changed={}", file.display());
        let path = file.strip_prefix(&root).unwrap().to_str().unwrap();
        let text = fs::read_to_string(file).unwrap();
        for part in [path.replace('\\', "/"), text.replace("\r\n", "\n")] {
            let len = (part.len() as u64).to_le_bytes();
            for byte in len.into_iter().chain(part.bytes()) {
                hash = (hash ^ u128::from(byte)).wrapping_mul((1 << 88) + 0x13b);
            }
        }
    }
    println!("cargo:rustc-env=SAVE_STAMP={hash:032x}");
}

/// The sources of a crate and of the ones beside it that it is built from.
fn add_crate(dir: &Path, files: &mut BTreeSet<PathBuf>) {
    let dir = dir.canonicalize().unwrap();
    let manifest = dir.join("Cargo.toml");
    let text = fs::read_to_string(&manifest).unwrap();
    if !files.insert(manifest) {
        return;
    }
    add_sources(&dir.join("src"), files);
    let paths = text
        .lines()
        .filter_map(|line| line.split_once("path = \"")?.1.split_once('"'));
    for (path, _) in paths {
        if dir.join(path).join("Cargo.toml").is_file() {
            add_crate(&dir.join(path), files);
        }
    }
}

/// Without the files of tests, which are in no build that plays.
fn add_sources(dir: &Path, files: &mut BTreeSet<PathBuf>) {
    for entry in fs::read_dir(dir).unwrap() {
        let path = entry.unwrap().path();
        let name = path.file_name().unwrap().to_str().unwrap();
        if path.is_dir() && name != "tests" {
            add_sources(&path, files);
        } else if name.ends_with(".rs") && !name.ends_with("tests.rs") {
            files.insert(path);
        }
    }
}
