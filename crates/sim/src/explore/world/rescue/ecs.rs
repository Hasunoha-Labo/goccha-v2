//! Storage access for a rescue. What is lost, where and when is the caller's.
use super::*;
use crate::explore::world::rescue::Felled;

impl Individuals {
    pub(in crate::explore) fn felled(&self, id: PersistentId) -> Option<Felled> {
        let felled = self.storage.get::<&Felled>(self.by_id[&id]).ok()?;
        Some((*felled).clone())
    }

    pub(in crate::explore) fn set_felled(&mut self, id: PersistentId, felled: Felled) {
        self.storage.insert_one(self.by_id[&id], felled).unwrap();
    }

    pub(in crate::explore) fn clear_felled(&mut self, id: PersistentId) {
        self.storage.remove_one::<Felled>(self.by_id[&id]).ok();
    }

    /// Without this component an individual perceives nothing and no cue
    /// reaches it. Its memory comes back unchanged, but with nothing in sight.
    pub(in crate::explore) fn close_eyes(&mut self, id: PersistentId) -> Sightings {
        self.changes.alter();
        let mut memory = self
            .storage
            .remove_one::<Sightings>(self.by_id[&id])
            .expect("a perceiving character");
        memory.refresh(std::iter::empty());
        memory
    }

    pub(in crate::explore) fn open_eyes(&mut self, id: PersistentId, memory: Sightings) {
        self.changes.alter();
        self.storage.insert_one(self.by_id[&id], memory).unwrap();
    }
}
