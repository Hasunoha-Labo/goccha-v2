//! What people put down on a floor to stay there, each for a reason of theirs: a place for the
//! dead in the wall of every row, and the bones they took out to use one again. How a shelf is now
//! follows from who dug it, how long ago, and from the water.
use super::super::corner::Stand;
use super::crypt::{BONES, FAMILY, OLDEST, SEALED};
use super::grid::*;
use super::stone::{Masonry, Stone};
use super::{Draft, Use, mix};
use crate::explore::{Cell, Pos, UNITS_PER_TILE};
use goccha_items::{Catalog, Item};
use std::cmp::Reverse;
use std::collections::{BTreeMap, BTreeSet};

/// One of `client/furniture`.
pub type Piece = &'static str;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Thing {
    pub piece: Piece,
    /// All it takes. Before the wall, for one in a wall.
    pub cells: BTreeSet<Cell>,
    /// Where its front looks.
    pub faces: Step,
}

impl Thing {
    fn on(c: Cell, piece: Piece, faces: Step) -> Self {
        Self {
            piece,
            cells: BTreeSet::from([c]),
            faces,
        }
    }
}

/// Something of the dead that anybody may take.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Gift {
    pub item: &'static str,
    /// Of what is made of one or another.
    pub material: Option<&'static str>,
    pub at: Pos,
}

impl Gift {
    pub fn made(&self, catalog: &Catalog) -> Option<Item> {
        match self.material {
            Some(material) => catalog.equipment(self.item, material).ok(),
            None => catalog
                .find(self.item)
                .or_else(|| catalog.supply(self.item)),
        }
    }
}

const LEDGE: Piece = "tomb_ledge";
const DISH: Piece = "clay_dish";
/// What was laid on the ledge, each by somebody: the second weapon of the dead and the stone that
/// kept the first one sharp, and from one of those who came along the ring they took off. How far
/// to the right of the middle of its left cell and how far to the front. One walks to the middle of
/// the nearest free cell and reaches one cell from there, so none lies behind the middle.
const GIFTS: [(&str, Option<&str>, i32, i32); 3] = [
    ("spear", Some("bronze"), 0, 16),
    ("whetstone", None, -60, 260),
    ("silver_ring", None, UNITS_PER_TILE, 40),
];
/// Which of its cells the dish stands on, for the ring to lie in.
const DISH_AT: i32 = 1;

/// What lies on a thing of the place, if it is the ledge.
pub fn laid_on(piece: Piece, own: Stand) -> (Option<(Piece, Stand)>, Vec<Gift>) {
    if piece != LEDGE {
        return (None, Vec::new());
    }
    let (fx, fy) = (i32::from(own.facing.0), i32::from(own.facing.1));
    let turned = |x: i32, y: i32| (x * fy + y * fx, y * fy - x * fx);
    let gift = |(item, material, x, y)| {
        let (mid, (dx, dy)) = (own.at.center(), turned(x, y));
        let at = Pos {
            x: mid.x + dx,
            y: mid.y + dy,
        };
        Gift { item, material, at }
    };
    let at = go(own.at, turned(DISH_AT, 0), 1);
    (Some((DISH, Stand { at, ..own })), GIFTS.map(gift).to_vec())
}

/// How near the bone room they took the bones from the shelves, how near the water it came in,
/// and how near a wall that gave way a shelf fell in with it or broke. All squared.
const EMPTIED: i64 = 16;
const SOAKED: i64 = 2;
const FELL: i64 = 2;
const BROKE: i64 = 9;

pub fn things(
    draft: &Draft,
    floor: &Floor,
    walls: &BTreeMap<Cell, Stone>,
    nth: usize,
) -> Vec<Thing> {
    let named = |id: &str| -> BTreeSet<Cell> {
        let rooms = floor.rooms.iter();
        let rooms = rooms.filter(|room| draft.place.rooms[room.kind].id.as_str() == id);
        rooms.flat_map(|room| room.cells.iter().copied()).collect()
    };
    let key = mix(mix(draft.key ^ mix(Use::Things as u64)) ^ nth as u64);
    let mut things = tomb(floor);
    things.extend(shelves(
        floor,
        walls,
        (named(OLDEST), named(BONES), named(FAMILY)),
        key,
    ));
    things.extend(seal(draft, floor));
    things.extend(bones(floor, &named(BONES), key));
    things.extend(left_by_the_water(floor, key));
    things
}

/// From 0 to `most`, the same for a cell every time it is asked.
fn chance(c: Cell, key: u64, most: u64) -> u64 {
    mix(key ^ (c.x as u64) << 32 ^ c.y as u64) % most
}

/// One of two alike, so that no row looks stamped.
fn either(c: Cell, key: u64, one: Piece, other: Piece) -> Piece {
    match chance(c, key, 2) {
        0 => one,
        _ => other,
    }
}

fn near(c: Cell, cells: &BTreeSet<Cell>, most: i64) -> bool {
    cells.iter().any(|other| other.distance_squared(c) <= most)
}

fn tomb(floor: &Floor) -> Vec<Thing> {
    let Some(tomb) = floor.tomb else {
        return Vec::new();
    };
    let put = |(piece, cells)| Thing {
        piece,
        cells,
        faces: tomb.faces,
    };
    let own = [
        ("great_tomb", tomb.stone()),
        (LEDGE, tomb.ledge()),
        ("tomb_lid", tomb.lid()),
    ];
    own.map(put).to_vec()
}

/// The two halves of the last block of the seal, in the row before it: it was pushed out from
/// within. Low enough to step over, so the way on stays one. That row is the oldest one, whose
/// slabs are all whole, so no rubble lies there.
fn seal(draft: &Draft, floor: &Floor) -> Vec<Thing> {
    let kept: BTreeSet<_> = floor.den.iter().chain(&floor.post).collect();
    let free = |c: &Cell| floor.walkable(*c) && !kept.contains(c);
    let mut fallen = Vec::new();
    for gate in &floor.gates {
        let room = &floor.rooms[gate.room];
        if draft.place.rooms[room.kind].id.as_str() != SEALED {
            continue;
        }
        for &c in &gate.neck {
            let out = |side: &Step| room.cells.contains(&go(c, *side, -1));
            let Some(out) = SIDES.into_iter().find(out) else {
                continue;
            };
            // Straight out of it, or beside that where the row is no wider.
            let side = across(out);
            let first = go(c, out, 1);
            let second = [go(c, out, 2), go(first, side, 1), go(first, side, -1)];
            let halves = [
                ("seal_fallen_lower", Some(first).filter(free)),
                ("seal_fallen_upper", second.into_iter().find(free)),
            ];
            let lie = halves.into_iter();
            fallen.extend(lie.filter_map(|(piece, at)| Some(Thing::on(at?, piece, out))));
        }
    }
    fallen
}

fn shelves(
    floor: &Floor,
    walls: &BTreeMap<Cell, Stone>,
    (oldest, bones, families): (BTreeSet<Cell>, BTreeSet<Cell>, BTreeSet<Cell>),
    key: u64,
) -> Vec<Thing> {
    let rows: BTreeSet<_> = floor.rows.iter().flatten().copied().collect();
    let failing = walls.iter().filter(|(_, stone)| stone.is_failing());
    let failing: BTreeSet<_> = failing.map(|(&c, _)| c).collect();
    let mut shelves = BTreeMap::new();
    // Nobody cut into the stone that was there before them. A wall that gave way has none left.
    for (&c, stone) in walls {
        if stone.old || stone.is_failing() {
            continue;
        }
        let open = |&side: &Step| floor.open.has(go(c, side, 1)) || floor.pit.has(go(c, side, 1));
        let mut open = SIDES.into_iter().filter(open);
        // A corner has no room for one, nor has a wall with a way on the other side.
        let (Some(faces), None) = (open.next(), open.next()) else {
            continue;
        };
        let before = go(c, faces, 1);
        if !rows.contains(&before) && !families.contains(&before) && !floor.wet.contains(&before)
            || floor.pit.has(before)
            || floor.chests.contains(&before)
        {
            continue;
        }
        let damp = near(c, &floor.wet, SOAKED);
        let piece = match stone.masonry {
            Masonry::First => continue,
            // Two places, a plate on each that tells the name.
            Masonry::Town => either(c, key, "town_shelf", "town_shelf_b"),
            // Those who cut one sign on every slab and no name.
            Masonry::Forebears if oldest.contains(&before) => "elder_shelf_marked",
            Masonry::Forebears if near(before, &bones, EMPTIED) => "elder_shelf_cleared",
            Masonry::Forebears if near(c, &failing, FELL) => match damp {
                true => "damp_shelf_fallen",
                false => "elder_shelf_fallen",
            },
            Masonry::Forebears if stone.decay > 1 || near(c, &failing, BROKE) => match damp {
                true => "damp_shelf_broken",
                false => "elder_shelf_broken",
            },
            Masonry::Forebears => match damp {
                true => either(c, key, "damp_shelf", "damp_shelf_b"),
                false => either(c, key, "elder_shelf", "elder_shelf_b"),
            },
        };
        shelves.insert(c, (faces, piece));
    }
    // The town began each row where the one before was full, ever nearer to the mouth. So the
    // first one is still being filled, from its far end on: half a shelf, the one that waits for
    // the next of them, and the empty rest.
    let steps = floor.walk(floor.arrival());
    let newest = floor.rows.first().cloned().unwrap_or_default();
    let mut filling: Vec<_> = shelves
        .iter()
        .map(|(&c, &(faces, _))| (go(c, faces, 1), c))
        .filter(|(before, c)| newest.contains(before) && walls[c].masonry == Masonry::Town)
        .map(|(before, c)| (Reverse(steps.to(before)), c))
        .collect();
    filling.sort();
    let full = filling.len() / 2;
    let next = ["town_shelf_half", "town_shelf_waiting"].into_iter();
    let next = next.chain(std::iter::repeat("town_shelf_empty"));
    for ((_, c), piece) in filling.into_iter().skip(full).zip(next) {
        shelves.get_mut(&c).expect("just found").1 = piece;
    }
    let put = |(c, (faces, piece)): (Cell, (Step, Piece))| {
        let before = go(c, faces, 1);
        // What broke off it lies where it came down.
        let fallen = match piece {
            "elder_shelf_broken" | "damp_shelf_broken" => Some("lid_shards"),
            "elder_shelf_fallen" | "damp_shelf_fallen" => Some("lid_rubble"),
            _ => None,
        };
        let thing = move |piece| Thing::on(before, piece, faces);
        std::iter::once(piece).chain(fallen).map(thing)
    };
    shelves.into_iter().flat_map(put).collect()
}

/// On the walk through the row the water stands in: what comes over the edge of it, what it left
/// when it was higher, and what grows from that.
fn left_by_the_water(floor: &Floor, key: u64) -> Vec<Thing> {
    let kept: BTreeSet<_> = floor.den.iter().chain(&floor.post).collect();
    let dry = floor.wet.iter().copied();
    let dry = dry.filter(|c| floor.walkable(*c) && !kept.contains(c));
    let left = dry.filter_map(|c| {
        let mut sides = SIDES.into_iter();
        let water = sides.find(|&side| floor.water.has(go(c, side, 1)));
        let faces = water.map_or(SIDES[1], |(x, y)| (-x, -y));
        let piece = match (water, chance(c, key, 8)) {
            (Some(_), 0 | 1) => "mushroom_patch",
            (Some(_), 2 | 3) => "wet_patch",
            (Some(_), 4) => "wet_patch_b",
            (_, 5) => "dried_silt",
            (_, 6) => "dried_silt_b",
            _ => return None,
        };
        Some(Thing::on(c, piece, faces))
    });
    left.collect()
}

/// The skulls in a heap, and the other bones along the walls, by kind.
fn bones(floor: &Floor, room: &BTreeSet<Cell>, key: u64) -> Vec<Thing> {
    // Off the seats of those who live there and off the chests.
    let kept = floor.den.iter().chain(&floor.post).chain(&floor.chests);
    let kept: BTreeSet<_> = kept.collect();
    let free = |c: &Cell| room.contains(c) && floor.walkable(*c) && !kept.contains(c);
    let backs = |c: Cell| {
        let backs = SIDES.into_iter().filter(move |&side| {
            let behind = go(c, side, -1);
            !floor.open.has(behind) && !floor.pit.has(behind)
        });
        backs.collect::<Vec<_>>()
    };
    let squares = room.iter().map(|&c| block(c, 2, 2));
    let squares = squares.filter(|square| square.iter().all(free));
    // Off the way through if there is room, and against a wall.
    let best = squares.min_by_key(|square| {
        let trodden = square.iter().filter(|c| floor.lanes.has(**c)).count();
        let walled = square.iter().map(|c| backs(*c).len()).sum::<usize>();
        let first = square.first().expect("four of them");
        (trodden, Reverse(walled), chance(*first, key, u64::MAX))
    });
    let mut things = Vec::new();
    let mut taken = BTreeSet::new();
    if let Some(cells) = best {
        let faces = cells.iter().flat_map(|&c| backs(c)).next();
        taken = cells.clone();
        things.push(Thing {
            piece: "skull_heap",
            cells,
            faces: faces.unwrap_or(SIDES[0]),
        });
    }
    for &c in room {
        // In a corner two would stand in each other.
        let [faces] = backs(c)[..] else {
            continue;
        };
        if !free(&c) || taken.contains(&c) {
            continue;
        }
        // By kind, so a stretch of three along the wall is of one of them, or bare. They leave room
        // to pass, so they may stand on a way.
        let along = (c.x * faces.1.abs() + c.y * faces.0.abs()).div_euclid(3);
        let side = SIDES.iter().position(|&s| s == faces).expect("one of them") as u64;
        let piece = match mix(key ^ side << 32 ^ along as u64) % 4 {
            0 => "small_bone_stack",
            1 | 2 => "long_bone_stack",
            _ => continue,
        };
        things.push(Thing::on(c, piece, faces));
    }
    things
}
