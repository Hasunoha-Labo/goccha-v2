//! Static description of an area. Fixtures and future generators both
//! produce an [`Area`]; the rules in this module tree only read it.

mod buildings;
pub(super) use buildings::Misfit;
#[cfg(test)]
pub(super) use buildings::level_town;
pub(super) use buildings::{covered, way_in};
pub(super) mod record;
use super::dungeon::{Basements, Storey, WalkSteps};
use super::noticing;
use super::surface::{OldGround, SiteRole};
/// What a tile allows is shared with the maps drawn on the land.
pub use goccha_map::{
    Cell, Corners, Feature, Ground, MAX_HEIGHT_STEPS, Pos, SLOPE_LIMIT_STEPS, Tile, UNITS_PER_TILE,
};
use std::collections::BTreeMap;
use std::sync::Arc;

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
    /// A way off a floor below, at the cell one stands on to use it.
    Stair,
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
    pub const GROUNDS: [Ground; 8] = [
        Ground::Grass,
        Ground::Road,
        Ground::Dirt,
        Ground::Water,
        Ground::Rock,
        Ground::Stone,
        Ground::Cartway,
        Ground::Footway,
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

/// A cell with something on it that is noticed by its size.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub(super) struct Standing {
    pub index: usize,
    pub longest: i32,
    /// Seen over whatever stands between. A comparison of real heights may replace this later.
    pub tall: bool,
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
    standing: Vec<Standing>,
    roles: BTreeMap<EntityId, SiteRole>,
    /// Passages on this area that can be walked straight across without pressing a key.
    walk_steps: BTreeMap<EntityId, WalkSteps>,
    pub(super) facing: (i32, i32),
    /// Floors below entrances, generated once with the world.
    basements: Basements,
    /// What the ground keeps of those before, worked out once with the world.
    old: Arc<OldGround>,
    buildings: Arc<buildings::Buildings>,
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
    /// A number for all of it, to tell two apart without keeping them.
    #[cfg(test)]
    pub(super) fn mark(&self) -> u64 {
        use std::hash::{Hash, Hasher};
        struct Quick(u64);
        impl Hasher for Quick {
            fn write(&mut self, bytes: &[u8]) {
                for part in bytes.chunks(8) {
                    let mut eight = [0; 8];
                    eight[..part.len()].copy_from_slice(part);
                    self.write_u64(u64::from_le_bytes(eight));
                }
            }
            fn write_u64(&mut self, value: u64) {
                self.0 = (self.0.rotate_left(5) ^ value).wrapping_mul(0x517c_c1b7_2722_0a95);
            }
            fn finish(&self) -> u64 {
                self.0
            }
        }
        // Every field by name, so that a new one is not forgotten.
        let Self {
            width,
            height,
            tiles,
            heights,
            places,
            by_cell,
            start,
            standing,
            roles,
            walk_steps,
            facing,
            basements,
            old,
            buildings,
        } = self;
        let mut mark = Quick(0);
        (width, height, tiles, heights).hash(&mut mark);
        (by_cell, start, standing, facing).hash(&mut mark);
        format!("{places:?}{roles:?}{basements:?}{old:?}{buildings:?}").hash(&mut mark);
        if !walk_steps.is_empty() {
            format!("{walk_steps:?}").hash(&mut mark);
        }
        mark.finish()
    }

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
        let mut area = Self {
            width,
            height,
            tiles,
            heights,
            places,
            by_cell: BTreeMap::new(),
            start,
            standing: Vec::new(),
            roles: BTreeMap::new(),
            walk_steps: BTreeMap::new(),
            facing: (0, -1),
            basements: Basements::default(),
            old: Arc::default(),
            buildings: Arc::default(),
        };
        if !area.walkable(start) {
            return Err(AreaError::StartNotWalkable);
        }
        area.index_places()?;
        Ok(area)
    }

    fn index_places(&mut self) -> Result<(), AreaError> {
        self.by_cell.clear();
        for (nth, place) in self.places.iter().enumerate() {
            let i = self
                .index(place.position.cell())
                .ok_or(AreaError::PlaceOutside)?;
            self.by_cell.entry(i).or_default().push(nth);
        }
        self.index_standing();
        Ok(())
    }

    /// `places` in the order of their IDs, each inside.
    pub(super) fn with_places(mut self, places: Vec<Place>) -> Self {
        self.places = places;
        self.index_places().expect("places of its own cells");
        self
    }

    pub(super) fn with_roles(mut self, roles: BTreeMap<EntityId, SiteRole>) -> Self {
        self.roles = roles;
        self.index_standing();
        self
    }

    /// Puts another way to the floors below on the ground at `cell`, unless it is there.
    pub(super) fn open_way(&mut self, cell: Cell, role: SiteRole) {
        let i = self.index(cell).expect("a way comes up inside");
        if self.places_at(i).any(|p| self.role(p.id) == Some(role)) {
            return;
        }
        // By the cell alone, as every place of a generated land has its own. Only a land made by
        // hand numbers its places in another way, and may have given this one away.
        let own = EntityId(i as u32 + 1);
        let next = EntityId(self.places.last().map_or(0, |p| p.id.0) + 1);
        let taken = self.places.binary_search_by_key(&own, |p| p.id);
        let (id, nth) = match taken {
            Ok(_) => (next, self.places.len()),
            Err(nth) => (own, nth),
        };
        self.places.insert(
            nth,
            Place {
                id,
                kind: EntityKind::DungeonEntrance,
                position: cell.center(),
            },
        );
        self.index_places().expect("places of its own cells");
        self.roles.insert(id, role);
        self.tiles[i].feature = Some(Feature::Shaft);
        self.index_standing_at(i);
    }

    /// Puts an entrance of `role` on the ground at each of these free cells of a generated land,
    /// where a place goes by its cell, and turns each `rock` offset around it into solid rock.
    pub(super) fn open_entrances(&mut self, cells: Vec<Cell>, role: SiteRole, rock: &[(i32, i32)]) {
        for cell in cells {
            let i = self.index(cell).expect("a cell of the land");
            let id = EntityId(i as u32 + 1);
            self.places.push(Place {
                id,
                kind: EntityKind::DungeonEntrance,
                position: cell.center(),
            });
            self.roles.insert(id, role);
            self.walk_steps.insert(id, WalkSteps::DOWN_NORTH);
            self.tiles[i].feature = Some(Feature::CaveMouth);
            for &(dx, dy) in rock {
                let ri = self
                    .index(Cell::new(cell.x + dx, cell.y + dy))
                    .expect("an outcrop cell inside the land");
                self.tiles[ri].ground = Ground::Rock;
            }
        }
        self.places.sort_by_key(|p| p.id);
        self.index_places().expect("places of its own cells");
    }

    pub(super) fn set_basements(&mut self, basements: Basements) {
        self.basements = basements;
    }

    pub(super) fn add_basement(&mut self, id: EntityId, floors: Vec<Storey>) {
        Arc::make_mut(&mut self.basements).insert(id, floors);
    }

    /// Reads what lies in the ground off the finished land and its sites.
    pub(super) fn trace(&mut self) {
        self.old = Arc::new(OldGround::of(self));
    }

    pub(super) fn old(&self) -> &OldGround {
        &self.old
    }

    #[cfg(test)]
    pub(super) fn set_old(&mut self, old: OldGround) {
        self.old = Arc::new(old);
    }

    /// The floors below the entrance `id`, from the first one down.
    pub(super) fn basements(&self, id: EntityId) -> &[Storey] {
        self.basements.get(&id).map_or(&[], Vec::as_slice)
    }

    pub fn role(&self, id: EntityId) -> Option<SiteRole> {
        self.roles.get(&id).copied()
    }

    pub fn with_walk_steps(mut self, steps: BTreeMap<EntityId, WalkSteps>) -> Self {
        self.walk_steps = steps;
        self
    }

    pub fn walk_steps(&self, id: EntityId) -> Option<WalkSteps> {
        self.walk_steps.get(&id).copied()
    }

    /// Whether one changes floors by walking straight across `cell`.
    pub(super) fn leads_across(&self, cell: Cell) -> bool {
        !self.walk_steps.is_empty()
            && self.index(cell).is_some_and(|i| {
                self.places_at(i)
                    .any(|p| self.walk_steps.contains_key(&p.id))
            })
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
        let here = self.by_cell.get(&i).into_iter().flatten();
        // A building is at every cell it covers.
        let over = self.buildings.over(i).map(|b| b.id);
        let over = over.and_then(|id| self.places.binary_search_by_key(&id, |p| p.id).ok());
        let over = over.filter(move |nth| !here.clone().any(|other| other == nth));
        let here = self.by_cell.get(&i).into_iter().flatten().copied();
        here.chain(over).map(|nth| &self.places[nth])
    }

    /// What stands within `r` of `eye` on either axis, in row order.
    pub(super) fn standing_near(&self, eye: Cell, r: i32) -> impl Iterator<Item = &Standing> {
        // A look for each row's own ends would cost more than all that stands further along the rows.
        let row = |y: i32| (y.clamp(0, self.height) * self.width) as usize;
        let start = self.standing.partition_point(|s| s.index < row(eye.y - r));
        let end = (self.standing).partition_point(|s| s.index < row(eye.y + r + 1));
        self.standing[start..end].iter().filter(move |s| {
            let x = (s.index % self.width as usize) as i32;
            (x - eye.x).abs() <= r
        })
    }

    fn standing(&self, index: usize) -> Option<Standing> {
        let feature = self.tiles[index].feature;
        let places = self.places_at(index);
        let sites = places.filter_map(|p| noticing::site(self.role(p.id)?));
        let own = self
            .buildings
            .over(index)
            .map(|b| b.longest)
            .or_else(|| feature.and_then(noticing::feature));
        Some(Standing {
            index,
            longest: own.into_iter().chain(sites).max()?,
            tall: feature.is_some_and(Feature::tall),
        })
    }

    fn index_standing(&mut self) {
        let features = (0..self.tiles.len()).filter(|&i| self.tiles[i].feature.is_some());
        let mut cells: Vec<_> = features.chain(self.by_cell.keys().copied()).collect();
        cells.sort_unstable();
        cells.dedup();
        self.standing = cells.into_iter().filter_map(|i| self.standing(i)).collect();
    }

    /// After a change of one cell.
    fn index_standing_at(&mut self, i: usize) {
        let from = self.standing.partition_point(|s| s.index < i);
        let to = self.standing.partition_point(|s| s.index <= i);
        let now = self.standing(i);
        self.standing.splice(from..to, now);
    }

    #[cfg(test)]
    pub(crate) fn set_height(&mut self, corner: Cell, height: u8) {
        self.heights[(corner.y * (self.width + 1) + corner.x) as usize] = height;
    }

    #[cfg(test)]
    pub(crate) fn set_tile(&mut self, cell: Cell, tile: Tile) {
        let i = self.index(cell).expect("cell inside the area");
        self.tiles[i] = tile;
        self.index_standing_at(i);
    }
}
