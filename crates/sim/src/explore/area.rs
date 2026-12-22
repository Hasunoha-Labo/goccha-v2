//! Static description of an area. Fixtures and future generators both
//! produce an [`Area`]; the rules in this module tree only read it.

pub(super) mod record;
use super::dungeon::{Basement, Basements};
use super::surface::SiteRole;
/// What a tile allows is shared with the maps drawn on the land.
pub use goccha_map::{
    Cell, Corners, Feature, Ground, MAX_HEIGHT_STEPS, Pos, SLOPE_LIMIT_STEPS, Tile, UNITS_PER_TILE,
};
use std::collections::BTreeMap;

/// Real size of a tile edge.
pub const MILLIMETRES_PER_TILE: i32 = 1000;
/// Real size of one height step.
pub const MILLIMETRES_PER_HEIGHT_STEP: i32 = 300;
/// Fixed-point units per height step for interpolated ground height.
pub const ELEVATION_UNITS_PER_STEP: i32 = 1024;

/// Stable identity of something in the world, observed or not.
#[derive(
    Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash, serde::Serialize, serde::Deserialize,
)]
pub struct EntityId(pub u32);

#[derive(
    Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash, serde::Serialize, serde::Deserialize,
)]
pub enum EntityKind {
    Landmark,
    DungeonEntrance,
    Site,
}

/// A named place with an identity. It is noticed when its cell is seen.
#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct Place {
    pub id: EntityId,
    pub kind: EntityKind,
    pub position: Pos,
}

/// Public terrain in north-to-south row order. The surface is described
/// whether or not it was seen; see [`Self::remembered`] for other floors.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Terrain {
    pub origin: Cell,
    pub size: Cell,
    /// Corner heights in steps, one more row and column than the cells.
    pub heights: Vec<u8>,
    /// One index into [`Self::GROUNDS`] per cell, or [`Self::UNKNOWN`].
    pub ground: Vec<u8>,
    /// One byte per cell, 1 for a tree and 0 otherwise.
    pub natural: Vec<u8>,
}

impl Terrain {
    pub const MAX_SIDE: i32 = 128;
    /// In [`Self::ground`], a tile the observer has never seen.
    pub const UNKNOWN: u8 = Self::GROUNDS.len() as u8;
    /// Indexed by the discriminants of [`Ground`].
    pub const GROUNDS: [Ground; 6] = [
        Ground::Grass,
        Ground::Road,
        Ground::Dirt,
        Ground::Water,
        Ground::Rock,
        Ground::Stone,
    ];

    /// Leaves out what `known` does not cover: the ground and trees of other
    /// tiles, and the height of corners none of its tiles touches. `known` is
    /// asked about tiles around the rectangle too, so a corner reads the same
    /// in every rectangle that has it.
    pub(super) fn remembered(mut self, known: impl Fn(Cell) -> bool) -> Self {
        let (w, h) = (self.size.x, self.size.y);
        let known = |x, y| known(Cell::new(self.origin.x + x, self.origin.y + y));
        for y in 0..=h {
            for x in 0..=w {
                let corner = (y * (w + 1) + x) as usize;
                if !(known(x, y) || known(x - 1, y) || known(x, y - 1) || known(x - 1, y - 1)) {
                    self.heights[corner] = 0;
                }
                if x < w && y < h && !known(x, y) {
                    let tile = (y * w + x) as usize;
                    self.ground[tile] = Self::UNKNOWN;
                    self.natural[tile] = 0;
                }
            }
        }
        self
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Area {
    width: i32,
    height: i32,
    tiles: Vec<Tile>,
    /// Corner heights, (width + 1) x (height + 1), row-major.
    heights: Vec<u8>,
    places: Vec<Place>,
    by_cell: BTreeMap<usize, Vec<usize>>,
    start: Cell,
    tall: Vec<usize>,
    roles: BTreeMap<EntityId, SiteRole>,
    pub(super) facing: (i32, i32),
    /// Floors below entrances, generated once with the world.
    basements: Basements,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AreaError {
    Empty,
    /// Wider or taller than [`MAX_AREA_SIDE`].
    TooLarge,
    TileCount,
    HeightCount,
    HeightTooLarge,
    StartNotWalkable,
    PlaceOutside,
    DuplicatePlace,
}

/// Longest side of an area in tiles (32,768 m). Positions then stay below
/// 2^25 units, far inside `i32` for every sum and product the rules form,
/// and the tile count fits an `i32` index. A 768 m-radius region is 1,536
/// tiles across.
pub const MAX_AREA_SIDE: i32 = 1 << 15;

impl Area {
    pub fn new(
        width: i32,
        height: i32,
        tiles: Vec<Tile>,
        heights: Vec<u8>,
        mut places: Vec<Place>,
        start: Cell,
    ) -> Result<Self, AreaError> {
        if width <= 0 || height <= 0 {
            return Err(AreaError::Empty);
        }
        if width > MAX_AREA_SIDE || height > MAX_AREA_SIDE {
            return Err(AreaError::TooLarge);
        }
        if tiles.len() != (width as usize) * (height as usize) {
            return Err(AreaError::TileCount);
        }
        if heights.len() != (width as usize + 1) * (height as usize + 1) {
            return Err(AreaError::HeightCount);
        }
        if heights.iter().any(|&h| h > MAX_HEIGHT_STEPS) {
            return Err(AreaError::HeightTooLarge);
        }
        places.sort_by_key(|p| p.id);
        if places.windows(2).any(|w| w[0].id == w[1].id) {
            return Err(AreaError::DuplicatePlace);
        }
        let tall = (0..tiles.len())
            .filter(|&i| tiles[i].feature.is_some_and(Feature::tall))
            .collect();
        let mut area = Self {
            width,
            height,
            tiles,
            heights,
            places,
            by_cell: BTreeMap::new(),
            start,
            tall,
            roles: BTreeMap::new(),
            facing: (0, -1),
            basements: Basements::default(),
        };
        if !area.walkable(start) {
            return Err(AreaError::StartNotWalkable);
        }
        for (id, place) in area.places.iter().enumerate() {
            let i = area
                .index(place.position.cell())
                .ok_or(AreaError::PlaceOutside)?;
            area.by_cell.entry(i).or_default().push(id);
        }
        Ok(area)
    }

    pub(super) fn with_roles(mut self, roles: BTreeMap<EntityId, SiteRole>) -> Self {
        self.roles = roles;
        self
    }

    pub(super) fn set_basements(&mut self, basements: Basements) {
        self.basements = basements;
    }

    pub(super) fn basement(&self, id: EntityId) -> Option<&Basement> {
        self.basements.get(&id)
    }

    pub fn role(&self, id: EntityId) -> Option<SiteRole> {
        self.roles.get(&id).copied()
    }

    pub fn width(&self) -> i32 {
        self.width
    }

    pub fn height(&self) -> i32 {
        self.height
    }

    pub fn start(&self) -> Cell {
        self.start
    }

    pub(super) fn terrain(&self, origin: Cell, size: Cell) -> Option<Terrain> {
        let valid = 1..=Terrain::MAX_SIDE;
        if !valid.contains(&size.x) || !valid.contains(&size.y) {
            return None;
        }
        let east = origin.x.saturating_add(size.x).min(self.width);
        let south = origin.y.saturating_add(size.y).min(self.height);
        let origin = Cell::new(origin.x.max(0), origin.y.max(0));
        if east <= origin.x || south <= origin.y {
            return None;
        }
        let size = Cell::new(east - origin.x, south - origin.y);
        let (w, h) = (size.x as usize, size.y as usize);
        let mut heights = Vec::with_capacity((w + 1) * (h + 1));
        let mut ground = Vec::with_capacity(w * h);
        let mut natural = Vec::with_capacity(w * h);
        for y in origin.y..=south {
            let start = (y * (self.width + 1) + origin.x) as usize;
            overhead!(w + 1);
            heights.extend_from_slice(&self.heights[start..=start + w]);
        }
        for y in origin.y..south {
            let start = (y * self.width + origin.x) as usize;
            for tile in &self.tiles[start..start + w] {
                work!(1);
                overhead!(2);
                ground.push(tile.ground as u8);
                natural.push(u8::from(tile.feature == Some(Feature::Tree)));
            }
        }
        Some(Terrain {
            origin,
            size,
            heights,
            ground,
            natural,
        })
    }

    /// Places ordered by id.
    pub fn places(&self) -> &[Place] {
        &self.places
    }

    pub fn contains(&self, cell: Cell) -> bool {
        (0..self.width).contains(&cell.x) && (0..self.height).contains(&cell.y)
    }

    pub fn tile(&self, cell: Cell) -> Option<Tile> {
        self.index(cell).map(|i| self.tiles[i])
    }

    pub fn corners(&self, cell: Cell) -> Option<Corners> {
        work!(1);
        self.contains(cell).then(|| {
            let row = (self.width + 1) as usize;
            let i = cell.y as usize * row + cell.x as usize;
            Corners {
                nw: self.heights[i],
                ne: self.heights[i + 1],
                sw: self.heights[i + row],
                se: self.heights[i + row + 1],
            }
        })
    }

    /// Whether a body may stand on this tile; see [`Tile::walkable`].
    pub fn walkable(&self, cell: Cell) -> bool {
        match (self.tile(cell), self.corners(cell)) {
            (Some(tile), Some(corners)) => tile.walkable(corners),
            _ => false,
        }
    }

    /// Whether the tile stops sight passing through it.
    pub fn opaque(&self, cell: Cell) -> bool {
        self.tile(cell)
            .is_some_and(|tile| tile.ground.opaque() || tile.feature.is_some_and(Feature::opaque))
    }

    /// Ground height under `position` in 1/ELEVATION_UNITS_PER_STEP steps.
    pub fn elevation(&self, position: Pos) -> Option<i32> {
        let c = self.corners(position.cell())?;
        let u = position.x.rem_euclid(UNITS_PER_TILE);
        let v = position.y.rem_euclid(UNITS_PER_TILE);
        let [nw, ne, sw, se] = [c.nw, c.ne, c.sw, c.se].map(i32::from);
        // North-east triangle when u >= v, south-west otherwise.
        let scaled = if u >= v {
            nw * UNITS_PER_TILE + (ne - nw) * u + (se - ne) * v
        } else {
            nw * UNITS_PER_TILE + (se - sw) * u + (sw - nw) * v
        };
        Some(scaled * ELEVATION_UNITS_PER_STEP / UNITS_PER_TILE)
    }

    pub(crate) fn index(&self, cell: Cell) -> Option<usize> {
        work!(1);
        self.contains(cell)
            .then(|| (cell.y * self.width + cell.x) as usize)
    }

    pub(crate) fn cell_at(&self, index: usize) -> Cell {
        let i = index as i32;
        Cell::new(i % self.width, i / self.width)
    }

    pub(crate) fn places_at(&self, i: usize) -> impl Iterator<Item = &Place> {
        self.by_cell
            .get(&i)
            .into_iter()
            .flatten()
            .map(|&id| &self.places[id])
    }

    /// Tall features are stored in row order. Restrict each slice before
    /// testing distance, even when a whole distant forest shares this row.
    pub(crate) fn tall_near(&self, eye: Cell, r: i32) -> impl Iterator<Item = usize> + '_ {
        let rows = (eye.y - r).max(0)..=(eye.y + r).min(self.height - 1);
        rows.flat_map(move |y| {
            let left = (y * self.width + (eye.x - r).max(0)) as usize;
            let right = (y * self.width + (eye.x + r).min(self.width - 1)) as usize;
            let start = self.tall.partition_point(|&i| i < left);
            let end = self.tall.partition_point(|&i| i <= right);
            self.tall[start..end].iter().copied()
        })
    }

    #[cfg(test)]
    pub(crate) fn set_tile(&mut self, cell: Cell, tile: Tile) {
        let i = self.index(cell).expect("cell inside the area");
        self.tiles[i] = tile;
    }
}
