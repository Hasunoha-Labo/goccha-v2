//! Every look of a test in which somebody is spared looking is held against one in which everybody
//! looks at everything near them, so whatever a test does to a world, nobody may miss a change.
use super::*;
use crate::explore::tests::budget::{OVERHEAD, WORK};
use std::collections::BTreeSet;

impl Individuals {
    /// For a test that puts another land under everybody, which no game does.
    pub(in crate::explore) fn alter(&mut self) {
        self.changes.alter();
    }

    /// What each observer has to remember after this look, in the order of the storage. None if
    /// everybody looks anyway.
    pub(super) fn look_everywhere(
        &mut self,
        area: &Area,
        tick: u64,
        looks: bool,
    ) -> Option<Vec<Sightings>> {
        if !self.changes.found() {
            return None;
        }
        // The budgets are for the look of the game.
        let spent = (WORK.get(), OVERHEAD.get());
        let changes = std::mem::take(&mut self.changes);
        let mut all = Vec::new();
        self.sample_objects(area, tick, looks, |seen, detections| {
            let mut seen = seen.clone();
            seen.refresh(detections);
            all.push(seen);
            Some(())
        })
        .expect("ordinary perception always refreshes");
        self.changes = changes;
        WORK.set(spent.0);
        OVERHEAD.set(spent.1);
        Some(all)
    }

    pub(super) fn check_looked(&self, expected: Option<Vec<Sightings>>, tick: u64) {
        let Some(expected) = expected else {
            return;
        };
        let mut observers = self
            .storage
            .query::<(&PersistentId, &Pos, &Plane, &Knowledge, &Sightings)>();
        let mut expected = expected.iter();
        for (id, at, plane, _, seen) in observers.iter() {
            let everything = expected.next().expect("one for each observer");
            assert!(
                seen == everything,
                "{id:?} at {at:?} on {plane:?} missed a change at tick {tick}:\n{seen:#?}\nis not\n{everything:#?}"
            );
        }
        assert_eq!(expected.next(), None);
        self.check_shut();
    }

    /// The chests in the way, against all there are.
    fn check_shut(&self) {
        let mut all = BTreeMap::<Plane, Vec<_>>::new();
        for (&id, &plane, &at, chest) in self
            .storage
            .query::<(&PersistentId, &Plane, &Pos, &Chest)>()
            .iter()
        {
            if chest.blocks {
                all.entry(plane).or_default().push((id, at));
            }
        }
        all.values_mut()
            .for_each(|on| on.sort_unstable_by_key(|&(id, _)| id));
        let planes = self
            .storage
            .query::<&Plane>()
            .iter()
            .copied()
            .collect::<BTreeSet<_>>();
        for plane in planes {
            assert_eq!(self.chests(plane), all.remove(&plane).unwrap_or_default());
        }
    }
}
