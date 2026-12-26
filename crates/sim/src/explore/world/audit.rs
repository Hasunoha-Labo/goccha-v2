//! A privileged check that a run neither loses, doubles nor swaps anything:
//! every item and body alive when the audit began is still alive, is the same
//! individual, and is in exactly one valid place, on every floor. It reads the
//! true population, so whoever plays must not get it. It answers only with a
//! kind of flaw and a tick. The game never has it: the feature `audit` is
//! goccha-lab's alone, and so are [`World::chest_contents`], which lists what
//! each chest holds, [`World::surface`] and [`World::gauges`].
//!
//! In play nothing comes into being but the sack of a fallen traveller, which only holds what
//! was there before and is gone with the last of it; enemies and what they wear are made with
//! the world, or with the place they live in, once, as somebody first goes down. Four operations
//! use something up, each a member of one row:
//! * [`BagAction::Use`](crate::explore::BagAction::Use): the row it names.
//! * [`BagAction::IdentifyScroll`](crate::explore::BagAction::IdentifyScroll):
//!   a scroll, not the row it names.
//! * [`BagAction::Repair`](crate::explore::BagAction::Repair): a repair kit, not the row it names.
//! * [`LootVerb::TakeUse`](crate::explore::LootVerb::TakeUse): a piece that the
//!   same order takes off a body.
//!
//! [`Lifecycle::Consume`] covers what is in the bag before the operation, so
//! the first three, and [`Lifecycle::ConsumeFound`] the last.
use super::*;
use crate::explore::ObservedId;
use crate::explore::cart::Cart;
use crate::explore::chest::Inside;
use crate::explore::ecs::Components;
use crate::explore::ecs::audit::{Census, Flaw};
use crate::explore::identity::PersistentId;
use std::collections::{BTreeMap, BTreeSet};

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
    /// One piece of this row of a body, a chest, a sack or a cart is taken and used up, or one of
    /// its like that was in the bag already.
    ConsumeFound(ObservedId),
}

/// Leave for one operation: the pieces that the acting traveller had in the row
/// beforehand. One of them may go, once, and only if the game accepts.
pub struct Permit {
    eligible: Vec<PersistentId>,
    tick: u64,
}

/// To be compared with another of the same world.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Wear(BTreeMap<PersistentId, goccha_items::Wear>);

/// Everything alive when it began, less what was permitted to go.
#[derive(Clone)]
pub struct Audit {
    census: Census,
    /// What was made on entry by the last check.
    made: BTreeSet<Plane>,
    tick: u64,
}

impl World {
    /// What each chest of the world holds, open or not.
    pub fn chest_contents(&self) -> Vec<Vec<goccha_items::Item>> {
        self.individuals.chest_contents()
    }

    /// The land above ground as it is, for measuring what the traveller has yet to find.
    pub fn surface(&self) -> &Area {
        &self.area
    }

    /// What each piece of gear anywhere has lost, and by what. Only a blow adds to it, and only a
    /// whetstone or a kit takes from it.
    pub fn gauges(&self) -> Wear {
        Wear(self.individuals.gauges())
    }

    /// Begins an audit. What is there now is the baseline, and must be sound.
    pub fn audit(&self) -> Result<Audit, Breach> {
        let mut audit = Audit {
            census: self.individuals.census(),
            made: self.made_on_entry().collect(),
            tick: self.tick,
        };
        audit.check(self)?;
        Ok(audit)
    }

    /// Ask just before the operation. None if the traveller has no such row.
    pub fn permit(&self, change: Lifecycle) -> Option<Permit> {
        let actor = self.control.0;
        let eligible = match change {
            Lifecycle::Consume(row) => self.individuals.row_members(actor, row),
            Lifecycle::ConsumeFound(row) => self.individuals.found_members(actor, row),
        };
        Some(Permit {
            eligible: eligible?,
            tick: self.tick,
        })
    }

    /// Nobody in the game has a cart yet (#115), so a journey gets one with these goods at the
    /// traveller's feet before it is played.
    pub fn with_cart(mut self, goods: Vec<goccha_items::Item>) -> Self {
        let actor = self.control.0;
        let position = self.individuals.read_character(actor, |at, _, _| at);
        let heading = MoveIntent::new(i64::from(MOVE_FULL), 0);
        let cart = self.individuals.spawn_one(Components {
            position: Some(position),
            plane: Some(self.individuals.plane(actor)),
            cart: Some(Cart { heading }),
            ..Components::default()
        });
        for item in goods {
            self.individuals.spawn_one(Components {
                item: Some(item),
                inside: Some(Inside(cart)),
                ..Components::default()
            });
        }
        self.refresh_objects();
        self
    }
}

impl Audit {
    /// Call after every order and after every tick: nothing is gone or new. The
    /// world may have been saved and loaded in between, as individuals keep
    /// their identity.
    pub fn check(&mut self, now: &World) -> Result<(), Breach> {
        self.on_time(now)?;
        let new = now
            .made_on_entry()
            .filter(|floor| !self.made.contains(floor));
        let new: Vec<_> = new.collect();
        if !new.is_empty() {
            now.individuals.admit(&mut self.census, &new);
            self.made.extend(new);
        }
        let found = now.individuals.audit(&now.area, &self.census, now.tick);
        found.map_err(|flaw| self.breach(flaw))
    }

    /// Call instead where ticks went by unlooked at: whoever and whatever was there at the last
    /// check has to be there still. A long journey is checked so, at each order.
    pub fn check_later(&mut self, now: &World) -> Result<(), Breach> {
        self.tick = now.tick;
        self.check(now)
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
                let sound = |census: &Census| now.individuals.audit(&now.area, census, now.tick);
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
