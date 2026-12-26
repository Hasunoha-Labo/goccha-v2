//! Storage access for the wildlife `Animal` component.
use super::*;
use crate::explore::MoveIntent;
use crate::explore::spatial::within;
use crate::explore::world::animal::Animal;
use crate::explore::world::combat::{Fighter, Phase};

impl Individuals {
    pub(in crate::explore) fn make_animal(&mut self, id: PersistentId, animal: Animal) {
        self.changes.alter();
        self.storage.insert_one(self.by_id[&id], animal).unwrap();
    }

    pub(in crate::explore) fn animal(&self, id: PersistentId) -> Option<Animal> {
        self.storage
            .get::<&Animal>(*self.by_id.get(&id)?)
            .ok()
            .map(|a| (*a).clone())
    }

    pub(in crate::explore) fn set_animal(&mut self, id: PersistentId, animal: Animal) {
        *self
            .storage
            .query_one_mut::<&mut Animal>(self.by_id[&id])
            .unwrap() = animal;
    }

    /// Every animal entity, in persistent ID order.
    #[cfg(test)]
    pub(in crate::explore) fn animals(&self) -> Vec<PersistentId> {
        let mut ids: Vec<_> = self
            .storage
            .query::<(&PersistentId, &Animal)>()
            .iter()
            .map(|(&id, _)| id)
            .collect();
        ids.sort_unstable();
        ids
    }

    /// Track motion for every fighter in-place (no `fighters()` allocation or per-id lookup),
    /// returning `(hero_windup_cue, due_targets)` in persistent ID order.
    pub(in crate::explore) fn advance_fighters_for_blows(
        &mut self,
        tick: u64,
        control: PersistentId,
    ) -> (bool, Vec<(PersistentId, PersistentId)>) {
        let mut hero_windup = false;
        let mut due = Vec::new();
        for (&id, motion, f) in self
            .storage
            .query_mut::<(&PersistentId, &Motion, &mut Fighter)>()
        {
            f.track_motion(tick, motion.velocity != Velocity::default());
            if let Some(target) = f.ready_blow(tick) {
                due.push((id, target));
            }
            if id == control && f.started_windup(tick) {
                hero_windup = true;
            }
        }
        if due.len() > 1 {
            due.sort_unstable_by_key(|&(id, _)| id);
        }
        (hero_windup, due)
    }

    /// Living fighters that have a `Drive` and are ready to consider winding up, in ID order.
    /// Wild animals carry no `Drive`, so hecs skips their archetype entirely.
    pub(in crate::explore) fn ready_windup_drivers(
        &self,
        tick: u64,
        control: PersistentId,
    ) -> Vec<(PersistentId, crate::explore::world::combat::Drive)> {
        let mut ready = Vec::new();
        for (&id, f, drive) in self
            .storage
            .query::<(
                &PersistentId,
                &Fighter,
                &crate::explore::world::combat::Drive,
            )>()
            .iter()
        {
            if id != control && f.can_wind_up(tick) {
                ready.push((id, drive.clone()));
            }
        }
        if ready.len() > 1 {
            ready.sort_unstable_by_key(|&(id, _)| id);
        }
        ready
    }

    /// Advance breath recovery and unchanged head-down feeding ticks in-place for calm
    /// resting animals, returning only living animals that need to scan, transition, move,
    /// or react this tick (sorted by ID).
    pub(in crate::explore) fn active_animals(&mut self, tick: u64) -> Vec<PersistentId> {
        use crate::explore::world::animal::{AnimalAct, THINK_PERIOD};
        let mut active = Vec::new();
        for (&id, motion, fighter, animal) in
            self.storage
                .query_mut::<(&PersistentId, &Motion, &Fighter, &mut Animal)>()
        {
            if !fighter.alive() {
                continue;
            }
            let hurt = fighter.pose(MoveIntent::STOP).phase == Phase::Hurt;
            if !animal.fleeing
                && !hurt
                && motion.velocity == Velocity::default()
                && motion.pace == Velocity::default()
            {
                let still_feeding = animal.law.diet.grazes()
                    && animal.act == AnimalAct::Feeding
                    && tick < animal.act_end_tick;
                if tick < animal.next_think_tick || still_feeding {
                    if tick >= animal.next_think_tick {
                        let steps = (tick - animal.next_think_tick) / THINK_PERIOD + 1;
                        animal.next_think_tick += steps * THINK_PERIOD;
                    }
                    if animal.breath < animal.law.max_breath {
                        animal.breath = animal.breath.saturating_add(1).min(animal.law.max_breath);
                    }
                    continue;
                }
            }
            active.push(id);
        }
        if active.len() > 1 {
            active.sort_unstable();
        }
        active
    }

    /// Visit living fighters on `plane` within `radius` of `at`, excluding `exclude`,
    /// directly over the fighter archetype with no spatial bucket scan or heap allocation.
    pub(in crate::explore) fn fighters_near(
        &self,
        plane: Plane,
        at: Pos,
        radius: i32,
        exclude: PersistentId,
        mut visit: impl FnMut(PersistentId, Pos, bool, &Fighter),
    ) {
        for (&id, &other_plane, &other_pos, motion, fighter) in self
            .storage
            .query::<(&PersistentId, &Plane, &Pos, &Motion, &Fighter)>()
            .iter()
        {
            if other_plane == plane
                && id != exclude
                && fighter.alive()
                && within(at, other_pos, radius)
            {
                visit(id, other_pos, motion.crouched, fighter);
            }
        }
    }

    /// Remove an animal and any remains it carries (for 1v1 combat test fixtures).
    #[cfg(test)]
    pub(in crate::explore) fn remove_animal(&mut self, id: PersistentId) {
        let held: Vec<_> = self
            .storage
            .query::<(&PersistentId, &CarriedBy)>()
            .iter()
            .filter(|(_, by)| by.0 == id)
            .map(|(&item, _)| item)
            .collect();
        for item in held {
            self.forget_entity(item);
        }
        self.forget_entity(id);
    }
}
