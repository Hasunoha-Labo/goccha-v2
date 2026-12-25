//! `studio-land.json` and `studio-house.json` are real saves: the World Studio's own page was
//! operated through its controls and its save button pressed. `studio-walk.json` is what the
//! studio's own `walkable` said of the first one then.
use super::*;
use crate::explore::items::shipped::CONTENT;
use crate::explore::surface::{laid, on_bare_grass};
use crate::explore::{Command, Definitions, Dungeons, Feature, Ground, MoveIntent, Pos, World};
use crate::explore::{TICK_MICROS, TICKS_PER_SECOND, Tile};
use goccha_definitions::Value;
use goccha_definitions::json;
use goccha_map::{MAX_CELLS, MAX_CORNERS, MAX_MAP_BYTES};
use std::collections::{BTreeMap, BTreeSet};
use std::sync::LazyLock;

macro_rules! file {
    ($name:literal) => {
        include_str!(concat!("../../../../../", $name))
    };
}
const SAVED: &str = file!("client/explore/tests/maps/studio-land.json");
const HOUSE: &str = file!("client/explore/tests/maps/studio-house.json");
const WALK: &str = file!("client/explore/tests/maps/studio-walk.json");
/// [`SAVED`] in today's format.
const TODAY: &str = file!("client/explore/tests/maps/land.json");
const KEPT: &str = file!("crates/map/land.json");
const APPRAISAL: &str = file!("content/knowledge/appraisal.tsv");
const COMBAT: &str = file!("client/combat.tsv");
const VITALS: &str = file!("content/vitals/metabolism.tsv");

/// The generated land is the slow part and the same for every map.
static LAND: LazyLock<Land> = LazyLock::new(map_land);

fn read(map: &str) -> Result<Map, goccha_map::Refusal> {
    Map::read(map.as_bytes())
}

fn begin(map: &str) -> Result<(World, Report), MapRefusal> {
    let dungeons = Dungeons::built_in();
    let given = Given::at_midnight(&CONTENT, APPRAISAL, COMBAT, VITALS, dungeons);
    let (begun, report) = UnderWay::on_map(&read(map)?, &given)?;
    Ok((begun.arrive()?, report))
}

fn draw(map: &str) -> Result<(Land, Report), goccha_map::Refusal> {
    LAND.draw(&read(map)?)
}

fn without_a_map() -> World {
    World::expedition(
        SEED,
        &region(),
        &CONTENT,
        APPRAISAL,
        COMBAT,
        VITALS,
        Dungeons::built_in(),
    )
    .unwrap()
}

fn definitions() -> Definitions<'static> {
    Definitions {
        content: Some(&CONTENT),
        appraisal: Some(APPRAISAL),
        combat: Some(COMBAT),
        vitals: Some(VITALS),
        dungeons: Some(Dungeons::built_in()),
    }
}

fn saved(world: &World) -> Vec<u8> {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    world.save_with(&path, definitions()).unwrap();
    std::fs::read(path).unwrap()
}

fn resumed(journey: &[u8]) -> World {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    std::fs::write(&path, journey).unwrap();
    World::resume_with(&path, definitions()).unwrap()
}

/// A map in any format as one drawn on the land of this build. A change to the generator then
/// fails the test of the kept land and not each test that plays on a map.
fn redrawn(text: &str) -> String {
    let land = json!({ "seed": SEED, "fingerprint": LAND.fingerprint() });
    with(&read(text).unwrap().write(), "land", land)
}

/// `text` with one field replaced or added.
fn with(text: &str, field: &str, value: Value) -> String {
    let mut map: Value = text.parse().unwrap();
    map[field] = value;
    map.to_string()
}

/// A map in today's format.
fn map(heights: Value, ground: Value, standing: Value) -> String {
    json!({
        "format": "goccha.map", "version": 1, "title": "", "author": "",
        "land": { "seed": 7, "fingerprint": LAND.fingerprint() },
        "heights": heights, "ground": ground, "standing": standing, "buildings": [],
    })
    .to_string()
}

fn unedited() -> String {
    map(json!([]), json!([]), json!([]))
}

fn ground(cells: impl IntoIterator<Item = (i32, i32)>, name: &str) -> Value {
    cells
        .into_iter()
        .map(|(x, y)| json!([x, y, name]))
        .collect()
}

/// The cell so many steps ahead of the start, as one looks there first, and so many to the right.
fn from_start(ahead: i32, right: i32) -> Cell {
    let (start, (dx, dy)) = (LAND.start, LAND.facing);
    Cell::new(
        start.x + dx * ahead - dy * right,
        start.y + dy * ahead + dx * right,
    )
}

/// Where the first place of a kind is.
fn place(kind: &str) -> Cell {
    LAND.sites.iter().find(|s| s.kind == kind).unwrap().at
}

const WATER: i32 = 4;
const FENCE: i32 = 7;

/// A map with a course beside the start: a rise of one step, then a road, then water with stones
/// to step on, and a fence behind it.
fn course() -> String {
    let row = |ahead: i32, right: std::ops::RangeInclusive<i32>, what: Value| {
        right.map(move |right| {
            let c = from_start(ahead, right);
            json!([c.x, c.y, what])
        })
    };
    let level = LAND.corners(LAND.start).unwrap().nw;
    let rise = (1..=3).flat_map(|ahead| row(ahead, -6..=-3, json!(level + 1)));
    let ground = row(2, -9..=-7, json!("road")).chain(row(WATER, -14..=-4, json!("water")));
    let standing =
        row(WATER, -10..=-8, json!("stones")).chain(row(FENCE, -14..=-4, json!("fence")));
    map(rise.collect(), ground.collect(), standing.collect())
}

/// Walks so many metres ahead or to the right, or as far as the way is free.
fn go(w: &mut World, ahead: i32, right: i32) -> Vec<Pos> {
    let (origin, to) = (from_start(0, 0), from_start(ahead, right));
    let toward = |a: i32, b: i32| i64::from((b - a).signum()) * 1000;
    let metres = f64::from(ahead.abs().max(right.abs()));
    let pace = SurfaceTuning::STANDARD.walk_mm_per_second as f64 / 1000.0;
    hold(
        w,
        toward(origin.x, to.x),
        toward(origin.y, to.y),
        metres / pace,
    )
}

/// Holds one direction for `seconds` and returns every place stood at.
fn hold(w: &mut World, x: i64, y: i64, seconds: f64) -> Vec<Pos> {
    w.apply(Command::SetMove(MoveIntent::new(x, y))).unwrap();
    let ticks = (seconds * TICKS_PER_SECOND as f64) as usize;
    let track = (0..ticks).map(|_| {
        w.advance(TICK_MICROS);
        w.observe().player.position
    });
    track.collect()
}

/// Over [`course`]: out of the town, left over the rise and the road, and ahead over the stones to
/// the fence.
fn cross(w: &mut World) -> Vec<Pos> {
    let mut track = go(w, 2, 0);
    track.extend(go(w, 0, -9));
    track.extend(go(w, 10, 0));
    track
}

// The land and what tells it apart.

/// `just map-land` writes the file anew.
#[test]
fn the_land_kept_for_the_studio_is_the_land_this_build_generates() {
    assert!(
        KEPT == LAND.manifest(),
        "crates/map/land.json is stale: the land is {} now. Run `just map-land`.",
        LAND.fingerprint()
    );
}

#[test]
fn the_export_is_the_same_every_time_and_holds_the_whole_land() {
    LazyLock::force(&LAND);
    laid::forget(&region(), SEED);
    let again = map_land();
    assert!(again.manifest() == LAND.manifest() && again.bytes() == LAND.bytes());
    let (side, bytes) = (1536, LAND.bytes());
    assert_eq!(bytes.len(), (side + 1) * (side + 1) + 2 * side * side);
    let kept: Value = LAND.manifest().parse().unwrap();
    let (grounds, tiles) = (&kept["ground"], (side + 1) * (side + 1));
    let index = |c: Cell| tiles + c.y as usize * side + c.x as usize;
    assert_eq!(grounds[usize::from(bytes[index(LAND.start)])], "road");
    let on = |c: Cell| &kept["standing"][usize::from(bytes[side * side + index(c)])];
    assert_eq!(on(LAND.start), "none");
    let shown = ["town.house", "crypt", "memorial", "rockfall"].map(|kind| on(place(kind)));
    assert_eq!(shown, ["house", "entrance", "tower", "fence"]);
}

#[test]
fn the_fingerprint_changes_with_everything_the_rules_read_and_with_nothing_else() {
    let own = LAND.fingerprint();
    let changed = |change: fn(&mut Land)| {
        let mut land = LAND.clone();
        change(&mut land);
        land.fingerprint() != own
    };
    type Change = fn(&mut Land);
    let rules: [(&str, Change); 9] = [
        ("height", |l| l.heights[70_000] += 1),
        ("ground", |l| l.tiles[70_000].ground = Ground::Water),
        ("feature", |l| {
            l.tiles[70_000].feature = Some(Feature::Landmark)
        }),
        ("start", |l| l.start.x += 1),
        ("facing", |l| l.facing = (1, 0)),
        ("place", |l| l.sites[3].at.x += 1),
        ("door", |l| l.sites[3].door.x += 1),
        ("role", |l| l.sites[3].kind = "cairn".into()),
        ("seed", |l| l.seed += 1),
    ];
    for (what, change) in rules {
        assert!(changed(change), "{what}");
    }
    // What a map owes to a place and what lies ready are choices, not land.
    assert!(!changed(|l| l.sites[3].duty = Duty::Reach));
    assert!(!changed(|l| l.goods.clear()));
}

/// Today's land looks north, as any land does that says nothing. Another way is kept too.
#[test]
fn a_land_described_and_built_again_is_the_same_land() {
    let grass = Tile {
        ground: Ground::Grass,
        feature: None,
    };
    for facing in [(0, -1), (1, 0), (0, 1), (-1, 0)] {
        // One step from corner to corner, so that every tile can be walked and none is flat.
        let heights = (0..4).chain(1..5).chain(2..6).collect();
        let start = Cell::new(1, 1);
        let mut base = Area::new(3, 2, vec![grass; 6], heights, vec![], start).unwrap();
        base.facing = facing;
        let land = describe(&base);
        assert_eq!(land.facing, facing);
        assert_eq!(rebuilt(&base, land).unwrap(), base);
    }
}

// The format, and the studio's saves from before it.

#[test]
fn a_studio_save_reaches_the_format_without_a_hand_on_it() {
    let map = read(SAVED).unwrap();
    assert_eq!(map.write(), TODAY.trim_end());
    assert_eq!(read(TODAY).unwrap(), map);
    let today: Value = TODAY.parse().unwrap();
    assert_eq!(
        (&today["format"], &today["version"]),
        (&json!("goccha.map"), &json!(1))
    );
    // It plays for as long as the game's land is the one the studio recorded.
    let recorded = today["land"]["fingerprint"] == LAND.fingerprint();
    match draw(SAVED) {
        Ok(drawn) => assert!(recorded && drawn == draw(TODAY).unwrap()),
        Err(refusal) => assert!(!recorded && refusal == Reason::OtherLand.into()),
    }
}

/// The studio writes version 3 only once something of a building was drawn; a design that lost
/// it again, and saves of a studio that no longer writes its walking test, are made here.
#[test]
fn saves_of_version_3_and_without_the_walking_test_read_the_same() {
    let map = read(SAVED).unwrap();
    assert_eq!(read(&with(SAVED, "version", json!(3))).unwrap(), map);
    let mut newer: Value = SAVED.parse().unwrap();
    assert!(newer.as_object_mut().unwrap().remove("route").is_some());
    assert_eq!(read(&newer.to_string()).unwrap(), map);
}

/// Every pair of numbers a cell of an older save can hold, and some it cannot. What is expected is
/// not taken from our table but from the studio's own source at cd4ce754, `world/sandbox.js` and
/// `world/building.js`. That names all but dirt and rock, which are the numbers of the land it
/// recorded.
#[test]
fn every_number_of_an_older_save_means_what_the_studio_meant() {
    use Reason::{Invalid, NotYet};
    let ground = |number| match number {
        0 => Some("grass"),
        1 => Some("road"),
        2 => Some("dirt"),
        3 => Some("water"),
        5 => Some("stone"),
        _ => None,
    };
    let thing = |number| match number {
        0 => Ok("none"),
        1 => Ok("tree"),
        2 => Ok("house"),
        3 => Ok("tower"),
        4 => Ok("fence"),
        5 => Ok("stones"),
        // Parts of a building with rooms: floor, wall, window, door, bed, counter, table, fire, rug.
        6..=14 => Err(NotYet),
        _ => Err(Invalid),
    };
    let numbers = |last: i64| (-1..=last).chain([255, 256, i64::MIN, i64::MAX]);
    for version in [2, 3] {
        let save = with(SAVED, "version", json!(version));
        for (under, on) in numbers(8).flat_map(|g| numbers(17).map(move |o| (g, o))) {
            let converted = read(&with(&save, "cells", json!([[760, 744, under, on]])));
            let expected = thing(on).and_then(|on| Ok((ground(under).ok_or(Invalid)?, on)));
            let shown = format!("version {version}, ground {under}, thing {on}");
            match (converted, expected) {
                (Ok(map), Ok((under, on))) => {
                    let map: Value = map.write().parse().unwrap();
                    assert_eq!(map["ground"], json!([[760, 744, under]]), "{shown}");
                    assert_eq!(map["standing"], json!([[760, 744, on]]), "{shown}");
                }
                (Err(refusal), Err(reason)) => {
                    let at = Some(Cell::new(760, 744));
                    assert_eq!((refusal.reason, refusal.at), (reason, at), "{shown}");
                }
                (converted, expected) => panic!("{shown}: {converted:?}, not {expected:?}"),
            }
        }
    }
}

/// The largest save the studio can write still fits once it is converted.
#[test]
fn the_largest_studio_save_converts_to_a_file_that_is_read() {
    let cells: Vec<_> = (0..MAX_CELLS as i32)
        .map(|i| json!([1400 + i % 64, 1400 + i / 64, 5, 0]))
        .collect();
    let heights: Vec<_> = (0..MAX_CORNERS as i32)
        .map(|i| json!([1200 + i % 128, 1200 + i / 128, 10]))
        .collect();
    let save = with(
        &with(SAVED, "cells", cells.into()),
        "heights",
        heights.into(),
    );
    let map = read(&save).unwrap();
    let text = map.write();
    assert!(text.len() <= MAX_MAP_BYTES, "{}", text.len());
    assert_eq!(read(&text).unwrap(), map);
}

// Playing on it.

#[test]
fn the_studio_and_the_game_agree_on_where_one_can_stand() {
    let studio: Value = WALK.parse().unwrap();
    let (land, _) = draw(&redrawn(SAVED)).unwrap();
    let (west, north) = (studio["x"].as_i64().unwrap(), studio["y"].as_i64().unwrap());
    let rows = studio["rows"].as_array().unwrap();
    let mut blocked = 0;
    for (y, row) in rows.iter().enumerate() {
        for (x, there) in row.as_str().unwrap().chars().enumerate() {
            let cell = Cell::new(west as i32 + x as i32, north as i32 + y as i32);
            assert_eq!(there == '.', land.walkable(cell), "{cell:?}");
            blocked += usize::from(there == '#');
        }
    }
    assert!(rows.len() == 48 && blocked > 40, "{blocked}");
}

#[test]
fn a_walk_crosses_the_edits_and_ends_at_a_fence_that_only_the_map_has() {
    let (mut edited, _) = begin(&course()).unwrap();
    let mut plain = without_a_map();
    let (on_map, without) = (cross(&mut edited), cross(&mut plain));
    let height = |w: &mut World, p: &Pos| w.area_mut().elevation(*p).unwrap() / 1024;
    let heights: BTreeSet<_> = on_map.iter().map(|p| height(&mut edited, p)).collect();
    let level = height(&mut plain, &LAND.start.center());
    assert_eq!(heights, BTreeSet::from([level, level + 1]));
    assert!(without.iter().all(|p| height(&mut plain, p) == level));

    let end = on_map.last().unwrap();
    assert_eq!(end.cell(), from_start(FENCE - 1, -9), "before the fence");
    let stones = from_start(WATER, -9);
    assert!(on_map.iter().any(|p| p.cell() == stones));
    assert_eq!(on_map[on_map.len() - 10], *end, "and held there");
    let fence = from_start(FENCE, -9);
    assert!(without.iter().any(|p| p.cell() == fence), "free without it");
}

#[test]
fn a_map_without_changes_begins_the_same_journey_as_no_map() {
    let mut plain = without_a_map();
    let (mut mapped, report) = begin(&unedited()).unwrap();
    assert_eq!(report, Report::default());
    assert!(saved(&plain) == saved(&mapped));
    for w in [&mut plain, &mut mapped] {
        cross(w);
    }
    assert!(saved(&plain) == saved(&mapped));
}

#[test]
fn a_journey_on_a_map_repeats_and_resumes_without_the_file() {
    let (mut first, _) = begin(&course()).unwrap();
    let (mut again, _) = begin(&course()).unwrap();
    for w in [&mut first, &mut again] {
        go(w, 2, 0);
        go(w, 0, -5);
    }
    let halfway = saved(&first);
    assert!(halfway == saved(&again));
    let mut resumed = resumed(&halfway);
    assert_eq!(*resumed.area_mut(), *first.area_mut());
    for w in [&mut first, &mut resumed] {
        go(w, 0, -4);
        go(w, 10, 0);
    }
    let end = first.observe().player.position.cell();
    assert_eq!(end, from_start(FENCE - 1, -9));
    assert!(saved(&first) == saved(&resumed));
}

/// The old road gives way to what the studio put there, as to all of today's land.
#[test]
fn what_is_in_the_ground_follows_the_edited_land() {
    let mut plain = without_a_map();
    let bank = plain.area_mut().old().banks()[0];
    let cells = (-2..=2).flat_map(|y| (-2..=2).map(move |x| (x, y)));
    let at = bank.from.cell();
    let paved = cells.map(|(x, y)| (at.x + x, at.y + y));
    let (mut world, _) = begin(&map(json!([]), ground(paved, "road"), json!([]))).unwrap();
    assert!(on_bare_grass(world.area_mut()) > 0);
    assert!(!world.area_mut().old().banks().contains(&bank));
}

/// The studio lets one raise the ground under a tree of the land and saves only the heights. The
/// tree stays and is as good as any other: in the way, seen, saved and resumed. However the same
/// land is written, it is the same journey.
#[test]
fn a_tree_left_on_a_cliff_is_walked_up_to_saved_and_resumed() {
    // A tree one gets to straight ahead from two steps out of the town, with room on its left.
    let free = |ahead, right| {
        let cell = from_start(ahead, right);
        LAND.walkable(cell) && LAND.tile(cell).unwrap().feature != Some(Feature::Entrance)
    };
    let reached = |&(ahead, right): &(i32, i32)| {
        LAND.tile(from_start(ahead, right)).unwrap().feature == Some(Feature::Tree)
            && (0..=right).all(|r| free(2, r))
            && (2..ahead).all(|a| (right - 1..=right + 1).all(|r| free(a, r)))
            && (ahead - 2..ahead + 4).all(|a| (right - 3..right).all(|r| free(a, r)))
    };
    let mut trees = (4..60).flat_map(|right| (8..60).map(move |ahead| (ahead, right)));
    let (ahead, right) = trees.find(reached).expect("a tree in the open");
    let tree = from_start(ahead, right);
    let (x, y) = (tree.x, tree.y);
    let level = LAND.corners(tree).unwrap().nw;
    let north = json!([[x, y, level + 5], [x + 1, y, level + 5]]);
    assert_eq!(LAND.tile(tree).unwrap().ground, Ground::Grass);
    let older = with(SAVED, "heights", north.clone());
    let same = [
        map(north.clone(), json!([]), json!([])),
        map(north.clone(), json!([]), json!([[x, y, "tree"]])),
        map(north, json!([[x, y, "grass"]]), json!([[x, y, "tree"]])),
        redrawn(&with(&older, "cells", json!([]))),
        redrawn(&with(&older, "cells", json!([[x, y, 0, 1]]))),
    ];
    let (land, report) = draw(&same[0]).unwrap();
    assert!(land.corners(tree).unwrap().cliff());
    assert_eq!(land.tile(tree), LAND.tile(tree));
    assert_eq!((report.changed_cells, report.changed_corners), (0, 2));
    for text in &same {
        assert!(draw(text).unwrap() == (land.clone(), report.clone()));
    }
    let (mut world, _) = begin(&same[0]).unwrap();
    assert!(saved(&world) == saved(&begin(&same[4]).unwrap().0));
    // Out of the way of this walk.
    world = world.with_foe_ahead();

    go(&mut world, 2, 0);
    go(&mut world, 0, right);
    let track = go(&mut world, ahead, 0);
    let end = track.last().unwrap();
    assert_eq!(end.cell(), from_start(ahead - 1, right), "before the tree");
    let halfway = saved(&world);
    let mut resumed = resumed(&halfway);
    assert_eq!(resumed.area_mut().tile(tree), LAND.tile(tree));
    for w in [&mut world, &mut resumed] {
        go(w, 1, 0);
        // Around it and past it on the left.
        go(w, 0, -2);
        let past = go(w, 4, 0);
        assert!(
            (ahead + 1..)
                .take(4)
                .any(|a| from_start(a, right - 2) == past.last().unwrap().cell())
        );
    }
    assert!(saved(&world) == saved(&resumed));
}

/// Water and walls on all of the start's surroundings but the straight way to the tomb: the
/// smallest land a map can leave. `World::with_encounter` goes on without an enemy where it finds
/// no safe spot, and here it must find one.
#[test]
fn the_narrowest_way_to_the_first_tomb_still_has_its_enemy() {
    let tomb = place("crypt");
    let far = (1..LAND.width).find(|&ahead| from_start(ahead, 0) == tomb);
    let far = far.expect("no crypt lies straight ahead of the start");
    let sides = (-2..=far + 1).flat_map(|ahead| [(ahead, -1), (ahead, 1)]);
    let ends = [(far + 1, 0), (-1, 0), (-2, 0)];
    let own = |&(x, y): &(i32, i32)| {
        let feature = LAND.tile(Cell::new(x, y)).unwrap().feature;
        matches!(feature, None | Some(Feature::Tree))
    };
    let around = sides
        .chain(ends)
        .map(|(ahead, right)| from_start(ahead, right));
    let moat: Vec<_> = around.map(|c| (c.x, c.y)).filter(own).collect();
    let cleared = ground(moat.iter().copied(), "none");
    let text = map(json!([]), ground(moat, "water"), cleared);
    let (mut world, report) = begin(&text).unwrap();
    let told = LAND.sites.iter().filter_map(|s| match &s.duty {
        Duty::Tell(name) => Some(name),
        _ => None,
    });
    let all: BTreeSet<_> = told.collect();
    assert_eq!(BTreeSet::from_iter(&report.cut_off), all);
    go(&mut world, 1, 0);
    let foes = world.objects().combatants;
    assert!(!foes.is_empty(), "nobody guards the way");
    let mut resumed = resumed(&saved(&world));
    assert_eq!(resumed.objects().combatants.len(), foes.len());
    go(&mut resumed, -1, 0);
}

/// The owner chose that such a map is played. That the shopkeeper stays away for the whole journey,
/// and not only until the way is open, is what residents do today (#235).
#[test]
fn a_town_with_its_doors_shut_is_played_without_a_shopkeeper_and_told() {
    let doors = |kinds: &[&str]| -> Vec<(i32, i32)> {
        let sites = LAND
            .sites
            .iter()
            .filter(|s| kinds.contains(&s.kind.as_str()));
        sites.map(|s| (s.door.x, s.door.y)).collect()
    };
    let shut = |kinds: &[&str]| map(json!([]), json!([]), ground(doors(kinds), "fence"));
    let settled =
        |w: &mut World| crate::explore::residents::settle(w.area_mut(), CONTENT.shopkeeper()).len();
    assert_eq!(settled(&mut without_a_map()), 1);
    let mut kinds = LAND.sites.iter().map(|s| s.kind.as_str());
    let work = kinds
        .find(|kind| kind.starts_with("hamlet_1.workshop."))
        .unwrap();
    let hamlet = work.replace("hamlet_1.workshop", "hamlet");
    let cases = [
        (vec!["town.general_store"], vec!["general_store"]),
        (vec!["town.house"], vec!["town_houses"]),
        (vec!["hamlet_1.house"], vec![]),
        (vec!["hamlet_1.house", work], vec![&*hamlet]),
    ];
    for (kinds, told) in cases {
        let (mut world, report) = begin(&shut(&kinds)).unwrap();
        assert_eq!(report.cut_off, told, "{kinds:?}");
        let town = kinds[0].starts_with("town");
        assert_eq!(settled(&mut world), usize::from(!town), "{kinds:?}");
        go(&mut world, 5, 0);
        assert!(saved(&world) == saved(&resumed(&saved(&world))));
    }
}

/// Also those that no hamlet of today's land lives on.
#[test]
fn a_hamlet_is_told_of_by_what_it_lives_on() {
    for (living, name) in [
        (Livelihood::Farming, "farming"),
        (Livelihood::Fishing, "fishing"),
        (Livelihood::Forestry, "forestry"),
        (Livelihood::Mining, "mining"),
        (Livelihood::Trade, "trade"),
    ] {
        let livings = BTreeMap::from([(4, super::name(living))]);
        let role = |role| SiteRole::Building {
            settlement: Settlement::Hamlet(4),
            role,
            frontage: (0, 1),
        };
        let told = Duty::Tell(format!("hamlet.{name}"));
        let (at, door) = (Cell::new(3, 3), Cell::new(3, 4));
        let home = site(at, door, role(BuildingRole::House), &livings);
        assert_eq!((home.kind.as_str(), &home.duty), ("hamlet_4.house", &told));
        assert_eq!((home.at, home.door), (at, door));
        let work = site(at, door, role(BuildingRole::Workshop(living)), &livings);
        assert_eq!(
            (work.kind, work.duty),
            (format!("hamlet_4.workshop.{name}"), told)
        );
    }
}

/// Places told of together share a name. Two hamlets never do, or the player could not tell which.
#[test]
fn every_place_that_can_be_cut_off_has_a_name_of_its_own() {
    let mut named = BTreeMap::<&str, BTreeSet<&str>>::new();
    for site in &LAND.sites {
        if let Duty::Tell(name) = &site.duty {
            let hamlet = site
                .kind
                .split_once('.')
                .filter(|_| !site.kind.starts_with("town"));
            let place = hamlet.map_or(site.kind.as_str(), |(hamlet, _)| hamlet);
            named.entry(name).or_default().insert(place);
        }
    }
    let named: Vec<_> = named
        .into_iter()
        .map(|(name, places)| (name, places.into_iter().collect::<Vec<_>>()))
        .collect();
    let expected = [
        ("abandoned_mine", "abandoned_mine"),
        ("general_store", "town.general_store"),
        ("hamlet.fishing", "hamlet_2"),
        ("hamlet.forestry", "hamlet_1"),
        ("hamlet.mining", "hamlet_0"),
        ("ruins", "ruins"),
        ("town_houses", "town.house"),
        ("watchtower", "watchtower"),
    ];
    assert_eq!(named, expected.map(|(name, place)| (name, vec![place])));
}

// Refusing. The rules themselves are in `tests/map_rules.rs`, on lands made there.

/// What the land of the game itself asks of a map: its start, what lies before it, and its places.
#[test]
fn the_places_of_the_game_are_kept() {
    use Reason::*;
    let good = *LAND
        .goods
        .iter()
        .min_by_key(|c| c.distance_squared(LAND.start))
        .unwrap();
    let ring = (-2..=2).flat_map(|ahead| (-1..=1).map(move |right| from_start(ahead, right)));
    let ring = ring.filter(|&cell| cell != LAND.start && cell != good);
    let ring = ring.map(|c| (c.x, c.y));
    let fence = |cell: Cell| map(json!([]), json!([]), json!([[cell.x, cell.y, "fence"]]));
    let (house, tower, own_fence) = (place("town.house"), place("memorial"), place("rockfall"));
    let mut cases = vec![
        (fence(LAND.start), StartBlocked, LAND.start),
        (fence(good), GoodsBuried, good),
        (
            map(json!([]), ground(ring, "water"), json!([])),
            TombCutOff,
            place("crypt"),
        ),
        (fence(house), Protected, house),
        (
            map(json!([[tower.x + 1, tower.y + 1, 6]]), json!([]), json!([])),
            Protected,
            tower,
        ),
        (
            map(
                json!([]),
                ground([(own_fence.x, own_fence.y)], "road"),
                json!([]),
            ),
            Protected,
            own_fence,
        ),
    ];
    cases.extend(["camp", "cemetery", "cairn"].map(|kind| {
        let at = place(kind);
        (fence(at), PlaceBlocked, at)
    }));
    for (text, reason, at) in cases {
        let refusal = draw(&text).unwrap_err();
        assert_eq!((refusal.reason, refusal.at), (reason, Some(at)));
    }
}

/// Text no writer of a map would write, and the real save of a studio with buildings in it.
#[test]
fn a_file_that_is_no_such_map_is_refused() {
    let huge = unedited().replacen('{', "{\"x\":1e999,", 1);
    for text in ["", "{}", &huge, &"[".repeat(100_000)] {
        assert_eq!(read(text).unwrap_err(), Reason::Unreadable.into());
    }
    let refusal = read(HOUSE).unwrap_err();
    let at = Some(Cell::new(756, 753));
    assert_eq!((refusal.reason, refusal.at), (Reason::NotYet, at));
}

/// A map is all of its file or nothing: cut off anywhere, with a byte too many anywhere, or with a
/// byte that is no text anywhere, it is damaged.
#[test]
fn a_file_damaged_anywhere_is_refused() {
    let refused = |bytes: &[u8], how: &str| {
        let refusal = Map::read(bytes).expect_err(how);
        assert_eq!(refusal, Reason::Unreadable.into(), "{how}");
    };
    for whole in [SAVED, TODAY] {
        let whole = whole.trim_end().as_bytes();
        let map = Map::read(whole).unwrap();
        for at in 0..=whole.len() {
            let (before, after) = whole.split_at(at);
            if !after.is_empty() {
                refused(before, &format!("cut off at {at}"));
            }
            for byte in [0, 0x1b, 0x80, 0xc3, 0xff] {
                let more = [before, &[byte], after].concat();
                refused(&more, &format!("{byte:#x} put in at {at}"));
                if let Some((_, rest)) = after.split_first() {
                    let other = [before, &[byte], rest].concat();
                    refused(&other, &format!("{byte:#x} in place of {at}"));
                }
            }
        }
        for byte in 0..=u8::MAX {
            for (more, how) in [
                ([whole, &[byte]].concat(), "after the end"),
                ([&[byte], whole].concat(), "before the start"),
            ] {
                // Blank space around the text is part of a well-formed one.
                if b" \t\r\n".contains(&byte) {
                    assert_eq!(Map::read(&more).unwrap(), map);
                } else {
                    refused(&more, &format!("{byte:#x} {how}"));
                }
            }
        }
        for (end, how) in [
            (&b"\0broken suffix"[..], "text after a NUL"),
            (b"\0\0\0\0", "NULs after the end"),
            (b"\n{}", "a second text"),
            (whole, "the map twice"),
        ] {
            refused(&[whole, end].concat(), how);
        }
        refused(&[&b"\xef\xbb\xbf"[..], whole].concat(), "a byte order mark");
        let wide: Vec<u8> = whole.iter().flat_map(|&byte| [byte, 0]).collect();
        refused(&wide, "UTF-16");
    }
}

/// Damaged bytes and well-formed nonsense. Whatever is taken has to begin and run.
#[test]
fn no_file_brings_the_game_down() {
    let mut state = 0x5eed_u64;
    let mut below = |n: usize| {
        state = super::super::dungeon::mix(state);
        (state % n as u64) as usize
    };
    for whole in [SAVED, TODAY] {
        let mut refused = 0;
        for _ in 0..4_000 {
            let mut bytes = whole.as_bytes().to_vec();
            for _ in 0..=below(4) {
                let at = below(bytes.len().max(1));
                if bytes.len() < 2 {
                    break;
                }
                match below(3) {
                    0 => bytes[at] = b"0123456789[]{},.-e\"\\ "[below(21)],
                    1 => drop(bytes.remove(at)),
                    _ => bytes.truncate(at.max(1)),
                }
            }
            refused += usize::from(Map::read(&bytes).is_err());
        }
        assert!((1_000..4_000).contains(&refused), "{refused}");
    }

    let (mut begun, mut turned_away) = (0, 0);
    for _ in 0..16 {
        let mut rows = [BTreeMap::new(), BTreeMap::new(), BTreeMap::new()];
        for _ in 0..below(8) {
            let c = from_start(1 + below(8) as i32, -16 + below(12) as i32);
            rows[0].insert((c.x, c.y), json!(below(21)));
        }
        // Moats and fences close around the start, the enemy's ground and the town.
        for _ in 0..below(500) {
            let (ahead, right) = (14 - below(50) as i32, -16 + below(36) as i32);
            let at = from_start(ahead, right);
            if right == 0 || LAND.tile(at).unwrap().feature.is_some() {
                continue;
            }
            let cell = (at.x, at.y);
            let under = ["grass", "road", "dirt", "water", "stone"][below(5)];
            let on = match (under, below(3)) {
                (_, 0) => "none",
                ("water", _) => "stones",
                (_, 1) => "fence",
                _ => "house",
            };
            rows[1].insert(cell, json!(under));
            rows[2].insert(cell, json!(on));
        }
        let [heights, under, on] = rows.map(|rows| {
            let rows = rows.iter().map(|((x, y), what)| json!([x, y, what]));
            rows.collect::<Value>()
        });
        match begin(&map(heights, under, on)) {
            Ok((mut world, _)) => {
                on_bare_grass(world.area_mut());
                go(&mut world, -10, 0);
                go(&mut world, 0, -10);
                saved(&world);
                begun += 1;
            }
            Err(MapRefusal::Definitions(refusal)) => panic!("{refusal}"),
            Err(_) => turned_away += 1,
        }
    }
    assert!(begun >= 4, "{begun} begun, {turned_away} refused");
}
