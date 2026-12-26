//! Only direct sightings reach this component. Losing sight has the same
//! effect whether a target moved, was carried off, or ceased to exist.
use crate::explore::cart::CartLook;
use crate::explore::chest::Chest;
use crate::explore::identity::PersistentId;
use crate::explore::spatial::Plane;
use crate::explore::{ObservedId, Pos, Velocity};
use std::collections::BTreeMap;
use std::ops::Bound;

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub(crate) struct Sightings {
    // Save the high-water mark independently of surviving associations.
    high: u32,
    pub records: BTreeMap<ObservedId, Known>,
    // Derived from records. Refresh touches only the previous visible list
    // and the next set of local detections, never all remembered targets.
    by_target: BTreeMap<PersistentId, ObservedId>,
    /// The things that stay, in the order they were found.
    things: BTreeMap<ObservedId, PersistentId>,
    visible: Vec<ObservedId>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct Known {
    pub target: PersistentId,
    pub state: Seen,
}

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(crate) enum Seen {
    Item(Sighting),
    /// A person, the traveller too.
    Resident(Sighting),
    /// A creature.
    Combatant(Sighting),
    Chest(Sighting, Chest),
    Carried,
    /// Seen within reach on a fallen body, in an open chest, in a sack or a cart or in a shop, not
    /// lying on the ground.
    Held(Sighting),
    Sack(Sighting),
    Cart(Sighting, CartLook),
}

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(crate) struct Sighting {
    pub name: String,
    /// Public visual key of an item, the same one its bag row shows. Empty for people.
    pub appearance: String,
    pub plane: Plane,
    pub position: Pos,
    pub velocity: Velocity,
    pub visible: bool,
    /// Whether it goes about by itself or is drawn along. Out of sight it is not where it was, so
    /// nothing of it is remembered.
    pub moves: bool,
    pub last_seen_tick: u64,
    pub in_reach: bool,
}

impl Seen {
    fn sighting(&self) -> Option<&Sighting> {
        match self {
            Seen::Item(s)
            | Seen::Resident(s)
            | Seen::Combatant(s)
            | Seen::Chest(s, _)
            | Seen::Held(s)
            | Seen::Sack(s)
            | Seen::Cart(s, _) => Some(s),
            Seen::Carried => None,
        }
    }

    fn sighting_mut(&mut self) -> Option<&mut Sighting> {
        match self {
            Seen::Item(s)
            | Seen::Resident(s)
            | Seen::Combatant(s)
            | Seen::Chest(s, _)
            | Seen::Held(s)
            | Seen::Sack(s)
            | Seen::Cart(s, _) => Some(s),
            Seen::Carried => None,
        }
    }

    /// A look from too far to tell takes back nothing that a closer one told of a thing.
    fn keep_told(&mut self, before: &Seen) {
        if let (Seen::Item(now), Seen::Item(before)) = (self, before)
            && now.name.is_empty()
        {
            now.name.clone_from(&before.name);
        }
    }
}

impl Known {
    /// Where a person or a creature is, while in view.
    fn body_in_view(&self) -> Option<Pos> {
        match &self.state {
            Seen::Resident(s) | Seen::Combatant(s) if s.visible => Some(s.position),
            _ => None,
        }
    }
}

impl Sightings {
    /// Whether it was ever seen, near or far.
    pub(in crate::explore) fn knows(&self, target: PersistentId) -> bool {
        self.by_target.contains_key(&target)
    }

    fn number(&mut self) -> ObservedId {
        self.high = self.high.checked_add(1).expect("observation IDs exhausted");
        ObservedId(self.high.try_into().unwrap())
    }

    /// Whether this thing was not known until now.
    pub(in crate::explore) fn find(&mut self, thing: PersistentId) -> bool {
        if self.knows(thing) {
            return false;
        }
        let id = self.number();
        self.by_target.insert(thing, id);
        self.things.insert(id, thing);
        true
    }

    pub(in crate::explore) fn things_after(
        &self,
        last: Option<ObservedId>,
    ) -> impl Iterator<Item = (ObservedId, PersistentId)> + '_ {
        let from = last.map_or(Bound::Unbounded, Bound::Excluded);
        let after = self.things.range((from, Bound::Unbounded));
        after.map(|(&id, &thing)| (id, thing))
    }

    /// The same as [`Sightings::refresh`] with what was detected the last time.
    pub(in crate::explore) fn look_on(&mut self, tick: u64) {
        for id in &self.visible {
            work!(1);
            let state = &mut self.records.get_mut(id).unwrap().state;
            let seen = state.sighting_mut();
            seen.expect("whatever was taken since alters")
                .last_seen_tick = tick;
        }
    }

    /// The handle of somebody in view, person or creature.
    pub(in crate::explore) fn visible_body(&self, target: PersistentId) -> Option<ObservedId> {
        let id = *self.by_target.get(&target)?;
        self.records.get(&id)?.body_in_view().map(|_| id)
    }

    /// Where this one is, while in view.
    pub(in crate::explore) fn body_in_view(&self, target: PersistentId) -> Option<Pos> {
        self.records
            .get(self.by_target.get(&target)?)?
            .body_in_view()
    }

    /// Every person and creature in view, where they were seen.
    pub(in crate::explore) fn bodies_in_view(
        &self,
    ) -> impl Iterator<Item = (PersistentId, Pos)> + '_ {
        self.visible.iter().filter_map(|id| {
            let known = &self.records[id];
            Some((known.target, known.body_in_view()?))
        })
    }

    pub(in crate::explore) fn visible_item(&self, target: PersistentId) -> Option<ObservedId> {
        let id = *self.by_target.get(&target)?;
        matches!(&self.records.get(&id)?.state, Seen::Item(s) if s.visible).then_some(id)
    }

    pub(in crate::explore) fn release(&mut self, target: PersistentId) {
        let id = self.by_target.remove(&target).unwrap();
        self.records.remove(&id);
        self.visible.retain(|&other| other != id);
    }

    /// A carried piece is now where it was put, under the same handle.
    pub(in crate::explore) fn set_down(&mut self, target: PersistentId, seen: Seen) {
        let id = self.by_target[&target];
        let known = self.records.get_mut(&id).unwrap();
        assert!(matches!(known.state, Seen::Carried));
        known.state = seen;
    }

    pub(in crate::explore) fn consume(&mut self, id: ObservedId) {
        let known = self.records.remove(&id).expect("carried");
        self.by_target.remove(&known.target);
        self.visible.retain(|&n| n != id);
    }

    /// Record a carried item without placing it in `visible`, matching [`Associations::rebuild`].
    pub(in crate::explore) fn record_carried(&mut self, target: PersistentId) {
        let id = match self.by_target.get(&target) {
            Some(&id) => id,
            None => {
                let id = self.number();
                self.by_target.insert(target, id);
                id
            }
        };
        self.records.insert(
            id,
            Known {
                target,
                state: Seen::Carried,
            },
        );
        self.visible.retain(|&other| other != id);
    }

    /// Detections arrive after all movement, first those near and then those far off, both in
    /// persistent ID order, each fallen body followed by what it still holds.
    pub fn refresh(&mut self, detections: impl Iterator<Item = Known>) {
        work!(self.visible.len());
        let mut stack_moving = [ObservedId(std::num::NonZeroU32::MIN); 32];
        let mut stack_len = 0usize;
        let mut extra_moving = Vec::new();
        for &id in &self.visible {
            if let Some(s) = self.records.get_mut(&id).unwrap().state.sighting_mut() {
                s.visible = false;
                s.in_reach = false;
                s.velocity = Velocity::default();
                if s.moves {
                    if stack_len < stack_moving.len() {
                        stack_moving[stack_len] = id;
                        stack_len += 1;
                    } else {
                        extra_moving.push(id);
                    }
                }
            }
        }
        let mut unseen_mask: u32 = if stack_len == 32 {
            u32::MAX
        } else {
            (1u32 << stack_len) - 1
        };
        self.visible.clear();
        for mut known in detections {
            work!(1);
            let id = match self.by_target.get(&known.target) {
                Some(&id) => id,
                None => {
                    let id = self.number();
                    self.by_target.insert(known.target, id);
                    id
                }
            };
            if unseen_mask != 0
                && let Some(pos) = stack_moving[..stack_len].iter().position(|&m| m == id)
            {
                unseen_mask &= !(1u32 << pos);
            }
            if let Some(told) = self.records.get_mut(&id) {
                known.state.keep_told(&told.state);
                *told = known;
            } else {
                self.records.insert(id, known);
            }
            self.visible.push(id);
        }
        while unseen_mask != 0 {
            let pos = unseen_mask.trailing_zeros() as usize;
            unseen_mask &= unseen_mask - 1;
            let id = stack_moving[pos];
            let gone = |s: &Sighting| s.moves && !s.visible;
            if self.records[&id].state.sighting().is_some_and(gone) {
                let lost = self.records.remove(&id).unwrap();
                self.by_target.remove(&lost.target);
            }
        }
        for id in extra_moving {
            let gone = |s: &Sighting| s.moves && !s.visible;
            if self.records[&id].state.sighting().is_some_and(gone) {
                let lost = self.records.remove(&id).unwrap();
                self.by_target.remove(&lost.target);
            }
        }
    }

    /// Everything in view, by what it is.
    pub(in crate::explore) fn in_view(&self) -> impl Iterator<Item = PersistentId> + '_ {
        self.visible.iter().map(|id| self.records[id].target)
    }

    pub(in crate::explore) fn has_in_view(&self, target: PersistentId) -> bool {
        self.by_target
            .get(&target)
            .is_some_and(|id| self.visible.contains(id))
    }
}

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(in crate::explore) struct Associations {
    pub(in crate::explore) high: u32,
    pub(in crate::explore) rows: Vec<(u32, u64, Seen)>,
    pub(in crate::explore) things: Vec<(u32, u64)>,
}

impl Sightings {
    pub(in crate::explore) fn associations(self) -> Associations {
        Associations {
            high: self.high,
            rows: self
                .records
                .into_iter()
                .map(|(id, k)| (id.0.get(), k.target.stored(), k.state))
                .collect(),
            things: self
                .things
                .into_iter()
                .map(|(id, thing)| (id.0.get(), thing.stored()))
                .collect(),
        }
    }

    /// The input describes a completed observation, not a new discovery
    /// phase. A detection with no association would allocate a phantom ID.
    pub(in crate::explore) fn rebuild_visible(
        &mut self,
        detections: &mut dyn Iterator<Item = Known>,
    ) -> Option<()> {
        let before = std::mem::take(&mut self.visible);
        for mut detection in detections {
            let id = *self.by_target.get(&detection.target)?;
            let old = self.records.get_mut(&id)?;
            detection.state.keep_told(&old.state);
            // Current samples must agree with their saved identity and last
            // observation. Only visibility, reach and velocity are derived.
            match (&mut old.state, detection.state) {
                (Seen::Item(saved), Seen::Item(now))
                | (Seen::Resident(saved), Seen::Resident(now))
                | (Seen::Combatant(saved), Seen::Combatant(now))
                | (Seen::Held(saved), Seen::Held(now))
                | (Seen::Sack(saved), Seen::Sack(now))
                    if saved.position == now.position
                        && saved.plane == now.plane
                        && saved.name == now.name
                        && saved.last_seen_tick == now.last_seen_tick =>
                {
                    *saved = now;
                }
                (Seen::Chest(saved, before), Seen::Chest(now, chest))
                    if saved.position == now.position
                        && saved.plane == now.plane
                        && saved.last_seen_tick == now.last_seen_tick
                        && *before == chest =>
                {
                    *saved = now;
                }
                (Seen::Cart(saved, before), Seen::Cart(now, look))
                    if saved.position == now.position
                        && saved.plane == now.plane
                        && saved.last_seen_tick == now.last_seen_tick
                        && *before == look =>
                {
                    *saved = now;
                }
                _ => return None,
            }
            self.visible.push(id);
        }
        // Nothing is kept of whoever moves and is out of sight.
        let gone = |id| {
            let seen = self.records[id].state.sighting();
            seen.is_some_and(|s| s.moves && !s.visible)
        };
        (!before.iter().any(gone)).then_some(())
    }
}

impl Associations {
    pub(in crate::explore) fn rebuild(
        self,
        ids: &crate::explore::identity::RestoredIds,
        area: &crate::explore::Area,
        tick: u64,
    ) -> Option<Sightings> {
        if self.high == u32::MAX {
            return None;
        }
        let mut seen = Sightings {
            high: self.high,
            ..Default::default()
        };
        for (raw, target, mut state) in self.rows {
            let id = ObservedId(raw.try_into().ok()?);
            let target = ids.issued_id(target)?;
            if let Some(s) = state.sighting_mut() {
                if !s.plane.area(area)?.contains(s.position.cell())
                    || s.last_seen_tick > tick
                    || s.moves && !s.visible
                {
                    return None;
                }
                // Sampling goes on from what was in view.
                if s.visible {
                    seen.visible.push(id);
                }
                s.visible = false;
                s.in_reach = false;
                s.velocity = Velocity::default();
            }
            if raw > self.high
                || seen.by_target.insert(target, id).is_some()
                || seen.records.insert(id, Known { target, state }).is_some()
            {
                return None;
            }
        }
        for (raw, thing) in self.things {
            let id = ObservedId(raw.try_into().ok()?);
            let thing = ids.live_id(thing)?;
            if raw > self.high
                || seen.records.contains_key(&id)
                || seen.by_target.insert(thing, id).is_some()
                || seen.things.insert(id, thing).is_some()
            {
                return None;
            }
        }
        Some(seen)
    }
}

#[cfg(test)]
impl<const N: usize> From<[(ObservedId, Known); N]> for Sightings {
    fn from(entries: [(ObservedId, Known); N]) -> Self {
        let mut result = Self::default();
        for (id, known) in entries {
            result.high = result.high.max(id.0.get());
            result.by_target.insert(known.target, id);
            if matches!(&known.state, Seen::Item(s) | Seen::Resident(s) | Seen::Combatant(s) if s.visible)
            {
                result.visible.push(id);
            }
            result.records.insert(id, known);
        }
        result
    }
}

#[cfg(test)]
#[path = "objects_tests.rs"]
mod tests;
