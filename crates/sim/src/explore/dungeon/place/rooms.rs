//! Digging on from what is dug: rooms behind a doorway, and ways through between two parts.
use super::super::layout::Draw;
use super::flight::{Flight, ways_down};
use super::grid::{Floor, SIDES, Step, across, block, go, inside, pick, shuffle};
use crate::explore::Cell;
use std::collections::BTreeSet;

/// Whether `cells` are whole rock, `margin` cells about them too but for what is in `but`.
pub fn clear(floor: &Floor, cells: &[Cell], margin: i32, but: &BTreeSet<Cell>) -> bool {
    let open = |&c: &Cell| {
        let side = 2 * margin + 1;
        let near = block(Cell::new(c.x - margin, c.y - margin), side, side);
        near.iter().any(|n| floor.open.has(*n) && !but.contains(n))
    };
    let free = |&c: &Cell| inside(c, 2) && !floor.solid.has(c);
    cells.iter().all(free) && !cells.iter().any(open)
}

/// What to dig off one of `hosts`.
pub struct Wish<'a> {
    pub hosts: BTreeSet<Cell>,
    /// The long side away from the host.
    pub sizes: &'a [(i32, i32)],
    /// Where the next flight goes down from it, as deep as this.
    pub below: Option<i32>,
}

pub struct Attached {
    pub cells: BTreeSet<Cell>,
    pub neck: BTreeSet<Cell>,
    pub down: Option<Flight>,
}

/// A room behind a doorway of one cell, where the rock is still whole. None where none fits.
pub fn attach(floor: &mut Floor, draw: &mut Draw, wish: &Wish) -> Option<Attached> {
    const HOSTS: usize = 260;
    /// Rooms looked at for one with room for the next floor below it.
    const FOUND: usize = 6;
    let mut hosts: Vec<_> = wish.hosts.iter().copied().collect();
    shuffle(draw, &mut hosts);
    let most = if wish.below.is_some() { FOUND } else { 1 };
    let mut found: Vec<(i32, Attached)> = Vec::new();
    'hosts: for host in hosts.into_iter().take(HOSTS) {
        let mut sides = SIDES;
        shuffle(draw, &mut sides);
        for way in sides {
            let Some((cells, neck)) = doorway(floor, draw, host, way, wish.sizes) else {
                continue;
            };
            let (score, down) = match wish.below {
                None => (0, None),
                Some(drop) => {
                    let mut ways = ways_down(floor, &cells, &neck, drop);
                    ways.sort_by_key(|f| (std::cmp::Reverse(f.room_below().min(9)), f.top, f.way));
                    ways.truncate(4);
                    if ways.is_empty() {
                        continue;
                    }
                    let down = pick(draw, &ways);
                    (down.room_below() + draw.range(0, 6), Some(down))
                }
            };
            found.push((score, Attached { cells, neck, down }));
            if found.len() == most {
                break 'hosts;
            }
        }
    }
    let best = (0..found.len()).rev().max_by_key(|&i| found[i].0)?;
    let (_, made) = found.swap_remove(best);
    floor.dig(made.cells.iter().chain(&made.neck).copied());
    if let Some(down) = made.down {
        down.leave(floor);
    }
    Some(made)
}

/// The room and the doorway before it, if the rock about both is whole.
fn doorway(
    floor: &Floor,
    draw: &mut Draw,
    host: Cell,
    way: Step,
    sizes: &[(i32, i32)],
) -> Option<(BTreeSet<Cell>, BTreeSet<Cell>)> {
    let door = go(host, way, 1);
    if floor.open.has(door) {
        return None;
    }
    let (a, b) = pick(draw, sizes);
    let (deep, wide) = (a.max(b), a.min(b));
    let off = draw.range(0, wide - 1);
    let (dx, dy) = way;
    let (w, h) = if dx != 0 { (deep, wide) } else { (wide, deep) };
    let first = go(door, way, 1);
    let at = Cell::new(
        if dx != 0 {
            first.x - if dx < 0 { w - 1 } else { 0 }
        } else {
            first.x - off
        },
        if dy != 0 {
            first.y - if dy < 0 { h - 1 } else { 0 }
        } else {
            first.y - off
        },
    );
    if !inside(at, 2) || !inside(Cell::new(at.x + w - 1, at.y + h - 1), 2) {
        return None;
    }
    let used = |c: &Cell| floor.open.has(*c) || floor.solid.has(*c);
    if block(Cell::new(at.x - 1, at.y - 1), w + 2, h + 2)
        .iter()
        .any(used)
        || used(&door)
    {
        return None;
    }
    let side = across(way);
    if [go(door, side, 1), go(door, side, -1)]
        .iter()
        .any(|c| floor.open.has(*c))
    {
        return None;
    }
    Some((block(at, w, h), BTreeSet::from([door])))
}

/// Up to `count` ways through between two cells of `lines` that lie close where the walk from one
/// to the other is long.
pub fn break_through(floor: &mut Floor, draw: &mut Draw, count: usize, lines: &BTreeSet<Cell>) {
    const REACH: i32 = 4;
    const GAIN: i32 = 26;
    const LOOKED_AT: usize = 70;
    for _ in 0..count {
        let joined = |c: &Cell| floor.open.has(*c) && !floor.apart.has(*c);
        let mut cells: Vec<_> = lines.iter().copied().filter(|c| joined(c)).collect();
        shuffle(draw, &mut cells);
        let mut best: Option<(i32, Vec<Cell>)> = None;
        for c in cells.into_iter().take(LOOKED_AT) {
            let mut steps = None;
            for way in SIDES {
                let rock = |c: Cell| !floor.open.has(c) && !floor.solid.has(c) && inside(c, 1);
                let long = (1..=REACH).take_while(|&k| rock(go(c, way, k))).count() as i32;
                let end = go(c, way, long + 1);
                if long == 0 || long == REACH || !lines.contains(&end) || !joined(&end) {
                    continue;
                }
                let (side, path) = (across(way), bar_of(c, way, long));
                let opens = |&p: &Cell| [1, -1].iter().any(|&s| floor.open.has(go(p, side, s)));
                if path.iter().any(opens) {
                    continue;
                }
                let steps = steps.get_or_insert_with(|| floor.walk(c));
                let gain = steps.to(end).map_or(0, |d| d as i32) - long - 1;
                if gain >= GAIN && best.as_ref().is_none_or(|(most, _)| gain > *most) {
                    best = Some((gain, path));
                }
            }
        }
        let Some((_, path)) = best else { return };
        floor.dig(path);
    }
}

fn bar_of(c: Cell, way: Step, long: i32) -> Vec<Cell> {
    (1..=long).map(|i| go(c, way, i)).collect()
}
