//! What one tile allows. The studio's page and the game judge by this and nothing else.
//! Every search for a way asks it of each tile, from another crate, hence the `#[inline]`s.

/// Fixed-point position units per tile edge.
pub const UNITS_PER_TILE: i32 = 1024;
/// Corner heights range over 0..=MAX_HEIGHT_STEPS.
pub const MAX_HEIGHT_STEPS: u8 = 20;
/// Largest difference between corners joined by a tile edge that is still
/// a walkable slope; anything steeper makes the tile a cliff.
pub const SLOPE_LIMIT_STEPS: u8 = 1;

#[derive(
    Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash, serde::Serialize, serde::Deserialize,
)]
pub struct Cell {
    pub x: i32,
    pub y: i32,
}

impl Cell {
    #[inline]
    pub const fn new(x: i32, y: i32) -> Self {
        Self { x, y }
    }

    #[inline]
    pub fn center(self) -> Pos {
        Pos {
            x: self.x * UNITS_PER_TILE + UNITS_PER_TILE / 2,
            y: self.y * UNITS_PER_TILE + UNITS_PER_TILE / 2,
        }
    }

    #[inline]
    pub fn distance_squared(self, other: Cell) -> i64 {
        let dx = i64::from(self.x - other.x);
        let dy = i64::from(self.y - other.y);
        dx * dx + dy * dy
    }
}

/// Position in fixed-point units; `UNITS_PER_TILE` units make one tile.
/// +x is east, +y is south.
#[derive(
    Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash, serde::Serialize, serde::Deserialize,
)]
pub struct Pos {
    pub x: i32,
    pub y: i32,
}

impl Pos {
    #[inline]
    pub fn cell(self) -> Cell {
        Cell {
            x: self.x.div_euclid(UNITS_PER_TILE),
            y: self.y.div_euclid(UNITS_PER_TILE),
        }
    }
}

#[derive(
    Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash, serde::Serialize, serde::Deserialize,
)]
pub enum Ground {
    Grass,
    Road,
    Dirt,
    Water,
    Rock,
    Stone,
    /// Paved for hooves and wheels.
    Cartway,
    /// Paved for feet.
    Footway,
}

impl Ground {
    #[inline]
    pub fn walkable(self) -> bool {
        !matches!(self, Ground::Water | Ground::Rock)
    }

    #[inline]
    pub fn opaque(self) -> bool {
        self == Ground::Rock
    }

    /// Whether it was laid as a road. A trodden path is none, nor is what lies beside a road.
    #[inline]
    pub fn is_road(self) -> bool {
        matches!(self, Ground::Road | Ground::Cartway)
    }
}

/// Something standing on a tile.
#[derive(
    Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash, serde::Serialize, serde::Deserialize,
)]
pub enum Feature {
    Tree,
    House,
    Fence,
    /// Stepping stones: water under them can be walked.
    Stones,
    /// Rises above everything and is seen from far away.
    Landmark,
    Entrance,
    /// Stands from the floor to the ceiling.
    Pillar,
    /// No floor: the steps of a flight, or the hole above it. One sees across.
    Opening,
    /// A hole with a ladder in it, that one climbs out of at the back of a place below.
    Shaft,
    /// A hole in the ground that nobody dug, with a small cave below.
    CaveMouth,
}

impl Feature {
    #[inline]
    pub fn blocks_walking(self) -> bool {
        matches!(
            self,
            Feature::Tree
                | Feature::House
                | Feature::Fence
                | Feature::Landmark
                | Feature::Pillar
                | Feature::Opening
        )
    }

    #[inline]
    pub fn bridges_water(self) -> bool {
        self == Feature::Stones
    }

    #[inline]
    pub fn opaque(self) -> bool {
        matches!(
            self,
            Feature::Tree | Feature::House | Feature::Landmark | Feature::Pillar
        )
    }

    #[inline]
    pub fn tall(self) -> bool {
        self == Feature::Landmark
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, serde::Serialize, serde::Deserialize)]
pub struct Tile {
    pub ground: Ground,
    pub feature: Option<Feature>,
}

impl Tile {
    /// Whether a body may stand here: walkable ground or water under a
    /// crossing, nothing blocking on it, and no cliff. Nothing opaque is
    /// walkable, so a body never touches a tile it cannot see. Takes only
    /// what a character can see of a tile, so planning on remembered land
    /// uses the same rule.
    #[inline]
    pub fn walkable(self, corners: Corners) -> bool {
        let crossing =
            self.ground == Ground::Water && self.feature.is_some_and(Feature::bridges_water);
        let blocked = self.feature.is_some_and(Feature::blocks_walking);
        (self.ground.walkable() || crossing) && !blocked && !corners.cliff()
    }
}

/// Heights in steps of a tile's four corners. The ground is two triangles
/// split along the north-west to south-east diagonal.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, serde::Serialize, serde::Deserialize)]
pub struct Corners {
    pub nw: u8,
    pub ne: u8,
    pub sw: u8,
    pub se: u8,
}

impl Corners {
    /// Whether some tile edge is steeper than a walkable slope.
    #[inline]
    pub fn cliff(self) -> bool {
        [
            (self.nw, self.ne),
            (self.sw, self.se),
            (self.nw, self.sw),
            (self.ne, self.se),
        ]
        .iter()
        .any(|&(a, b)| a.abs_diff(b) > SLOPE_LIMIT_STEPS)
    }
}

/// The grounds by name. The place in this list is what an exported land holds.
pub const GROUNDS: [(Ground, &str); 8] = [
    (Ground::Grass, "grass"),
    (Ground::Road, "road"),
    (Ground::Dirt, "dirt"),
    (Ground::Water, "water"),
    (Ground::Rock, "rock"),
    (Ground::Stone, "stone"),
    (Ground::Cartway, "cartway"),
    (Ground::Footway, "footway"),
];

/// Bare rock is part of the land and is never painted. A town's paving comes with its houses.
pub(crate) const PAINTED: [(Ground, &str); 5] =
    [GROUNDS[0], GROUNDS[1], GROUNDS[2], GROUNDS[3], GROUNDS[5]];

/// What stands on a tile, the same way.
pub const STANDING: [(Option<Feature>, &str); 7] = [
    (None, "none"),
    (Some(Feature::Tree), "tree"),
    (Some(Feature::House), "house"),
    (Some(Feature::Fence), "fence"),
    (Some(Feature::Stones), "stones"),
    (Some(Feature::Landmark), "tower"),
    (Some(Feature::Entrance), "entrance"),
];

/// The ways down belong to the game.
pub(crate) const PLACED: [(Option<Feature>, &str); 6] = [
    STANDING[0],
    STANDING[1],
    STANDING[2],
    STANDING[3],
    STANDING[4],
    STANDING[5],
];
