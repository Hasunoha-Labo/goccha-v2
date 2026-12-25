//! The burial place of a town. The town dug rows for its dead, one beside the other as each
//! filled up. Under them, or on the same floor farther from the mouth, are the rows of those
//! before it, of which the last breaks into a tomb that was there first and was sealed.
use super::super::layout::Draw;
use super::dwell::settle;
use super::flight::{Flight, run};
use super::grid::*;
use super::rooms::{Attached, Wish, attach, break_through, clear};
use super::{Draft, Dug, Redo};
use crate::explore::Cell;
use std::collections::BTreeSet;

/// Every room this way of digging makes. The description of the place gives each its reason.
pub const ROOMS: [&str; 16] = [
    SHRINE,
    KEEPERS,
    FAMILY,
    STAIR,
    TURN,
    BONES,
    GOODS,
    WET,
    OLDEST,
    SEALED,
    BELOW,
    AROUND_TOMB,
    WAY,
    TOMB,
    FOLLOWER,
    OFFERING,
];
/// The floors it knows, from the ground down. Those of one floor lie next to each other.
pub const FLOORS: [&str; 3] = [TOWN, OLD, FIRST];
pub const TOWN: &str = "town";
pub const OLD: &str = "old";
pub const FIRST: &str = "first";

const SHRINE: &str = "shrine";
const KEEPERS: &str = "keepers_room";
pub const FAMILY: &str = "family_tomb";
const STAIR: &str = "old_stair";
const TURN: &str = "bier_turn";
pub const BONES: &str = "bone_room";
const GOODS: &str = "grave_goods";
const WET: &str = "water_gallery";
pub const OLDEST: &str = "oldest_row";
pub const SEALED: &str = "sealed_mouth";
const BELOW: &str = "below_the_seal";
const AROUND_TOMB: &str = "round_walk";
const WAY: &str = "long_way";
const TOMB: &str = "tomb";
const FOLLOWER: &str = "followers_grave";
const OFFERING: &str = "offering_room";

const SMALL: [(i32, i32); 2] = [(3, 3), (4, 3)];

/// A row for the dead, dug off a passage.
struct Row {
    /// Along its middle or, two wide, its near side, from the passage on.
    line: Vec<Cell>,
    cells: BTreeSet<Cell>,
    out: Step,
}

impl Row {
    fn tip(&self) -> Cell {
        *self.line.last().expect("a row is long")
    }
}

/// How a hand digs its rows.
struct Hand {
    turns: i32,
    pitch: usize,
    passage: i32,
    row: i32,
    reach: (i32, i32),
    /// How many in a thousand rows are joined to the one before at the far end.
    joined: usize,
}

/// One floor. `arriving` is the flight down to it, or None for the first, which finds its own.
pub fn level(
    draft: &Draft,
    draw: &mut Draw,
    nth: usize,
    arriving: Option<Flight>,
) -> Result<Dug, Redo> {
    if draft.is(nth, FIRST) {
        let arriving = arriving.ok_or("the tomb has no floor above it")?;
        return first(draft, draw, nth, arriving);
    }
    let (town, old) = (draft.is(nth, TOWN), draft.is(nth, OLD));
    let mut floor = Floor::default();
    let mut mouth = None;
    let (spine, rows) = match arriving {
        None => {
            let (flight, at, way) = shrine(draft, draw, &mut floor);
            mouth = Some(flight);
            let hand = Hand {
                turns: if old { 3 } else { draw.range(2, 3) },
                pitch: 5,
                passage: 2,
                row: if old { draw.range(1, 2) } else { 2 },
                reach: (5, 9),
                joined: 450,
            };
            dig_rows(&mut floor, draw, at, way, &hand)?
        }
        Some(flight) => {
            let hall = flight.arrive(&mut floor);
            let mid = flight.landing();
            draft.room(&mut floor, TURN, hall);
            let ahead = |way: Step| {
                let Cell { x, y } = go(mid, way, 12);
                x.min(WIDTH - x).min(y).min(HEIGHT - y)
            };
            let ways = SIDES
                .into_iter()
                .filter(|&w| !floor.solid.has(go(mid, w, 2)));
            let way = ways.max_by_key(|&w| (ahead(w) * 2 + draw.range(0, 10), w));
            let way = way.ok_or("no way on from the flight")?;
            let hand = Hand {
                turns: draw.range(3, 4),
                pitch: 4,
                passage: 1,
                row: 1,
                reach: (6, 12),
                joined: 300,
            };
            dig_rows(&mut floor, draw, go(mid, way, 2), way, &hand)?
        }
    };
    if rows.len() < if town { 6 } else { 7 } {
        return Err("too few rows");
    }
    let below = draft.drop(nth + 1);
    let half = rows.len() / 2;
    let cells = |rows: &[Row]| -> BTreeSet<_> {
        rows.iter().flat_map(|r| r.cells.iter().copied()).collect()
    };
    let near = |rows: BTreeSet<Cell>| {
        let first = spine.iter().take(spine.len() / 2).copied();
        rows.into_iter().chain(first).collect::<BTreeSet<_>>()
    };
    let near = near(cells(&rows[..half]));
    let mut deep = cells(&rows[half..]);
    deep.extend(&spine[spine.len() / 2..]);

    let (down, oldest) = match old {
        true => {
            let (down, oldest) = seal(draft, draw, &mut floor, &rows, below)?;
            (down, Some(oldest))
        }
        false => {
            let steps = floor.walk(floor.arrival());
            let far = |c: &Cell| steps.to(*c).is_some_and(|d| d * 10 > steps.most() * 7);
            let wish = Wish {
                hosts: floor.open.iter().filter(far).collect(),
                sizes: &SMALL,
                below: Some(below),
            };
            let Attached { cells, down, .. } =
                attach(&mut floor, draw, &wish).ok_or("no place for the old stair")?;
            draft.room(&mut floor, STAIR, cells);
            (down.expect("asked for"), None)
        }
    };
    let add = |floor: &mut Floor, draw: &mut Draw, room, hosts, sizes: &[_]| {
        let wish = Wish {
            hosts,
            sizes,
            below: None,
        };
        let made = attach(floor, draw, &wish);
        made.map(|made| draft.room(floor, room, made.cells))
            .is_some()
    };
    if town {
        let mut hosts = floor.rooms[0].cells.clone();
        hosts.extend(spine.iter().take(9));
        if !add(&mut floor, draw, KEEPERS, hosts, &SMALL) {
            return Err("no place for the keepers' room");
        }
        for _ in 0..draw.range(2, 4) {
            let mut hosts = near.clone();
            if !old {
                hosts.extend(rows.iter().map(Row::tip));
            }
            add(&mut floor, draw, FAMILY, hosts, &[(3, 3), (4, 3), (4, 4)]);
        }
    }
    if old {
        let mut hosts = deep.clone();
        hosts.extend(&spine);
        if !add(&mut floor, draw, BONES, hosts, &[(6, 4), (5, 4), (7, 4)]) {
            return Err("no place for the bones");
        }
        if !add(&mut floor, draw, GOODS, deep, &[(4, 3), (5, 3), (4, 4)]) {
            return Err("no place for the grave goods");
        }
        flood(draft, draw, &mut floor, &rows, oldest)?;
    }
    let mut lines: BTreeSet<_> = spine.iter().copied().collect();
    lines.extend(rows.iter().flat_map(|r| &r.cells));
    let ways = if town && !old { 1 } else { 2 };
    break_through(&mut floor, draw, ways, &lines);

    let steps = floor.walk(floor.arrival());
    if steps.count() != floor.open.count() {
        return Err("floor out of reach");
    }
    if steps.to(down.top).is_none_or(|d| d * 10 < steps.most() * 6) {
        return Err("the way down is too near");
    }
    floor.older_from = match (town, old) {
        (true, true) => spine.get(spine.len() / 2).and_then(|&c| steps.to(c)),
        (_, old) => old.then_some(0),
    };
    settle(draft, &mut floor, nth)?;
    let wet: Vec<_> = floor.wet.iter().copied().collect();
    floor
        .water
        .add(wet.into_iter().filter(|&c| !floor.lanes.has(c)));
    let dry = floor.open.count() - floor.water.count();
    if floor.walk(floor.arrival()).count() != dry {
        floor.water = Mask::default();
    }
    Ok(Dug {
        floor,
        mouth,
        down: Some(down),
    })
}

/// The first room, where the dead were prayed for, below the mouth. Gives the flight down to it,
/// and where and which way the first passage goes on.
fn shrine(draft: &Draft, draw: &mut Draw, floor: &mut Floor) -> (Flight, Cell, Step) {
    let (w, h) = pick(draw, &[(6, 5), (7, 5), (6, 6)]);
    let (at, way) = match draw.below(3) {
        0 => (Cell::new(8, draw.range(8, 20)), (1, 0)),
        1 => (Cell::new(WIDTH - 9 - w, draw.range(8, 20)), (-1, 0)),
        _ => (Cell::new(draw.range(10, 26), HEIGHT - 10 - h), (0, -1)),
    };
    let hall = block(at, w, h);
    floor.dig(hall.iter().copied());
    draft.room(floor, SHRINE, hall);
    // Two cells of passage between the flight and the room.
    let door = match way {
        (1, 0) => Cell::new(at.x - 1, at.y + h / 2),
        (-1, 0) => Cell::new(at.x + w, at.y + h / 2),
        _ => Cell::new(at.x + w / 2, at.y + h),
    };
    let drop = draft.drop(0);
    let flight = Flight {
        top: go(door, way, -run(drop) - 2),
        way,
        drop,
    };
    floor.dig([door, go(door, way, -1)]);
    flight.reserve_foot(floor);
    let on = match way {
        (1, 0) => Cell::new(at.x + w, at.y + draw.range(1, h - 3)),
        (-1, 0) => Cell::new(at.x - 1, at.y + draw.range(1, h - 3)),
        _ => Cell::new(at.x + draw.range(1, w - 3), at.y - 1),
    };
    (flight, on, way)
}

/// A passage with rows for the dead off both sides. Where the rock ahead is used up it turns.
fn dig_rows(
    floor: &mut Floor,
    draw: &mut Draw,
    mut at: Cell,
    mut way: Step,
    hand: &Hand,
) -> Result<(Vec<Cell>, Vec<Row>), Redo> {
    let (mut spine, mut rows) = (Vec::new(), Vec::new());
    let mut passages = BTreeSet::new();
    let none = BTreeSet::new();
    for leg in 0..hand.turns {
        let wanted = draw.range(10, 17);
        let fits = |long: &i32| {
            let ahead = bar(at, way, *long, hand.passage).into_iter();
            let ahead = ahead.filter(|c| !floor.open.has(*c) && c.distance_squared(at) > 9);
            clear(floor, &ahead.collect::<Vec<_>>(), 2, &none)
        };
        let Some(long) = (7..=wanted).rev().find(fits) else {
            match leg {
                0 => return Err("no room for the first passage"),
                _ => break,
            }
        };
        let cells = bar(at, way, long, hand.passage);
        passages.extend(cells.iter().copied());
        floor.dig(cells);
        let line = bar(at, way, long, 1);
        spine.extend(&line);
        floor.runs.push(line);
        let off = draw.range(2, 4);
        for out in [across(way), (-across(way).0, -across(way).1)] {
            let edge = if out == across(way) { hand.passage } else { 1 };
            let mut before: Option<(Cell, i32)> = None;
            let from = off + draw.range(0, 2);
            for k in (from..=long - hand.row).step_by(hand.pitch) {
                let base = go(go(at, way, k), out, edge);
                let wide = (way.0.abs(), way.1.abs());
                let of = |long: i32| -> Vec<Cell> {
                    let line = (0..long).map(|i| go(base, out, i));
                    line.flat_map(|c| (0..hand.row).map(move |j| go(c, wide, j)))
                        .collect()
                };
                let wanted = draw.range(hand.reach.0, hand.reach.1);
                // What is beside the passage itself is near it by nature.
                let fits = |long: &i32| clear(floor, &of(*long)[hand.row as usize..], 2, &passages);
                let Some(long) = (4..=wanted).rev().find(fits) else {
                    before = None;
                    continue;
                };
                floor.dig(of(long));
                let line = (0..long).map(|i| go(base, out, i)).collect::<Vec<_>>();
                floor.runs.push(line.clone());
                let cells: BTreeSet<_> = of(long).into_iter().collect();
                floor.rows.push(cells.clone());
                rows.push(Row { line, cells, out });
                if let Some((base_before, long_before)) = before
                    && draw.below(1000) < hand.joined
                {
                    let far = long.min(long_before) - 1;
                    let (a, z) = (go(base_before, out, far), go(base, out, far));
                    let between = block(
                        Cell::new(a.x.min(z.x), a.y.min(z.y)),
                        (a.x - z.x).abs() + 1,
                        (a.y - z.y).abs() + 1,
                    );
                    let new = between.into_iter().filter(|c| !floor.open.has(*c));
                    let new: Vec<_> = new.collect();
                    floor.dig(new);
                }
                before = Some((base, long));
            }
        }
        let end = *spine.last().expect("just dug");
        let turns = [(way.1, way.0), (-way.1, -way.0)];
        let turns: Vec<_> = turns
            .into_iter()
            .filter(|&w| inside(go(end, w, 10), 3))
            .collect();
        if turns.is_empty() {
            break;
        }
        way = pick(draw, &turns);
        let towards = way.0 > 0 || way.1 > 0;
        at = go(end, way, if towards { hand.passage } else { 1 });
    }
    Ok((spine, rows))
}

/// The end of the oldest row, where the diggers met the tomb and closed it again. The way on leads
/// through it. Gives also which row that is.
fn seal(
    draft: &Draft,
    draw: &mut Draw,
    floor: &mut Floor,
    rows: &[Row],
    below: i32,
) -> Result<(Flight, usize), Redo> {
    let steps = floor.walk(floor.arrival());
    let mut farthest: Vec<_> = (0..rows.len()).collect();
    farthest.sort_by_key(|&i| (std::cmp::Reverse(steps.to(rows[i].tip())), i));
    for i in farthest.into_iter().take(4) {
        let wish = Wish {
            hosts: rows[i].cells.clone(),
            sizes: &SMALL,
            below: Some(below),
        };
        let Some(made) = attach(floor, draw, &wish) else {
            continue;
        };
        draft.room(floor, OLDEST, rows[i].cells.clone());
        floor
            .apart
            .add(made.cells.iter().chain(&made.neck).copied());
        draft.room(floor, SEALED, made.cells);
        floor.gates.push(Gate {
            room: floor.rooms.len() - 1,
            neck: made.neck,
        });
        return Ok((made.down.expect("asked for"), i));
    }
    Err("no place for the seal")
}

/// The lowest row, into which the water came. They widened it to bail it out, and sank a shaft.
fn flood(
    draft: &Draft,
    draw: &mut Draw,
    floor: &mut Floor,
    rows: &[Row],
    oldest: Option<usize>,
) -> Result<(), Redo> {
    let long = |i: &usize| rows[*i].line.len() >= 5 && Some(*i) != oldest;
    let lowest = (0..rows.len()).filter(long).max_by_key(|&i| {
        let last = i as i32 + 2 * rows[i].line.len() as i32;
        (last + draw.range(0, 6), i)
    });
    let row = &rows[lowest.ok_or("no row for the water")?];
    let line: Vec<_> = row.cells.iter().copied().collect();
    let deep = |c: &Cell| {
        let from = row.line[0];
        (c.x - from.x) * row.out.0 + (c.y - from.y) * row.out.1 >= 2
    };
    let body = widened(&line, 3)
        .into_iter()
        .filter(|c| inside(*c, 2) && deep(c));
    let body: Vec<_> = body.filter(|c| !floor.open.has(*c)).collect();
    floor.dig(body.iter().copied());
    let mut cells = row.cells.clone();
    cells.extend(body.into_iter().filter(|c| floor.open.has(*c)));

    let tip = row.tip();
    let whole = |c: Cell| {
        let about = with_rim(&BTreeSet::from([c]));
        let here = about
            .iter()
            .all(|&n| !floor.open.has(n) && !floor.solid.has(n));
        here && inside(c, 2)
            && draft.above.iter().all(|floor| {
                about
                    .iter()
                    .all(|&n| !floor.open.has(n) && !floor.pit.has(n) && !floor.solid.has(n))
            })
    };
    let ends = block(Cell::new(tip.x - 8, tip.y - 8), 17, 17).into_iter();
    let ends: Vec<_> = ends
        .filter(|&c| (16..=64).contains(&c.distance_squared(tip)) && whole(c))
        .collect();
    if ends.is_empty() {
        return Err("no place for the shaft");
    }
    let end = pick(draw, &ends);
    let path = floor
        .route(tip, |c| c == end, 30, 2)
        .ok_or("no way to the shaft")?;
    let digs: BTreeSet<_> = path
        .iter()
        .copied()
        .filter(|c| !cells.contains(c))
        .collect();
    let touches = with_rim(&digs).into_iter();
    if touches
        .into_iter()
        .any(|c| floor.open.has(c) && !cells.contains(&c))
    {
        return Err("the drain runs into something");
    }
    floor.dig(digs);
    floor.runs.push(path);
    floor.back = Some(end);
    floor.wet = cells.clone();
    draft.room(floor, WET, cells);
    Ok(())
}

/// Thirty-two directions, a full turn, 1024 long.
fn around(i: i32) -> (i64, i64) {
    const QUARTER: [i64; 9] = [1024, 1004, 946, 851, 724, 569, 392, 200, 0];
    let i = i.rem_euclid(32);
    let (quarter, k) = (i / 8, (i % 8) as usize);
    let (c, s) = (QUARTER[k], QUARTER[8 - k]);
    match quarter {
        0 => (c, s),
        1 => (-s, c),
        2 => (-c, -s),
        _ => (s, -c),
    }
}

/// The cell `tenths` of a cell from `from` in the direction `i`.
fn polar(from: Cell, i: i32, tenths: i32) -> Cell {
    let (x, y) = around(i);
    let off = |v: i64| (v * i64::from(tenths) + 5120).div_euclid(10240) as i32;
    Cell::new(from.x + off(x), from.y + off(y))
}

/// The direction from `from` to `to`.
fn towards(from: Cell, to: Cell) -> i32 {
    let (x, y) = (i64::from(to.x - from.x), i64::from(to.y - from.y));
    let along = |&i: &i32| {
        let (dx, dy) = around(i);
        (dx * x + dy * y, -i)
    };
    (0..32).max_by_key(along).expect("some direction")
}

/// The cells from `least` to `most` tenths of a cell away from `mid`.
fn ring(mid: Cell, least: i32, most: i32) -> BTreeSet<Cell> {
    let square = |v: i32| i64::from(v) * i64::from(v);
    let all = block(Cell::new(0, 0), WIDTH, HEIGHT).into_iter();
    all.filter(|c| (square(least)..=square(most)).contains(&(100 * c.distance_squared(mid))))
        .collect()
}

/// The middle of the chamber, how far it reaches [cells], and the direction one comes in from.
type Ring = (Cell, i32, i32);

/// The tomb that was there first: one round chamber for one of the dead, and those buried with it.
fn first(draft: &Draft, draw: &mut Draw, nth: usize, arriving: Flight) -> Result<Dug, Redo> {
    let mut floor = Floor::default();
    let hall = arriving.arrive(&mut floor);
    draft.room(&mut floor, BELOW, hall);
    let from = arriving.landing();
    let mut shapes = [approach, round];
    shuffle(draw, &mut shapes);
    let mut made = Err("no place for the tomb");
    for shape in shapes {
        let mut floor = floor.clone();
        made = shape(draft, draw, &mut floor, from, arriving.way).map(|ring| (floor, ring));
        if made.is_ok() {
            break;
        }
    }
    let (mut floor, (mid, chamber, side)) = made?;
    if floor.walk(floor.arrival()).count() != floor.open.count() {
        return Err("floor out of reach");
    }
    let laid = lay_out(draw, &floor, mid, chamber, side);
    let (tomb, stones) = laid.ok_or("no room about the tomb")?;
    floor.pillars.add(stones);
    floor.tomb = Some(tomb);
    settle(draft, &mut floor, nth)?;
    Ok(Dug {
        floor,
        mouth: None,
        down: None,
    })
}

/// The tomb in the middle of its chamber, and the stones that stand about it: as many as leave a
/// way about each of them and room about the tomb, so there is a gap where the lid lies, and one
/// towards `side` if there can be.
fn lay_out(
    draw: &mut Draw,
    floor: &Floor,
    mid: Cell,
    chamber: i32,
    side: i32,
) -> Option<(Tomb, Vec<Cell>)> {
    const FEWEST: usize = 5;
    let mut ways: Vec<_> = SIDES
        .into_iter()
        .flat_map(|faces| [(faces, false), (faces, true)])
        .collect();
    shuffle(draw, &mut ways);
    let mut best: Option<(Tomb, Vec<Cell>)> = None;
    for (faces, lid_right) in ways {
        let tomb = Tomb::about(mid, faces, lid_right);
        let (room, lid) = (tomb.room(), tomb.lid());
        if !room.iter().chain(&lid).all(|&c| floor.open.has(c)) {
            continue;
        }
        for n in [8, 7, 6] {
            for turn in 0..32 / n {
                let at = |i| polar(mid, side + 16 / n + turn + i * 32 / n, 10 * chamber - 13);
                let ring: Vec<_> = (0..n).map(at).collect();
                let free = |c: Cell| floor.open.has(c) && !lid.contains(&c) && !ring.contains(&c);
                let stands = |c: &Cell| {
                    !room.contains(c) && AROUND.iter().all(|&side| free(go(*c, side, 1)))
                };
                let stones: Vec<_> = ring.iter().copied().filter(stands).collect();
                let most = best.as_ref().map_or(FEWEST - 1, |(_, most)| most.len());
                if stones.len() > most {
                    best = Some((tomb, stones));
                }
            }
        }
    }
    best
}

/// The chamber with a way round it, so that one goes about the tomb before one comes to it.
fn round(
    draft: &Draft,
    draw: &mut Draw,
    floor: &mut Floor,
    from: Cell,
    on: Step,
) -> Result<Ring, Redo> {
    let (chamber, walk) = (draw.range(6, 7), draw.range(4, 5));
    // As large as was drawn or, where there is no place for that, as large as there is.
    let sizes = [(chamber, walk), (6, walk), (6, 4), (6, 3)];
    let found = sizes.into_iter().find_map(|(chamber, walk)| {
        let walk = chamber + walk;
        let wanted = |c: &Cell| {
            let away = c.distance_squared(from);
            let near = i64::from(walk + 2).pow(2);
            let ahead = (from.x - c.x) * on.0 + (from.y - c.y) * on.1 <= 2;
            (near..=i64::from(walk + 14).pow(2)).contains(&away) && ahead
        };
        let edge = walk + 2;
        let mids = block(Cell::new(edge, edge), WIDTH - 2 * edge, HEIGHT - 2 * edge);
        let mids: Vec<_> = mids.into_iter().filter(wanted).collect();
        (!mids.is_empty()).then_some((chamber, walk, mids))
    });
    let (chamber, walk, mids) = found.ok_or("no place for the chamber")?;
    let mid = pick(draw, &mids);
    let room = ring(mid, 0, 10 * chamber + 3);
    let mut about = ring(mid, 10 * walk - 11, 10 * walk + 6);
    let side = towards(mid, from);
    if draw.below(1000) < 600 {
        // Never finished: a part of the way round is still rock.
        let (gx, gy) = around(side + 8);
        about.retain(|c| {
            let (x, y) = (i64::from(c.x - mid.x), i64::from(c.y - mid.y));
            let along = gx * x + gy * y;
            // The cosine of 22 degrees, squared.
            along <= 0 || along * along * 1000 < 862 * 1024 * 1024 * (x * x + y * y)
        });
    }
    let all: BTreeSet<_> = room.union(&about).copied().collect();
    if with_rim(&all).iter().any(|&c| floor.pit.has(c)) {
        return Err("the chamber meets the flight");
    }
    floor.dig(all);
    let path = floor
        .route(from, |c| about.contains(&c), 10, 2)
        .ok_or("no way to the chamber")?;
    floor.dig(widened(&path, 2));
    floor.runs.push(path);
    let door = side + pick(draw, &[16, 12, 20]);
    let mut doors = vec![door];
    if draw.below(1000) < 600 {
        doors.push(door + pick(draw, &[-1, 1]) * draw.range(8, 11));
    }
    for door in doors {
        let spoke = (10 * chamber - 10..10 * walk).step_by(5);
        let spoke: Vec<_> = spoke.map(|tenths| polar(mid, door, tenths)).collect();
        floor.dig(widened(&spoke, 2));
    }
    let about = about
        .into_iter()
        .filter(|c| floor.open.has(*c))
        .collect::<BTreeSet<_>>();
    draft.room(floor, AROUND_TOMB, about.clone());
    draft.room(floor, TOMB, room);
    let followers = draw.range(3, 5);
    for i in 0..followers {
        let at = polar(
            mid,
            door + 5 + i * 32 / followers + draw.range(-1, 1),
            10 * walk + 30,
        );
        let grave = block(Cell::new(at.x - 1, at.y - 1), 3, 3);
        let whole = |c: &Cell| inside(*c, 1) && !floor.open.has(*c) && !floor.solid.has(*c);
        if !grave.iter().all(|&c| inside(c, 2)) || !with_rim(&grave).iter().all(whole) {
            continue;
        }
        let Some(path) = floor.route(at, |c| about.contains(&c), 0, 0) else {
            continue;
        };
        floor.dig(grave.iter().copied().chain(path));
        draft.room(floor, FOLLOWER, grave);
    }
    Ok((mid, chamber, door))
}

/// The other shape of such a tomb: one long way in with graves in pairs, the chamber at its head.
fn approach(
    draft: &Draft,
    draw: &mut Draw,
    floor: &mut Floor,
    from: Cell,
    on: Step,
) -> Result<Ring, Redo> {
    let ways = SIDES.into_iter().filter(|&w| w != (-on.0, -on.1));
    let mut longs: Vec<_> = ways
        .flat_map(|way| (12..25).map(move |long| (long, way)))
        // The least chamber fits about its middle, with the wall and one cell more.
        .filter(|&(long, way)| inside(go(from, way, long + 5), 8))
        .collect();
    longs.sort_unstable();
    if longs.is_empty() {
        return Err("no place for the long way");
    }
    let some = longs.len().saturating_sub(8);
    let (long, way) = pick(draw, &longs[some..]);
    let side = across(way);
    let mid = go(from, way, long + 5);
    let chamber = if inside(mid, 9) { draw.range(6, 7) } else { 6 };
    let line = bar(from, way, long + 5, 1);
    let room = ring(mid, 0, 10 * chamber + 3);
    let passage: BTreeSet<_> = bar(from, way, long + 5, 2).into_iter().collect();
    if with_rim(&room)
        .iter()
        .chain(&passage)
        .any(|&c| floor.solid.has(c))
    {
        return Err("the chamber meets the flight");
    }
    floor.dig(room.iter().copied().chain(passage.iter().copied()));
    floor.runs.push(line);
    let own = |c: &Cell| !room.contains(c) && !floor.rooms[0].cells.contains(c);
    draft.room(floor, WAY, passage.iter().copied().filter(own).collect());
    draft.room(floor, TOMB, room);
    let none = BTreeSet::new();
    let pitch = pick(draw, &[5, 6]);
    for k in (5..long - chamber - 1).step_by(pitch) {
        for (out, edge) in [(side, 2), ((-side.0, -side.1), 1)] {
            if draw.below(1000) >= 800 {
                continue;
            }
            let deep = draw.range(3, 4);
            let door = go(go(from, way, k), out, edge);
            let base = go(go(door, out, 1), way, -1);
            let grave: Vec<_> = (0..3)
                .flat_map(|i| (0..deep).map(move |j| go(go(base, way, i), out, j)))
                .collect();
            if clear(floor, &grave, 1, &none) {
                floor.dig(grave.iter().copied().chain([door]));
                draft.room(floor, FOLLOWER, grave.into_iter().collect());
            }
        }
    }
    let mut stores = Vec::new();
    for out in [way, side, (-side.0, -side.1)] {
        let at = go(mid, out, chamber + 3);
        let store = block(Cell::new(at.x - 1, at.y - 1), 3, 3);
        let cells: Vec<_> = store.iter().copied().collect();
        if clear(floor, &cells, 0, &none) {
            floor.dig(cells);
            floor.dig((chamber..chamber + 3).map(|j| go(mid, out, j)));
            stores.push((at, out));
            draft.room(floor, OFFERING, store);
        }
    }
    if let [(ahead, _), rest @ ..] = &stores[..]
        && !rest.is_empty()
        && stores[0].1 == way
    {
        // Behind the tomb, for carrying the offerings round it.
        let (beside, out) = pick(draw, rest);
        let mut path = bar(*ahead, out, chamber + 4, 1);
        path.extend(bar(beside, way, chamber + 4, 1));
        if path.iter().all(|&c| inside(c, 2)) {
            floor.dig(path);
        }
    }
    Ok((mid, chamber, towards(mid, from)))
}
