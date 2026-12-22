//! The game's own answer to "can a person stand here?" for a page: one function over plain
//! numbers, with no memory to share and nothing to import.
//!
//! The page keeps the land and passes one tile at a time, as it is with the map on it.

use goccha_map::{Corners, GROUNDS, STANDING, Tile};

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
