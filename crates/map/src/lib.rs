//! The rules a map of the game's land is drawn and judged by, without the engine and without the
//! generator: what a tile allows ([`Tile::walkable`]), where the walls of a building stand
//! ([`Plan::walls`]), the file a map is saved in ([`Map`]), and what the land looks like with a
//! map on it ([`Land::draw`]).
//!
//! `goccha-sim` is the only crate of the game that reads this. It is kept free of the engine so
//! that the World Studio's page can be given the same answers instead of a copy of the rules.
//!
//! A map comes from strangers. It is bounded before it is read, nothing in it is believed about
//! where one can walk, and a [`Refusal`] never repeats the text of the file.
#![forbid(unsafe_code)]

mod building;
mod draw;
mod file;
mod land;
mod refusal;
mod shelf;
mod studio;
mod tile;
mod walls;

pub use building::{Building, Catalogue, Facing, Small, Stair, Storey, Thing};
pub use draw::Report;
pub use file::{FORMAT, MAX_CELLS, MAX_CORNERS, MAX_MAP_BYTES, MAX_NAME_CHARS, Map, VERSION};
pub use land::{Duty, Land, Site};
pub use refusal::{Reason, Refusal};
pub use shelf::Picture;
pub use tile::{
    Cell, Corners, Feature, GROUNDS, Ground, MAX_HEIGHT_STEPS, Pos, SLOPE_LIMIT_STEPS, STANDING,
    Tile, UNITS_PER_TILE,
};
pub use walls::{Barrier, MAX_SIDE, MAX_STOREYS, Plan, Walls};
