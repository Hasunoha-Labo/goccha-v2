//! Storage access for the abilities of a person.
use super::{Individuals, PersistentId};
use crate::explore::ability::{Abilities, Able};
use goccha_definitions::ability::Effects;

impl Individuals {
    pub(in crate::explore) fn give_abilities(&mut self, id: PersistentId, own: Abilities) {
        self.storage.insert_one(self.by_id[&id], own).unwrap();
    }

    /// How able somebody is now.
    pub(in crate::explore) fn able(&self, id: PersistentId) -> Option<Able> {
        Some(self.abilities(id)?.born)
    }

    pub(in crate::explore) fn effects(&self, id: PersistentId) -> Option<Effects> {
        Some(self.abilities(id)?.effects)
    }

    fn abilities(&self, id: PersistentId) -> Option<Abilities> {
        let own = self.storage.get::<&Abilities>(*self.by_id.get(&id)?);
        own.ok().map(|own| *own)
    }
}
