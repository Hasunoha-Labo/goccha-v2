//! Owned values between completed commands or advances. The generated Area
//! already contains the result of all RegionInput choices (including sites,
//! heights and facing). Keep it with the tuning and rows even for custom
//! areas. Regeneration from just the seed would silently change unseen land.
use super::*;
use crate::explore::{
    MAX_TICKS_PER_ADVANCE, dungeon, dungeon::FloorLaws, ecs::reconstruction::Population,
    spatial::Plane, time::ClockState, time::START_MINUTES,
};

#[derive(serde::Serialize, serde::Deserialize)]
pub(crate) struct WorldState {
    seed: u64,
    #[serde(with = "crate::explore::area::record")]
    area: Area,
    tuning: SurfaceTuning,
    tick: u64,
    start_minute: Option<u16>,
    clock: ClockState,
    // Floors are regenerated, never stored. Positions and memories below
    // ground are only meaningful on the exact layout they were saved on.
    pub(super) floors: Vec<(Plane, u32)>,
    pub(in crate::explore) population: Population,
}

fn floors(surface: &Area) -> Vec<(Plane, u32)> {
    struct Land<'a>(&'a Area);
    impl serde::Serialize for Land<'_> {
        fn serialize<S: serde::Serializer>(&self, s: S) -> Result<S::Ok, S::Error> {
            crate::explore::area::record::serialize(self.0, s)
        }
    }
    dungeon::floors(surface)
        .map(|(plane, land)| {
            let bytes = postcard::to_allocvec(&Land(land)).expect("in-memory land");
            (plane, crc32fast::hash(&bytes))
        })
        .collect()
}

impl World {
    pub(crate) fn save_state(&self) -> WorldState {
        WorldState {
            seed: self.seed,
            area: self.area.clone(),
            tuning: self.tuning,
            tick: self.tick,
            start_minute: self.start_minute,
            clock: self.clock.state(),
            floors: floors(&self.area),
            population: self.individuals.save_rows(self.control),
        }
    }
}

impl WorldState {
    /// Dig the floors this surface had when it was saved, once, and compare
    /// them with the record. Without laws only a world without entrances has
    /// the same floors, namely none.
    pub(super) fn same_floors(&mut self, laws: Option<&FloorLaws>) -> bool {
        if let Some(laws) = laws {
            dungeon::excavate(&mut self.area, self.seed, laws);
        } else if dungeon::entered(&self.area) {
            return false;
        }
        self.floors == floors(&self.area)
    }

    /// Build a replacement in isolation. Never populate a new game's defaults
    /// or run a tick to recover visibility.
    pub(crate) fn rebuild(self) -> Option<World> {
        self.tuning.validate_motion().ok()?;
        self.tick.checked_add(MAX_TICKS_PER_ADVANCE)?;
        if self
            .start_minute
            .is_some_and(|m| !START_MINUTES.contains(&m))
        {
            return None;
        }
        let clock = Clock::restore(self.clock)?;
        let (individuals, control) = self.population.rebuild(&self.area, self.tick)?;
        if clock.paused
            && individuals.read_character(control.0, |_, m, _| m.velocity != Velocity::default())
        {
            return None;
        }
        Some(World {
            seed: self.seed,
            area: self.area,
            tuning: self.tuning,
            tick: self.tick,
            start_minute: self.start_minute,
            clock,
            individuals,
            control,
            #[cfg(test)]
            plans: 0,
        })
    }
}

impl Motion {
    pub(in crate::explore) fn valid_for(&self, area: &Area) -> bool {
        let fraction = 0..WALK_DENOMINATOR;
        let tile = i64::from(UNITS_PER_TILE) * WALK_DENOMINATOR;
        fraction.contains(&self.fraction.0)
            && fraction.contains(&self.fraction.1)
            && self.velocity.x.unsigned_abs() < tile as u64
            && self.velocity.y.unsigned_abs() < tile as u64
            && self
                .travel
                .as_ref()
                .is_none_or(|t| self.intent == MoveIntent::STOP && t.route.valid_for(area))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::explore::{TICK_MICROS, fixture};

    #[test]
    fn malformed_inputs_never_replace_the_live_world() {
        let mut w = World::new(fixture::frontier(), 7);
        w.apply(Command::MoveTo(Cell::new(8, 5).center())).unwrap();
        w.advance(TICK_MICROS);
        let before = w.clone();
        let reject = |change: fn(&mut WorldState)| {
            let mut state = w.save_state();
            change(&mut state);
            assert!(state.rebuild().is_none());
        };
        reject(|s| s.tick = u64::MAX);
        reject(|s| s.start_minute = Some(24 * 60));
        reject(|s| s.tuning.walk_mm_per_second = 0);
        reject(|s| s.clock.sim_rest = TICK_MICROS);
        reject(|s| s.clock.paused = true);
        reject(|s| s.population.rows.clear());

        let bad_motion = |change: fn(&mut Motion)| {
            let mut candidate = w.clone();
            change(candidate.individuals.character_mut(candidate.control.0).1);
            assert!(candidate.save_state().rebuild().is_none());
        };
        bad_motion(|m| m.fraction.0 = -1);
        bad_motion(|m| m.fraction.1 = WALK_DENOMINATOR);
        bad_motion(|m| m.velocity.x = i64::MIN);
        bad_motion(|m| m.intent = MoveIntent::new(1, 0));
        bad_motion(|m| m.travel.as_mut().unwrap().route.next = usize::MAX);
        bad_motion(|m| m.travel.as_mut().unwrap().route.points.clear());
        bad_motion(|m| m.travel.as_mut().unwrap().route.cells[0].x = i32::MAX);
        assert_eq!(w, before);
        assert!(w.save_state().rebuild().is_some());
    }
}
