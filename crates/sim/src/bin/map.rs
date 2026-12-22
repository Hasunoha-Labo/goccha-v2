//! What the World Studio takes from the game: the land maps are drawn on, and old saves in today's
//! format. Everything written is the same for the same source.
use goccha_sim::explore::{map::Map, map_land};
use std::{env, error::Error, fs, path::Path, process::ExitCode};

const USAGE: &str = "usage: map land <folder> | map check <folder> | map convert <file>";
/// The part of the land kept in the repository; a test compares it with the generator.
const KEPT: &str = "crates/map/land.json";

fn main() -> ExitCode {
    let args: Vec<_> = env::args().skip(1).collect();
    let args: Vec<_> = args.iter().map(String::as_str).collect();
    let done = match args[..] {
        ["land", folder] => write(Path::new(folder)),
        ["check", folder] => check(Path::new(folder)),
        ["convert", file] => convert(Path::new(file)),
        _ => Err(USAGE.into()),
    };
    match done {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("{error}");
            ExitCode::FAILURE
        }
    }
}

fn write(folder: &Path) -> Result<(), Box<dyn Error>> {
    let land = map_land();
    fs::create_dir_all(folder)?;
    fs::write(folder.join("land.json"), land.manifest())?;
    fs::write(folder.join("land.bin"), land.bytes())?;
    fs::write(KEPT, land.manifest())?;
    println!("land {} in {}", land.fingerprint(), folder.display());
    Ok(())
}

/// For a copy of the export somebody else keeps, such as the studio's.
fn check(folder: &Path) -> Result<(), Box<dyn Error>> {
    let land = map_land();
    for (file, now) in [
        ("land.json", land.manifest().into_bytes()),
        ("land.bin", land.bytes()),
    ] {
        if fs::read(folder.join(file))? != now {
            return Err(format!("{file} is stale: the land is {} now", land.fingerprint()).into());
        }
    }
    println!("land {} is up to date", land.fingerprint());
    Ok(())
}

fn convert(file: &Path) -> Result<(), Box<dyn Error>> {
    let map = Map::read(&fs::read(file)?).map_err(|refusal| match refusal.at {
        Some(at) => format!("refused: {} at {}, {}", refusal.reason.code(), at.x, at.y),
        None => format!("refused: {}", refusal.reason.code()),
    })?;
    println!("{}", map.write());
    Ok(())
}
