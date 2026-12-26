//! A fallen traveller is carried to the town and wakes there later in the same
//! world (#14 decision 16, #120). Only [`World::rescue`] does this, in one step.
//!
//! What is left behind is settled by the fall: neither waiting, asking nor
//! pausing changes it. The world runs on for [`REST_TICKS`] after the fall, so
//! that the body comes to lie, and then stands still. A rescue runs whatever is
//! missing of those ticks and then the hours, so when it is asked for makes no
//! difference to the world it gives.
use super::*;
use crate::explore::{
    BuildingRole, CombatantKind, ObservedId, dungeon::mix, identity::PersistentId, residents,
    spatial::within,
};
use goccha_definitions::content::Rules;

#[cfg(test)]
mod tests;

/// About 2.1 seconds: the first tick at which the fall is seen to its end, two seconds of it after
/// the 0.095 for which the blow that fells holds the body (`client/actor/fall_body.gd` END,
/// `client/explore/combat_view.gd` HOLDS), and shorter than the shortest rescue.
const REST_TICKS: u64 = 135;
const _: () = assert!(REST_TICKS < time::TICKS_PER_GAME_MINUTE);

/// What brought the traveller down.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum FallCause {
    /// A blow by one of this kind whom the traveller saw.
    Blow(CombatantKind),
    /// A blow by someone the traveller did not see, so their kind stays hidden.
    UnseenBlow,
    Hunger,
}

/// The component of a traveller who lies fallen. It is gone when the traveller
/// wakes and never in a save, which a fallen traveller cannot make.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(in crate::explore) struct Felled(pub(super) FallCause);

/// The component of the one who carries the fallen to the town and is thanked for it with
/// money: the town's chapel, also where the traveller wakes at another door. It has a purse
/// and no body: nobody can meet it. No more than one.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(in crate::explore) struct Rescuer;

/// A door of the town, and somebody who wakes before it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Refuge {
    pub at: Pos,
    /// Looking out of the door.
    pub facing: MoveIntent,
    /// Whose door it is.
    pub building: BuildingRole,
}

/// What a fall costs, the same before the rescue and after it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Defeat {
    /// `None` only where a test takes the health away itself.
    pub cause: Option<FallCause>,
    pub underground: bool,
    /// Where the traveller fell on the surface, or the entrance above it.
    pub place: Pos,
    /// Where it will wake, or woke.
    pub refuge: Refuge,
    /// The bag entries that stay where it fell, in a sack, by the traveller's own handles.
    /// They name the same pieces in the sack and back in the bag. The finest
    /// come first, as far as the traveller knows them.
    pub left: Vec<ObservedId>,
    /// What the traveller pays for being carried to the town.
    pub paid_money: u64,
    /// Game minutes from the fall to the waking.
    pub minutes: u32,
    /// Whole game minutes from the beginning of the journey to the fall.
    pub journeyed: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RescueRefusal {
    NotFallen,
    /// This land has no chapel to be carried to.
    NoRefuge,
}

impl RescueRefusal {
    pub fn code(self) -> &'static str {
        match self {
            Self::NotFallen => "not_fallen",
            Self::NoRefuge => "no_refuge",
        }
    }
}

impl World {
    /// Told by whatever took the last health of `id`. Only the traveller's own
    /// fall has a cause to remember.
    pub(super) fn felled_by(&mut self, id: PersistentId, cause: FallCause) {
        if id == self.control.0 {
            self.individuals.set_felled(id, Felled(cause));
        }
    }

    /// Whether the traveller has fallen and come to lie. Nothing happens in the
    /// world from then on until the traveller is rescued.
    pub fn at_rest(&self) -> bool {
        self.fell_at()
            .is_some_and(|fell| self.tick >= fell + REST_TICKS)
    }

    fn fell_at(&self) -> Option<u64> {
        self.individuals.fighter(self.control.0)?.fell_at()
    }

    /// Before the door of the town's chapel, looking out of it. Where a creature
    /// would see someone there from its post, or a tile further, it is before the
    /// nearest door of the town that none watches. A post is where a creature was
    /// placed, alive or not, so the place tells nothing about it.
    fn refuge(&self) -> Option<Refuge> {
        let area = &self.area;
        let chapel = residents::doors(area)
            .filter(|&(role, ..)| role == BuildingRole::Chapel)
            .min_by_key(|&(_, cell, _)| cell)?;
        let watches: Vec<_> = self
            .individuals
            .driven()
            .into_iter()
            .filter(|&(id, _)| self.individuals.plane(id) == Plane::default())
            .filter_map(|(_, drive)| drive.watch())
            .collect();
        let safe = |cell: Cell| {
            let watched =
                |&(home, sight): &(Pos, i32)| within(home, cell.center(), sight + UNITS_PER_TILE);
            !watches.iter().any(watched)
        };
        let (building, cell, (dx, dy)) = residents::doors(area)
            .filter(|&(_, cell, _)| safe(cell))
            .min_by_key(|&(_, cell, _)| (chapel.1.distance_squared(cell), cell))
            .unwrap_or(chapel);
        Some(Refuge {
            at: cell.center(),
            facing: MoveIntent::new(i64::from(dx * MOVE_FULL), i64::from(dy * MOVE_FULL)),
            building,
        })
    }

    /// The bag entries that stay behind. The draw follows from the world's seed,
    /// the moment of the fall and the traveller's own handles alone: someone
    /// unseen elsewhere never changes it.
    fn left_behind(&self, content: &Rules, fell: u64) -> Vec<ObservedId> {
        let actor = self.control.0;
        let mut entries = self.individuals.finest(actor, content);
        let count = entries.len() * content.rescue().left_permille.get() as usize / 1000;
        let draw = mix(self.seed ^ mix(fell));
        let mut drawn = entries.clone();
        drawn.sort_by_key(|id| (mix(draw ^ u64::from(id.0.get())), *id));
        drawn.truncate(count);
        entries.retain(|id| drawn.contains(id));
        entries
    }

    /// The share of the traveller's money that the rescuer gets. Nothing where there is none, or
    /// where the traveller has too little for one coin of it.
    fn thanks(&self, content: &Rules) -> u64 {
        let held = self.individuals.rescuer().and(self.money()).unwrap_or(0);
        // `Purse::LIMIT` leaves room for this.
        held * u64::from(content.rescue().paid_permille.get()) / 1000
    }

    /// What the traveller's fall costs. Changes nothing.
    pub fn query_rescue(&self, content: &Rules) -> Result<Defeat, RescueRefusal> {
        let actor = self.control.0;
        let fell = self.fell_at().ok_or(RescueRefusal::NotFallen)?;
        let refuge = self.refuge().ok_or(RescueRefusal::NoRefuge)?;
        let entrance = self.individuals.plane(actor).exit(&self.area);
        Ok(Defeat {
            cause: self.individuals.felled(actor).map(|Felled(cause)| cause),
            underground: entrance.is_some(),
            place: entrance.map_or_else(
                || self.individuals.read_character(actor, |at, _, _| at),
                |entrance| entrance.position,
            ),
            refuge,
            left: self.left_behind(content, fell),
            paid_money: self.thanks(content),
            minutes: content.rescue().asleep_minutes.get(),
            journeyed: (fell - self.arrived) / time::TICKS_PER_GAME_MINUTE,
        })
    }

    /// Carries the fallen traveller to the town, lets the hours pass for
    /// everyone and wakes it, all at once. Works while paused and leaves the
    /// pause and the speed as they are. A refusal changes nothing.
    pub fn rescue(&mut self, content: &Rules) -> Result<Defeat, RescueRefusal> {
        self.rescue_watched(content, |_| ())
    }

    /// `watch` is shown the world after each tick of the sleep, which nobody else sees.
    pub(super) fn rescue_watched(
        &mut self,
        content: &Rules,
        mut watch: impl FnMut(&Self),
    ) -> Result<Defeat, RescueRefusal> {
        let defeat = self.query_rescue(content)?;
        let fell = self.fell_at().ok_or(RescueRefusal::NotFallen)?;
        let Refuge { at, facing, .. } = defeat.refuge;
        let actor = self.control.0;
        while !self.at_rest() {
            self.elapse(&mut Vec::new());
        }
        if !defeat.left.is_empty() {
            let sack = self.individuals.sack_beside(actor);
            for &id in &defeat.left {
                self.individuals
                    .set_down(actor, id, Some(sack), self.tick)
                    .expect("an entry of the bag");
            }
            // The traveller remembers its sack there.
            self.refresh_objects();
        }
        if let Some(rescuer) = self.individuals.rescuer().filter(|_| defeat.paid_money > 0) {
            self.individuals
                .hand_over(actor, rescuer, defeat.paid_money);
        }
        let (area, tuning) = (&self.area, self.tuning);
        self.individuals
            .change_plane(actor, Plane::default(), at, |from, knowledge| {
                // The map of the surface outlives a fall on the surface.
                if from != Plane::default() {
                    knowledge.change_plane(from, Plane::default(), area, tuning);
                }
            });

        // The sleeper sees nothing and only grows hungry. To everyone else it
        // is still down, so nobody hunts it.
        let memory = self.individuals.close_eyes(actor);
        let wake = fell + u64::from(defeat.minutes) * time::TICKS_PER_GAME_MINUTE;
        while self.tick < wake {
            self.elapse(&mut Vec::new());
            self.sleep_through(actor);
            watch(self);
        }
        self.individuals.open_eyes(actor, memory);

        self.individuals.clear_felled(actor);
        let rules = content.rescue();
        self.individuals
            .fighter_mut(actor)
            .revive(rules.waking.hp_permille.get(), wake);
        self.recover(actor, &rules.waking);
        let (_, motion, knowledge) = self.individuals.character_mut(actor);
        motion.face(facing);
        motion.crouched = false;
        knowledge.perceive(&self.area, at.cell(), wake);
        self.clock.start_tick();
        self.refresh_objects();
        Ok(defeat)
    }
}
