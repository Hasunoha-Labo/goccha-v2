//! The rules about a map of the World Studio. Three statements carry them: where one can stand
//! ([`one_can_stand_where_the_game_and_the_studio_say`]), what a drawn map becomes ([`judge`], asked
//! about every change of one cell, about lands made by chance and about maps close to the limits),
//! and what a file looks like ([`every_value_of_a_file_is_of_its_own_kind`]).
//!
//! No expected answer comes from the crate. Each is written from issue #235, and where the issue is
//! silent from the studio's own source at cd4ce754 (`world/sandbox.js`, `world/terrain.js`) or from
//! the game as it was before maps (`explore/area.rs` at e03835bd).
use goccha_definitions::{Value, json};
use goccha_sim::explore::map::{
    Cell, Duty, Feature, Ground, Land, Map, Reason, Refusal, Report, Site, Tile,
};
use std::collections::{BTreeMap, BTreeSet};

/// Real saves of the studio, before and after the conversion.
const SAVED: &str = include_str!("../../../client/explore/tests/maps/studio-land.json");
const TODAY: &str = include_str!("../../../client/explore/tests/maps/land.json");
/// The land the older saves of the studio were drawn on, by the studio's name for it.
const RECORDING: &str = "da491378757b9a17";

/// What a map calls it, and the number the older saves of the studio have for it.
type Word = Option<(&'static str, i64)>;

/// No map paints rock or a town's paving.
const GROUNDS: [(Ground, Word); 8] = [
    (Ground::Grass, Some(("grass", 0))),
    (Ground::Road, Some(("road", 1))),
    (Ground::Dirt, Some(("dirt", 2))),
    (Ground::Water, Some(("water", 3))),
    (Ground::Stone, Some(("stone", 5))),
    (Ground::Rock, None),
    (Ground::Cartway, None),
    (Ground::Footway, None),
];
/// No map makes an entrance.
const THINGS: [(Option<Feature>, Word); 7] = [
    (None, Some(("none", 0))),
    (Some(Feature::Tree), Some(("tree", 1))),
    (Some(Feature::House), Some(("house", 2))),
    (Some(Feature::Landmark), Some(("tower", 3))),
    (Some(Feature::Fence), Some(("fence", 4))),
    (Some(Feature::Stones), Some(("stones", 5))),
    (Some(Feature::Entrance), None),
];

fn word<T: PartialEq>(all: &[(T, Word)], is: T) -> Option<&'static str> {
    all.iter()
        .find(|(it, _)| *it == is)?
        .1
        .map(|(word, _)| word)
}

fn named<T: Copy>(all: &[(T, Word)], word: &str) -> Option<(T, i64)> {
    let of = |(it, name): &(T, Word)| name.filter(|name| name.0 == word).map(|name| (*it, name.1));
    all.iter().find_map(of)
}

/// Why a map is refused, and at which cell or corner.
type Told = (Reason, Option<(i32, i32)>);

fn told(refusal: Refusal) -> Told {
    (refusal.reason, refusal.at.map(|cell| (cell.x, cell.y)))
}

fn read(map: &Value) -> Result<Map, Told> {
    Map::read(map.to_string().as_bytes()).map_err(told)
}

/// Grass at height 5 with the start in the north-west corner and nothing on it.
fn meadow(width: i32, height: i32) -> Land {
    Land {
        seed: 7,
        width,
        height,
        tiles: vec![tile(Ground::Grass, None); (width * height) as usize],
        heights: vec![5; ((width + 1) * (height + 1)) as usize],
        start: Cell::new(0, 0),
        facing: (0, -1),
        sites: vec![],
        goods: vec![],
    }
}

const fn tile(ground: Ground, feature: Option<Feature>) -> Tile {
    Tile { ground, feature }
}

fn all_tiles() -> impl Iterator<Item = Tile> {
    let on = |ground| THINGS.iter().map(move |(thing, _)| tile(ground, *thing));
    GROUNDS.iter().flat_map(move |(ground, _)| on(*ground))
}

/// What a map says, whichever format it is written in.
#[derive(Clone, Default)]
struct Rows {
    heights: Vec<(i64, i64, i64)>,
    ground: Vec<(i64, i64, &'static str)>,
    standing: Vec<(i64, i64, &'static str)>,
}

// Today's format, and the one of the older saves.

fn today(land: &Land, rows: &Rows) -> Value {
    json!({
        "format": "goccha.map", "version": 1, "title": "", "author": "",
        "land": { "seed": land.seed, "fingerprint": land.fingerprint() },
        "heights": rows.heights, "ground": rows.ground, "standing": rows.standing, "buildings": [],
    })
}

/// None where the older format cannot say it: both halves of a cell, once, and in numbers.
fn older(land: &Land, rows: &Rows, version: usize) -> Option<Value> {
    let said = |rows: &[(i64, i64, &'static str)]| {
        let cells: BTreeMap<_, _> = rows.iter().map(|&(x, y, word)| ((x, y), word)).collect();
        (cells.len() == rows.len()).then_some(cells)
    };
    let (ground, standing) = (said(&rows.ground)?, said(&rows.standing)?);
    let mut cells = vec![];
    for &(x, y) in ground
        .keys()
        .chain(standing.keys())
        .collect::<BTreeSet<_>>()
    {
        let there = (0..land.width as i64).contains(&x) && (0..land.height as i64).contains(&y);
        let was = there.then(|| land.tiles[(y * land.width as i64 + x) as usize])?;
        let under = ground.get(&(x, y)).copied();
        let on = standing.get(&(x, y)).copied();
        let under = under.or(word(&GROUNDS, was.ground))?;
        let on = on.or(word(&THINGS, was.feature))?;
        cells.push((x, y, named(&GROUNDS, under)?.1, named(&THINGS, on)?.1));
    }
    Some(json!({
        "version": version, "seed": 7, "revision": RECORDING, "heights": rows.heights,
        "cells": cells, "route": [[1, 2], [3, 4]], "camera": [1, 2.5, 3, 4, 5],
    }))
}

// The judge.

/// What a map ought to become, or everything that is wrong with it.
struct Verdict {
    land: Land,
    report: Report,
    /// With any of these the map is refused. #235 does not say which of several is told.
    faults: Vec<Told>,
    /// Answers #235 leaves open: nobody is promised that they come, or that they do not.
    open: Vec<Told>,
}

/// The largest difference along one of the four sides of a cell, never from corner to corner
/// (`flatness` of the studio).
fn slope(land: &Land, x: i32, y: i32) -> u8 {
    let corner = |x: i32, y: i32| land.heights[(y * (land.width + 1) + x) as usize];
    let [nw, ne, sw, se] = [(0, 0), (1, 0), (0, 1), (1, 1)].map(|(i, j)| corner(x + i, y + j));
    let sides = [(nw, ne), (sw, se), (nw, sw), (ne, se)];
    sides
        .map(|(a, b)| a.max(b) - a.min(b))
        .into_iter()
        .max()
        .unwrap()
}

/// Firm ground, or stones in water, and no tree, house, fence or tower in the way (`walkable` of
/// the studio, `Tile::walkable` of the game before maps).
fn bears(there: Tile) -> bool {
    let ground = match there.ground {
        Ground::Water => there.feature == Some(Feature::Stones),
        Ground::Rock => false,
        Ground::Grass | Ground::Road | Ground::Dirt | Ground::Stone => true,
        Ground::Cartway | Ground::Footway => true,
    };
    let clear = matches!(
        there.feature,
        None | Some(Feature::Stones | Feature::Entrance)
    );
    ground && clear
}

/// And no side of more than one step.
fn stands(land: &Land, x: i32, y: i32) -> bool {
    bears(land.tiles[(y * land.width + x) as usize]) && slope(land, x, y) <= 1
}

/// Every cell one walks to from the start, from side to side.
fn walked(land: &Land) -> BTreeSet<(i32, i32)> {
    let mut seen = BTreeSet::new();
    let mut next = vec![(land.start.x, land.start.y)];
    while let Some((x, y)) = next.pop() {
        let there = (0..land.width).contains(&x) && (0..land.height).contains(&y);
        if there && stands(land, x, y) && seen.insert((x, y)) {
            next.extend([(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)]);
        }
    }
    seen
}

fn judge(land: &Land, rows: &Rows) -> Verdict {
    use Reason::*;
    let (mut after, mut faults, mut open) = (land.clone(), vec![], vec![]);
    let (w, h) = (land.width as i64, land.height as i64);
    // A place outside the land, or named twice, is refused with its place. One that no cell could
    // have is a damaged file.
    let at = |x: i64, y: i64, reason| match (i32::try_from(x), i32::try_from(y)) {
        (Ok(x), Ok(y)) => (reason, Some((x, y))),
        _ => (Unreadable, None),
    };
    let mut said = BTreeSet::new();
    for &(x, y, to) in &rows.heights {
        // The studio's heights go from 0 to 20.
        let there = (0..=w).contains(&x) && (0..=h).contains(&y) && (0..=20).contains(&to);
        if there && said.insert((x, y)) {
            after.heights[(y * (w + 1) + x) as usize] = to as u8;
        } else {
            faults.push(at(x, y, Height));
        }
    }
    let there = |x, y| (0..w).contains(&x) && (0..h).contains(&y);
    let mut said = BTreeSet::new();
    for &(x, y, word) in &rows.ground {
        match named(&GROUNDS, word) {
            Some((ground, _)) if there(x, y) && said.insert((x, y)) => {
                after.tiles[(y * w + x) as usize].ground = ground;
            }
            _ => faults.push(at(x, y, Invalid)),
        }
    }
    let mut said = BTreeSet::new();
    for &(x, y, word) in &rows.standing {
        match named(&THINGS, word) {
            Some((thing, _)) if there(x, y) && said.insert((x, y)) => {
                after.tiles[(y * w + x) as usize].feature = thing;
            }
            _ => faults.push(at(x, y, Invalid)),
        }
    }

    // "Decided by two things alone: the land as it was, and the land as it is drawn." A row that
    // says what was so before is no change.
    let mut report = Report::default();
    let corners = land.heights.iter().zip(&after.heights);
    report.changed_corners = corners.filter(|(a, b)| a != b).count();
    let cells = land.tiles.iter().zip(&after.tiles);
    report.changed_cells = cells.filter(|(a, b)| a != b).count();
    // "Cells that change from the land as it was 4,096, heights that change 16,384 corners."
    if report.changed_cells > 4_096 || report.changed_corners > 16_384 {
        faults.push((TooLarge, None));
    }
    for (x, y) in (0..land.height).flat_map(|y| (0..land.width).map(move |x| (x, y))) {
        let (i, j) = (
            (y * land.width + x) as usize,
            (y * (land.width + 1) + x) as usize,
        );
        let (was, is) = (land.tiles[i], after.tiles[i]);
        // #235 refuses a change of "a building, an entrance, a fence or a landmark" of the game. The
        // studio keeps the four corners under each as well (`protectedCorner`), and also those under
        // stepping stones, of which the issue says nothing.
        let stride = land.width as usize + 1;
        let under = [j, j + 1, j + stride, j + stride + 1];
        let moved = under.iter().any(|&c| land.heights[c] != after.heights[c]);
        match was.feature {
            None | Some(Feature::Tree) => {}
            Some(Feature::Stones) if moved => open.push((Protected, Some((x, y)))),
            Some(Feature::Stones) => {}
            Some(_) if was != is || moved => faults.push((Protected, Some((x, y)))),
            Some(_) => {}
        }
        // "Water under a tree is a change of the ground and refused." "The rule of the slope is only
        // for what the map puts there anew." Which slope that is, and that stones need water, the
        // studio says (`allowed`): a tree up to one step, the rest level ground, stones any.
        let ground = match is.feature {
            None => true,
            Some(Feature::Stones) => is.ground == Ground::Water,
            Some(_) => !matches!(is.ground, Ground::Water | Ground::Rock),
        };
        let level = match is.feature {
            None | Some(Feature::Stones) => true,
            _ if is.feature == was.feature => true,
            Some(Feature::Tree) => slope(&after, x, y) <= 1,
            Some(_) => slope(&after, x, y) == 0,
        };
        if was != is && !(ground && level) {
            faults.push((Unsupported, Some((x, y))));
        }
    }

    // Refused: "one cannot stand on the cell of the start", "one cannot go from the start to the
    // first tomb", "one cannot stand on the cell of a camp, a cemetery or a cairn".
    let reached = walked(&after);
    let start = (land.start.x, land.start.y);
    if !stands(&after, start.0, start.1) {
        faults.push((StartBlocked, Some(start)));
    }
    for goods in &land.goods {
        let (x, y) = (goods.x, goods.y);
        // "A wall or water laid over the stone in front of the start." Of a cliff it says nothing.
        if !bears(after.tiles[(y * land.width + x) as usize]) {
            faults.push((GoodsBuried, Some((x, y))));
        } else if !stands(&after, x, y) {
            open.push((GoodsBuried, Some((x, y))));
        }
    }
    let (mut told, mut found) = (BTreeSet::new(), BTreeSet::new());
    for Site { at, door, duty, .. } in &land.sites {
        let there = reached.contains(&(door.x, door.y));
        match duty {
            Duty::Stand if !stands(&after, door.x, door.y) => {
                faults.push((PlaceBlocked, Some((at.x, at.y))));
            }
            // The issue does not say which of its two cells names the tomb.
            Duty::Reach if !there => {
                faults.push((TombCutOff, Some((at.x, at.y))));
                open.push((TombCutOff, Some((door.x, door.y))));
            }
            Duty::Tell(name) if there => drop(found.insert(name.clone())),
            Duty::Tell(name) => drop(told.insert(name.clone())),
            _ => {}
        }
    }
    // "One cannot go to another dungeon or hamlet: it can be begun, and is told." Houses are told
    // of when "all the houses" are shut, so one that is reached is enough for its name.
    report.cut_off = told.difference(&found).cloned().collect();
    Verdict {
        land: after,
        report,
        faults,
        open,
    }
}

/// Draws `file` and holds the answer against the judge's.
fn holds(land: &Land, file: &Value, expected: &Verdict) {
    let Verdict {
        land: after,
        report,
        faults,
        open,
    } = expected;
    let answer = read(file).and_then(|map| {
        assert!(
            Map::read(map.write().as_bytes()).as_ref() == Ok(&map),
            "written: {file}"
        );
        land.draw(&map).map_err(told)
    });
    match answer {
        Ok((drawn, mut told)) => {
            assert!(faults.is_empty(), "taken in spite of {faults:?}: {file}");
            told.cut_off.sort();
            assert_eq!(&told, report, "{file}");
            assert!(&drawn == after, "another land: {file}");
        }
        Err(refusal) => assert!(
            faults.contains(&refusal) || open.contains(&refusal),
            "refused with {refusal:?} and not {faults:?}: {file}"
        ),
    }
}

// Chance, and cases that can be run again.

struct Chance(u64);

impl Chance {
    fn below(&mut self, n: usize) -> usize {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        ((z ^ (z >> 31)) % n as u64) as usize
    }

    fn of<T: Clone>(&mut self, all: &[T]) -> T {
        all[self.below(all.len())].clone()
    }

    fn shuffle<T>(&mut self, all: &mut [T]) {
        for i in (1..all.len()).rev() {
            all.swap(i, self.below(i + 1));
        }
    }
}

/// Runs a case with the chance its number gives. The number of one that fails is printed, also when
/// the game itself panics, and `MAP_CASE=<number>` runs that one alone.
fn case(number: u64, run: impl FnOnce(&mut Chance)) {
    struct Number(u64);
    impl Drop for Number {
        fn drop(&mut self) {
            if std::thread::panicking() {
                eprintln!("This was case {0}. MAP_CASE={0} runs it alone.", self.0);
            }
        }
    }
    let alone = std::env::var("MAP_CASE").ok();
    if alone.is_none_or(|alone| alone.parse() == Ok(number)) {
        let _number = Number(number);
        run(&mut Chance(number));
    }
}

/// How often each fault was the only one, so that nothing hides behind another.
#[derive(Default)]
struct Seen {
    alone: BTreeMap<&'static str, usize>,
    taken: usize,
    told: usize,
}

impl Seen {
    fn add(&mut self, verdict: &Verdict) {
        match verdict.faults[..] {
            [] => {
                self.taken += 1;
                self.told += usize::from(!verdict.report.cut_off.is_empty());
            }
            [(reason, _)] => *self.alone.entry(reason.code()).or_default() += 1,
            _ => {}
        }
    }

    fn at_least(&self, times: usize, reasons: &[Reason]) {
        let shown = format!(
            "{} taken, {} of them with places cut off; refused for one fault alone: {:?}",
            self.taken, self.told, self.alone
        );
        println!("{shown}");
        if std::env::var("MAP_CASE").is_err() {
            assert!(self.taken >= times, "{shown}");
            for reason in reasons {
                let alone = self.alone.get(reason.code());
                assert!(alone.is_some_and(|&n| n >= times), "{reason:?}: {shown}");
            }
        }
    }
}

// Where one can stand, what is a cliff, what hides.

/// Every ground with every thing, and each corner at heights on both sides of the one step, close
/// to 0 and to 20. What lies around has no say.
#[test]
fn one_can_stand_where_the_game_and_the_studio_say() {
    let mut land = meadow(3, 3);
    land.tiles.fill(tile(Ground::Rock, Some(Feature::House)));
    let heights = [0, 1, 2, 3, 20];
    let there = Cell::new(1, 1);
    for number in 0..5_usize.pow(4) {
        let up = [1, 5, 25, 125].map(|n| heights[number / n % 5]);
        for (corner, up) in [5, 6, 9, 10].into_iter().zip(up) {
            land.heights[corner] = up;
        }
        let cliff = land.corners(there).unwrap().cliff();
        assert_eq!(cliff, slope(&land, 1, 1) > 1, "{up:?}");
        for on in all_tiles() {
            land.tiles[4] = on;
            assert_eq!(land.walkable(there), stands(&land, 1, 1), "{on:?} {up:?}");
        }
    }
    for (x, y) in [(-1, 1), (3, 1), (1, -1), (1, 3)] {
        assert!(!land.walkable(Cell::new(x, y)), "off the land");
    }
    // What hides is as it was in the game before maps. The issue does not speak of it.
    for (ground, _) in GROUNDS {
        assert_eq!(ground.opaque(), ground == Ground::Rock);
    }
    for thing in THINGS.iter().filter_map(|(thing, _)| *thing) {
        let hides = matches!(thing, Feature::Tree | Feature::House | Feature::Landmark);
        assert_eq!(
            (thing.opaque(), thing.tall()),
            (hides, thing == Feature::Landmark)
        );
    }
}

// What a drawn map becomes.

/// One cell from everything it can have been to everything a map can say of it, on level ground, on
/// a slope and on a cliff, which were there, are made by the map or are levelled by it. Then every
/// new thing on every corner a cell can have, and every corner of the land around each thing.
#[test]
fn one_cell_becomes_what_the_judge_says() {
    let mut seen = Seen::default();
    let mut number = 0;
    let mut one = |land: &Land, rows: Rows| {
        number += 1;
        case(number, |_| {
            let verdict = judge(land, &rows);
            holds(land, &today(land, &rows), &verdict);
            seen.add(&verdict);
        });
    };
    let corners = [(2, 2), (3, 2), (2, 3), (3, 3)];
    let grounds = GROUNDS.map(|(_, word)| word.map(|w| w.0));
    let things = THINGS.map(|(_, word)| word.map(|w| w.0));
    let mut turn = 0;
    for was in all_tiles() {
        let mut level = meadow(5, 5);
        level.tiles[12] = was;
        for (ground, thing) in grounds
            .iter()
            .flat_map(|g| things.iter().map(move |t| (g, t)))
        {
            for (before, after) in [(0, 0), (1, 1), (2, 2), (0, 1), (0, 2), (2, 0)] {
                turn += 1;
                let (x, y) = corners[turn % 4];
                let mut land = level.clone();
                land.heights[y * 6 + x] += before;
                let up = (x as i64, y as i64, 5 + i64::from(after));
                let rows = Rows {
                    heights: Vec::from_iter((before != after).then_some(up)),
                    ground: ground.iter().map(|word| (2, 2, *word)).collect(),
                    standing: thing.iter().map(|word| (2, 2, *word)).collect(),
                };
                one(&land, rows);
            }
        }
        for (x, y) in (0..=5).flat_map(|y| (0..=5).map(move |x| (x, y))) {
            for to in [4, 6] {
                one(
                    &level,
                    Rows {
                        heights: vec![(x, y, to)],
                        ..Rows::default()
                    },
                );
            }
        }
    }
    for (thing, up) in things
        .iter()
        .flatten()
        .flat_map(|t| (0..256).map(move |up| (*t, up)))
    {
        let up = [1, 4, 16, 64].map(|n| 4 + up / n % 4);
        let rows = Rows {
            heights: corners
                .iter()
                .zip(up)
                .map(|(c, up)| (c.0 as i64, c.1 as i64, up))
                .collect(),
            ground: Vec::from_iter((thing == "stones").then_some((2, 2, "water"))),
            standing: vec![(2, 2, thing)],
        };
        one(&meadow(5, 5), rows);
    }
    seen.at_least(100, &[Reason::Protected, Reason::Unsupported]);
}

/// A land of up to 7 x 7 cells that keeps by itself all a map has to leave: one starts, takes up
/// what lies ready, and walks to its places. The issue does not say what becomes of others.
fn some_land(chance: &mut Chance) -> Land {
    let mut land = meadow(1 + chance.below(7) as i32, 1 + chance.below(7) as i32);
    let (full, steep) = (chance.below(5), chance.below(4));
    for i in 0..land.tiles.len() {
        if chance.below(10) < full {
            let ground = chance.of(&GROUNDS).0;
            land.tiles[i] = tile(ground, chance.of(&THINGS).0);
        }
    }
    for i in 0..land.heights.len() {
        if chance.below(10) < steep {
            land.heights[i] = 3 + chance.below(5) as u8;
        }
    }
    let any = |chance: &mut Chance| {
        let (x, y) = (
            chance.below(land.width as usize),
            chance.below(land.height as usize),
        );
        Cell::new(x as i32, y as i32)
    };
    land.start = any(chance);
    land.facing = chance.of(&[(0, -1), (1, 0), (0, 1), (-1, 0)]);
    let (x, y) = (land.start.x, land.start.y);
    land.tiles[(y * land.width + x) as usize] = tile(Ground::Grass, None);
    for corner in [(x, y), (x + 1, y), (x, y + 1), (x + 1, y + 1)] {
        land.heights[(corner.1 * (land.width + 1) + corner.0) as usize] = 5;
    }
    let reached: Vec<_> = walked(&land)
        .into_iter()
        .map(|(x, y)| Cell::new(x, y))
        .collect();
    for _ in 0..chance.below(5) {
        let door = chance.of(&reached);
        let duty = match chance.below(6) {
            0 => Duty::None,
            1 => Duty::Stand,
            2 => Duty::Reach,
            _ => Duty::Tell(chance.of(&["houses", "ruins"]).into()),
        };
        // A camp is where one stands. A building stands behind its door.
        let at = if duty == Duty::Stand {
            door
        } else {
            any(chance)
        };
        land.sites.push(Site {
            at,
            door,
            kind: "place".into(),
            duty,
        });
    }
    land.goods = (0..chance.below(3)).map(|_| chance.of(&reached)).collect();
    land
}

/// A few changes, often of what the land needs, and now and then a row that no map may have.
fn some_rows(chance: &mut Chance, land: &Land) -> Rows {
    let (w, h) = (land.width as usize, land.height as usize);
    let mut needed: Vec<_> = land.sites.iter().map(|site| site.door).collect();
    needed.extend(land.goods.iter().copied().chain([land.start]));
    let place = |chance: &mut Chance| match chance.below(4) {
        0 => chance.of(&needed),
        _ => Cell::new(chance.below(w) as i32, chance.below(h) as i32),
    };
    let ground: Vec<_> = GROUNDS.iter().filter_map(|g| word(&GROUNDS, g.0)).collect();
    let things: Vec<_> = THINGS.iter().filter_map(|t| word(&THINGS, t.0)).collect();
    let mut rows = Rows::default();
    let mut said = [BTreeSet::new(), BTreeSet::new(), BTreeSet::new()];
    for _ in 0..chance.below(4) {
        let cell = place(chance);
        let (x, y, halves) = (cell.x as i64, cell.y as i64, chance.below(3));
        if halves != 0 && said[0].insert(cell) {
            rows.ground.push((x, y, chance.of(&ground)));
        }
        if halves != 1 && said[1].insert(cell) {
            rows.standing.push((x, y, chance.of(&things)));
        }
    }
    for _ in 0..chance.below(4) {
        let cell = place(chance);
        let (x, y) = (
            cell.x + chance.below(2) as i32,
            cell.y + chance.below(2) as i32,
        );
        if said[2].insert(Cell::new(x, y)) {
            let was = land.heights[y as usize * (w + 1) + x as usize] as i64;
            let to = chance.of(&[0, was - 2, was - 1, was, was + 1, was + 2, 19, 20]);
            rows.heights.push((x as i64, y as i64, to));
        }
    }
    if chance.below(5) == 0 {
        let cell = place(chance);
        let (x, y) = (cell.x as i64, cell.y as i64);
        let off = |w: usize, h: usize| {
            let (w, h, far) = (w as i64, h as i64, 1 << 32);
            [(-1, y), (x, -1), (w, y), (x, h), (x + far, y), (x, y - far)]
        };
        match chance.below(8) {
            0 => {
                let (x, y) = chance.of(&off(w + 1, h + 1));
                rows.heights.push((x, y, 5));
            }
            1 => {
                let to = chance.of(&[-300, -1, 21, 22, 255, 256, 261, i64::MAX, i64::MIN]);
                rows.heights.push((x, y, to));
            }
            2 => rows.heights.extend(rows.heights.last().copied()),
            3 | 4 => {
                let (x, y) = chance.of(&off(w, h));
                match chance.below(2) {
                    0 => rows.ground.push((x, y, "road")),
                    _ => rows.standing.push((x, y, "none")),
                }
            }
            5 => {
                let no_ground = ["rock", "stones", "Grass", "grass ", "entrance", ""];
                rows.ground.push((x, y, chance.of(&no_ground)));
            }
            6 => {
                let no_thing = ["entrance", "landmark", "grass", "Tree", "wall", "bed", ""];
                rows.standing.push((x, y, chance.of(&no_thing)));
            }
            _ => {
                rows.ground.extend(rows.ground.last().copied());
                rows.standing.extend(rows.standing.last().copied());
            }
        }
    }
    rows
}

/// The same map with more of what stays as it was, in another order.
fn at_length(chance: &mut Chance, land: &Land, rows: &Rows, percent: usize) -> Rows {
    fn more<T: Copy>(
        chance: &mut Chance,
        rows: &mut Vec<(i64, i64, T)>,
        width: usize,
        percent: usize,
        all: impl Iterator<Item = Option<T>>,
    ) {
        let said: BTreeSet<_> = rows.iter().map(|(x, y, _)| (*x, *y)).collect();
        for (i, is) in all.enumerate() {
            let (x, y) = ((i % width) as i64, (i / width) as i64);
            if let Some(is) = is.filter(|_| !said.contains(&(x, y)) && chance.below(100) < percent)
            {
                rows.push((x, y, is));
            }
        }
        chance.shuffle(rows);
    }
    let (mut rows, w) = (rows.clone(), land.width as usize);
    let heights = land.heights.iter().map(|&h| Some(i64::from(h)));
    more(chance, &mut rows.heights, w + 1, percent, heights);
    let is = |t: &Tile| word(&GROUNDS, t.ground);
    more(
        chance,
        &mut rows.ground,
        w,
        percent,
        land.tiles.iter().map(is),
    );
    let is = |t: &Tile| word(&THINGS, t.feature);
    more(
        chance,
        &mut rows.standing,
        w,
        percent,
        land.tiles.iter().map(is),
    );
    rows
}

/// Lands and maps by the thousand, each written shortly, at length and in the older format.
#[test]
fn any_land_becomes_what_the_judge_says() {
    let (mut seen, mut in_older) = (Seen::default(), 0);
    for number in 0..6_000 {
        case(number, |chance| {
            let land = some_land(chance);
            let rows = some_rows(chance, &land);
            let verdict = judge(&land, &rows);
            holds(&land, &today(&land, &rows), &verdict);
            let percent = chance.of(&[20, 100]);
            let long = at_length(chance, &land, &rows, percent);
            holds(&land, &today(&land, &long), &verdict);
            if let Some(file) = older(&land, &rows, 2 + chance.below(2)) {
                in_older += 1;
                // It was drawn on the land the studio recorded. From there on it is a map of today.
                match read(&file) {
                    Ok(map) => {
                        let mut file: Value = map.write().parse().unwrap();
                        file["land"] = today(&land, &rows)["land"].clone();
                        holds(&land, &file, &verdict);
                    }
                    Err(refusal) => assert!(verdict.faults.contains(&refusal), "{file}"),
                }
            }
            seen.add(&verdict);
        });
    }
    println!("{in_older} in the older format");
    use Reason::*;
    let reasons = [
        Height,
        Invalid,
        Protected,
        Unsupported,
        StartBlocked,
        GoodsBuried,
        PlaceBlocked,
        TombCutOff,
    ];
    seen.at_least(40, &reasons);
}

/// Maps with one change less than the most, just the most, and one more: grounds alone, things
/// alone, both on the same cells or on others, and corners, among much that stays as it was.
#[test]
fn a_map_close_to_a_limit_becomes_what_the_judge_says() {
    let mut seen = Seen::default();
    let cells = [4_095, 4_096, 4_097].map(|n| (n, 0));
    let corners = [16_383, 16_384, 16_385].map(|n| (0, n));
    let both = [(4_096, 16_384), (4_097, 16_384), (4_096, 16_385)];
    // How many of the changed cells change their ground alone and their thing alone, in quarters.
    let mixtures = [(4, 0), (0, 4), (2, 2), (0, 0), (1, 1), (1, 2)];
    let all = cells.iter().flat_map(|n| mixtures.map(|mix| (*n, mix)));
    let all = all.chain(corners.iter().chain(&both).map(|n| (*n, (1, 1))));
    for (number, ((cells, corners), mix)) in all.enumerate() {
        case(number as u64, |chance| {
            let mut land = meadow(130, 130);
            for there in &mut land.tiles[1..] {
                let thing = chance.of(&[None, Some(Feature::Tree)]);
                *there = tile(chance.of(&[Ground::Grass, Ground::Road]), thing);
            }
            // The start keeps its cell and its corners.
            let mut places: Vec<_> = (1..130 * 130).collect();
            chance.shuffle(&mut places);
            let mut rows = Rows::default();
            for (i, &place) in places[..cells].iter().enumerate() {
                let (x, y) = ((place % 130) as i64, (place / 130) as i64);
                let was = land.tiles[place];
                let quarter = i * 4 / cells;
                if quarter < mix.0 || quarter >= mix.0 + mix.1 {
                    let other = if was.ground == Ground::Grass {
                        "road"
                    } else {
                        "grass"
                    };
                    rows.ground
                        .push((x, y, chance.of(&[other, "dirt", "stone"])));
                }
                if quarter >= mix.0 {
                    let other = if was.feature.is_some() {
                        "none"
                    } else {
                        "tree"
                    };
                    rows.standing.push((x, y, other));
                }
            }
            let mut places: Vec<_> = (2..131 * 131).filter(|i| ![131, 132].contains(i)).collect();
            chance.shuffle(&mut places);
            let up = |i: &usize| ((i % 131) as i64, (i / 131) as i64, 6);
            rows.heights = places[..corners].iter().map(up).collect();
            let rows = at_length(chance, &land, &rows, 5);
            let verdict = judge(&land, &rows);
            assert_eq!(verdict.report.changed_cells, cells);
            assert_eq!(verdict.report.changed_corners, corners);
            holds(&land, &today(&land, &rows), &verdict);
            seen.add(&verdict);
        });
    }
    seen.at_least(9, &[Reason::TooLarge]);
}

// What a file looks like.

/// Every value of real files, each replaced by every other kind of value, left out and written
/// twice. Never is a file taken then, and never is something in it passed over in silence.
#[test]
fn every_value_of_a_file_is_of_its_own_kind() {
    fn walk(value: &Value, path: String, all: &mut Vec<String>) {
        match value {
            Value::Array(list) => (list.iter().enumerate())
                .for_each(|(i, value)| walk(value, format!("{path}/{i}"), all)),
            Value::Object(names) => {
                (names.iter()).for_each(|(name, value)| walk(value, format!("{path}/{name}"), all))
            }
            _ => {}
        }
        all.push(path);
    }
    fn kind(value: &Value) -> &'static str {
        match value {
            Value::Null => "nothing",
            Value::Bool(_) => "yes or no",
            Value::Number(n) if n.is_f64() => "fraction",
            Value::Number(_) => "number",
            Value::String(_) => "word",
            Value::Array(_) => "list",
            Value::Object(_) => "names",
        }
    }
    // It is damaged. Of a version or a land that is no number or word one may also say that it is
    // not known: the issue leaves that open.
    let refused = |text: &str, path: &str| {
        let refusal = Map::read(text.as_bytes()).map_err(told).err();
        let own = match path.split('/').nth(1) {
            Some("version") => Reason::Version,
            Some("land" | "seed" | "revision") => Reason::OtherLand,
            Some("buildings") => Reason::NotYet,
            _ => Reason::Unreadable,
        };
        let known = [Some((Reason::Unreadable, None)), Some((own, None))];
        assert!(known.contains(&refusal), "{refusal:?} for {path}: {text}");
    };
    let mut third: Value = SAVED.parse().unwrap();
    third["version"] = json!(3);
    for text in [TODAY, SAVED, &third.to_string()] {
        let whole: Value = text.parse().unwrap();
        let taken = read(&whole).unwrap();
        let mut paths = vec![];
        walk(&whole, String::new(), &mut paths);
        for path in paths {
            let was = whole.pointer(&path).unwrap();
            let other = |to: Value| {
                let mut other = whole.clone();
                *other.pointer_mut(&path).unwrap() = to;
                other
            };
            let to = [
                json!(null),
                json!(true),
                json!(5),
                json!(0.5),
                json!("5"),
                json!([]),
                json!([was]),
                json!({}),
                json!({ "0": was }),
                // A number as the word for it, and with a point.
                was.as_i64().map_or(json!(null), |n| json!(n.to_string())),
                was.as_i64().map_or(json!(null), |n| json!(n as f64)),
            ];
            for to in to.into_iter().filter(|to| kind(to) != kind(was)) {
                // Where the studio looked from is the one place with fractions.
                let numbers = ["number", "fraction"];
                let looked = path.starts_with("/camera/") && numbers.contains(&kind(&to));
                if !looked {
                    refused(&other(to).to_string(), &path);
                }
            }
            match was {
                Value::Array(list) => {
                    for i in 0..list.len() {
                        let (mut less, mut more) = (list.clone(), list.clone());
                        less.remove(i);
                        more.insert(i, list[i].clone());
                        let twice = read(&other(json!(more)));
                        assert!(twice.is_err(), "{path}/{i} twice");
                        // A map has a row less then, but a row is whole or it is none.
                        let row = !list[i].is_array();
                        let without = read(&other(json!(less)));
                        let missed = without.is_ok_and(|map| row || map == taken);
                        assert!(!missed, "{path}/{i} left out");
                    }
                }
                Value::Object(names) => {
                    let mut more = names.clone();
                    more.insert("walkable".into(), json!(true));
                    refused(&other(json!(more)).to_string(), &path);
                    for (name, value) in names {
                        let mut twice = names.clone();
                        twice.insert("again".into(), value.clone());
                        let text = other(json!(twice)).to_string();
                        refused(
                            &text.replacen("\"again\"", &format!("\"{name}\""), 1),
                            &path,
                        );
                        let mut less = names.clone();
                        less.remove(name);
                        // Which names may be left out the issue does not say. One that may is as
                        // good as empty, and how the studio was looked at is nothing to the land.
                        let Ok(map) = read(&other(json!(less.clone()))) else {
                            continue;
                        };
                        match value {
                            Value::Array(_) => less.insert(name.clone(), json!([])),
                            Value::String(_) => less.insert(name.clone(), json!("")),
                            _ => panic!("{path}/{name} was missed by nobody"),
                        };
                        let empty = match name.as_str() {
                            "route" | "camera" => taken.clone(),
                            _ => read(&other(json!(less))).unwrap(),
                        };
                        assert!(map == empty, "{path}/{name} left out");
                    }
                }
                _ => {}
            }
        }
    }
}

/// The right kind and still not the right value.
#[test]
fn only_known_versions_lands_and_formats_are_read() {
    let land = meadow(4, 4);
    let today = today(&land, &Rows::default());
    let old = older(&land, &Rows::default(), 2).unwrap();
    let with = |map: &Value, path: &str, to: Value| {
        let mut map = map.clone();
        *map.pointer_mut(path).unwrap() = to;
        read(&map).and_then(|read| match map.get("format") {
            Some(_) => land.draw(&read).map(drop).map_err(told),
            None => Ok(()),
        })
    };
    let refused = |reason| Err((reason, None));
    for (map, known) in [(&today, vec![1]), (&old, vec![2, 3])] {
        for version in (0..6).chain([255, 256, 257, u64::MAX]) {
            let taken = known
                .contains(&version)
                .then_some(())
                .ok_or((Reason::Version, None));
            assert_eq!(with(map, "/version", json!(version)), taken, "{version}");
        }
    }
    for format in ["goccha.maps", "goccha.building", "Goccha.map", ""] {
        let answer = with(&today, "/format", json!(format));
        assert_eq!(answer, refused(Reason::Unreadable), "{format}");
    }
    let print = land.fingerprint();
    for (map, path, to) in [
        (&today, "/land/seed", json!(6)),
        (&today, "/land/seed", json!(8)),
        (&today, "/land/fingerprint", json!("0000000000000000")),
        (
            &today,
            "/land/fingerprint",
            json!(print.to_uppercase() + " "),
        ),
        (&today, "/land/fingerprint", json!("")),
        (&old, "/seed", json!(6)),
        (&old, "/seed", json!(8)),
        (&old, "/revision", json!("da491378757b9a18")),
        (&old, "/revision", json!("")),
    ] {
        assert_eq!(with(map, path, to), refused(Reason::OtherLand), "{path}");
    }
    for buildings in [json!([{}]), json!([7]), json!([{ "at": [1, 1] }, {}])] {
        assert_eq!(
            with(&today, "/buildings", buildings),
            refused(Reason::NotYet)
        );
    }
}

#[test]
fn a_file_has_at_most_500_000_bytes() {
    let whole = today(&meadow(4, 4), &Rows::default()).to_string();
    for (bytes, taken) in [(500_000, true), (500_001, false)] {
        let mut file = whole.clone().into_bytes();
        file.resize(bytes, b' ');
        let refused = Map::read(&file).map_err(told).err();
        let expected = (!taken).then_some((Reason::TooLarge, None));
        assert_eq!(refused, expected, "{bytes}");
    }
}

#[test]
fn a_title_and_an_author_have_at_most_60_characters_and_only_text() {
    let plain = today(&meadow(4, 4), &Rows::default());
    let refused = |field: &str, name: &str| {
        let mut named = plain.clone();
        named[field] = json!(name);
        match read(&named) {
            Ok(map) => {
                let kept = [map.title(), map.author()];
                assert_eq!(
                    kept,
                    if field == "title" {
                        [name, ""]
                    } else {
                        ["", name]
                    }
                );
                assert_eq!(Map::read(map.write().as_bytes()), Ok(map));
                false
            }
            Err(refusal) => {
                assert_eq!(refusal, (Reason::Name, None));
                true
            }
        }
    };
    for field in ["title", "author"] {
        assert!(!refused(field, ""));
        assert!(!refused(field, "川辺の宿 – l'été, 1 <b>"));
        assert!(!refused(field, &"あ".repeat(60)));
        assert!(refused(field, &"あ".repeat(61)));
        for letter in (0..=0x2100).filter_map(char::from_u32) {
            let control = matches!(letter as u32, 0..=0x1f | 0x7f..=0x9f);
            let turning = matches!(letter as u32,
                0x061c | 0x200e | 0x200f | 0x2028..=0x202e | 0x2066..=0x2069);
            let name = format!("a{letter}b");
            assert_eq!(refused(field, &name), control || turning, "{letter:?}");
        }
    }
}

/// The client and the tool go by these names, and the client has a sentence for each.
#[test]
fn every_reason_has_the_name_the_client_knows() {
    use Reason::*;
    for (reason, name) in [
        (TooLarge, "too_large"),
        (Unreadable, "unreadable"),
        (Version, "version"),
        (OtherLand, "other_land"),
        (Name, "name"),
        (NotYet, "not_yet"),
        (PlanMark, "plan_mark"),
        (BuildingSize, "building_size"),
        (BuildingEmpty, "building_empty"),
        (Overhang, "overhang"),
        (UnknownPart, "unknown_part"),
        (PartPlace, "part_place"),
        (Invalid, "invalid"),
        (Height, "height"),
        (Protected, "protected"),
        (Unsupported, "unsupported"),
        (StartBlocked, "start_blocked"),
        (GoodsBuried, "goods_buried"),
        (PlaceBlocked, "place_blocked"),
        (TombCutOff, "tomb_cut_off"),
    ] {
        assert_eq!(reason.code(), name);
    }
}
