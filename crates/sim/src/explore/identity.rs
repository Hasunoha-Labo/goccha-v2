//! Internal identity belongs to one simulation history. Never send these
//! numbers to observers, even when the individual is visible.

use std::collections::BTreeSet;

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub(super) struct PersistentId(u64);

impl PersistentId {
    /// No individual has it, and every one comes after it.
    pub(super) const BEFORE_ALL: Self = Self(0);

    pub(super) fn stored(self) -> u64 {
        self.0
    }
}

/// Keep the high-water mark even when the last individual disappears.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub(super) struct Ids {
    last: u64,
}

impl Ids {
    pub(super) fn allocate(&mut self) -> PersistentId {
        self.last = self.last.checked_add(1).expect("persistent IDs exhausted");
        PersistentId(self.last)
    }
}

/// Validate all row keys before resolving references, including forward
/// references. Drop the temporary index when handing the allocator to ECS.
pub(super) struct RestoredIds {
    ids: Ids,
    live: BTreeSet<PersistentId>,
}

impl Ids {
    pub(super) fn high_water(&self) -> u64 {
        self.last
    }

    pub(super) fn restore(last: u64, rows: impl IntoIterator<Item = u64>) -> Option<RestoredIds> {
        let mut restored = RestoredIds {
            ids: Self { last },
            live: BTreeSet::new(),
        };
        for raw in rows {
            let id = restored.issued_id(raw)?;
            if !restored.live.insert(id) {
                return None;
            }
        }
        Some(restored)
    }
}

impl RestoredIds {
    /// Memories can outlive their targets. Allocation starts at 1 without gaps.
    pub(super) fn issued_id(&self, raw: u64) -> Option<PersistentId> {
        (1..=self.ids.last)
            .contains(&raw)
            .then_some(PersistentId(raw))
    }

    /// Control and carrier links require a row in this same snapshot.
    pub(super) fn live_id(&self, raw: u64) -> Option<PersistentId> {
        self.live.get(&PersistentId(raw)).copied()
    }

    pub(super) fn into_ids(self) -> Ids {
        self.ids
    }
}

/// A world-level choice, independent of the individual's components.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) struct Control(pub(super) PersistentId);

#[cfg(test)]
mod tests {
    use super::*;
    use crate::explore::ecs::{Components, Individuals};

    #[test]
    fn restore_continues_after_the_last_individual_disappears() {
        let mut people = Individuals::default();
        let spawn = |people: &mut Individuals| {
            people.spawn_batch([(1, ())].into(), |()| Components::default());
            people.projection().1.last().unwrap().0
        };
        let first = spawn(&mut people);
        let gone = spawn(&mut people);
        people.forget_entity(gone);
        let (ids, rows) = people.projection();
        let survivors: Vec<_> = rows.map(|(id, _)| id.stored()).collect();
        let restored = Ids::restore(ids.high_water(), survivors.iter().copied()).unwrap();
        assert_eq!(restored.live_id(first.stored()), Some(first));
        assert_eq!(restored.live_id(gone.stored()), None);
        assert_eq!(restored.issued_id(gone.stored()), Some(gone));

        let survivor_max = *survivors.iter().max().unwrap();
        let mut wrong = Ids::restore(survivor_max, survivors).unwrap().into_ids();
        assert_eq!(wrong.allocate(), gone);

        let mut resumed = restored.into_ids();
        for _ in 0..4 {
            let next = spawn(&mut people);
            assert!(next > gone);
            assert_eq!(resumed.allocate(), next);
        }
    }

    #[test]
    fn empty_rows_do_not_reset_history() {
        for last in [0, 7, u64::MAX - 1] {
            let mut ids = Ids::restore(last, []).unwrap().into_ids();
            assert_eq!(ids.allocate().stored(), last + 1);
        }
    }

    #[test]
    fn invalid_rows_and_references_are_rejected() {
        assert!(Ids::restore(0, [1]).is_none());
        assert!(Ids::restore(3, [1, 3, 1]).is_none());
        let restored = Ids::restore(3, [3, 1]).unwrap();
        assert_eq!(restored.live_id(3).unwrap().stored(), 3);
        for raw in [0, 4, u64::MAX] {
            assert!(Ids::restore(3, [raw]).is_none());
            assert_eq!(restored.issued_id(raw), None);
            assert_eq!(restored.live_id(raw), None);
        }
    }

    #[test]
    #[should_panic(expected = "persistent IDs exhausted")]
    fn exhausted_ids_do_not_wrap() {
        let mut ids = Ids { last: u64::MAX - 1 };
        assert_eq!(ids.allocate(), PersistentId(u64::MAX));
        let restored = Ids::restore(ids.high_water(), [u64::MAX]).unwrap();
        assert_eq!(restored.live_id(u64::MAX), Some(PersistentId(u64::MAX)));
        restored.into_ids().allocate();
    }
}
