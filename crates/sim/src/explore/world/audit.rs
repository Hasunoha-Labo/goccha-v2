//! A privileged check that a run neither loses, doubles nor swaps anything:
//! every item and body alive when the audit began is still alive, is the same
//! individual, and is in exactly one valid place, on every floor. It reads the
//! true population, so whoever plays must not get it. It answers only with a
//! kind of flaw and a tick. The game never has it: the feature `audit` is
//! goccha-lab's alone, and so is [`World::chest_contents`], which lists what
//! each chest holds.
//!
//! In play nothing comes into being but the sack of a fallen traveller, which only holds what
//! was there before and is gone with the last of it; enemies and what they wear are made with
//! the world. Four operations use something up, each a member of one row:
//! * [`BagAction::Use`](crate::explore::BagAction::Use): the row it names.
//! * [`BagAction::IdentifyScroll`](crate::explore::BagAction::IdentifyScroll):
//!   a scroll, not the row it names.
//! * [`BagAction::Repair`](crate::explore::BagAction::Repair): a repair kit, not the row it names.
//! * [`LootVerb::TakeUse`](crate::explore::LootVerb::TakeUse): a piece that the
//!   same order takes off a body.
//!
//! [`Lifecycle::Consume`] covers what is in the bag before the operation, so
//! the first three. The last needs a permit of its own once a scenario loots.
use super::*;
use crate::explore::ObservedId;
use crate::explore::ecs::audit::{Census, Flaw};
use crate::explore::identity::PersistentId;

#[cfg(test)]
mod tests;

/// The first thing found wrong, and when.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Breach {
    pub tick: u64,
    pub flaw: Flaw,
}

impl std::fmt::Display for Breach {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "tick {}: {}", self.tick, self.flaw)
    }
}

/// A change to who or what exists that a scenario allows to one operation.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Lifecycle {
    /// One piece of this row of the traveller's bag is used up.
    Consume(ObservedId),
}

/// Leave for one operation: the pieces that the acting traveller had in the row
/// beforehand. One of them may go, once, and only if the game accepts.
pub struct Permit {
    eligible: Vec<PersistentId>,
    tick: u64,
}

/// Everything alive when it began, less what was permitted to go.
#[derive(Clone)]
pub struct Audit {
    census: Census,
    tick: u64,
}

impl World {
    /// What each chest of the world holds, open or not.
    pub fn chest_contents(&self) -> Vec<Vec<goccha_items::Item>> {
        self.individuals.chest_contents()
    }

    /// Begins an audit. What is there now is the baseline, and must be sound.
    pub fn audit(&self) -> Result<Audit, Breach> {
        let mut audit = Audit {
            census: self.individuals.census(),
            tick: self.tick,
        };
        audit.check(self)?;
        Ok(audit)
    }

    /// Ask just before the operation. None if the traveller has no such row.
    pub fn permit(&self, change: Lifecycle) -> Option<Permit> {
        let Lifecycle::Consume(row) = change;
        Some(Permit {
            eligible: self.individuals.row_members(self.control.0, row)?,
            tick: self.tick,
        })
    }
}

impl Audit {
    /// Call after every order and after every tick: nothing is gone or new. The
    /// world may have been saved and loaded in between, as individuals keep
    /// their identity.
    pub fn check(&mut self, now: &World) -> Result<(), Breach> {
        self.on_time(now)?;
        let found = now.individuals.audit(&now.area, &self.census);
        found.map_err(|flaw| self.breach(flaw))
    }

    /// Call instead right after a permitted operation, with what the game
    /// answered. If it accepted, exactly one eligible piece is gone. If it
    /// refused, nothing is, and the permit is void.
    pub fn check_permitted(
        &mut self,
        now: &World,
        permit: Permit,
        accepted: bool,
    ) -> Result<(), Breach> {
        if !accepted {
            return self.check(now);
        }
        self.on_time(now)?;
        if permit.tick != now.tick {
            return Err(self.breach(Flaw::Unchecked));
        }
        let mut eligible = permit.eligible.into_iter();
        let found = match eligible.find(|&id| !now.individuals.alive(id)) {
            Some(gone) => {
                let sound = |census: &Census| now.individuals.audit(&now.area, census);
                self.census.forget(gone, sound)
            }
            None => Err(Flaw::Unspent),
        };
        found.map_err(|flaw| self.breach(flaw))
    }

    fn on_time(&mut self, now: &World) -> Result<(), Breach> {
        let next = (self.tick..=self.tick + 1).contains(&now.tick);
        self.tick = now.tick;
        next.then_some(()).ok_or(self.breach(Flaw::Unchecked))
    }

    fn breach(&self, flaw: Flaw) -> Breach {
        let tick = self.tick;
        Breach { tick, flaw }
    }
}
