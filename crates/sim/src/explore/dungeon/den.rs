//! Where a creature, or a few of a kind together, waits on a floor beyond its landing. The rule
//! reads only the floor: a room no part of the landing room sees, clear of the ground the others
//! watch, that leaves a way to the relic out of everyone's range, so that keeping away is enough
//! and no wall need be trusted. The shortest way should lead past it, so that it is met by
//! whoever does not look for another. A floor without such a room goes without them.
use super::super::spatial::{clear_segment, within};
use super::super::{Area, Cell, Pos, UNITS_PER_TILE};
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

/// Where each of `count` creatures that see as far as `sight` waits in one room, on a floor the
/// `others` watch already. The first waits in the middle, whose ground they all keep, so that
/// together they watch no more of the floor than one does. `draw` settles which of several rooms
/// and places. None without such a room, and fewer than `count` in one too narrow for them all.
pub fn den(
    area: &Area,
    layout: &Layout,
    others: &[Watch],
    (sight, count): (i32, usize),
    draw: &mut Draw,
) -> Option<Vec<Pos>> {
    let short = way(area, layout.relic, |_| false)?;
    let landing = &layout.rooms[layout.landing];
    let floor: Vec<_> = (landing.origin.y..landing.origin.y + landing.size.y)
        .flat_map(|y| (landing.origin.x..landing.origin.x + landing.size.x).map(move |x| (x, y)))
        .map(|(x, y)| Cell::new(x, y))
        .filter(|&c| area.walkable(c))
        .collect();
    let (mut met, mut aside) = (Vec::new(), Vec::new());
    for (i, room) in layout.rooms.iter().enumerate() {
        let cell = room.centre;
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
        if i == layout.landing
            || cell == layout.relic
            || !area.walkable(cell)
            || others.iter().any(shared)
            || shown()
        {
            continue;
        }
        let watched = |c: Cell| own.nears(c) || others.iter().any(|w| w.nears(c));
        if way(area, layout.relic, watched).is_none() {
            continue;
        }
        match short.iter().any(|&c| own.notices(area, c)) {
            true => met.push(places),
            false => aside.push(places),
        }
    }
    let mut rooms = if met.is_empty() { aside } else { met };
    if rooms.is_empty() {
        return None;
    }
    let mut places = rooms.swap_remove(draw.below(rooms.len()));
    for i in 1..places.len().min(count) {
        let other = i + draw.below(places.len() - i);
        places.swap(i, other);
    }
    places.truncate(count);
    Some(places)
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
