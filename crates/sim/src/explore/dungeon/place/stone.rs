//! What each piece of the walls is, by the history of the place alone: who laid it, how it has
//! held, and whether it is of the stone that was there before any of them.
use super::flight::Flight;
use super::grid::*;
use super::{Draft, Use, mix};
use crate::explore::Cell;
use std::collections::BTreeMap;

/// Whose work a wall is, and by that what it is made of.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Masonry {
    /// Cut stone, of the town that still buries its dead there.
    Town,
    /// Rough stone, of those before it.
    Forebears,
    /// Great slabs, of the tomb that was there first.
    First,
}

/// One cell of rock beside a floor, a flight or a shaft.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Stone {
    /// Older than anything dug there, and harder: about every flight and shaft, about what was
    /// sealed, and at the edge of the ground. It has never given way.
    pub old: bool,
    pub masonry: Masonry,
    /// From 0, sound, to [`Self::WORST`], which no old stone is.
    pub decay: u8,
}

impl Stone {
    pub const WORST: u8 = 3;

    /// Whether it would give way to a few blows. It shows: such a wall is cracked right through.
    pub fn is_failing(self) -> bool {
        self.decay == Self::WORST
    }
}

/// Every wall of floor `nth`.
pub fn walls(
    draft: &Draft,
    floors: &[Floor],
    flights: &[Flight],
    nth: usize,
) -> BTreeMap<Cell, Stone> {
    let floor = &floors[nth];
    let steps = walk(floor.arrival(), |c| floor.open.has(c));
    let mut old = Mask::default();
    let below = flights
        .get(nth + 1)
        .map(|f| [vec![f.top], f.gap()].concat());
    let pits = flights[nth]
        .steps()
        .into_iter()
        .chain([flights[nth].foot()]);
    old.add(with_rim(&pits.chain(below.into_iter().flatten()).collect()));
    // A shaft goes up through every floor above the one it begins on.
    let shafts = floors[nth..].iter().filter_map(|f| f.back);
    old.add(with_rim(&shafts.collect()));
    for gate in &floor.gates {
        let sealed = floor.rooms[gate.room].cells.union(&gate.neck);
        old.add(with_rim(&sealed.copied().collect()));
    }
    let key = mix(mix(draft.key ^ mix(Use::Stone as u64)) ^ nth as u64);
    let mut walls = BTreeMap::new();
    for c in block(Cell::new(0, 0), WIDTH, HEIGHT) {
        if floor.open.has(c) || floor.pit.has(c) {
            continue;
        }
        let near = AROUND.map(|n| go(c, n, 1)).into_iter();
        let near: Vec<_> = near
            .filter(|&n| floor.open.has(n) || floor.pit.has(n))
            .collect();
        let shaft = floors[nth..].iter().filter_map(|f| f.back);
        let shaft = shaft
            .into_iter()
            .any(|b| (b.x - c.x).abs() <= 1 && (b.y - c.y).abs() <= 1);
        if near.is_empty() && !shaft {
            continue;
        }
        let far = near.iter().filter_map(|&n| steps.to(n)).min().unwrap_or(0);
        let masonry = match () {
            _ if draft.is(nth, super::crypt::FIRST) => Masonry::First,
            _ if floor.older_from.is_some_and(|from| far >= from) => Masonry::Forebears,
            _ => Masonry::Town,
        };
        let stone = match old.has(c) || !inside(c, 1) {
            true => Stone {
                old: true,
                masonry,
                decay: 0,
            },
            false => Stone {
                old: false,
                masonry,
                decay: decay(floor, c, masonry, far * 10 / steps.most().max(1), key),
            },
        };
        walls.insert(c, stone);
    }
    walls
}

/// The older the work, the deeper in and the nearer to where the water came, the worse. What is
/// left to chance changes slowly along a wall, so that it gives way in stretches.
fn decay(floor: &Floor, c: Cell, masonry: Masonry, deep: u32, key: u64) -> u8 {
    let age = match masonry {
        Masonry::Town => 3,
        Masonry::Forebears => 11,
        Masonry::First => 7,
    };
    let away = floor.wet.iter().map(|w| w.distance_squared(c)).min();
    let damp = match away {
        Some(..=4) => 14,
        Some(..=16) => 7,
        _ => 0,
    };
    let all = age + deep as i32 + damp + drift(c, key);
    (all.max(0) / 10).min(Stone::WORST.into()) as u8
}

/// From -8 to 8, even between points four cells apart.
fn drift(c: Cell, key: u64) -> i32 {
    const APART: i32 = 4;
    let at = |x: i32, y: i32| (mix(key ^ (x as u64) << 32 ^ y as u64) % 17) as i32 - 8;
    let (x, y) = (c.x / APART, c.y / APART);
    let (u, v) = (c.x % APART, c.y % APART);
    let along = |y| at(x, y) * (APART - u) + at(x + 1, y) * u;
    (along(y) * (APART - v) + along(y + 1) * v) / (APART * APART)
}
