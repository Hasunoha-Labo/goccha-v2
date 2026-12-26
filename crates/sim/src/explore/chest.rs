//! Chests on the floors below, and whatever else has a lid, as a place for the dead in a wall:
//! closed until somebody opens them, and open from then on. What one holds are the same
//! individuals as any other piece, placed inside it from the start of the journey.
use super::ecs::Individuals;
use super::identity::PersistentId;
use super::observation::Eye;
use super::spatial::Plane;
use super::step::{Known, Seen, Sightings};
use super::{Cell, ChestView, ObservedId, Pos, Rejected, UNITS_PER_TILE, Velocity};

use std::collections::{BTreeMap, BTreeSet};
use std::sync::Arc;

mod stock;
pub(super) use stock::{furnish, loosen};

/// The next cell, corners included.
pub(super) const CHEST_REACH: i32 = UNITS_PER_TILE * 3 / 2;

/// It never moves.
#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(super) struct Chest {
    pub opened: bool,
    /// The neighbouring cell its lock looks at, as a step from its own.
    pub facing: (i8, i8),
    /// Whether nobody can walk over its cell. One that is part of something else, as of a wall
    /// before which it is opened, leaves that free.
    pub blocks: bool,
}

/// A piece in this holder: a chest or a shelf that opens, a sack or a cart.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) struct Inside(pub PersistentId);

impl Chest {
    pub(super) fn valid(self) -> bool {
        matches!(self.facing, (0, 1) | (0, -1) | (1, 0) | (-1, 0))
    }

    /// How it looks, open or closed. Nothing in it shows from outside.
    pub(super) fn seen(self, eye: &Eye<'_>, at: Pos, plane: Plane) -> Option<Seen> {
        let seen = eye.sighting(at, plane, CHEST_REACH, "", Velocity::default())?;
        Some(Seen::Chest(seen, self))
    }
}

pub(super) fn view(id: ObservedId, known: &Known) -> Option<ChestView> {
    let Seen::Chest(seen, chest) = &known.state else {
        return None;
    };
    Some(ChestView {
        observed_id: id,
        position: seen.position,
        facing: chest.facing,
        opened: chest.opened,
        blocks: chest.blocks,
        visible: seen.visible,
        last_seen_tick: seen.last_seen_tick,
    })
}

/// Where the chests of each floor are that fill their cell, in persistent ID order. Derived from
/// them, and kept because everybody asks who takes a step.
#[derive(Default)]
pub(super) struct Shut(BTreeMap<Plane, Vec<(PersistentId, Pos)>>);

impl Shut {
    pub fn insert(&mut self, id: PersistentId, plane: Plane, at: Pos, chest: Chest) {
        if chest.blocks {
            let on = self.0.entry(plane).or_default();
            let before = on.partition_point(|&(other, _)| other < id);
            on.insert(before, (id, at));
        }
    }

    pub fn remove(&mut self, id: PersistentId, plane: Plane, chest: Chest) {
        if chest.blocks {
            let on = self.0.get_mut(&plane).expect("where it stood");
            on.retain(|&(other, _)| other != id);
        }
    }

    pub fn on(&self, plane: Plane) -> &[(PersistentId, Pos)] {
        self.0.get(&plane).map_or(&[], Vec::as_slice)
    }
}

/// What of a floor is in the way of one body besides the ground.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub(super) struct Standing {
    /// Where the chests are that fill their cell.
    solid: Vec<Cell>,
    /// Only those it has seen are in its plans. One it has not would tell where it is.
    pub known: Vec<Cell>,
    /// Under the things that stay. The body's own knowledge has those it has seen.
    things: Arc<BTreeSet<Cell>>,
}

impl Standing {
    /// Whether something stops a step here, known of or not.
    pub(super) fn stops(&self, cell: Cell) -> bool {
        self.solid.contains(&cell) || self.things.contains(&cell)
    }
}

impl Individuals {
    #[cfg(any(test, feature = "audit"))]
    pub(super) fn chest_contents(&self) -> Vec<Vec<goccha_items::Item>> {
        let mut chests = std::collections::BTreeMap::<_, Vec<_>>::new();
        for (id, parts) in self.projection().1 {
            if parts.chest.is_some_and(|chest| chest.blocks) {
                chests.entry(id).or_default();
            } else if let (Some(Inside(chest)), Some(item)) = (parts.inside, parts.item)
                && self.chest(chest).is_some_and(|chest| chest.blocks)
            {
                chests.entry(chest).or_default().push(item);
            }
        }
        chests.into_values().collect()
    }

    pub(super) fn standing(&self, walker: PersistentId) -> Standing {
        let plane = self.plane(walker);
        let mut found = Standing {
            things: self.solid_things(plane),
            ..Standing::default()
        };
        let chests = self.chests(plane);
        self.read_observer(walker, |seen, _| {
            for &(id, at) in chests {
                found.solid.push(at.cell());
                if seen.is_some_and(|s| s.knows(id)) {
                    found.known.push(at.cell());
                }
            }
        });
        found
    }

    /// The chest `id` names, if `observer` sees it and stands at it.
    pub(super) fn chest_in_reach(
        &self,
        observer: PersistentId,
        seen: Option<&Sightings>,
        id: ObservedId,
    ) -> Result<(PersistentId, Chest), Rejected> {
        let known = seen.and_then(|s| s.records.get(&id));
        let known = known.ok_or(Rejected::Unavailable)?;
        let Seen::Chest(sight, chest) = &known.state else {
            return Err(Rejected::Unavailable);
        };
        if !sight.visible || sight.plane != self.plane(observer) {
            return Err(Rejected::Unavailable);
        }
        if !sight.in_reach {
            return Err(Rejected::OutOfReach);
        }
        Ok((known.target, *chest))
    }

    /// The closed chest that opening `id` would open.
    pub(super) fn openable(
        &self,
        observer: PersistentId,
        id: ObservedId,
    ) -> Result<PersistentId, Rejected> {
        self.read_observer(observer, |seen, _| {
            match self.chest_in_reach(observer, seen, id)? {
                (target, Chest { opened: false, .. }) => Ok(target),
                _ => Err(Rejected::Unavailable),
            }
        })
    }
}
