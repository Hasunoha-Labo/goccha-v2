//! Making a place as somebody first goes down into it, for the kinds whose row says so.
use super::World;
use super::combat::data::Bestiary;
use crate::explore::EntityId;
use crate::explore::dungeon::{EntryLaws, FloorLaws};
use crate::explore::spatial::Plane;
use goccha_definitions::content::Content;
use std::num::NonZeroU32;
use std::sync::Arc;

#[cfg(test)]
mod tests;

/// Everything the places of a journey that nobody has been in yet are to be made from.
pub(super) struct Unvisited {
    /// Kept with the journey.
    pub laws: EntryLaws,
    /// Of the running definitions, which are the journey's own or it does not load.
    beasts: Arc<Bestiary>,
}

/// Two journeys by other definitions have other creatures as well.
impl PartialEq for Unvisited {
    fn eq(&self, other: &Self) -> bool {
        self.laws == other.laws
    }
}

impl Eq for Unvisited {}

impl Unvisited {
    pub fn of_new_journey(laws: &FloorLaws, content: &Content, beasts: Arc<Bestiary>) -> Self {
        let places = content.dwellers().places.by_name();
        let dwellers = |kind: &str| {
            let here = places.iter().filter(|(name, _)| *name == kind);
            let here = here.flat_map(|(_, dwellers)| dwellers.iter());
            here.map(|own| {
                let count = NonZeroU32::new(own.count.get()).expect("at least one");
                (own.enemy.as_str().to_owned(), count)
            })
            .collect()
        };
        Self {
            laws: EntryLaws::new(laws, dwellers),
            beasts,
        }
    }

    /// None where a place could not be made by them.
    pub fn resumed(laws: EntryLaws, beasts: Arc<Bestiary>) -> Option<Self> {
        let mut dwellers = laws.kinds().iter().flat_map(|own| &own.dwellers);
        let known = dwellers.all(|(id, _)| beasts.breed(id).is_some());
        (known && laws.sound(beasts.guard())).then_some(Self { laws, beasts })
    }
}

impl World {
    /// Whether `entrance` leads into a place that is not made yet.
    pub(super) fn awaits_visit(&self, entrance: EntityId) -> bool {
        let laws = self.unvisited.as_ref().map(|own| &own.laws);
        laws.is_some_and(|laws| laws.of(&self.area, entrance).is_some())
            && self.area.basements(entrance).is_empty()
    }

    /// Makes the place below `entrance`, one that [`World::awaits_visit`]. Only the journey's seed
    /// and the entrance decide what is in it: not when it is made, nor what was made before.
    pub(super) fn make_place(&mut self, entrance: EntityId) {
        let own = self.unvisited.clone().expect("a journey");
        let (laws, beasts) = (&own.laws, &*own.beasts);
        laws.dig(&mut self.area, self.seed, entrance, beasts.guard());
        let kind = laws.of(&self.area, entrance).expect("dug by them");
        let plane = Plane::below(entrance);
        let made = self.post(plane, beasts).and_then(|posted| {
            let dwellers = kind.dwellers.iter();
            let dwellers = dwellers.map(|(id, count)| (id.as_str(), count.get() as usize));
            self.settle(plane, posted, dwellers, beasts)
        });
        made.expect("every creature is one the journey knows");
    }

    /// The places somebody has been down in since they were made so, by their one floor.
    #[cfg(any(test, feature = "audit"))]
    pub(super) fn made_on_entry(&self) -> impl Iterator<Item = Plane> {
        let laws = self.unvisited.as_ref().map(|own| &own.laws);
        let places = self.area.places().iter().map(|place| place.id);
        let made = places.filter(move |&id| {
            laws.is_some_and(|laws| laws.of(&self.area, id).is_some())
                && !self.area.basements(id).is_empty()
        });
        made.map(Plane::below)
    }
}
