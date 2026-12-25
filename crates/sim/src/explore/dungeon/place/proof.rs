//! What has to be true of a finished place, counted again from its floors, whatever the one who
//! dug it takes for granted. Taken from the plan are only the rooms and their kinds, the gates,
//! the flights and what was dug from end to end.
use super::super::corner::Stand;
use super::dwell::{eyes, past, share_ground, unseen, watches};
use super::flight::Flight;
use super::grid::*;
use super::{Built, Draft};
use crate::explore::Cell;
use std::collections::{BTreeMap, BTreeSet, VecDeque};

type Spot = (usize, Cell);

/// Every cell of the place one gets to from `from`, by its floors and flights.
fn world(built: &Built, from: &[Spot], shut: &dyn Fn(Spot) -> bool) -> BTreeSet<Spot> {
    let mut hops = BTreeMap::new();
    for (i, flight) in built.flights.iter().enumerate().skip(1) {
        hops.insert((i, flight.foot()), (i - 1, flight.top));
        hops.insert((i - 1, flight.top), (i, flight.foot()));
    }
    let free = |&(i, c): &Spot| built.floors[i].walkable(c) && !shut((i, c));
    let mut seen: BTreeSet<_> = from.iter().copied().filter(free).collect();
    let mut queue: VecDeque<_> = seen.iter().copied().collect();
    while let Some((i, c)) = queue.pop_front() {
        let sides = SIDES.map(|side| (i, go(c, side, 1)));
        for next in sides.into_iter().chain(hops.get(&(i, c)).copied()) {
            if free(&next) && seen.insert(next) {
                queue.push_back(next);
            }
        }
    }
    seen
}

/// Every promise `built` breaks.
pub fn broken(draft: &Draft, built: &Built) -> BTreeSet<&'static str> {
    let mut bad = BTreeSet::new();
    let mut must = |holds: bool, what: &'static str| {
        if !holds {
            bad.insert(what);
        }
    };
    let floors = &built.floors;
    must(
        floors.len() == draft.parts.len(),
        "as many floors as planned",
    );
    for (i, floor) in floors.iter().enumerate() {
        let goals = floor
            .rooms
            .iter()
            .filter(|r| draft.place.rooms[r.kind].goal);
        let goal = floor
            .goal()
            .is_some_and(|c| goals.clone().any(|room| room.cells.contains(&c)));
        must(
            goal == (i + 1 == floors.len()),
            "what it is all for on the last floor",
        );
        must(
            floor.goal().is_none_or(|c| floor.walkable(c)),
            "what it is all for on free floor",
        );
    }
    must(
        built.flights.len() == floors.len(),
        "one flight to each floor",
    );
    let mouth = (0, built.flights[0].foot());
    let open = |_: Spot| false;
    let all = world(built, &[mouth], &open);

    let back = floors.iter().enumerate();
    let back = back
        .filter_map(|(i, f)| Some((i, f.back?)))
        .collect::<Vec<_>>();
    must(!back.is_empty(), "another way out");
    for (i, floor) in floors.iter().enumerate() {
        let here = |c: Cell| all.contains(&(i, c));
        must(
            floor.open.iter().all(|c| here(c) || !floor.walkable(c)),
            "every floor is reached",
        );
        let blocks =
            |c: Cell| floor.pillars.has(c) || floor.water.has(c) || floor.chests.contains(&c);
        must(
            floor
                .pillars
                .iter()
                .all(|c| floor.open.has(c) && AROUND.iter().all(|&n| here(go(c, n, 1)))),
            "one walks about every pillar",
        );
        for room in &floor.rooms {
            must(room.cells.iter().any(|&c| here(c)), "every room is reached");
        }
        for way in floor.ways_in().iter().chain(&floor.fronts) {
            must(
                here(*way) && !blocks(*way),
                "every way off a floor is reached",
            );
        }
        must(!dead_end(floor), "every dead end has a reason");
        den_and_post(draft, floor, i, &here, &mut must);
        for gate in &floor.gates {
            let room = &floor.rooms[gate.room];
            let shut = |(j, c): Spot| j == i && gate.neck.contains(&c);
            // From above: what lies beyond may well come round from below.
            let on = |c: &Cell| floor.ways_in().contains(c);
            for from in [Some(floor.arrival()), floor.back].into_iter().flatten() {
                let outside = walk(from, |c| floor.walkable(c) && !shut((i, c)));
                must(
                    room.cells.iter().all(|&c| outside.to(c).is_none()),
                    "no way round a gate",
                );
            }
            must(
                draft.way_on(room.kind) || !room.cells.iter().any(on),
                "no way on behind a gate that closes",
            );
        }
    }
    let dens = floors
        .iter()
        .enumerate()
        .filter(|(i, f)| draft.counted(*i) && !f.den.is_empty());
    must(
        dens.count() >= draft.storeys().div_ceil(2),
        "a den on half the floors",
    );
    must(
        floors.iter().filter(|f| f.post.is_some()).count() == 1,
        "one waits by the mouth",
    );
    must(floors[0].post.is_some(), "one waits by the mouth");
    flights(draft, built, &all, &mut must);
    shafts(built, &back, &mut must);
    chests(draft, built, &all, &mut must);
    bad
}

fn den_and_post(
    draft: &Draft,
    floor: &Floor,
    nth: usize,
    here: &dyn Fn(Cell) -> bool,
    must: &mut dyn FnMut(bool, &'static str),
) {
    let lives = draft.lives();
    let eyes = eyes(floor);
    let shut = |c: &Cell| {
        let mut gates = floor.gates.iter().map(|gate| &floor.rooms[gate.room]);
        gates.any(|room| !draft.way_on(room.kind) && room.cells.contains(c))
    };
    if !floor.den.is_empty() {
        let own: BTreeSet<_> = floor.den.iter().copied().collect();
        must(
            own.len() == lives.most && floor.den.len() == lives.most,
            "a full den",
        );
        for &c in &floor.den {
            must(
                here(c) && !floor.fronts.contains(&c),
                "a den stands on free floor",
            );
            must(
                unseen(floor, &eyes, c, lives.sight),
                "no den shows on arrival",
            );
            must(!shut(&c), "no den behind a gate that closes");
            let post = floor
                .post
                .is_some_and(|post| share_ground(post, c, lives.sight));
            must(!post, "a den is apart from the one by the mouth");
        }
    }
    if let Some(post) = floor.post {
        let ways = floor.ways_in();
        must(here(post), "the one by the mouth stands on free floor");
        must(
            !ways.iter().any(|&w| nears(w, post, lives.sight)),
            "nobody notices an arrival",
        );
        must(draft.is_first(nth), "one waits by the mouth");
    }
    must(
        past(floor, &watches(floor), lives).is_some(),
        "one gets past by keeping away",
    );
}

fn flights(
    draft: &Draft,
    built: &Built,
    all: &BTreeSet<Spot>,
    must: &mut dyn FnMut(bool, &'static str),
) {
    let mut feet = BTreeMap::new();
    for (i, flight) in built.flights.iter().enumerate() {
        let Flight { top, drop, .. } = *flight;
        must(drop == draft.drop(i), "a flight as high as planned");
        let low = (i, vec![flight.foot(), flight.after()], flight.steps());
        let high = (i.checked_sub(1), vec![top, flight.before()], flight.gap());
        let ends = [(Some(low.0), low.1, low.2), high];
        for (floor, stand, gap) in ends {
            let Some(floor) = floor else { continue };
            let open = &built.floors[floor].open;
            must(
                gap.iter().all(|&c| !open.has(c)),
                "no floor in the gap of a flight",
            );
            let reached = |c: &Cell| all.contains(&(floor, *c));
            must(
                stand.iter().all(reached),
                "floor before both ends of a flight",
            );
            for c in gap.into_iter().chain([stand[0]]) {
                let first = *feet.entry((floor, c)).or_insert(i);
                must(first == i, "no two flights in one place");
            }
        }
        must(
            built.floors[i].arrival == Some(flight.foot()),
            "one arrives at the foot",
        );
        let from = i.checked_sub(1).map(|above| built.floors[above].down);
        must(
            from.is_none_or(|down| down == Some(top)),
            "one leaves from the top",
        );
    }
}

fn shafts(built: &Built, back: &[Spot], must: &mut dyn FnMut(bool, &'static str)) {
    for &(i, c) in back {
        let about = with_rim(&BTreeSet::from([c]));
        let whole = |floor: &Floor| {
            about
                .iter()
                .all(|&n| !floor.open.has(n) && !floor.pit.has(n))
        };
        must(
            built.floors[..i].iter().all(whole),
            "a shaft goes through whole rock",
        );
    }
}

fn chests(
    draft: &Draft,
    built: &Built,
    all: &BTreeSet<Spot>,
    must: &mut dyn FnMut(bool, &'static str),
) {
    let shut = |(i, c): Spot| {
        let floor: &Floor = &built.floors[i];
        let mut gates = floor.gates.iter();
        gates.any(|g| !draft.way_on(floor.rooms[g.room].kind) && g.neck.contains(&c))
    };
    let free = world(built, &[(0, built.flights[0].foot())], &shut);
    let [(a, first), (b, _)] = built.chests;
    must(a != b, "two chests on two floors");
    let front = |s: Stand| go(s.at, (s.facing.0.into(), s.facing.1.into()), 1);
    must(
        free.contains(&(a, front(first))),
        "one chest behind no gate that closes",
    );
    let mut floors = built.floors.clone();
    for (i, stand) in built.chests {
        let floor = &mut floors[i];
        let behind = go(stand.at, (stand.facing.0.into(), stand.facing.1.into()), -1);
        must(
            !floor.open.has(behind) && !floor.pit.has(behind),
            "a chest against a wall",
        );
        must(all.contains(&(i, stand.at)), "a chest on free floor");
        must(
            all.contains(&(i, front(stand))),
            "a place to stand before a chest",
        );
        must(!floor.fronts.contains(&stand.at), "a chest off every way");
        must(!watches(floor).contains(&stand.at), "a chest off every way");
        floor.chests.push(stand.at);
        must(
            past(floor, &watches(floor), draft.lives()).is_some(),
            "one gets past the chests",
        );
        let left = floor.open.iter().filter(|&c| floor.walkable(c)).count();
        must(
            floor.walk(floor.arrival()).count() == left,
            "a chest cuts nothing off",
        );
    }
}

/// Whether some pocket had no use for anybody: with three cells square shut, what falls off, six
/// cells or more and four deep, holds no room, no way off the floor and no end of a dig.
fn dead_end(floor: &Floor) -> bool {
    let mut used: BTreeSet<Cell> = floor.rooms.iter().flat_map(|r| r.cells.clone()).collect();
    used.extend(floor.ways_in());
    for run in &floor.runs {
        for end in [run.first(), run.last()].into_iter().flatten() {
            used.extend(block(Cell::new(end.x - 2, end.y - 2), 5, 5));
        }
    }
    let all: Vec<_> = floor.open.iter().filter(|c| !used.contains(c)).collect();
    all.iter().filter(|c| (c.x + c.y) % 2 == 0).any(|&c| {
        let shut = with_rim(&BTreeSet::from([c]));
        let rim = with_rim(&shut);
        let mut seen = BTreeSet::new();
        rim.difference(&shut)
            .filter(|&&s| floor.open.has(s))
            .any(|&start| {
                if !seen.insert(start) {
                    return false;
                }
                let (mut part, mut stack, mut serves) =
                    (vec![start], vec![start], used.contains(&start));
                while let Some(at) = stack.pop() {
                    for side in SIDES {
                        let next = go(at, side, 1);
                        if floor.open.has(next) && !shut.contains(&next) && seen.insert(next) {
                            serves |= used.contains(&next);
                            part.push(next);
                            stack.push(next);
                        }
                    }
                    if serves || part.len() > 60 {
                        return false;
                    }
                }
                part.len() >= 6 && part.iter().any(|p| p.distance_squared(c) >= 16)
            })
    })
}

/// How the floors of a place are to walk, all of them together.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Shape {
    /// Bodies of rock one can walk round.
    pub loops: usize,
    /// Turns on the way through.
    pub bends: usize,
    /// How many in a hundred cells lie off that way.
    pub aside: usize,
    /// How many in a hundred cells show from one of them.
    pub shown: usize,
}

pub fn shape(built: &Built) -> Shape {
    let each: Vec<_> = built.floors.iter().map(shape_of).collect();
    let sum = |of: fn(&Shape) -> usize| each.iter().map(of).sum::<usize>();
    Shape {
        loops: sum(|s| s.loops),
        bends: sum(|s| s.bends),
        aside: sum(|s| s.aside) / each.len(),
        shown: sum(|s| s.shown) / each.len(),
    }
}

fn shape_of(floor: &Floor) -> Shape {
    let open = |c| floor.open.has(c) && !floor.tomb.is_some_and(|tomb| tomb.takes(c));
    let steps = walk(floor.arrival(), open);
    let goal = floor.down.or_else(|| floor.goal());
    let way = steps.back(goal.unwrap_or(floor.arrival()));
    let (mut bends, mut last) = (0, None);
    for i in 0..way.len().saturating_sub(3) {
        let (dx, dy) = (way[i + 3].x - way[i].x, way[i + 3].y - way[i].y);
        if dx == 0 || dy == 0 {
            bends += usize::from(last.is_some_and(|flat: bool| flat != (dx == 0)));
            last = Some(dx == 0);
        }
    }
    let cells = steps.in_order();
    let near: BTreeSet<_> = {
        let mut near: BTreeSet<_> = way.iter().copied().collect();
        for _ in 0..3 {
            let on = near.iter().flat_map(|&c| SIDES.map(|side| go(c, side, 1)));
            let on: Vec<_> = on.filter(|&c| floor.open.has(c)).collect();
            near.extend(on);
        }
        near
    };
    let aside = cells.iter().filter(|c| !near.contains(c)).count() * 100 / cells.len();
    let from = cells.iter().step_by((cells.len() / 20).max(1));
    let looks: Vec<_> = from
        .flat_map(|&eye| cells.iter().step_by(5).map(move |&c| (eye, c)))
        .collect();
    let shown = looks.iter().filter(|&&(eye, c)| floor.sees(eye, c)).count();
    Shape {
        loops: loops(floor),
        bends,
        aside,
        shown: shown * 100 / looks.len(),
    }
}

/// Bodies of rock inside the floor with at least twelve cells of floor about them.
fn loops(floor: &Floor) -> usize {
    let mut seen = Mask::default();
    let mut found = 0;
    for start in block(Cell::new(0, 0), WIDTH, HEIGHT) {
        let rock = |c: Cell| !floor.open.has(c) && !floor.pit.has(c);
        if !rock(start) || seen.has(start) {
            continue;
        }
        seen.put(start, true);
        let (mut stack, mut edge, mut near) = (vec![start], false, BTreeSet::new());
        while let Some(c) = stack.pop() {
            for n in AROUND {
                let next = go(c, n, 1);
                if !inside(next, 0) {
                    edge = true;
                } else if floor.open.has(next) {
                    near.insert(next);
                } else if rock(next) && !seen.has(next) {
                    seen.put(next, true);
                    stack.push(next);
                }
            }
        }
        found += usize::from(!edge && near.len() >= 12);
    }
    found
}
