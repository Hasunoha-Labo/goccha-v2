//! Putting things down, and finding them.
use super::*;
use crate::explore::thing::{Piece, Placed, ThingView};
use crate::explore::{Cell, ObservedId};
use std::collections::{BTreeMap, BTreeSet};
use std::ops::Deref;
use std::sync::Arc;

impl Individuals {
    /// One after the other. None if one of them has no room there.
    pub(in crate::explore) fn put_down(
        &mut self,
        surface: &Area,
        plane: Plane,
        things: impl IntoIterator<Item = (Cell, Placed)>,
    ) -> Option<()> {
        let area = plane.area(surface)?;
        for (cell, placed) in things {
            if !placed.fits(area, cell) || placed.blocks() && self.is_taken(plane, cell, &placed) {
                return None;
            }
            self.spawn_one(Components {
                position: Some(cell.center()),
                plane: Some(plane),
                placed: Some(placed),
                ..Components::default()
            });
        }
        // Whoever looks at the place finds them there without having to look away first.
        let mut people = self.storage.query::<(&Plane, &mut Knowledge)>();
        let there = people.iter().filter(|&(&on, _)| on == plane);
        there.for_each(|(_, knowledge)| knowledge.look_again());
        Some(())
    }

    pub(in crate::explore) fn solid_things(&self, plane: Plane) -> Arc<BTreeSet<Cell>> {
        self.covered.solid(plane)
    }

    fn is_taken(&self, plane: Plane, at: Cell, placed: &Placed) -> bool {
        let solid = self.covered.solid(plane);
        let chests = self.chests(plane);
        let stands = |cell| chests.iter().any(|(_, chest)| chest.cell() == cell);
        placed.cells(at).any(|c| solid.contains(&c) || stands(c))
    }

    fn placed(&self, id: PersistentId) -> (Cell, impl Deref<Target = Placed> + '_) {
        let row = self.storage.entity(self.by_id[&id]).unwrap();
        let at = row.get::<&Pos>().unwrap().cell();
        (at, row.get::<&Placed>().unwrap())
    }

    /// Everybody finds what stands on the cells that came into their close sight since they last
    /// looked, and nobody else is asked anything. Gives the cells each now knows nobody can walk
    /// over.
    pub(super) fn find_things(&mut self, surface: &Area) -> Vec<(PersistentId, Cell)> {
        let mut taken = Vec::new();
        for (&observer, &plane, knowledge, seen) in self
            .storage
            .query::<(&PersistentId, &Plane, &mut Knowledge, &mut Sightings)>()
            .iter()
        {
            for cell in knowledge.newly_in_sight() {
                work!(1);
                if !knowledge.land_is_near(cell) {
                    continue;
                }
                for id in self.covered.on(plane, cell) {
                    if !seen.find(id) {
                        continue;
                    }
                    let (at, placed) = self.placed(id);
                    if placed.blocks() {
                        let area = plane.area(surface).expect("live plane");
                        knowledge.take_up(area, placed.cells(at));
                        taken.extend(placed.cells(at).map(|cell| (observer, cell)));
                    }
                }
            }
        }
        taken
    }

    /// The things `observer` has found on the floor they are on, but for those up to `last`.
    pub(in crate::explore) fn things_found(
        &self,
        observer: PersistentId,
        last: Option<ObservedId>,
    ) -> Vec<ThingView> {
        let plane = self.plane(observer);
        self.read_observer(observer, |seen, _| {
            let found = seen.into_iter().flat_map(|seen| seen.things_after(last));
            let here = found.filter(|&(_, id)| self.plane(id) == plane);
            here.map(|(observed_id, id)| {
                let (cell, placed) = self.placed(id);
                ThingView {
                    observed_id,
                    piece: placed.piece.id.clone(),
                    cell,
                    facing: placed.facing,
                }
            })
            .collect()
        })
    }

    /// Every piece something there is one of, once.
    pub(super) fn pieces(&self) -> Vec<Piece> {
        let mut found = BTreeMap::new();
        for placed in self.storage.query::<&Placed>().iter() {
            let piece = &placed.piece;
            let own = found.entry(piece.id.clone()).or_insert(piece.clone());
            assert_eq!(own, piece, "one piece, two forms");
        }
        found.into_values().map(Arc::unwrap_or_clone).collect()
    }

    /// What everybody knows to be in the way, from the things they remember.
    pub(super) fn recall_things(&mut self, surface: &Area) -> Option<()> {
        for (&plane, knowledge, seen) in self
            .storage
            .query::<(&Plane, &mut Knowledge, &Sightings)>()
            .iter()
        {
            for (_, id) in seen.things_after(None) {
                let row = self.storage.entity(*self.by_id.get(&id)?).ok()?;
                let (at, placed) = (row.get::<&Pos>()?.cell(), row.get::<&Placed>()?);
                let on = *row.get::<&Plane>()?;
                let own = knowledge.of(plane, on)?;
                let area = on.area(surface)?;
                if !placed
                    .cells(at)
                    .any(|cell| area.contains(cell) && own.land_is_near(cell))
                {
                    return None;
                }
                if placed.blocks() {
                    own.take_up(area, placed.cells(at));
                }
            }
            // Whoever sees one of its cells close by has found it already.
            if knowledge
                .in_sight(plane.area(surface)?)
                .filter(|&cell| knowledge.land_is_near(cell))
                .any(|cell| self.covered.on(plane, cell).any(|id| !seen.knows(id)))
            {
                return None;
            }
        }
        Some(())
    }
}
