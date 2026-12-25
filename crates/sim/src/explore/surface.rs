//! Inputs from a future world map. No world-map state is needed to start a region.
use super::area::{
    Area, AreaError, Cell, Ground, MAX_AREA_SIDE, MILLIMETRES_PER_TILE, Tile, UNITS_PER_TILE,
};
use super::dungeon::FloorLaws;
use super::motion::{BODY_RADIUS_UNITS, turn::Turning};
use super::time::TICKS_PER_SECOND;
use super::world::World;
use goccha_definitions::content::Content;
use goccha_definitions::{Fault, Refusal};
use std::collections::BTreeSet;
pub(super) mod mouths;
mod old;
mod plan;
mod site;
pub(super) use old::OldGround;
#[cfg(test)]
pub(super) use old::tests::on_bare_grass;
pub use old::{OLD_MINUTES, OLD_SIGHT_M, OldBank, OldKind};
pub use site::{BuildingRole, Chain, EntranceKind, Leads, Livelihood, Settlement, SiteRole};

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct SurfaceTuning {
    pub radius_m: i32,
    pub walk_mm_per_second: i64,
    /// How long the traveller takes from standing to walking speed and back.
    /// Zero for at once.
    pub ramp_milliseconds: i64,
    /// How fast the traveller turns at most, and how fast that is taken up and given back. No
    /// matter where the ramp is zero.
    pub turn_degrees_per_second: u32,
    pub turn_degrees_per_second_squared: u32,
    /// Everything within it is noticed, and things of any size are.
    pub sight_radius: i32,
    /// Nothing beyond it is noticed, however large.
    pub far_sight_radius: i32,
    /// From how far off the plan of a land counts on a landmark being in view. Landmarks are seen
    /// from further; the plan keeps its own number so that every land stays as it is.
    pub planned_sight_radius: i32,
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
    /// From one house to the next along a street.
    const HOUSE_PITCH: i32 = 3;
    /// How many more houses down a hamlet's street are tried after the first.
    const HAMLET_LOTS: i32 = 3;
    /// How far a branch leaves its road before it bends.
    const ROAD_LEAD: i32 = 3;
    /// From the water to what is built beside it.
    const BANK_GAP: i32 = 3;
    /// Every such row of a field is left unploughed.
    const FIELD_ROWS: i32 = 3;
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
        // The owner's choice for v2 (#15); v1 sets out and stops at once.
        ramp_milliseconds: 400,
        // The owner's choice for v2 (#136), 14 and 140 radians; v1 turns at once.
        turn_degrees_per_second: 802,
        turn_degrees_per_second_squared: 8021,
        // v1 97d5acbc, field_of_view.gd RADIUS.
        sight_radius: 8,
        // As far as the client draws the land around the traveller (#265).
        far_sight_radius: 160,
        // Provisional, retained from the v2 frontier scene.
        planned_sight_radius: 64,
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

    // Provisional bound: coasting on for longer than this is no walk.
    const MAX_RAMP_MILLISECONDS: i64 = 2000;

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

    pub(super) fn turning(self) -> Turning {
        Turning::new(
            self.turn_degrees_per_second,
            self.turn_degrees_per_second_squared,
        )
    }

    pub(super) fn validate_motion(self) -> Result<(), RegionError> {
        if !(1..=Self::MAX_RADIUS_M.min(MAX_AREA_SIDE / 2)).contains(&self.radius_m) {
            return Err(RegionError::Radius);
        }
        if !(1..=Self::MAX_WALK_MM_PER_SECOND).contains(&self.walk_mm_per_second)
            || !(0..=Self::MAX_RAMP_MILLISECONDS).contains(&self.ramp_milliseconds)
            || !(45..=6000).contains(&self.turn_degrees_per_second)
            || !(90..=60_000).contains(&self.turn_degrees_per_second_squared)
            || !(Self::MIN_DETAIL_RADIUS..=Self::MAX_DETAIL_RADIUS).contains(&self.sight_radius)
            || !(self.sight_radius + 1..=MAX_AREA_SIDE).contains(&self.far_sight_radius)
            || !(self.sight_radius + 1..=MAX_AREA_SIDE).contains(&self.planned_sight_radius)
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

        #[cfg(test)]
        return laid::out(self, seed);
        #[cfg(not(test))]
        plan::generate(self, seed)
    }
}

/// The unit tests of this crate ask for the same few lands hundreds of times, and laying one out takes longer than what
/// most of them do on it. So a land is kept once it has been laid [`OFTEN`](laid::OFTEN) times. Each of those times is
/// compared with the first: the same seed gives the same land, whichever tests ask for it.
#[cfg(test)]
pub(super) mod laid {
    use super::*;
    use std::sync::Mutex;

    /// Most lands are asked for less often, so that all of theirs are laid out. With 12 the tests lay out some 560 lands
    /// that are compared, and what goes wrong once in 128 of them is missed by one run in 80.
    const OFTEN: usize = 12;

    struct Laid {
        seed: u64,
        input: RegionInput,
        times: usize,
        /// What the first one was.
        mark: Option<Result<u64, RegionError>>,
        /// A standard land takes about 7 MB, and about ten of them are asked for so often.
        kept: Option<Result<Area, RegionError>>,
    }
    static LANDS: Mutex<Vec<Laid>> = Mutex::new(Vec::new());

    /// Does something to what is known of a land.
    fn known<T>(input: &RegionInput, seed: u64, and: impl FnOnce(&mut Laid) -> T) -> T {
        let mut lands = LANDS.lock().unwrap();
        let at = lands
            .iter()
            .position(|land| land.seed == seed && land.input == *input);
        let at = at.unwrap_or_else(|| {
            lands.push(Laid {
                seed,
                input: input.clone(),
                times: 0,
                mark: None,
                kept: None,
            });
            lands.len() - 1
        });
        and(&mut lands[at])
    }

    pub(in crate::explore) fn out(input: &RegionInput, seed: u64) -> Result<Area, RegionError> {
        if let Some(kept) = known(input, seed, |land| land.kept.clone()) {
            return kept;
        }
        let found = plan::generate(input, seed);
        let mark = found.as_ref().map(Area::mark).map_err(|why| *why);
        let first = known(input, seed, |land| {
            land.times += 1;
            if land.times >= OFTEN {
                land.kept = Some(found.clone());
            }
            *land.mark.get_or_insert(mark)
        });
        assert_eq!(
            first, mark,
            "seed {seed} gives two different lands: {input:?}"
        );
        found
    }

    /// For what compares two lands of one seed itself: the next one is laid out, however often it was before.
    pub(in crate::explore) fn forget(input: &RegionInput, seed: u64) {
        known(input, seed, |land| land.kept = None);
    }

    #[test]
    fn another_land_of_the_same_seed_is_noticed() {
        let input = RegionInput::default();
        let land = Tile {
            ground: Ground::Grass,
            feature: None,
        };
        let one = |heights: u8| {
            Area::new(
                2,
                1,
                vec![land; 2],
                vec![heights; 6],
                vec![],
                Cell::new(0, 0),
            )
            .unwrap()
        };
        assert_eq!(one(1).mark(), one(1).mark());
        assert_ne!(one(1).mark(), one(2).mark());
        // Seeds that no other test asks for.
        let seed = u64::MAX - 77;
        known(&input, seed, |land| land.mark = Some(Ok(one(1).mark())));
        assert!(std::panic::catch_unwind(|| out(&input, seed)).is_err());
    }
}

/// Lands looked at for one journey. More than a third of them have every kind of dungeon.
pub(super) const LANDS: u64 = 64;

/// Whether `area` has an entrance of every kind, and ground for the floors of its crypt.
fn complete(area: &Area, seed: u64, laws: &FloorLaws) -> bool {
    use EntranceKind::*;
    let has = |kind| {
        let mut places = area.places().iter();
        places.any(|place| area.role(place.id) == Some(SiteRole::Entrance(kind)))
    };
    [Crypt, Watchtower, AbandonedMine, Ruins]
        .into_iter()
        .all(has)
        && area
            .places()
            .iter()
            .filter(|place| area.role(place.id) == Some(SiteRole::Entrance(Crypt)))
            .all(|place| laws.crypt_fits(area, seed, place))
}

/// The first land with a dungeon of every kind that `laws` find room for, of the `lands` from the one of `seed` on, and
/// the seed that gives it. Refused if none of them has.
pub(super) fn complete_land(
    seed: u64,
    tuning: SurfaceTuning,
    lands: u64,
    laws: &FloorLaws,
) -> Result<(u64, Area), Refusal> {
    let refused = |field: &str, reason| Fault::new(field, reason).in_file("region");
    for seed in (0..lands).map(|n| seed.wrapping_add(n)) {
        let region = RegionInput::from_seed(seed, tuning);
        // Laying a land out takes most of the start of a journey.
        if !plan::asks_for_every_dungeon(&region) {
            continue;
        }
        match region.surface(seed) {
            Ok(area) if complete(&area, seed, laws) => return Ok((seed, area)),
            Ok(_) | Err(RegionError::Layout) => {}
            Err(e) => return Err(refused(".", format!("{e:?}"))),
        }
    }
    let reason = format!("none of the {lands} lands from it on has every kind of dungeon");
    Err(refused("seed", reason))
}

impl World {
    /// The land alone, with the shopkeeper of `content` in its town and what lies about on it.
    pub fn seeded(
        seed: u64,
        region: &RegionInput,
        content: Option<&Content>,
    ) -> Result<Self, RegionError> {
        Ok(Self::with_floors(
            region.surface(seed)?,
            seed,
            region.tuning,
            &FloorLaws::built_in(),
            content,
        ))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Every land passed over is laid out here, so that none is skipped which has them all.
    #[test]
    fn a_complete_land_is_the_first_from_its_seed_on() {
        let tuning = SurfaceTuning::for_radius(128);
        let laws = FloorLaws::built_in();
        let lay = |seed| RegionInput::from_seed(seed, tuning).surface(seed).unwrap();
        let (mut kept, mut passed) = (0, 0);
        let mut next = None;
        for seed in (0..24).rev() {
            let own = lay(seed);
            if complete(&own, seed, &laws) {
                next = Some((seed, own));
                kept += 1;
            } else {
                passed += 1;
            }
            if let Some((first, land)) = &next {
                let found = complete_land(seed, tuning, LANDS, &laws).unwrap();
                assert_eq!((&found.0, &found.1), (first, land), "from {seed}");
            }
        }
        assert!(kept > 4 && passed > 4, "{kept} kept, {passed} passed over");
    }

    #[test]
    fn the_search_for_a_complete_land_ends() {
        let tuning = SurfaceTuning::for_radius(64);
        let laws = FloorLaws::built_in();
        let refusal = |tuning, lands| {
            complete_land(8, tuning, lands, &laws)
                .unwrap_err()
                .to_string()
        };
        assert_eq!(
            refusal(tuning, 3),
            "region: seed: none of the 3 lands from it on has every kind of dungeon"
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
