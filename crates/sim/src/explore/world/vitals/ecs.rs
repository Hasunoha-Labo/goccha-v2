//! Storage access for the metabolism component. Rules stay in goccha-vitals.
use super::*;
use crate::explore::world::vitals::Metabolism;
use goccha_vitals::{Laws, Vitals};

impl Individuals {
    pub(in crate::explore) fn make_metabolism(&mut self, id: PersistentId, body: Metabolism) {
        self.storage.insert_one(self.by_id[&id], body).unwrap();
    }

    pub(in crate::explore) fn has_metabolism(&self, id: PersistentId) -> bool {
        self.storage.satisfies::<&Metabolism>(self.by_id[&id])
    }

    pub(in crate::explore) fn metabolism(&self, id: PersistentId) -> Option<Metabolism> {
        self.storage
            .get::<&Metabolism>(*self.by_id.get(&id)?)
            .ok()
            .map(|m| (*m).clone())
    }

    pub(in crate::explore) fn hunger_tier(&self, id: PersistentId) -> Option<goccha_vitals::Tier> {
        let m = self.storage.get::<&Metabolism>(self.by_id[&id]).ok()?;
        Some(m.laws().tier(&m.state))
    }

    /// Every body, in ID order.
    pub(in crate::explore) fn metabolisers(&self) -> Vec<PersistentId> {
        let mut ids: Vec<_> = self
            .storage
            .query::<(&PersistentId, &Metabolism)>()
            .iter()
            .map(|(&id, _)| id)
            .collect();
        ids.sort_unstable();
        ids
    }

    pub(in crate::explore) fn with_metabolism<R>(
        &mut self,
        id: PersistentId,
        f: impl FnOnce(&Laws, &mut Vitals) -> R,
    ) -> R {
        let m = self
            .storage
            .query_one_mut::<&mut Metabolism>(self.by_id[&id])
            .expect("a body");
        let laws = std::sync::Arc::clone(m.laws());
        f(&laws, &mut m.state)
    }

    /// Eats: satiety and SP by the laws, HP through combat's `heal`. True
    /// if anything improved; nothing changes otherwise.
    pub(in crate::explore) fn eat(
        &mut self,
        id: PersistentId,
        satiety: u16,
        hp: u16,
        sp: u16,
    ) -> bool {
        let fed = self
            .metabolism(id)
            .and_then(|m| m.laws().fed(&m.state, satiety, sp));
        let healed = self.heal(id, u32::from(hp));
        let fed = fed
            .map(|state| self.with_metabolism(id, |_, v| *v = state))
            .is_some();
        fed || healed
    }

    /// The weight `id` carries and its capacity, as its bag shows them.
    pub(in crate::explore) fn burden(&self, id: PersistentId) -> (u32, u32) {
        self.read_observer(id, |_, bag| {
            bag.map_or((0, 0), |b| (b.weight_g, b.max_weight_g))
        })
    }
}
