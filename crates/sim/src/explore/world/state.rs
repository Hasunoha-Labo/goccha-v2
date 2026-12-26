//! Owned values between completed commands or advances. The generated Area
//! already contains the result of all RegionInput choices (including sites,
//! heights and facing). Keep it with the tuning and rows even for custom
//! areas. Regeneration from just the seed would silently change unseen land.
use super::*;
use crate::explore::{
    MAX_TICKS_PER_ADVANCE,
    area::Misfit,
    dungeon,
    dungeon::{EntryLaws, FloorLaws, Guard},
    ecs::reconstruction::Population,
    house::SHIPPED,
    spatial::Plane,
    time::{self, ClockState},
};

use goccha_map::{Building, Reason};

#[derive(serde::Serialize, serde::Deserialize)]
pub(crate) struct WorldState {
    seed: u64,
    #[serde(with = "crate::explore::area::record")]
    area: Area,
    /// Each building in the form of a map, with the place it stands at.
    pub(super) buildings: Vec<(EntityId, String)>,
    tuning: SurfaceTuning,
    tick: u64,
    start_minute: i32,
    arrived: u64,
    clock: ClockState,
    // Floors are regenerated, never stored. Positions and memories below
    // ground are only meaningful on the exact layout they were saved on.
    pub(super) floors: Vec<(Plane, u32)>,
    /// What the places are drawn from that nobody has been in yet, for a journey.
    pub(super) unvisited: Option<EntryLaws>,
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
            buildings: (self.area.built())
                .map(|(id, building)| (id, building.write().to_string()))
                .collect(),
            tuning: self.tuning,
            tick: self.tick,
            start_minute: self.start_minute,
            arrived: self.arrived,
            clock: self.clock.state(),
            floors: floors(&self.area),
            unvisited: self.unvisited.as_ref().map(|own| own.laws.clone()),
            population: self.individuals.save_rows(self.control),
        }
    }
}

impl WorldState {
    /// Puts up the buildings the land had when it was saved. [`Misfit::Use`] also where one has a
    /// part this build does not know.
    pub(super) fn raise(&mut self) -> Result<(), Misfit> {
        let read = |(id, text): &(EntityId, String)| {
            let building = text.parse().map_err(|_| Misfit::Place)?;
            let building = Building::read(building, &SHIPPED.known);
            let building = building.map_err(|no| match no.reason {
                Reason::UnknownPart => Misfit::Use,
                _ => Misfit::Place,
            });
            Ok((*id, building?))
        };
        let all: Vec<_> = self.buildings.iter().map(read).collect::<Result<_, _>>()?;
        self.area.raise(all)
    }

    /// Dig the floors this surface had when it was saved, once, and compare
    /// them with the record. Without laws only a world without entrances has
    /// the same floors, namely none.
    /// Those somebody has first gone down to since are dug by what the journey keeps, with room
    /// for `guard`, and it is the journey that says which kinds wait.
    pub(super) fn same_floors(&mut self, laws: Option<FloorLaws>, guard: Option<Guard>) -> bool {
        let places = self.area.places().len();
        if let Some(mut laws) = laws {
            if let Some(kept) = &self.unvisited {
                laws = laws.with_kept(kept);
            }
            dungeon::excavate(&mut self.area, self.seed, &laws);
        } else if dungeon::entered(&self.area) {
            return false;
        }
        if let (Some(kept), Some(guard)) = (&self.unvisited, guard) {
            let entered: Vec<_> = self.floors.iter().map(|(plane, _)| plane.region).collect();
            for entrance in entered.into_iter().map(EntityId) {
                if kept.of(&self.area, entrance).is_some() {
                    kept.dig(&mut self.area, self.seed, entrance, guard);
                }
            }
        }
        // Another way to them on the ground would be missing there if the floors were others.
        self.area.places().len() == places && self.floors == floors(&self.area)
    }

    /// Build a replacement in isolation. Never populate a new game's defaults
    /// or run a tick to recover visibility. What is still to be made needs the definitions, and is
    /// for the caller.
    pub(crate) fn rebuild(mut self) -> Option<World> {
        self.tuning.validate_motion().ok()?;
        self.tick.checked_add(MAX_TICKS_PER_ADVANCE)?;
        if self.arrived > self.tick || !time::can_have_begun(self.start_minute, self.arrived) {
            return None;
        }
        self.area.trace();
        let clock = Clock::restore(self.clock)?;
        let (individuals, control) = self.population.rebuild(&self.area, self.tick)?;
        let fell = individuals.fighter(control.0).and_then(|f| f.fell_at());
        if fell.is_some_and(|fell| fell < self.arrived) {
            return None;
        }
        Some(World {
            seed: self.seed,
            area: self.area,
            tuning: self.tuning,
            tick: self.tick,
            start_minute: self.start_minute,
            arrived: self.arrived,
            clock,
            individuals,
            control,
            unvisited: None,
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
            && [self.velocity, self.pace]
                .iter()
                .all(|v| v.x.unsigned_abs() < tile as u64 && v.y.unsigned_abs() < tile as u64)
            && self.heading.valid()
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
        reject(|s| s.start_minute = 24 * 60);
        reject(|s| s.start_minute = -1);
        reject(|s| s.arrived = s.tick + 1);
        reject(|s| s.tuning.walk_mm_per_second = 0);
        reject(|s| s.tuning.ramp_milliseconds = -1);
        reject(|s| s.tuning.turn_degrees_per_second = 0);
        reject(|s| s.tuning.turn_degrees_per_second_squared = 0);
        reject(|s| s.clock.sim_rest = TICK_MICROS);
        reject(|s| s.population.rows.clear());

        let bad_motion = |change: fn(&mut Motion)| {
            let mut candidate = w.clone();
            change(candidate.individuals.character_mut(candidate.control.0).1);
            assert!(candidate.save_state().rebuild().is_none());
        };
        bad_motion(|m| m.fraction.0 = -1);
        bad_motion(|m| m.fraction.1 = WALK_DENOMINATOR);
        bad_motion(|m| m.velocity.x = i64::MIN);
        bad_motion(|m| m.pace.y = i64::MAX);
        bad_motion(|m| m.intent = MoveIntent::new(1, 0));
        bad_motion(|m| m.travel.as_mut().unwrap().route.next = usize::MAX);
        bad_motion(|m| m.travel.as_mut().unwrap().route.points.clear());
        bad_motion(|m| m.travel.as_mut().unwrap().route.cells[0].x = i32::MAX);
        assert_eq!(w, before);
        assert!(w.save_state().rebuild().is_some());
    }
}
