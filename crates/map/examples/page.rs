//! The game's own answers for a page, with nothing to import: can a person stand here, and where do
//! the walls of a building stand?
//!
//! The page keeps the land and passes one tile at a time, as it is with the map on it. The marks of
//! a storey are written into [`plan`] and its walls read from [`walls`].

use goccha_map::{Barrier, Cell, Corners, GROUNDS, MAX_SIDE, Plan, Reason, STANDING, Tile};
use std::array::from_fn;
use std::sync::atomic::{AtomicU8, Ordering::Relaxed};

/// 1 where a person can stand, 0 where nobody can. `ground` and `standing` are places in
/// [`GROUNDS`] and [`STANDING`], the rest are the heights of the tile's corners in steps.
///
/// A number that means nothing here ends the call with an error in the page: whatever was
/// returned for it would be taken for an answer.
#[unsafe(no_mangle)]
pub extern "C" fn walkable(ground: u32, standing: u32, nw: u32, ne: u32, sw: u32, se: u32) -> u32 {
    answer(ground, standing, [nw, ne, sw, se]).unwrap_or_else(|| std::process::abort())
}

fn answer(ground: u32, standing: u32, corners: [u32; 4]) -> Option<u32> {
    let (ground, _) = *GROUNDS.get(ground as usize)?;
    let (feature, _) = *STANDING.get(standing as usize)?;
    let [nw, ne, sw, se] = corners.map(|height| u8::try_from(height).ok());
    let corners = Corners {
        nw: nw?,
        ne: ne?,
        sw: sw?,
        se: se?,
    };
    Some(Tile { ground, feature }.walkable(corners).into())
}

const POINTS: usize = (MAX_SIDE + 1) * (MAX_SIDE + 1);
static PLAN: [AtomicU8; MAX_SIDE * MAX_SIDE] = [const { AtomicU8::new(b'_') }; MAX_SIDE * MAX_SIDE];
static WALLS: [AtomicU8; 3 * POINTS] = [const { AtomicU8::new(0) }; 3 * POINTS];

/// Where the page writes the marks of a storey: 16 rows of 16, `_` where there is no building.
#[unsafe(no_mangle)]
pub extern "C" fn plan() -> *const u8 {
    PLAN.as_ptr().cast()
}

/// Reads the marks and returns where the answer is: three tables of 17 rows of 17, for the north
/// sides of the cells, their west sides (0 nothing, 1 door, 2 window, 3 wall) and the cells
/// themselves (1 where all of it is wall). For a mark that means nothing every number is 255: ending
/// the call with an error would use up the page's stack a little each time.
#[unsafe(no_mangle)]
pub extern "C" fn walls() -> *const u8 {
    let marks: [_; MAX_SIDE] = from_fn(|y| from_fn(|x| PLAN[y * MAX_SIDE + x].load(Relaxed)));
    let rows = marks
        .each_ref()
        .map(|row: &[u8; MAX_SIDE]| str::from_utf8(row).unwrap_or("?"));
    let (walls, otherwise) = match Plan::read(&rows) {
        Ok(plan) => (Some(plan.walls()), 0),
        // All of it rubbed out: no walls, and no mistake.
        Err(no) if no.reason == Reason::BuildingEmpty => (None, 0),
        Err(_) => (None, u8::MAX),
    };
    let number = |side| match side {
        None => 0,
        Some(Barrier::Door) => 1,
        Some(Barrier::Window) => 2,
        Some(Barrier::Wall) => 3,
    };
    for point in 0..POINTS {
        let (x, y) = (point % (MAX_SIDE + 1), point / (MAX_SIDE + 1));
        let cell = Cell::new(x as i32, y as i32);
        let answer = walls.as_ref().map_or([otherwise; 3], |walls| {
            let solid = walls.solid(cell).into();
            [number(walls.north(cell)), number(walls.west(cell)), solid]
        });
        for (table, answer) in answer.into_iter().enumerate() {
            WALLS[table * POINTS + point].store(answer, Relaxed);
        }
    }
    WALLS.as_ptr().cast()
}
