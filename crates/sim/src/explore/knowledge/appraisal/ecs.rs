//! Appraisal access to real individuals. Terrain memory can change floors independently.
use super::{CarriedBy, Individuals, Knowledge, PersistentId};
use crate::explore::appraisal::AppraisalRefusal::Unavailable;
use crate::explore::appraisal::{
    AppraisalRefusal, AppraisalRules, AppraisalView, Appraiser, KnowledgeSource,
};
use crate::explore::{ObservedId, step::Seen};
use goccha_items::Item;
use std::sync::Arc;

impl Individuals {
    pub(in crate::explore) fn init_appraisal(
        &mut self,
        rules: AppraisalRules,
    ) -> Result<(), AppraisalRefusal> {
        self.changes.alter();
        let rules = Arc::new(rules);
        for &handle in self.by_id.values() {
            if !self.storage.satisfies::<&Knowledge>(handle) {
                continue;
            }
            if self.storage.satisfies::<&Appraiser>(handle) {
                if !self
                    .storage
                    .get::<&Appraiser>(handle)
                    .unwrap()
                    .matches(&rules)
                {
                    return Err(AppraisalRefusal::RulesChanged);
                }
            } else {
                self.storage
                    .insert_one(handle, Appraiser::new(Arc::clone(&rules)))
                    .unwrap();
            }
        }
        Ok(())
    }

    pub(in crate::explore) fn held_target(
        &self,
        observer: PersistentId,
        id: ObservedId,
    ) -> Result<PersistentId, AppraisalRefusal> {
        self.read_observer(observer, |seen, _| {
            let known = seen.and_then(|s| s.records.get(&id)).ok_or(Unavailable)?;
            match known.state {
                Seen::Carried => Ok(known.target),
                _ => Err(Unavailable),
            }
        })
    }

    fn held_gear(
        &self,
        observer: PersistentId,
        target: PersistentId,
    ) -> Result<Item, AppraisalRefusal> {
        let handle = *self.by_id.get(&target).ok_or(Unavailable)?;
        if self
            .storage
            .get::<&CarriedBy>(handle)
            .map_err(|_| Unavailable)?
            .0
            != observer
        {
            return Err(Unavailable);
        }
        self.item(target)
            .filter(|i| i.source().is_some())
            .ok_or(Unavailable)
    }

    pub(in crate::explore) fn appraiser_mut(
        &mut self,
        observer: PersistentId,
    ) -> Result<&mut Appraiser, AppraisalRefusal> {
        // Whether somebody knows a piece shows in what they call it.
        self.changes.alter();
        self.storage
            .query_one_mut::<&mut Appraiser>(*self.by_id.get(&observer).ok_or(Unavailable)?)
            .map_err(|_| Unavailable)
    }

    pub(in crate::explore) fn read_appraiser<T>(
        &self,
        observer: PersistentId,
        read: impl FnOnce(&Appraiser) -> T,
    ) -> Option<T> {
        let actor = self
            .storage
            .get::<&Appraiser>(*self.by_id.get(&observer)?)
            .ok()?;
        Some(read(&actor))
    }

    pub(in crate::explore) fn appraisal(
        &self,
        observer: PersistentId,
        target: PersistentId,
        tick: u64,
    ) -> Result<AppraisalView, AppraisalRefusal> {
        let item = self.held_gear(observer, target)?;
        let material = &item.source().unwrap().material;
        self.read_appraiser(observer, |a| {
            if item.labelled() {
                // Issued gear carries its label. Every reader knows it, with no record.
                return AppraisalView {
                    identified: true,
                    source: None,
                    retry_tick: None,
                    material: Some(material.clone()),
                };
            }
            a.view(target, material, tick)
        })
        .ok_or(Unavailable)
    }

    pub(in crate::explore) fn identify(
        &mut self,
        observer: PersistentId,
        id: ObservedId,
        seed: u64,
        tick: u64,
    ) -> Result<AppraisalView, AppraisalRefusal> {
        let target = self.held_target(observer, id)?;
        self.appraisal(observer, target, tick)?.can_identify()?;
        let broken = self.held_gear(observer, target)?.broken();
        let able = self.able(observer).ok_or(Unavailable)?;
        self.appraiser_mut(observer)?
            .attempt(able, target, broken, seed, tick, id.0.get())?;
        self.count_cells(observer);
        self.appraisal(observer, target, tick)
    }

    // The bag calls this only after every other check of an action has
    // passed, and before it consumes anything. A refused action never reveals.
    pub(in crate::explore) fn reveal(
        &mut self,
        observer: PersistentId,
        target: PersistentId,
        source: KnowledgeSource,
    ) -> Result<(), AppraisalRefusal> {
        if source == KnowledgeSource::Skill {
            return Err(Unavailable);
        }
        if self.held_gear(observer, target)?.labelled() {
            return Err(AppraisalRefusal::AlreadyKnown);
        }
        self.appraiser_mut(observer)?.reveal(target, source)
    }

    #[cfg_attr(not(test), expect(dead_code, reason = "equipment integration #76"))]
    pub(in crate::explore) fn appraisal_focus(
        &mut self,
        observer: PersistentId,
        target: PersistentId,
        active: bool,
    ) -> Result<(), AppraisalRefusal> {
        if active {
            self.held_gear(observer, target)?;
        }
        self.appraiser_mut(observer)?.set_focus(target, active);
        Ok(())
    }
}

// Exercise two holders before the inventory domain supplies drop.
#[cfg(test)]
impl Individuals {
    pub(in crate::explore) fn drop_for_appraisal_test(
        &mut self,
        owner: PersistentId,
        target: PersistentId,
    ) {
        self.changes.alter();
        let at = self.read_character(owner, |p, _, _| p);
        let plane = super::Plane::default();
        let handle = self.by_id[&target];
        assert_eq!(
            self.storage.remove_one::<CarriedBy>(handle).unwrap().0,
            owner
        );
        self.storage
            .remove_one::<super::Bag>(self.by_id[&owner])
            .unwrap();
        self.storage.insert(handle, (at, plane)).unwrap();
        let longest = self.item(target).unwrap().longest();
        self.spatial.insert(target, plane, at, longest);
    }
}
