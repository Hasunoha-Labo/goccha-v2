//! The rock a floor is dug in, and walking about in it.
use super::super::layout::Draw;
use crate::explore::spatial::{clear_segment, within};
use crate::explore::{Cell, UNITS_PER_TILE};
use std::collections::{BTreeSet, BinaryHeap, VecDeque};

/// The ground every floor of a place is dug in, before it is turned to suit the land.
pub const WIDTH: i32 = 44;
pub const HEIGHT: i32 = 34;

pub type Step = (i32, i32);
pub const SIDES: [Step; 4] = [(1, 0), (0, 1), (-1, 0), (0, -1)];
pub const AROUND: [Step; 8] = [
    (1, 0),
    (0, 1),
    (-1, 0),
    (0, -1),
    (1, 1),
    (-1, 1),
    (-1, -1),
    (1, -1),
];

pub fn go(c: Cell, (x, y): Step, by: i32) -> Cell {
    Cell::new(c.x + x * by, c.y + y * by)
}

/// The way across `way`, towards the south or the east.
pub fn across((x, y): Step) -> Step {
    (y.abs(), x.abs())
}

pub fn inside(c: Cell, margin: i32) -> bool {
    (margin..WIDTH - margin).contains(&c.x) && (margin..HEIGHT - margin).contains(&c.y)
}

pub fn block(at: Cell, width: i32, height: i32) -> BTreeSet<Cell> {
    let rows = 0..height;
    rows.flat_map(|y| (0..width).map(move |x| Cell::new(at.x + x, at.y + y)))
        .collect()
}

/// `cells` and all that touch them.
pub fn with_rim(cells: &BTreeSet<Cell>) -> BTreeSet<Cell> {
    let near = |&c: &Cell| std::iter::once(c).chain(AROUND.map(|way| go(c, way, 1)));
    cells.iter().flat_map(near).collect()
}

/// `cells` made `width` wide.
pub fn widened(cells: &[Cell], width: i32) -> BTreeSet<Cell> {
    let back = (width - 1) / 2;
    let square = |c: &Cell| block(Cell::new(c.x - back, c.y - back), width, width);
    cells.iter().flat_map(square).collect()
}

/// `long` cells from `at` on towards `way`, `wide` of them side by side.
pub fn bar(at: Cell, way: Step, long: i32, wide: i32) -> Vec<Cell> {
    let line = (0..long).map(|i| go(at, way, i));
    line.flat_map(|c| (0..wide).map(move |j| go(c, across(way), j)))
        .collect()
}

/// A set of cells of the ground. Nothing outside is ever in it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Mask(Vec<bool>);

impl Default for Mask {
    fn default() -> Self {
        Self(vec![false; (WIDTH * HEIGHT) as usize])
    }
}

impl Mask {
    pub fn has(&self, c: Cell) -> bool {
        inside(c, 0) && self.0[(c.y * WIDTH + c.x) as usize]
    }

    pub fn put(&mut self, c: Cell, there: bool) {
        if inside(c, 0) {
            self.0[(c.y * WIDTH + c.x) as usize] = there;
        }
    }

    pub fn add(&mut self, cells: impl IntoIterator<Item = Cell>) {
        cells.into_iter().for_each(|c| self.put(c, true));
    }

    /// Row by row.
    pub fn iter(&self) -> impl Iterator<Item = Cell> + '_ {
        let there = self.0.iter().enumerate().filter(|(_, there)| **there);
        there.map(|(i, _)| Cell::new(i as i32 % WIDTH, i as i32 / WIDTH))
    }

    pub fn count(&self) -> usize {
        self.0.iter().filter(|there| **there).count()
    }
}

/// Steps from where a walk began, by cell.
pub struct Steps(Vec<Option<u32>>);

impl Steps {
    pub fn to(&self, c: Cell) -> Option<u32> {
        inside(c, 0).then(|| self.0[(c.y * WIDTH + c.x) as usize])?
    }

    pub fn most(&self) -> u32 {
        self.0.iter().flatten().copied().max().unwrap_or(0)
    }

    pub fn count(&self) -> usize {
        self.0.iter().flatten().count()
    }

    /// The nearest first.
    pub fn in_order(&self) -> Vec<Cell> {
        let all = self.0.iter().enumerate();
        let mut all: Vec<_> = all.filter_map(|(i, d)| Some(((*d)?, i))).collect();
        all.sort_unstable();
        let cell = |(_, i): (u32, usize)| Cell::new(i as i32 % WIDTH, i as i32 / WIDTH);
        all.into_iter().map(cell).collect()
    }

    /// The shortest way from `c` back to where the walk began, both included.
    pub fn back(&self, c: Cell) -> Vec<Cell> {
        let mut way = Vec::new();
        let mut at = self.to(c).map(|d| (c, d));
        while let Some((c, d)) = at {
            way.push(c);
            let nearer = |step| {
                let next = go(c, step, 1);
                (d > 0 && self.to(next) == Some(d - 1)).then_some((next, d.wrapping_sub(1)))
            };
            at = SIDES.into_iter().find_map(nearer);
        }
        way
    }
}

/// Walks from `from` over what is `free`. Where it begins is always part of it.
pub fn walk(from: Cell, free: impl Fn(Cell) -> bool) -> Steps {
    let mut steps = Steps(vec![None; (WIDTH * HEIGHT) as usize]);
    if !inside(from, 0) {
        return steps;
    }
    steps.0[(from.y * WIDTH + from.x) as usize] = Some(0);
    let mut queue = VecDeque::from([(from, 0)]);
    while let Some((c, d)) = queue.pop_front() {
        for side in SIDES {
            let next = go(c, side, 1);
            if inside(next, 0) && steps.to(next).is_none() && free(next) {
                steps.0[(next.y * WIDTH + next.x) as usize] = Some(d + 1);
                queue.push_back((next, d + 1));
            }
        }
    }
    steps
}

/// A room, by where it is in the list of what is written of the place.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Room {
    pub kind: usize,
    pub cells: BTreeSet<Cell>,
}

impl Room {
    /// The cell nearest to the middle of it.
    pub fn middle(&self) -> Cell {
        let n = self.cells.len() as i64;
        let sum = |of: fn(&Cell) -> i32| self.cells.iter().map(|c| i64::from(of(c))).sum::<i64>();
        let (x, y) = (sum(|c| c.x), sum(|c| c.y));
        let off = |c: &Cell| {
            let (dx, dy) = (i64::from(c.x) * n - x, i64::from(c.y) * n - y);
            dx * dx + dy * dy
        };
        let nearest = self.cells.iter().min_by_key(|c| (off(c), **c));
        *nearest.expect("a room has cells")
    }
}

/// What nobody enters a room but through.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Gate {
    pub room: usize,
    pub neck: BTreeSet<Cell>,
}

/// A tomb of [`Tomb::LONG`] cells by two, a ledge at its head and its lid let down beside it. They
/// keep people out of their cells and hide nothing: all are lower than a person.
///
/// Cells are told as steps from the foot towards the head and from its left side to the right.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Tomb {
    /// The cell at the foot, on the left.
    pub foot: Cell,
    /// Where the head is, which the ledge looks towards too.
    pub faces: Step,
    /// On which side the lid lies.
    pub lid_right: bool,
}

impl Tomb {
    const LONG: i32 = 3;
    const WIDE: i32 = 2;
    /// Whoever lies in it swings a sword as far as this from where they stand (#257), so this much is
    /// free all about the tomb and the ledge. Until the guardian comes with a reach of its own.
    pub const REACH: i32 = UNITS_PER_TILE * 7 / 4;
    /// The same in whole cells.
    pub const FREE: i32 = (Self::REACH + UNITS_PER_TILE - 1) / UNITS_PER_TILE;

    /// With the tomb, the ledge and the lid as near to `mid` as whole cells let them be.
    pub fn about(mid: Cell, faces: Step, lid_right: bool) -> Self {
        let own = Self {
            foot: mid,
            faces,
            lid_right,
        };
        Self {
            foot: own.at(-2, if lid_right { -1 } else { 0 }),
            ..own
        }
    }

    fn at(&self, on: i32, over: i32) -> Cell {
        let (x, y) = self.faces;
        go(go(self.foot, self.faces, on), (y, -x), over)
    }

    fn block(&self, on: std::ops::Range<i32>, over: std::ops::Range<i32>) -> BTreeSet<Cell> {
        on.flat_map(|i| over.clone().map(move |j| self.at(i, j)))
            .collect()
    }

    pub fn stone(&self) -> BTreeSet<Cell> {
        self.block(0..Self::LONG, 0..Self::WIDE)
    }

    pub fn ledge(&self) -> BTreeSet<Cell> {
        self.block(Self::LONG..Self::LONG + 1, 0..Self::WIDE)
    }

    pub fn lid(&self) -> BTreeSet<Cell> {
        let from = match self.lid_right {
            true => Self::WIDE + Self::FREE,
            false => -Self::FREE - Self::WIDE,
        };
        self.block(0..Self::LONG, from..from + Self::WIDE)
    }

    /// The tomb, the ledge and all about them that has to be free.
    pub fn room(&self) -> BTreeSet<Cell> {
        let most = Self::LONG + 1 + Self::FREE;
        self.block(-Self::FREE..most, -Self::FREE..Self::WIDE + Self::FREE)
    }

    pub fn before(&self) -> Cell {
        self.at(Self::LONG + 1, 0)
    }

    pub fn takes(&self, c: Cell) -> bool {
        // Cheap for the many that are nowhere near.
        c.distance_squared(self.foot) < 64
            && (self.stone().contains(&c) || self.ledge().contains(&c) || self.lid().contains(&c))
    }
}

/// One floor as it is dug.
#[derive(Clone, Debug, Default)]
pub struct Floor {
    pub open: Mask,
    pub water: Mask,
    pub pillars: Mask,
    /// The steps of a flight and the gap above it: no floor, though one sees across.
    pub pit: Mask,
    /// Rock that has to stay.
    pub solid: Mask,
    /// Floor that no further way may be cut to.
    pub apart: Mask,
    /// The cells before each end of a flight.
    pub fronts: BTreeSet<Cell>,
    /// Floor nothing solid may stand on.
    pub lanes: Mask,
    pub rooms: Vec<Room>,
    pub gates: Vec<Gate>,
    /// What was dug from one end to the other, for the reason of a dead end.
    pub runs: Vec<Vec<Cell>>,
    /// The rows for the dead, in the order they were dug.
    pub rows: Vec<BTreeSet<Cell>>,
    /// Where one comes down to, on every floor.
    pub arrival: Option<Cell>,
    /// Where one goes down from.
    pub down: Option<Cell>,
    /// The other way out.
    pub back: Option<Cell>,
    /// The one great tomb, on the last floor.
    pub tomb: Option<Tomb>,
    /// How many steps in the work of those before the town begins.
    pub older_from: Option<u32>,
    /// Where the water got in.
    pub wet: BTreeSet<Cell>,
    pub post: Option<Cell>,
    /// The middle one first.
    pub den: Vec<Cell>,
    pub chests: Vec<Cell>,
}

impl Floor {
    pub fn dig(&mut self, cells: impl IntoIterator<Item = Cell>) {
        for c in cells {
            if inside(c, 1) && !self.solid.has(c) {
                self.open.put(c, true);
            }
        }
    }

    pub fn arrival(&self) -> Cell {
        self.arrival.expect("begun with where one arrives")
    }

    /// Whether the ground itself bears somebody, whatever was put there.
    pub fn firm(&self, c: Cell) -> bool {
        self.open.has(c) && !self.water.has(c) && !self.pillars.has(c)
    }

    pub fn walkable(&self, c: Cell) -> bool {
        self.firm(c) && !self.chests.contains(&c) && !self.tomb.is_some_and(|tomb| tomb.takes(c))
    }

    /// What the place leads to: where one stands before what was given to the dead.
    pub fn goal(&self) -> Option<Cell> {
        self.tomb.map(|tomb| tomb.before())
    }

    pub fn see_through(&self, c: Cell) -> bool {
        (self.open.has(c) || self.pit.has(c)) && !self.pillars.has(c)
    }

    pub fn sees(&self, from: Cell, to: Cell) -> bool {
        clear_segment(from.center(), to.center(), |c| !self.see_through(c))
    }

    pub fn walk(&self, from: Cell) -> Steps {
        walk(from, |c| self.walkable(c))
    }

    /// Every cell where somebody may come onto the floor.
    pub fn ways_in(&self) -> Vec<Cell> {
        [self.arrival, self.down, self.back]
            .into_iter()
            .flatten()
            .collect()
    }

    /// Whether the floor about `c` hangs together without it.
    pub fn spares(&self, c: Cell) -> bool {
        let mut sides = SIDES.map(|side| go(c, side, 1)).into_iter();
        let Some(first) = sides.find(|&n| self.walkable(n)) else {
            return false;
        };
        let rest = walk(first, |n| n != c && self.walkable(n));
        sides.all(|n| !self.walkable(n) || rest.to(n).is_some())
    }

    /// Where someone digs from `from` to the first that is `there`: round what must stay and,
    /// unless they have to, not beside what is dug already.
    pub fn route(
        &self,
        from: Cell,
        there: impl Fn(Cell) -> bool,
        shun: u32,
        turn: u32,
    ) -> Option<Vec<Cell>> {
        // A cell and the side it was come to from.
        const NO_WAY: usize = SIDES.len();
        let slot = |(c, way): (Cell, usize)| (c.y * WIDTH + c.x) as usize * (NO_WAY + 1) + way;
        let start = (from, NO_WAY);
        let mut best = vec![u32::MAX; (WIDTH * HEIGHT) as usize * (NO_WAY + 1)];
        let mut back = vec![None; best.len()];
        best[slot(start)] = 0;
        let mut queue = BinaryHeap::from([std::cmp::Reverse((0, start))]);
        while let Some(std::cmp::Reverse((cost, state))) = queue.pop() {
            let (c, way) = state;
            if there(c) {
                let mut states = vec![state];
                let mut at = state;
                while let Some(before) = back[slot(at)] {
                    states.push(before);
                    at = before;
                }
                return Some(states.into_iter().rev().map(|(c, _)| c).collect());
            }
            if cost > best[slot(state)] {
                continue;
            }
            for (i, side) in SIDES.into_iter().enumerate() {
                let next = go(c, side, 1);
                if !inside(next, 1) || self.solid.has(next) {
                    continue;
                }
                let beside = !self.open.has(next)
                    && next.distance_squared(from) > 9
                    && AROUND.iter().any(|&n| {
                        let near = go(next, n, 1);
                        self.open.has(near) || self.open.has(go(next, n, 2))
                    });
                let turned = way != NO_WAY && way != i;
                let cost = cost + 1 + if beside { shun } else { 0 } + if turned { turn } else { 0 };
                let state_next = (next, i);
                if cost < best[slot(state_next)] {
                    best[slot(state_next)] = cost;
                    back[slot(state_next)] = Some(state);
                    queue.push(std::cmp::Reverse((cost, state_next)));
                }
            }
        }
        None
    }
}

/// Whether a creature waiting on `from` may notice a body anywhere on `c`, walls or none.
pub fn nears(from: Cell, c: Cell, sight: i32) -> bool {
    within(from.center(), c.center(), sight + UNITS_PER_TILE / 2)
}

/// One of them.
pub fn pick<T: Copy>(draw: &mut Draw, all: &[T]) -> T {
    all[draw.below(all.len())]
}

pub fn shuffle<T>(draw: &mut Draw, all: &mut [T]) {
    for i in (1..all.len()).rev() {
        all.swap(i, draw.below(i + 1));
    }
}
