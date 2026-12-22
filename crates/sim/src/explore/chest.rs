//! Chests on the floors below: closed until somebody opens them, and open from
//! then on. What one holds are the same individuals as any other piece, placed
//! inside it from the start of the journey.
use super::ecs::Individuals;
use super::identity::PersistentId;
use super::observation::Eye;
use super::spatial::Plane;
use super::step::{Known, Seen, Sightings};
use super::{Cell, ChestView, ObservedId, Pos, Rejected, UNITS_PER_TILE, Velocity};

mod stock;
pub(super) use stock::furnish;

/// The next cell, corners included.
pub(super) const CHEST_REACH: i32 = UNITS_PER_TILE * 3 / 2;

/// It fills its cell and never moves.
#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(super) struct Chest {
    pub opened: bool,
    /// The neighbouring cell its lock looks at, as a step from its own.
    pub facing: (i8, i8),
}

/// A piece in this holder: a chest, a sack or a cart.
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
        visible: seen.visible,
        last_seen_tick: seen.last_seen_tick,
    })
}

/// The chests of a floor in the way of one body.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub(super) struct Standing {
    /// All of them stop a step.
    pub solid: Vec<Cell>,
    /// Only those it has seen are in its plans. One it has not would tell where it is.
    pub known: Vec<Cell>,
}

impl Individuals {
    #[cfg(any(test, feature = "audit"))]
    pub(super) fn chest_contents(&self) -> Vec<Vec<goccha_items::Item>> {
        let mut chests = std::collections::BTreeMap::<_, Vec<_>>::new();
        for (id, parts) in self.projection().1 {
            if parts.chest.is_some() {
                chests.entry(id).or_default();
            } else if let (Some(Inside(chest)), Some(item)) = (parts.inside, parts.item)
                && self.chest(chest).is_some()
            {
                chests.entry(chest).or_default().push(item);
            }
        }
        chests.into_values().collect()
    }

    pub(super) fn standing(&self, walker: PersistentId) -> Standing {
        let mut found = Standing::default();
        let chests = self.chests(self.plane(walker));
        self.read_observer(walker, |seen, _| {
            for (id, at) in chests {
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
