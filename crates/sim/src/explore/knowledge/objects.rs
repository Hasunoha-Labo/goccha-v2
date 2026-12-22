//! Only direct sightings reach this component. Losing sight has the same
//! effect whether a target moved, was carried off, or ceased to exist.
use crate::explore::cart::CartLook;
use crate::explore::chest::Chest;
use crate::explore::identity::PersistentId;
use crate::explore::spatial::Plane;
use crate::explore::{ObservedId, Pos, Velocity};
use std::collections::BTreeMap;

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub(crate) struct Sightings {
    // Save the high-water mark independently of surviving associations.
    high: u32,
    pub records: BTreeMap<ObservedId, Known>,
    // Derived from records. Refresh touches only the previous visible list
    // and the next set of local detections, never all remembered targets.
    by_target: BTreeMap<PersistentId, ObservedId>,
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
    Resident(Sighting),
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
    pub last_seen_tick: u64,
    pub in_reach: bool,
}

impl Sightings {
    /// Whether it was ever seen, near or far.
    pub(in crate::explore) fn knows(&self, target: PersistentId) -> bool {
        self.by_target.contains_key(&target)
    }

    pub(in crate::explore) fn visible_fighter(&self, target: PersistentId) -> Option<ObservedId> {
        let id = *self.by_target.get(&target)?;
        matches!(&self.records.get(&id)?.state, Seen::Combatant(s) if s.visible).then_some(id)
    }

    /// Every fighter in view, where it was seen.
    pub(in crate::explore) fn fighters_in_view(
        &self,
    ) -> impl Iterator<Item = (PersistentId, Pos)> + '_ {
        self.visible.iter().filter_map(|id| {
            let known = &self.records[id];
            let Seen::Combatant(s) = &known.state else {
                return None;
            };
            Some((known.target, s.position))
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

    /// Detections arrive in persistent ID order after all movement, each
    /// fallen body followed by what it still holds.
    pub fn refresh(&mut self, detections: impl Iterator<Item = Known>) {
        work!(self.visible.len());
        for id in self.visible.drain(..) {
            match &mut self.records.get_mut(&id).unwrap().state {
                Seen::Item(s)
                | Seen::Resident(s)
                | Seen::Combatant(s)
                | Seen::Chest(s, _)
                | Seen::Held(s)
                | Seen::Sack(s)
                | Seen::Cart(s, _) => {
                    s.visible = false;
                    s.in_reach = false;
                    s.velocity = Velocity::default();
                }
                Seen::Carried => {}
            }
        }
        for known in detections {
            work!(1);
            let id = *self.by_target.entry(known.target).or_insert_with(|| {
                self.high = self.high.checked_add(1).expect("observation IDs exhausted");
                ObservedId(self.high.try_into().unwrap())
            });
            self.records.insert(id, known);
            self.visible.push(id);
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(in crate::explore) struct Associations {
    pub(in crate::explore) high: u32,
    pub(in crate::explore) rows: Vec<(u32, u64, Seen)>,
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
        }
    }

    /// The input describes a completed observation, not a new discovery
    /// phase. A detection with no association would allocate a phantom ID.
    pub(in crate::explore) fn rebuild_visible(
        &mut self,
        detections: &mut dyn Iterator<Item = Known>,
    ) -> Option<()> {
        for detection in detections {
            let id = *self.by_target.get(&detection.target)?;
            let old = self.records.get_mut(&id)?;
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
        Some(())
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
            if let Seen::Item(s)
            | Seen::Resident(s)
            | Seen::Combatant(s)
            | Seen::Chest(s, _)
            | Seen::Held(s)
            | Seen::Sack(s)
            | Seen::Cart(s, _) = &mut state
            {
                if !s.plane.area(area)?.contains(s.position.cell()) || s.last_seen_tick > tick {
                    return None;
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
