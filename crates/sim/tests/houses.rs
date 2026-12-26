//! The houses of the settlements (issue #240): what always holds of one, over every size a
//! definition may give, on all four sides.
use goccha_definitions::house::{House, Houses, Kind};
use goccha_definitions::{Value, json, read};
use goccha_sim::explore::house::{Rows, build, outside, rows};
use goccha_sim::explore::map::{Barrier, Building, Catalogue, Cell, Facing, MAX_SIDE, Plan, Walls};
use std::collections::{BTreeMap, BTreeSet};
use std::path::Path;

const FRONTS: [Facing; 4] = [Facing::South, Facing::East, Facing::North, Facing::West];
const EXTERIOR: &str = include_str!("../../../client/exterior/catalog.json");
const FURNITURE: &str = include_str!("../../../client/furniture/catalog.json");
const OUTSIDES: &str = include_str!("../../../client/exterior/tests/plans.json");

fn shipped() -> Houses {
    Houses::open(&Path::new(env!("CARGO_MANIFEST_DIR")).join("../..")).unwrap()
}

fn known() -> Catalogue {
    Catalogue::read(EXTERIOR, FURNITURE).unwrap()
}

fn step(front: Facing) -> (i32, i32) {
    match front {
        Facing::South => (0, 1),
        Facing::East => (1, 0),
        Facing::North => (0, -1),
        Facing::West => (-1, 0),
    }
}

fn beside(c: Cell, (dx, dy): (i32, i32)) -> Cell {
    Cell::new(c.x + dx, c.y + dy)
}

/// The rooms of a storey: cells that no wall, window or door parts.
fn rooms(plan: &Plan, walls: &Walls) -> Vec<BTreeSet<Cell>> {
    let mut rooms: Vec<BTreeSet<Cell>> = vec![];
    for start in plan.cells() {
        if rooms.iter().any(|room| room.contains(&start)) {
            continue;
        }
        let (mut room, mut open) = (BTreeSet::from([start]), vec![start]);
        while let Some(c) = open.pop() {
            for side in FRONTS.map(step) {
                let next = beside(c, side);
                if plan.covers(next) && walls.between(c, next).is_none() && room.insert(next) {
                    open.push(next);
                }
            }
        }
        rooms.push(room);
    }
    rooms
}

fn across(room: &BTreeSet<Cell>) -> (i32, i32) {
    let long = |n: &dyn Fn(&Cell) -> i32| {
        room.iter().map(n).max().unwrap() - room.iter().map(n).min().unwrap() + 1
    };
    (long(&|c| c.x), long(&|c| c.y))
}

/// What is wrong with a house, if anything. Gives the sizes of its rooms, storey by storey.
fn examine(house: &House, front: Facing, built: &Rows) -> Result<Vec<Vec<(i32, i32)>>, String> {
    let plans = Plan::storeys(&built.storeys).map_err(|no| format!("{:?}", no.reason))?;
    let mut sizes = vec![];
    for (k, plan) in plans.iter().enumerate() {
        let walls = plan.walls();
        let rooms = rooms(plan, &walls);
        let of = |c: Cell| rooms.iter().position(|room| room.contains(&c));
        let mut doors = vec![];
        let mut between: BTreeMap<_, usize> = BTreeMap::new();
        let mut lit = BTreeSet::new();
        for c in plan.cells() {
            if walls.solid(c) {
                return Err(format!("storey {k}: {c:?} is solid"));
            }
            for side in FRONTS.map(step) {
                let next = beside(c, side);
                match (walls.between(c, next), of(next)) {
                    (None, None) => return Err(format!("storey {k}: open at {c:?}")),
                    (Some(Barrier::Door), None) => doors.push(side),
                    (Some(Barrier::Window), None) => {
                        lit.insert(of(c));
                    }
                    (Some(Barrier::Window), Some(_)) => {
                        return Err(format!("storey {k}: a window inside at {c:?}"));
                    }
                    (Some(Barrier::Door), room) => *between.entry((of(c), room)).or_default() += 1,
                    _ => {}
                }
            }
        }
        let expected = if k == 0 { vec![step(front)] } else { vec![] };
        if doors != expected {
            return Err(format!("storey {k}: outer doors {doors:?}"));
        }
        // One door from room to room, and no room that is not reached.
        if between.iter().any(|((a, b), n)| a == b || *n != 1)
            || between.len() != 2 * (rooms.len() - 1)
        {
            return Err(format!(
                "storey {k}: ways {between:?} between {} rooms",
                rooms.len()
            ));
        }
        if lit.len() != rooms.len() {
            return Err(format!("storey {k}: a room without a window"));
        }
        let mut all: Vec<_> = rooms.iter().map(across).collect();
        if let Facing::East | Facing::West = front {
            all = all.into_iter().map(|(x, y)| (y, x)).collect();
        }
        if rooms
            .iter()
            .zip(&all)
            .any(|(room, (x, y))| *x < 2 || *y < 2 || room.len() as i32 != x * y)
        {
            return Err(format!("storey {k}: rooms {all:?}"));
        }
        all.sort();
        sizes.push(all);
    }
    if built.fire.is_some() != house.fire.is_some() {
        return Err("its fire".into());
    }
    if let Some((at, facing)) = built.fire {
        let walls = plans[0].walls();
        let (x, y) = step(facing);
        let behind = walls.between(at, beside(at, (-x, -y)));
        let ahead = beside(at, (x, y));
        if behind != Some(Barrier::Wall)
            || walls.between(at, ahead).is_some()
            || !plans[0].covers(ahead)
        {
            return Err(format!(
                "the fire at {at:?} looks {facing:?}, behind it {behind:?}"
            ));
        }
    }
    Ok(sizes)
}

fn house(size: (i32, i32), back: Option<u32>, annex: &Value) -> Option<House> {
    let fire = if annex.get("tower").is_some() {
        json!(null)
    } else {
        json!("hearth")
    };
    let house = json!({
        "kind": "house", "visitors_per_day": 0, "exteriors": ["house"],
        "sizes": [{ "width_cells": size.0, "depth_cells": size.1 }],
        "storeys": 2, "back_room_cells": back, "annex": annex, "fire": fire,
    });
    read("house", &house.to_string()).ok()
}

fn examine_all(house: &House, draw: u64) {
    let south = rows(house, Facing::South, draw);
    let sizes = examine(house, Facing::South, &south);
    let told = |front, built: &Rows, why: &str| -> ! {
        let plan = built
            .storeys
            .iter()
            .map(|rows| rows.join("\n"))
            .collect::<Vec<_>>()
            .join("\n\n");
        panic!(
            "{front:?}, {:?}, {:?}, {:?}: {why}\n{plan}",
            house.sizes, house.back_room_cells, house.annex
        )
    };
    let sizes = sizes.unwrap_or_else(|why| -> Vec<_> { told(Facing::South, &south, &why) });
    for front in FRONTS {
        let built = rows(house, front, draw);
        match examine(house, front, &built) {
            Ok(turned) if turned == sizes => {}
            Ok(turned) => told(
                front,
                &built,
                &format!("rooms {turned:?}, to the south {sizes:?}"),
            ),
            Err(why) => told(front, &built, &why),
        }
    }
}

#[test]
fn every_house_a_definition_allows_is_whole() {
    let sides = 4..=MAX_SIDE as i32;
    let mut draw = 0;
    for size in sides
        .clone()
        .flat_map(|x| sides.clone().map(move |y| (x, y)))
    {
        for back in std::iter::once(None).chain((3..=12).map(Some)) {
            draw += 1;
            examine_all(&house(size, back, &Value::Null).unwrap(), draw);
        }
    }
}

/// Both ends of what an annex may measure and some between; all of it was examined once for #240.
#[test]
fn every_annex_a_definition_allows_joins() {
    const PARTS: [i32; 5] = [3, 4, 5, 8, 12];
    let sides = 4..=MAX_SIDE as i32;
    let mut seen = 0;
    for size in sides
        .clone()
        .flat_map(|x| sides.clone().map(move |y| (x, y)))
    {
        for (wide, deep) in PARTS.iter().flat_map(|x| PARTS.map(move |y| (x, y))) {
            let wing = json!({ "wing": { "width_cells": wide, "depth_cells": deep } });
            let tower =
                json!({ "tower": { "width_cells": wide, "depth_cells": deep, "storeys": 3 } });
            for annex in [wing, tower] {
                let back = [None, Some(3), Some(5)][seen % 3];
                if let Some(house) = house(size, back, &annex) {
                    examine_all(&house, seen as u64);
                    seen += 1;
                }
            }
        }
    }
    assert!(seen > 1000, "{seen}");
}

/// The chimney comes out of the ridge, which runs along the longer side of the main part, or as the
/// look says where it is square.
#[test]
fn the_fire_is_under_the_ridge() {
    let (known, sides) = (known(), 4..=MAX_SIDE as i32);
    let (mut inner, mut squares) = (0, BTreeSet::new());
    let mut draw = 0;
    for (wide, deep) in sides
        .clone()
        .flat_map(|x| sides.clone().map(move |y| (x, y)))
    {
        for (back, front) in [None, Some(3), Some(4), Some(6)]
            .into_iter()
            .flat_map(|back| FRONTS.map(|front| (back, front)))
        {
            draw += 1;
            let house = house((wide, deep), back, &Value::Null).unwrap();
            let built = build(&house, Cell::new(0, 0), front, draw, &known).unwrap();
            let fire = &built.storeys[0].things[0];
            // In the world, west to east and north to south.
            let turned = matches!(front, Facing::East | Facing::West);
            let (wide, deep) = if turned { (deep, wide) } else { (wide, deep) };
            let way = built.look["ridge_way"].as_str().unwrap();
            let north_to_south = deep > wide || deep == wide && way == "deep";
            let (i, n) = if north_to_south {
                (fire.at.x, wide)
            } else {
                (fire.at.y, deep)
            };
            let told = format!(
                "{wide} by {deep}, {back:?}, {front:?}, {way}: {:?}",
                fire.at
            );
            assert!((2 * i + 1 - n).abs() <= 1, "{told}");
            if wide == deep {
                squares.insert((format!("{front:?}"), north_to_south));
            }
            let (x, y) = step(fire.facing);
            inner += i32::from(built.storeys[0].plan.covers(beside(fire.at, (-x, -y))));
        }
    }
    // A square goes either way on every side, and the partition is used where it can be.
    assert_eq!(squares.len(), 8);
    assert!(inner > 100, "{inner}");
}

#[test]
fn a_house_of_unknown_parts_is_not_built() {
    let known = known();
    let built = |field: &str, value: Value| {
        let mut house = goccha_definitions::to_value(shipped().get(Kind::House)).unwrap();
        house[field] = value;
        let house: House = read("house", &house.to_string()).unwrap();
        build(&house, Cell::new(0, 0), Facing::South, 0, &known).is_some()
    };
    assert!(built("fire", json!("cooking_stove")));
    for (field, wrong) in [
        ("fire", json!("hearht")),
        ("fire", json!("clutter_candle")),
        ("exteriors", json!(["palace"])),
    ] {
        assert!(!built(field, wrong.clone()), "{wrong}");
    }
}

/// The marks differ with the side, because of how partitions are read. What they mean does not.
#[test]
fn a_house_is_the_same_on_every_side() {
    for (kind, draw) in Kind::ALL
        .into_iter()
        .flat_map(|kind| (0..16).map(move |draw| (kind, draw)))
    {
        let houses = shipped();
        let turned = |front| {
            let built = rows(houses.get(kind), front, draw);
            let deep = built.storeys[0].len() as i32;
            let wide = built.storeys[0][0].len() as i32;
            // As one looks at its front from the street.
            let home = |c: Cell| match front {
                Facing::South => (c.x, deep - 1 - c.y),
                Facing::East => (deep - 1 - c.y, wide - 1 - c.x),
                Facing::North => (wide - 1 - c.x, c.y),
                Facing::West => (c.y, c.x),
            };
            let sides = |front: Facing| FRONTS.iter().position(|f| *f == front).unwrap() as i32;
            let fire = built
                .fire
                .map(|(at, to)| (home(at), (sides(to) - sides(front)).rem_euclid(4)));
            let plans = Plan::storeys(&built.storeys).unwrap();
            let storeys: Vec<_> = plans
                .iter()
                .map(|plan| {
                    let walls = plan.walls();
                    let mut stand: Vec<_> = plan
                        .cells()
                        .flat_map(|c| FRONTS.map(|side| (c, beside(c, step(side)), side)))
                        .filter_map(|(c, next, side)| {
                            let turn = (sides(side) - sides(front)).rem_euclid(4);
                            walls.between(c, next).map(|stands| (home(c), turn, stands))
                        })
                        .collect();
                    stand.sort();
                    stand
                })
                .collect();
            (storeys, fire)
        };
        let south = turned(Facing::South);
        for front in FRONTS {
            assert_eq!(turned(front), south, "{kind:?} {front:?} {draw}");
        }
    }
}

#[test]
fn the_game_and_the_studio_can_read_every_house() {
    let (houses, known) = (shipped(), known());
    for (kind, draw) in Kind::ALL
        .into_iter()
        .flat_map(|kind| (0..24).map(move |draw| (kind, draw)))
    {
        let house = houses.get(kind);
        for front in FRONTS {
            let at = Cell::new(30, 70);
            let built = build(house, at, front, draw, &known).unwrap();
            let form = rows(house, front, draw);
            let mut storeys: Vec<_> = form
                .storeys
                .iter()
                .map(|rows| json!({ "rows": rows, "things": [] }))
                .collect();
            if let Some((at, facing)) = form.fire {
                let facing = format!("{facing:?}").to_lowercase();
                let fire = json!({ "piece": house.fire, "at": [at.x, at.y], "facing": facing });
                storeys[0]["things"] = json!([fire]);
            }
            let written = json!({
                "at": [at.x, at.y], "use": built.purpose, "storeys": storeys, "look": built.look,
            });
            assert_eq!(
                Building::read(written, &known).as_ref(),
                Ok(&built),
                "{kind:?} {draw}"
            );
        }
    }
}

/// Uses, seeds and what each chooses, written by tools/art/exterior/plan.py. exterior.gd is held to
/// the same list.
#[test]
fn a_use_chooses_the_same_look_as_in_the_picture() {
    let (known, told) = (known(), read_value(OUTSIDES));
    let looks = told["looks"].as_array().unwrap();
    assert!(looks.len() >= 40);
    for told in looks {
        let (purpose, seed) = (told[0].as_str().unwrap(), told[1].as_u64().unwrap());
        let look = known.look(purpose, seed as u32).map(Value::Object);
        assert_eq!(look.as_ref(), Some(&told[2]), "{purpose} {seed}");
    }
    assert_eq!(known.look("palace", 0), None);
}

fn read_value(text: &str) -> Value {
    text.parse().unwrap()
}

/// Houses of every kind, as whoever draws them is told: a use's look, the rows and the fire. The
/// client and `just exterior check` hold the drawing to these: that each fire has its chimney
/// straight above it, whatever the roof. With `GOCCHA_WRITE_HOUSES` set the list is written anew.
#[test]
fn the_drawing_is_tried_on_these_houses() {
    const FILE: &str = "../../client/explore/tests/houses.json";
    let (houses, known) = (shipped(), known());
    let mut lines = vec![];
    for kind in Kind::ALL {
        let house = houses.get(kind);
        let count = 4 * house.sizes.len() as u64;
        for draw in 0..count {
            let front = FRONTS[draw as usize % 4];
            let built = build(house, Cell::new(0, 0), front, draw, &known).unwrap();
            let storeys = built.storeys.iter().map(|storey| outside(&storey.plan));
            let storeys: Vec<_> = storeys.map(|rows| json!({ "rows": rows })).collect();
            let fires = built.storeys[0].things.iter();
            let fires: Vec<_> = fires.map(|fire| [fire.at.x, fire.at.y]).collect();
            let kind = goccha_definitions::to_value(kind).unwrap();
            let line = json!({
                "kind": kind, "storeys": storeys, "fires": fires, "look": built.look,
            });
            lines.push(line.to_string());
        }
    }
    let told = format!("[\n{}\n]\n", lines.join(",\n"));
    let file = Path::new(env!("CARGO_MANIFEST_DIR")).join(FILE);
    if std::env::var_os("GOCCHA_WRITE_HOUSES").is_some() {
        std::fs::write(&file, &told).unwrap();
    }
    let kept = std::fs::read_to_string(&file).unwrap_or_default();
    assert!(kept == told, "{FILE} is not what the houses are now");
}
