//! Where a creature, or a few of a kind together, waits on a floor beyond its landing. The rule
//! reads only the floor: a room no part of the landing room sees, clear of the ground the others
//! watch, that leaves a way to the relic out of everyone's range, so that keeping away is enough
//! and no wall need be trusted. They wait in the middle of it, or, where no middle will do,
//! elsewhere in a room. The shortest way should lead past it, so that it is met by
//! whoever does not look for another. A floor without such a room goes without them.
use super::super::spatial::{clear_segment, within};
use super::super::{Area, Cell, Pos, UNITS_PER_TILE};
use super::layout::Room;
use super::{Draw, Layout};
use std::collections::VecDeque;

/// The ground watched from one place: by one creature, or by all who share a den.
#[derive(Clone, Copy, Debug)]
pub struct Watch {
    pub home: Pos,
    pub sight: i32,
}

impl Watch {
    /// Whether a body on `cell` is as near as it notices, walls or none. Half a tile covers one
    /// off the cell's centre.
    pub(super) fn nears(&self, cell: Cell) -> bool {
        within(self.home, cell.center(), self.sight + UNITS_PER_TILE / 2)
    }

    /// Whether it may notice a body on `cell`.
    fn notices(&self, area: &Area, cell: Cell) -> bool {
        self.nears(cell) && clear_segment(self.home, cell.center(), |c| area.opaque(c))
    }
}

/// How far apart those who share a den wait: clear of each other, and near enough that whoever
/// meets one meets them all.
const APART: i32 = UNITS_PER_TILE * 7 / 10;

/// Where around the middle of a room its creatures may wait, the middle first.
fn perches(area: &Area, middle: Cell) -> Vec<Pos> {
    let at = middle.center();
    let around = (-1..=1).flat_map(|y| (-1..=1).map(move |x| (x, y)));
    let free = around
        .filter(|&(x, y)| (x, y) != (0, 0) && area.walkable(Cell::new(middle.x + x, middle.y + y)));
    let places = free.map(|(x, y)| Pos {
        x: at.x + x * APART,
        y: at.y + y * APART,
    });
    std::iter::once(at).chain(places).collect()
}

/// Where all of `kinds` wait, each kind in a room of its own, by how far one of it sees and how many
/// they are. The first of a room waits in the middle, whose ground they all keep, so that together they
/// watch no more of the floor than one does. `draw` settles which of several rooms and places, but no
/// kind takes a room that leaves the next without one while there is another. None for a kind without a
/// room, and fewer than it counts in one too narrow for them all.
pub fn dens(
    area: &Area,
    layout: &Layout,
    kinds: &[(i32, usize)],
    draw: &mut Draw,
) -> Vec<Option<Vec<Pos>>> {
    settle(area, layout, kinds, &mut Vec::new(), draw)
}

/// `dens` on a floor the `others` watch already.
fn settle(
    area: &Area,
    layout: &Layout,
    kinds: &[(i32, usize)],
    others: &mut Vec<Watch>,
    draw: &mut Draw,
) -> Vec<Option<Vec<Pos>>> {
    let Some((&(sight, count), rest)) = kinds.split_first() else {
        return Vec::new();
    };
    let housed = |dens: &[Option<Vec<Pos>>]| dens.iter().flatten().count();
    let mut best: Option<Vec<Option<Vec<Pos>>>> = None;
    // Aside from the middle only once no middle is left.
    for spot in [Spot::Middle, Spot::Aside] {
        for mut rooms in rooms(area, layout, others, (sight, count), spot) {
            while !rooms.is_empty() {
                let mut places = rooms.swap_remove(draw.below(rooms.len()));
                for i in 1..places.len().min(count) {
                    let other = i + draw.below(places.len() - i);
                    places.swap(i, other);
                }
                places.truncate(count);
                let home = places[0];
                others.push(Watch { home, sight });
                let mut all = settle(area, layout, rest, others, draw);
                others.pop();
                all.insert(0, Some(places));
                if housed(&all) == kinds.len() {
                    return all;
                }
                if best.as_ref().is_none_or(|b| housed(b) < housed(&all)) {
                    best = Some(all);
                }
            }
        }
    }
    best.unwrap_or_else(|| {
        let mut all = settle(area, layout, rest, others, draw);
        all.insert(0, None);
        all
    })
}

/// Where in a room its den is.
#[derive(Clone, Copy)]
enum Spot {
    Middle,
    /// The nearest to the middle that will do, a step clear of the walls all round.
    Aside,
}

/// The places in each room where `count` who see as far as `sight` may wait: in those that the
/// shortest way leads past, and in the others.
fn rooms(
    area: &Area,
    layout: &Layout,
    others: &[Watch],
    (sight, count): (i32, usize),
    spot: Spot,
) -> [Vec<Vec<Pos>>; 2] {
    let Some(short) = way(area, layout.relic, |_| false) else {
        return [Vec::new(), Vec::new()];
    };
    let landing = &layout.rooms[layout.landing];
    let cells = |room: &Room| -> Vec<Cell> {
        let (from, size) = (room.origin, room.size);
        let all = (0..size.y).flat_map(|y| (0..size.x).map(move |x| (x, y)));
        let all = all.map(|(x, y)| Cell::new(from.x + x, from.y + y));
        all.filter(|&c| area.walkable(c)).collect()
    };
    let floor = cells(landing);
    let (mut met, mut aside) = (Vec::new(), Vec::new());
    // The places around `cell`, and whether the shortest way leads past.
    let den = |cell: Cell| {
        let own = Watch {
            home: cell.center(),
            sight,
        };
        let mut places = perches(area, cell);
        if count == 1 {
            places.truncate(1);
        }
        let shown = || {
            let sees = |c: &Cell, at| clear_segment(c.center(), at, |c| area.opaque(c));
            floor.iter().any(|c| places.iter().any(|&at| sees(c, at)))
        };
        let shared = |other: &Watch| within(own.home, other.home, sight + other.sight);
        if !area.walkable(cell) || others.iter().any(shared) || shown() {
            return None;
        }
        let watched = |c: Cell| own.nears(c) || others.iter().any(|w| w.nears(c));
        way(area, layout.relic, watched)?;
        Some((short.iter().any(|&c| own.notices(area, c)), places))
    };
    for (i, room) in layout.rooms.iter().enumerate() {
        let middle = room.centre;
        if i == layout.landing || middle == layout.relic {
            continue;
        }
        let found = match spot {
            Spot::Middle => den(middle),
            Spot::Aside => {
                let mut clear = cells(room);
                clear.retain(|&c| c != middle && perches(area, c).len() == 9);
                clear.sort_by_key(|&c| (c.distance_squared(middle), c));
                clear.into_iter().find_map(den)
            }
        };
        match found {
            Some((true, places)) => met.push(places),
            Some((false, places)) => aside.push(places),
            None => {}
        }
    }
    [met, aside]
}

/// Fewest steps from the landing to `to` over floor that is not `shut`.
pub(super) fn way(area: &Area, to: Cell, shut: impl Fn(Cell) -> bool) -> Option<Vec<Cell>> {
    let from = area.start();
    if shut(from) {
        return None;
    }
    let mut back = std::collections::BTreeMap::from([(from, from)]);
    let mut queue = VecDeque::from([from]);
    while let Some(cell) = queue.pop_front() {
        if cell == to {
            let before = |c: &Cell| Some(back[c]).filter(|_| *c != from);
            return Some(std::iter::successors(Some(to), before).collect());
        }
        for (x, y) in [(1, 0), (0, 1), (-1, 0), (0, -1)] {
            let next = Cell::new(cell.x + x, cell.y + y);
            if !back.contains_key(&next) && area.walkable(next) && !shut(next) {
                back.insert(next, cell);
                queue.push_back(next);
            }
        }
    }
    None
}
