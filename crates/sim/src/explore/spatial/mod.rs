//! Derived broad phase for point targets. Positions live only in ECS.
//! A bucket is a search bound, never a visibility or reach decision.
use std::collections::{BTreeMap, BTreeSet};

use super::identity::PersistentId;
use super::{Cell, Pos, UNITS_PER_TILE, noticing};

#[cfg(test)]
mod tests;

#[derive(
    Clone,
    Copy,
    Debug,
    Default,
    PartialEq,
    Eq,
    PartialOrd,
    Ord,
    serde::Serialize,
    serde::Deserialize,
)]
pub(super) struct Plane {
    pub region: u32,
    pub floor: i32,
}

const SIDE: i32 = 8 * UNITS_PER_TILE;

fn bucket(at: Pos) -> (i32, i32) {
    (at.x.div_euclid(SIDE), at.y.div_euclid(SIDE))
}

#[derive(Default)]
pub(super) struct Index {
    buckets: BTreeMap<(Plane, (i32, i32)), BTreeSet<PersistentId>>,
    /// The longest side of everything in the buckets, by its turn to be looked for from afar. So far off a search of all buckets costs more than this list.
    by_turn: BTreeMap<Plane, [Vec<(PersistentId, i32)>; noticing::TURNS as usize]>,
}

impl Index {
    /// `longest` is the side that `id` is noticed by from afar.
    pub fn insert(&mut self, id: PersistentId, plane: Plane, at: Pos, longest: i32) {
        work!(1);
        assert!(
            self.buckets
                .entry((plane, bucket(at)))
                .or_default()
                .insert(id)
        );
        self.lengthen(id, plane, longest);
    }

    pub fn remove(&mut self, id: PersistentId, plane: Plane, at: Pos) {
        work!(1);
        let key = (plane, bucket(at));
        let ids = self.buckets.get_mut(&key).unwrap();
        assert!(ids.remove(&id));
        if ids.is_empty() {
            self.buckets.remove(&key);
        }
        if let Some(turns) = self.by_turn.get_mut(&plane) {
            let slot = &mut turns[noticing::turn(id) as usize];
            if let Ok(pos) = slot.binary_search_by_key(&id, |&(k, _)| k) {
                slot.remove(pos);
            }
        }
    }

    #[cfg(any(test, feature = "audit"))]
    pub fn holds(&self, id: PersistentId, plane: Plane, at: Pos) -> bool {
        let group = self.buckets.get(&(plane, bucket(at)));
        group.is_some_and(|group| group.contains(&id))
    }

    #[cfg(any(test, feature = "audit"))]
    pub fn len(&self) -> usize {
        self.buckets.values().map(BTreeSet::len).sum()
    }

    pub fn moved(&mut self, id: PersistentId, plane: Plane, from: Pos, to: Pos) {
        if bucket(from) != bucket(to) {
            let longest = self.longest(plane, id).expect("inserted");
            self.remove(id, plane, from);
            self.insert(id, plane, to, longest);
        }
    }

    /// The longest side of `id` is now another.
    pub fn lengthen(&mut self, id: PersistentId, plane: Plane, longest: i32) {
        let turns = self.by_turn.entry(plane).or_default();
        let slot = &mut turns[noticing::turn(id) as usize];
        match slot.binary_search_by_key(&id, |&(k, _)| k) {
            Ok(pos) => slot[pos].1 = longest,
            Err(pos) => slot.insert(pos, (id, longest)),
        }
    }

    /// Turn buckets on `plane`, indexed by `noticing::turn(id)`.
    pub fn turns_on(
        &self,
        plane: Plane,
    ) -> Option<&[Vec<(PersistentId, i32)>; noticing::TURNS as usize]> {
        self.by_turn.get(&plane)
    }

    /// Look up `id`'s longest side within pre-fetched `turns_on(plane)`.
    pub fn longest_in(
        turns: &[Vec<(PersistentId, i32)>; noticing::TURNS as usize],
        id: PersistentId,
    ) -> Option<i32> {
        let slot = &turns[noticing::turn(id) as usize];
        slot.binary_search_by_key(&id, |&(k, _)| k)
            .ok()
            .map(|pos| slot[pos].1)
    }

    pub fn longest(&self, plane: Plane, id: PersistentId) -> Option<i32> {
        Self::longest_in(self.by_turn.get(&plane)?, id)
    }

    pub fn near(&self, plane: Plane, at: Pos, radius: i32) -> Vec<PersistentId> {
        let span = |v: i32| (v - radius).div_euclid(SIDE)..=(v + radius).div_euclid(SIDE);
        let mut ids = Vec::new();
        if self.buckets.is_empty() {
            return ids;
        }
        for y in span(at.y) {
            for x in span(at.x) {
                work!(1);
                if let Some(group) = self.buckets.get(&(plane, (x, y))) {
                    work!(group.len());
                    ids.extend(group);
                }
            }
        }
        ids.sort_unstable();
        ids
    }
}

pub(super) fn within(a: Pos, b: Pos, radius: i32) -> bool {
    let square = |x: i32, y: i32| (i128::from(x) - i128::from(y)).pow(2);
    square(a.x, b.x) + square(a.y, b.y) <= i128::from(radius).pow(2)
}

/// Compare crossing times as fractions of the segment. As for terrain,
/// one open side suffices at a corner. Objects inside opaque cells are hidden.
pub(super) fn clear_segment(from: Pos, to: Pos, opaque: impl Fn(Cell) -> bool) -> bool {
    let mut cell = from.cell();
    let end = to.cell();
    let (dx, dy) = (
        i64::from(to.x) - i64::from(from.x),
        i64::from(to.y) - i64::from(from.y),
    );
    let (sx, sy) = (dx.signum() as i32, dy.signum() as i32);
    let next = |v: i32, step: i32| {
        let offset = v.rem_euclid(UNITS_PER_TILE);
        i64::from(if step > 0 {
            UNITS_PER_TILE - offset
        } else {
            offset
        })
    };
    let (mut x, mut y) = (next(from.x, sx), next(from.y, sy));
    loop {
        if opaque(cell) {
            return false;
        }
        if cell == end {
            return true;
        }
        let cross_x = cell.x != end.x && (cell.y == end.y || x * dy.abs() <= y * dx.abs());
        let cross_y = cell.y != end.y && (cell.x == end.x || y * dx.abs() <= x * dy.abs());
        if cross_x
            && cross_y
            && opaque(Cell::new(cell.x + sx, cell.y))
            && opaque(Cell::new(cell.x, cell.y + sy))
        {
            return false;
        }
        if cross_x {
            cell.x += sx;
            x += i64::from(UNITS_PER_TILE);
        }
        if cross_y {
            cell.y += sy;
            y += i64::from(UNITS_PER_TILE);
        }
    }
}
