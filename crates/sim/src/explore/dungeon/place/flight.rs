//! The stairs between two floors, as long as their height asks for.
//!
//! Heights are in voxels, 32 to a cell, and the steps those of `tools/art`'s stair pieces: 4
//! high, 6 to 9 deep, with headroom for a body 30 high.
use super::grid::{Floor, HEIGHT, SIDES, Step, WIDTH, across, block, go, inside};
use crate::explore::Cell;
use std::collections::BTreeSet;

const CELL: i32 = 32;
const RISER: i32 = 4;
/// Shallowest and deepest of a step.
const TREAD: (i32, i32) = (6, 9);
/// The floor above, as thick as a step is high.
const SLAB: i32 = 4;
const HEADROOM: i32 = 30;
/// Half the width of a body, in quarters of a voxel.
const HALF_BODY: i32 = 41;

/// One stands at `top` on the floor above and at [`Self::foot`] on the one below.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Flight {
    pub top: Cell,
    /// Down.
    pub way: Step,
    pub drop: i32,
}

impl Flight {
    /// How many cells the steps take.
    pub fn run(self) -> i32 {
        run(self.drop)
    }

    pub fn foot(self) -> Cell {
        go(self.top, self.way, self.run() + 1)
    }

    pub fn steps(self) -> Vec<Cell> {
        (1..=self.run())
            .map(|i| go(self.top, self.way, i))
            .collect()
    }

    /// The cells without a floor above: the steps, and the foot where a head would meet it.
    pub fn gap(self) -> Vec<Cell> {
        let treads = risers(self.drop) - 1;
        let going = ((self.run() * CELL - 1) / treads).min(TREAD.1);
        let up = HALF_BODY / (4 * going) + 1;
        let low = self.drop - SLAB - RISER * up < HEADROOM;
        let mut gap = self.steps();
        gap.extend(low.then(|| self.foot()));
        gap
    }

    /// The cells on past each end, so that no flight faces a wall.
    pub fn before(self) -> Cell {
        go(self.top, self.way, -1)
    }

    pub fn after(self) -> Cell {
        go(self.foot(), self.way, 1)
    }

    /// The middle of the room one steps off into.
    pub fn landing(self) -> Cell {
        self.after()
    }

    /// Digs the lower end, before anything else on the floor: the foot and room to step off it.
    pub fn arrive(self, floor: &mut Floor) -> BTreeSet<Cell> {
        self.reserve_foot(floor);
        let mid = self.landing();
        let hall = block(Cell::new(mid.x - 1, mid.y - 1), 3, 3);
        floor.dig(hall.iter().copied());
        hall.into_iter().filter(|&c| floor.open.has(c)).collect()
    }

    pub fn reserve_foot(self, floor: &mut Floor) {
        let side = across(self.way);
        floor.arrival = Some(self.foot());
        floor.pit.add(self.steps());
        for c in self.steps().into_iter().chain([self.top]) {
            floor.solid.add([c, go(c, side, 1), go(c, side, -1)]);
        }
        floor.fronts.extend([self.foot(), self.after()]);
    }

    /// Opens the upper end. From here on its gap is missing floor.
    pub fn leave(self, floor: &mut Floor) {
        let side = across(self.way);
        floor.down = Some(self.top);
        floor.pit.add(self.gap());
        for c in self.steps().into_iter().chain([self.foot()]) {
            floor.solid.put(c, true);
            for beside in [go(c, side, 1), go(c, side, -1)] {
                if !floor.open.has(beside) {
                    floor.solid.put(beside, true);
                }
            }
        }
        floor.solid.put(self.after(), true);
        floor.fronts.extend([self.top, self.before()]);
    }

    /// How far the landing is from the edge of the ground.
    pub fn room_below(self) -> i32 {
        let Cell { x, y } = self.landing();
        x.min(WIDTH - 1 - x).min(y).min(HEIGHT - 1 - y)
    }
}

fn risers(drop: i32) -> i32 {
    (drop + RISER - 1) / RISER
}

pub fn run(drop: i32) -> i32 {
    let treads = risers(drop) - 1;
    let deep = |n: &i32| (n * CELL - 1) / treads >= TREAD.0;
    (1..).find(deep).expect("long enough at some length")
}

/// Every way down off the rim of `cells`, which may still be rock, with `neck` the way to them:
/// its gap in whole rock, floor before it, and room to land below.
pub fn ways_down(
    floor: &Floor,
    cells: &BTreeSet<Cell>,
    neck: &BTreeSet<Cell>,
    drop: i32,
) -> Vec<Flight> {
    let ours = |c: Cell| cells.contains(&c) || neck.contains(&c);
    let taken = |c: Cell| ours(c) || floor.open.has(c) || floor.solid.has(c);
    let mut found = Vec::new();
    for &top in cells {
        for way in SIDES {
            let flight = Flight { top, way, drop };
            let line: Vec<_> = (1..=flight.run() + 2).map(|i| go(top, way, i)).collect();
            let sides = [across(way), (-across(way).0, -across(way).1)];
            let before = flight.before();
            let clear = (ours(before) || floor.open.has(before))
                && line.iter().all(|&c| inside(c, 2) && !taken(c))
                && line[1..]
                    .iter()
                    .all(|&c| sides.iter().all(|&s| !taken(go(c, s, 1))))
                && sides.iter().all(|&s| !floor.solid.has(go(line[0], s, 1)))
                && inside(flight.landing(), 4);
            if clear {
                found.push(flight);
            }
        }
    }
    found
}
