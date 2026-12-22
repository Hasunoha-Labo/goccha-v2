//! What the game says of the sample maps in `tools/map-samples`: whether a person can stand on each
//! cell. `tools/map_samples.py` writes the samples to standard input and keeps the answers.
//!
//! A sample goes the way a player's map goes, through [`Map::read`] and [`Land::draw`], and is
//! answered by [`Land::walkable`]. Nothing about the rules is written here.
use goccha_map::{Cell, GROUNDS, Land, Map, STANDING, Tile};
use serde::Deserialize;
use serde_json::{Value, json};
use std::collections::BTreeMap;
use std::error::Error;

#[derive(Deserialize)]
struct Sample {
    legend: Legend,
    land: Drawn,
    map: Value,
    outside: Vec<(i32, i32)>,
}

/// What each letter of a row stands for.
#[derive(Deserialize)]
struct Legend {
    ground: BTreeMap<char, String>,
    standing: BTreeMap<char, String>,
}

#[derive(Deserialize)]
struct Drawn {
    seed: u64,
    size: (i32, i32),
    start: (i32, i32),
    facing: (i32, i32),
    ground: Vec<String>,
    standing: Vec<String>,
    heights: Vec<Vec<u8>>,
}

type Answer<T> = Result<T, Box<dyn Error>>;

fn named<T: Copy>(
    known: &[(T, &str)],
    legend: &BTreeMap<char, String>,
    rows: &[String],
) -> Answer<Vec<T>> {
    let known: BTreeMap<char, T> = legend
        .iter()
        .map(|(letter, word)| {
            let found = known.iter().find(|(_, name)| name == word);
            Ok((*letter, found.ok_or(format!("no {word:?} in the game"))?.0))
        })
        .collect::<Answer<_>>()?;
    let one = |letter| {
        Ok(*known
            .get(&letter)
            .ok_or(format!("no {letter:?} in the legend"))?)
    };
    rows.concat().chars().map(one).collect()
}

fn answer(sample: Sample) -> Answer<Value> {
    let Sample {
        legend,
        land: drawn,
        mut map,
        outside,
    } = sample;
    let ground = named(&GROUNDS, &legend.ground, &drawn.ground)?;
    let standing = named(&STANDING, &legend.standing, &drawn.standing)?;
    let tiles = ground.into_iter().zip(standing);
    let (width, height) = drawn.size;
    let land = Land {
        seed: drawn.seed,
        width,
        height,
        tiles: tiles
            .map(|(ground, feature)| Tile { ground, feature })
            .collect(),
        heights: drawn.heights.concat(),
        start: Cell::new(drawn.start.0, drawn.start.1),
        facing: drawn.facing,
        sites: vec![],
        goods: vec![],
    };
    let cells = width as usize * height as usize;
    if land.tiles.len() != cells || land.heights.len() != cells + (width + height + 1) as usize {
        return Err("the rows do not fill the land".into());
    }
    map["land"]["fingerprint"] = land.fingerprint().into();
    let map = Map::read(map.to_string().as_bytes()).and_then(|map| land.draw(&map));
    let (after, _) = map.map_err(|no| match no.at {
        Some(at) => format!("{} at {}, {}", no.reason.code(), at.x, at.y),
        None => no.reason.code().into(),
    })?;
    let says = |x, y| {
        if after.walkable(Cell::new(x, y)) {
            '.'
        } else {
            '#'
        }
    };
    let row = |y| (0..width).map(|x| says(x, y)).collect::<String>();
    Ok(json!({
        "fingerprint": land.fingerprint(),
        "walkable": (0..height).map(row).collect::<Vec<_>>(),
        "outside": outside.into_iter().map(|(x, y)| says(x, y)).collect::<String>(),
    }))
}

fn main() -> Answer<()> {
    let samples: BTreeMap<String, Sample> = serde_json::from_reader(std::io::stdin())?;
    let mut answers = BTreeMap::new();
    for (name, sample) in samples {
        let said = answer(sample).unwrap_or_else(|error| json!({ "refused": error.to_string() }));
        answers.insert(name, said);
    }
    let names = |names: Vec<&str>| json!(names);
    let ground = names(GROUNDS.map(|(_, name)| name).into());
    let standing = names(STANDING.map(|(_, name)| name).into());
    println!(
        "{}",
        json!({ "ground": ground, "standing": standing, "answers": answers })
    );
    Ok(())
}
