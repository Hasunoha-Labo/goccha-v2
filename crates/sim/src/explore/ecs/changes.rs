//! Where something changed since everybody last looked. Whoever has none of it within their sight
//! sees what they saw then, and does not have to look again.
//!
//! Where bodies are, how they go and what land they have in sight is compared: it is lent out for
//! writing all the time. Whoever writes anything else that shows, or that somebody sees or names
//! things by, says so with [`Changes::alter`], and then everybody looks. The tests hold every look
//! against a full one (see `oracle.rs`), so a write that says nothing fails whatever test comes by
//! it.
use super::{
    Fighter, Individuals, Knowledge, Motion, PersistentId, Plane, Pos, Sightings, Velocity,
};
use crate::explore::spatial::within;

/// What of somebody who can go is compared.
#[derive(Clone, Copy, PartialEq, Eq)]
struct Body {
    id: PersistentId,
    plane: Plane,
    at: Pos,
    velocity: Velocity,
    /// Whoever falls can be searched from then on.
    alive: bool,
    /// The revision of the land they know. They look at that on their own turn, which may come only
    /// after they were put where they are.
    land: u64,
}

/// Derived from the individuals, and never saved or copied: a world that was just made or loaded
/// has been looked at by nobody.
#[derive(Default)]
pub(super) struct Changes {
    /// As they were at the last look, in the order of the storage.
    bodies: Vec<Body>,
    /// Reused buffer for the next tick's body snapshot.
    scratch: Vec<Body>,
    /// Where something is another than at the last look, or was. None for anywhere.
    places: Option<Vec<(Plane, Pos)>>,
    /// Whether nothing was altered since the last look.
    unaltered: bool,
}

impl Changes {
    pub fn alter(&mut self) {
        self.unaltered = false;
    }

    /// Whether something changed no further than `radius` from `eye`. Whoever moved themselves is
    /// always as near.
    fn near(&self, plane: Plane, eye: Pos, radius: i32) -> bool {
        self.places.as_ref().is_none_or(|places| {
            let mut places = places.iter();
            places.any(|&(on, at)| on == plane && within(eye, at, radius))
        })
    }

    /// Once everybody has looked.
    pub fn settle(&mut self) {
        self.places = None;
    }

    /// Whether some may be spared the look.
    #[cfg(test)]
    pub fn found(&self) -> bool {
        self.places.is_some()
    }
}

impl Individuals {
    /// Whether somebody there who knows this land would only see again what they saw. Whoever
    /// notices from afar finds and loses by turns, without anything having changed.
    pub(super) fn spared(&self, plane: Plane, eye: Pos, knowledge: &Knowledge) -> bool {
        knowledge.far_sight_units(0).is_none()
            && !self.changes.near(plane, eye, knowledge.sight_units())
    }

    pub(super) fn anybody_looks(&self) -> bool {
        let mut observers = self
            .storage
            .query::<(&Plane, &Pos, &Knowledge, &Sightings)>();
        let mut observers = observers.iter();
        observers.any(|(&plane, &at, knowledge, _)| !self.spared(plane, at, knowledge))
    }

    /// Before everybody looks.
    pub(super) fn find_changes(&mut self) {
        let mut query = self.storage.query::<(
            &PersistentId,
            &Plane,
            &Pos,
            &Motion,
            Option<&Knowledge>,
            Option<&Fighter>,
        )>();
        let mut now = std::mem::take(&mut self.changes.scratch);
        now.clear();
        now.extend(
            query
                .iter()
                .map(|(&id, &plane, &at, motion, knowledge, fighter)| Body {
                    id,
                    plane,
                    at,
                    velocity: motion.velocity,
                    alive: fighter.is_some_and(Fighter::alive),
                    land: knowledge.map_or(0, Knowledge::revision),
                }),
        );
        let last = std::mem::replace(&mut self.changes.bodies, now);
        let unaltered = std::mem::replace(&mut self.changes.unaltered, true);
        // Nobody comes or goes unless that alters. Two that only changed places in the order of
        // the storage are taken for changed.
        self.changes.places = unaltered.then(|| {
            let both = last.iter().zip(&self.changes.bodies);
            both.filter(|(was, now)| was != now)
                .flat_map(|(was, now)| [(was.plane, was.at), (now.plane, now.at)])
                .collect()
        });
        self.changes.scratch = last;
    }
}
