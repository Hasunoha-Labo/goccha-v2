//! `map`, with which the World Studio takes the land from the game and turns old saves into
//! today's format.
use std::path::Path;
use std::process::{Command, Output};

const SAVED: &str = "../../client/explore/tests/maps/studio-land.json";
const HOUSE: &str = "../../client/explore/tests/maps/studio-house.json";
const TODAY: &str = include_str!("../../../client/explore/tests/maps/land.json");
const KEPT: &str = include_str!("../../map/land.json");

fn map(folder: &Path, args: &[&str]) -> Output {
    let mut tool = Command::new(env!("CARGO_BIN_EXE_map"));
    tool.current_dir(folder).args(args).output().unwrap()
}

fn said(output: &Output, ok: bool) -> (String, String) {
    assert_eq!(output.status.success(), ok, "{output:?}");
    let text = |bytes: &[u8]| String::from_utf8(bytes.to_vec()).unwrap();
    (text(&output.stdout), text(&output.stderr))
}

#[test]
fn the_land_is_written_out_and_a_stale_copy_is_found() {
    let dir = tempfile::tempdir().unwrap();
    std::fs::create_dir_all(dir.path().join("crates/map")).unwrap();
    let run = |command| map(dir.path(), &[command, "copy/of/it"]);
    let file = |name: &str| dir.path().join(name);
    said(&run("land"), true);
    let written = |name: &str| std::fs::read(file(name)).unwrap();
    assert!(written("crates/map/land.json") == KEPT.as_bytes());
    assert!(written("copy/of/it/land.json") == KEPT.as_bytes());
    let bytes = written("copy/of/it/land.bin");
    assert_eq!(bytes.len(), 1537 * 1537 + 2 * 1536 * 1536);
    said(&run("check"), true);

    for name in ["copy/of/it/land.json", "copy/of/it/land.bin"] {
        let whole = written(name);
        let mut stale = whole.clone();
        *stale.last_mut().unwrap() ^= 1;
        std::fs::write(file(name), stale).unwrap();
        let (_, error) = said(&run("check"), false);
        assert!(error.contains("is stale"), "{error}");
        std::fs::remove_file(file(name)).unwrap();
        said(&run("check"), false);
        std::fs::write(file(name), whole).unwrap();
    }
    said(&run("check"), true);
}

#[test]
fn an_old_save_is_printed_in_todays_format_or_refused_with_its_reason() {
    let convert = |file: &str| map(Path::new("."), &["convert", file]);
    let (printed, error) = said(&convert(SAVED), true);
    assert_eq!((printed.as_str(), error.as_str()), (TODAY, ""));

    let house: goccha_definitions::Value = std::fs::read_to_string(HOUSE).unwrap().parse().unwrap();
    let cells = house["cells"].as_array().unwrap();
    let first = cells.iter().find(|row| row[3].as_i64() > Some(5)).unwrap();
    let (printed, error) = said(&convert(HOUSE), false);
    let expected = format!("refused: not_yet at {}, {}\n", first[0], first[1]);
    assert_eq!((printed.as_str(), error), ("", expected));

    let dir = tempfile::tempdir().unwrap();
    let bare = dir.path().join("bare.json");
    std::fs::write(&bare, [0xff]).unwrap();
    let (_, error) = said(&convert(bare.to_str().unwrap()), false);
    assert_eq!(error, "refused: unreadable\n");
    said(&convert("no such file"), false);
}

#[test]
fn anything_else_is_answered_with_how_to_use_it() {
    for args in [
        &[][..],
        &["land"],
        &["convert"],
        &["other", "x"],
        &["land", "a", "b"],
    ] {
        let (_, error) = said(&map(Path::new("."), args), false);
        assert!(error.starts_with("usage: map"), "{args:?}: {error}");
    }
}
