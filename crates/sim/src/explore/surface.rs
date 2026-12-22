//! Inputs from a future world map. No world-map state is needed to start a region.
use super::area::{
    Area, AreaError, Cell, Ground, MAX_AREA_SIDE, MILLIMETRES_PER_TILE, Tile, UNITS_PER_TILE,
};
use super::dungeon::FloorLaws;
use super::motion::BODY_RADIUS_UNITS;
use super::time::TICKS_PER_SECOND;
use super::world::World;
use goccha_definitions::resident::Resident;
use goccha_definitions::{Fault, Refusal};
use std::collections::BTreeSet;
mod plan;
mod site;
pub use site::{BuildingRole, Chain, EntranceKind, Livelihood, Settlement, SiteRole};

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct SurfaceTuning {
    pub radius_m: i32,
    pub walk_mm_per_second: i64,
    pub sight_radius: i32,
    pub far_sight_radius: i32,
    pub destination_visible_seconds: u32,
    pub min_spacing_seconds: u32,
    pub max_spacing_seconds: u32,
    pub first_crypt_seconds: u32,
}

impl SurfaceTuning {
    // M1 #14 D.12, D.25. Per settlement, excluding the well.
    pub const TOWN_BUILDINGS: (usize, usize) = (10, 30);
    pub const HAMLETS: (usize, usize) = (2, 4);
    pub const HAMLET_HOUSES: (usize, usize) = (1, 2);

    // Provisional lot and district dimensions in one-metre cells.
    const LOT_PITCH: i32 = 3;
    const STREET_OFFSET: i32 = 2;
    const DISTRICT_RADIUS_DIVISOR: i32 = 5;
    const DISTRICT_JITTER_DIVISOR: i32 = 16;
    const BANK_RADIUS_PERCENT: i32 = 78;
    // Below this size the connected village districts no longer fit.
    pub const MIN_RADIUS_M: i32 = 16;
    // Budget a third each for crossing a district, turns and detours.
    const DETOUR_FACTOR: i32 = 3;
    const CLIFF_RISE: i32 = 3; // v1 ground_relief.gd maximum outcrop
    const HILL_COUNT: usize = 48; // provisional foothills at standard radius
    // Reserve the outer two fifths of a radius for the bank, the
    // hinterland and the approach to each corner district.
    const DISTRICT_PERCENT: i32 = 60;
    // Provisional search budget for mutually constrained lots.
    const LAYOUT_CANDIDATES: usize = 16;
    const SCATTER_TRIALS: usize = 12;
    const TREE_PERCENT: [u64; 3] = [80, 60, 30]; // cool, temperate, arid
    const OUTCROP_PERCENT: u64 = 35;
    // Provisional relief in v1 ground_relief.gd's 0.3 m steps.
    const BASE_STEPS: i32 = 6;
    const RIDGE_STEPS: i32 = 8;
    const LOOKOUT_STEPS: i32 = 5;
    // v1 seamless march/district.gd and trail costs (#7), scaled by 100.
    const ROAD_COST: i32 = 100;
    const REUSE_COST: i32 = 60;
    const CLIMB_COST: i32 = 75; // 2.5 per metre × 0.3 m
    const CROSSING_COST: i32 = 400; // provisional
    const ROUTE_SAMPLES: i32 = 6; // two orientations, twelve bends
    pub fn walking_tiles(self, seconds: u32) -> i32 {
        (self.walk_mm_per_second.saturating_mul(i64::from(seconds))
            / i64::from(MILLIMETRES_PER_TILE))
        .clamp(0, i64::from(MAX_AREA_SIDE)) as i32
    }
    /// Round up for a lower bound, down for a time budget.
    pub fn minimum_spacing(self) -> i32 {
        let mm = self
            .walk_mm_per_second
            .saturating_mul(i64::from(self.min_spacing_seconds));
        (mm.saturating_add(i64::from(MILLIMETRES_PER_TILE) - 1) / i64::from(MILLIMETRES_PER_TILE))
            .min(i64::from(MAX_AREA_SIDE)) as i32
    }

    /// Defaults for a radius-only client. Small regions have a separate
    /// spacing preset at the same walking speed. Explicit RegionInput
    /// values never pass through this constructor.
    pub fn for_radius(radius_m: i32) -> Self {
        let standard = Self::STANDARD;
        // Provisional walking-time profiles for the 16 m and 64 m
        // regions. Radii are unrelated to the camera's sight range.
        const SMALL_REGION_M: i32 = 64;
        const VILLAGE_SECONDS: u32 = 3;
        const SMALL_REGION_SECONDS: u32 = 15;
        let min_spacing_seconds = if radius_m < SMALL_REGION_M {
            VILLAGE_SECONDS
        } else if radius_m < 2 * SMALL_REGION_M {
            SMALL_REGION_SECONDS
        } else {
            standard.min_spacing_seconds
        };
        Self {
            radius_m,
            min_spacing_seconds,
            ..standard
        }
    }

    pub const STANDARD: Self = Self {
        // M1 target (#14, B.7), one metre per tile.
        radius_m: 768,
        // v1 97d5acbc, rtwp_sim.gd PLAYER_STEP_MM × game_clock.gd TICKS_PER_SECOND.
        walk_mm_per_second: 2400,
        // v1 97d5acbc, field_of_view.gd RADIUS.
        sight_radius: 8,
        // Provisional, retained from the v2 frontier scene.
        far_sight_radius: 64,
        // Initial walking-time targets (#14, 31), not v1's distance thresholds.
        destination_visible_seconds: 30,
        min_spacing_seconds: 30,
        max_spacing_seconds: 120,
        // M1 starting guarantee (#14, 29).
        first_crypt_seconds: 60,
    };

    // Provisional bounds for the dense surface and per-eye ray table.
    pub const MAX_RADIUS_M: i32 = Self::STANDARD.radius_m;
    pub const MAX_DETAIL_RADIUS: i32 = 64;

    // A diagonal neighbour is sqrt(2) tiles away. A diagonal hidden by
    // two opaque side tiles cannot be entered without hitting a side first.
    pub const MIN_DETAIL_RADIUS: i32 = 2;

    // Keep every swept disc inside the eye's 3x3 neighbourhood. Per axis,
    // even from the tile boundary, one tick plus the body radius fits one
    // tile. The integral step bound survives rounding down both endpoints.
    // A longer step can reach (2, 1), even behind an opaque neighbour.
    pub const MAX_WALK_MM_PER_SECOND: i64 = (UNITS_PER_TILE - BODY_RADIUS_UNITS) as i64
        * MILLIMETRES_PER_TILE as i64
        * TICKS_PER_SECOND as i64
        / UNITS_PER_TILE as i64;

    fn validate(self) -> Result<(), RegionError> {
        if self.radius_m < Self::MIN_RADIUS_M {
            return Err(RegionError::Radius);
        }
        self.validate_motion()?;
        // The central road needs room for a gate, a cemetery and an
        // entrance beyond detail sight before it meets the river belt.
        // Keep room for the return leg around an obstacle in the upper
        // walking budget. Upper time limits may exceed the map diameter.
        if self.sight_radius + 3 > self.radius_m * Self::BANK_RADIUS_PERCENT / 100
            || self.walking_tiles(self.first_crypt_seconds) <= self.sight_radius
            || self.walking_tiles(self.destination_visible_seconds) <= self.sight_radius
            || self.minimum_spacing() > self.radius_m * Self::DISTRICT_PERCENT / 100
            || self.walking_tiles(self.max_spacing_seconds) < 2 * self.minimum_spacing()
        {
            return Err(RegionError::Tuning);
        }
        Ok(())
    }

    pub(super) fn validate_motion(self) -> Result<(), RegionError> {
        if !(1..=Self::MAX_RADIUS_M.min(MAX_AREA_SIDE / 2)).contains(&self.radius_m) {
            return Err(RegionError::Radius);
        }
        if !(1..=Self::MAX_WALK_MM_PER_SECOND).contains(&self.walk_mm_per_second)
            || !(Self::MIN_DETAIL_RADIUS..=Self::MAX_DETAIL_RADIUS).contains(&self.sight_radius)
            || !(self.sight_radius + 1..=MAX_AREA_SIDE).contains(&self.far_sight_radius)
            || self.destination_visible_seconds == 0
            || self.first_crypt_seconds == 0
            || self.min_spacing_seconds == 0
            || self.min_spacing_seconds > self.max_spacing_seconds
        {
            return Err(RegionError::Tuning);
        }
        Ok(())
    }
}

impl Default for SurfaceTuning {
    fn default() -> Self {
        Self::STANDARD
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Climate {
    Cool,
    #[default]
    Temperate,
    Arid,
}

/// Zero-based tile offset from the west end of horizontal edges or north end of vertical edges.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Crossing {
    North(i32),
    East(i32),
    South(i32),
    West(i32),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Resource {
    Ore,
    Timber,
    Farmland,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct RegionInput {
    pub tuning: SurfaceTuning,
    pub climate: Climate,
    /// Signed elevation change across the region in height steps (east, south).
    pub elevation_slope: (i8, i8),
    pub rivers: Vec<Crossing>,
    pub roads: Vec<Crossing>,
    pub resources: BTreeSet<Resource>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RegionError {
    Radius,
    Tuning,
    CrossingOutside,
    /// No candidate could satisfy all placement and access rules.
    Layout,
    Area(AreaError),
}

impl RegionInput {
    pub(crate) fn surface(&self, seed: u64) -> Result<Area, RegionError> {
        self.tuning.validate()?;
        let side = self.tuning.radius_m * 2;
        for crossing in self.rivers.iter().chain(&self.roads) {
            let &offset = match crossing {
                Crossing::North(i) | Crossing::East(i) | Crossing::South(i) | Crossing::West(i) => {
                    i
                }
            };
            if !(0..side).contains(&offset) {
                return Err(RegionError::CrossingOutside);
            }
        }

        plan::generate(self, seed)
    }
}

/// Lands looked at for one journey. More than a third of them have every kind of dungeon.
pub(super) const LANDS: u64 = 64;

/// Whether `area` has an entrance of every kind.
fn complete(area: &Area) -> bool {
    use EntranceKind::*;
    let has = |kind| {
        let mut places = area.places().iter();
        places.any(|place| area.role(place.id) == Some(SiteRole::Entrance(kind)))
    };
    [Crypt, Watchtower, AbandonedMine, Ruins]
        .into_iter()
        .all(has)
}

/// The first land with a dungeon of every kind, of the `lands` from the one of `seed` on, and
/// the seed that gives it. Refused if none of them has.
pub(super) fn complete_land(
    seed: u64,
    tuning: SurfaceTuning,
    lands: u64,
) -> Result<(u64, Area), Refusal> {
    let refused = |field: &str, reason| Fault::new(field, reason).in_file("region");
    for seed in (0..lands).map(|n| seed.wrapping_add(n)) {
        let region = RegionInput::from_seed(seed, tuning);
        // Laying a land out takes most of the start of a journey.
        if !plan::asks_for_every_dungeon(&region) {
            continue;
        }
        match region.surface(seed) {
            Ok(area) if complete(&area) => return Ok((seed, area)),
            Ok(_) | Err(RegionError::Layout) => {}
            Err(e) => return Err(refused(".", format!("{e:?}"))),
        }
    }
    let reason = format!("none of the {lands} lands from {seed} on has every kind of dungeon");
    Err(refused("seed", reason))
}

impl World {
    /// The land alone, with `shopkeeper` in its town if there is one.
    pub fn seeded(
        seed: u64,
        region: &RegionInput,
        shopkeeper: Option<&Resident>,
    ) -> Result<Self, RegionError> {
        Ok(Self::with_floors(
            region.surface(seed)?,
            seed,
            region.tuning,
            &FloorLaws::built_in(),
            shopkeeper,
        ))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Every land passed over is laid out here, so that none is skipped which has them all.
    #[test]
    fn a_complete_land_is_the_first_from_its_seed_on() {
        let tuning = SurfaceTuning::for_radius(64);
        let lay = |seed| RegionInput::from_seed(seed, tuning).surface(seed).unwrap();
        let (mut kept, mut passed) = (0, 0);
        let mut next = None;
        for seed in (0..24).rev() {
            let own = lay(seed);
            if complete(&own) {
                next = Some((seed, own));
                kept += 1;
            } else {
                passed += 1;
            }
            if let Some((first, land)) = &next {
                let found = complete_land(seed, tuning, LANDS).unwrap();
                assert_eq!((&found.0, &found.1), (first, land), "from {seed}");
            }
        }
        assert!(kept > 4 && passed > 4, "{kept} kept, {passed} passed over");
    }

    #[test]
    fn the_search_for_a_complete_land_ends() {
        let tuning = SurfaceTuning::for_radius(64);
        let refusal = |tuning, lands| complete_land(8, tuning, lands).unwrap_err().to_string();
        assert_eq!(
            refusal(tuning, 3),
            "region: seed: none of the 3 lands from 8 on has every kind of dungeon"
        );
        // Not a land without dungeons, but no land at all.
        let small = SurfaceTuning::for_radius(SurfaceTuning::MIN_RADIUS_M - 1);
        assert_eq!(refusal(small, LANDS), "region: .: Radius");
    }

    #[test]
    fn surface_dimensions_follow_the_requested_radius() {
        let seed = u64::MAX;
        let mut region = RegionInput::default();
        let mut cases = 0;
        for radius in [
            SurfaceTuning::MIN_RADIUS_M,
            SurfaceTuning::STANDARD.radius_m,
        ] {
            println!("seed={seed} radius={radius}");
            region.tuning = SurfaceTuning::for_radius(radius);
            let area = region.surface(seed).unwrap();
            assert_eq!((area.width(), area.height()), (2 * radius, 2 * radius));
            cases += 1;
        }
        assert!(cases > 0);
        println!("surface dimensions: {cases} cases");
    }
}

#[cfg(test)]
mod relations;
