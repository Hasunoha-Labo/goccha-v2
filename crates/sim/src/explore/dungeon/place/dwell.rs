//! Room for those who live on a floor and for the chests of the place. All of it is chosen by
//! distance alone: keeping away is enough to pass anybody, and no wall need be trusted.
use super::super::corner::Stand;
use super::super::layout::Draw;
use super::grid::*;
use super::{Draft, Redo, Use};
use crate::explore::Cell;
use std::collections::BTreeSet;

/// What the rules of a floor need to know of the place it belongs to.
#[derive(Clone, Copy)]
pub struct Lives {
    /// How far anybody there notices.
    pub sight: i32,
    /// The most who may share a den.
    pub most: usize,
}

/// Those on a floor whose notice one has to keep out of.
pub fn watches(floor: &Floor) -> Vec<Cell> {
    floor
        .post
        .into_iter()
        .chain(floor.den.iter().copied())
        .collect()
}

/// The walk from where one arrives, out of the notice of all in `watches`, if it leads to every
/// way off the floor and, on the last floor, to what it is all for.
pub fn past(floor: &Floor, watches: &[Cell], lives: Lives) -> Option<Steps> {
    let far = |c: Cell| !watches.iter().any(|&w| nears(w, c, lives.sight));
    let ways = floor.ways_in();
    if !ways.iter().all(|&c| far(c) && floor.walkable(c)) {
        return None;
    }
    let steps = walk(floor.arrival(), |c| floor.walkable(c) && far(c));
    let mut ends = ways.iter().copied().chain(floor.goal());
    ends.all(|c| steps.to(c).is_some()).then_some(steps)
}

/// Where one looks about from on arriving, whichever way one came.
pub fn eyes(floor: &Floor) -> BTreeSet<Cell> {
    let near = |c: Cell| std::iter::once(c).chain(SIDES.map(|side| go(c, side, 1)));
    let eyes = floor.ways_in().into_iter().flat_map(near);
    eyes.filter(|&c| floor.open.has(c)).collect()
}

/// Whether nobody who arrives sees or wakes one who waits on `c`.
pub fn unseen(floor: &Floor, eyes: &BTreeSet<Cell>, c: Cell, sight: i32) -> bool {
    !floor.ways_in().iter().any(|&w| nears(w, c, sight)) && !eyes.iter().any(|&e| floor.sees(e, c))
}

/// Whether the ground two of them watch has a part in common.
pub fn share_ground(a: Cell, b: Cell, sight: i32) -> bool {
    nears(a, b, 2 * sight + crate::explore::UNITS_PER_TILE / 2)
}

/// A room for the largest den the place may have, each of them in a cell of their own.
fn den(floor: &Floor, draft: &Draft, draw: &mut Draw) -> Vec<Cell> {
    const TRIES: usize = 6;
    let lives = draft.lives();
    let eyes = eyes(floor);
    let mut dens = Vec::new();
    let waiting = |room: &&Room| draft.place.rooms[room.kind].den;
    for room in floor.rooms.iter().filter(waiting) {
        let mid = room.middle();
        let fits = |c: &Cell| {
            floor.walkable(*c)
                && !floor.fronts.contains(c)
                && !floor
                    .post
                    .is_some_and(|post| share_ground(post, *c, lives.sight))
                && unseen(floor, &eyes, *c, lives.sight)
        };
        if !fits(&mid) {
            continue;
        }
        let about = AROUND.map(|n| go(mid, n, 1)).into_iter().filter(fits);
        let mut about: Vec<_> = about.collect();
        if about.len() + 1 < lives.most {
            continue;
        }
        for _ in 0..TRIES {
            shuffle(draw, &mut about);
            let all = std::iter::once(mid).chain(about[..lives.most - 1].iter().copied());
            let all: Vec<_> = all.collect();
            let post = floor.post.into_iter();
            let watches: Vec<_> = post.chain(all.iter().copied()).collect();
            if past(floor, &watches, lives).is_some() {
                dens.push(all);
                break;
            }
        }
    }
    match dens.is_empty() {
        true => Vec::new(),
        false => dens.swap_remove(draw.below(dens.len())),
    }
}

/// Where the one creature waits that is met first: in sight along the way if it can be, never so
/// near an arrival that it notices them, and with a way past it.
fn post(floor: &Floor, draft: &Draft, draw: &mut Draw) -> Option<Cell> {
    const FAR: i64 = 18 * 18;
    let lives = draft.lives();
    let from = floor.arrival();
    let ways = floor.ways_in();
    let clear = |c: &Cell| {
        c.distance_squared(from) < FAR && !ways.iter().any(|&w| nears(w, *c, lives.sight))
    };
    let near = floor.walk(from).in_order().into_iter().filter(clear);
    let (mut shown, rest): (Vec<_>, Vec<_>) = near.partition(|&c| floor.sees(from, c));
    shuffle(draw, &mut shown);
    shown.truncate(12);
    let every = (rest.len() / 30).max(1);
    let all = shown.into_iter().chain(rest.into_iter().step_by(every));
    all.into_iter()
        .find(|&c| past(floor, &[c], lives).is_some())
}

/// The ways through a floor first, then room for those who live on it, before anything else
/// stands there.
pub fn settle(draft: &Draft, floor: &mut Floor, nth: usize) -> Result<(), Redo> {
    let steps = floor.walk(floor.arrival());
    let goals = floor.rooms.iter().map(Room::middle).chain(floor.ways_in());
    let lanes: Vec<_> = goals.flat_map(|c| steps.back(c)).collect();
    floor.lanes.add(lanes);
    let about = floor
        .ways_in()
        .into_iter()
        .flat_map(|c| AROUND.map(|n| go(c, n, 1)));
    floor.lanes.add(about.collect::<Vec<_>>());
    floor
        .lanes
        .add(floor.fronts.iter().copied().collect::<Vec<_>>());
    if draft.is_first(nth) {
        let post = post(floor, draft, &mut draft.draw(Use::Post, nth));
        floor.post = Some(post.ok_or("no place for the one met first")?);
    }
    floor.den = den(floor, draft, &mut draft.draw(Use::Den, nth));
    if draft.must[nth] && floor.den.is_empty() {
        return Err("no room for a den");
    }
    let watches = watches(floor);
    let quiet = past(floor, &watches, draft.lives()).ok_or("no way past")?;
    let mut ends = floor.ways_in();
    ends.extend(floor.goal());
    let about = |c: Cell| std::iter::once(c).chain(AROUND.map(|n| go(c, n, 1)));
    let lanes = ends.into_iter().flat_map(|c| quiet.back(c));
    let lanes: Vec<_> = lanes.chain(watches.into_iter().flat_map(about)).collect();
    floor.lanes.add(lanes);
    Ok(())
}

/// How far in each room of a floor lies, roughly. By the ground alone, so that nothing people put
/// into a room makes it nearer or farther.
pub fn how_far(floor: &Floor) -> Vec<u32> {
    let steps = walk(floor.arrival(), |c| floor.firm(c));
    let far = |room: &Room| steps.to(room.middle()).unwrap_or(0) / 12;
    floor.rooms.iter().map(far).collect()
}

/// Room for two chests on two floors, always, the first where no gate can shut it off. A journey
/// fills as many as it has. Each stands against a wall with free floor before it, off every way.
pub fn chests(draft: &Draft, floors: &mut [Floor]) -> Result<[(usize, Stand); 2], Redo> {
    let mut draw = draft.draw(Use::Chests, 0);
    let mut rooms = Vec::new();
    for (i, floor) in floors.iter().enumerate() {
        for (room, far) in floor.rooms.iter().zip(how_far(floor)) {
            if draft.place.rooms[room.kind].keeps.is_some() {
                rooms.push((std::cmp::Reverse(far), i, room.clone()));
            }
        }
    }
    shuffle(&mut draw, &mut rooms);
    rooms.sort_by_key(|(far, ..)| *far);
    let mut found: Vec<(usize, Stand)> = Vec::new();
    for open in [true, false] {
        let made = rooms.iter().find_map(|(_, i, room)| {
            let used = found.iter().any(|(other, _)| other == i);
            if used || (open && draft.may_be_shut(room.kind)) {
                return None;
            }
            Some((*i, chest(draft, &mut floors[*i], &mut draw, room)?))
        });
        found.push(made.ok_or("no place for a chest")?);
    }
    for floor in floors {
        floor.chests.clear();
    }
    Ok([found[0], found[1]])
}

fn chest(draft: &Draft, floor: &mut Floor, draw: &mut Draw, room: &Room) -> Option<Stand> {
    let watches = watches(floor);
    let mut stands = Vec::new();
    for &at in &room.cells {
        for side in SIDES {
            let (behind, front) = (go(at, side, -1), go(at, side, 1));
            let wall = !floor.open.has(behind) && !floor.pit.has(behind);
            let apart = watches.iter().all(|w| w.distance_squared(at) > 2);
            let free = floor.walkable(at) && !floor.lanes.has(at) && floor.walkable(front);
            if wall && apart && free {
                let facing = (side.0 as i8, side.1 as i8);
                stands.push(Stand { at, facing });
            }
        }
    }
    shuffle(draw, &mut stands);
    for stand in stands {
        if !floor.spares(stand.at) {
            continue;
        }
        floor.chests.push(stand.at);
        if past(floor, &watches, draft.lives()).is_some() {
            return Some(stand);
        }
        floor.chests.pop();
    }
    None
}
