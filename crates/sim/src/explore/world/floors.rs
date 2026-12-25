//! What the character remembers of every floor they have been on, for the map of known land. A
//! floor they have never been on answers as one there is not.
use super::*;
use crate::explore::{EntranceKind, SackView};

/// A floor of the world. Whoever holds one can ask about it, but learns from it neither how deep it
/// lies nor below which entrance.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub struct Floor(Plane);

impl World {
    /// The floor the character is on.
    pub fn floor(&self) -> Floor {
        Floor(self.individuals.plane(self.control.0))
    }

    /// The floors the character has been on, this one included, in an order that lasts as long as
    /// they go to no new one.
    pub fn known_floors(&self) -> Vec<Floor> {
        let here = self.floor();
        self.individuals
            .read_character(self.control.0, |_, _, knowledge| {
                let mut floors: Vec<_> = knowledge.elsewhere().map(Floor).collect();
                floors.push(here);
                floors.sort_unstable();
                floors
            })
    }

    /// The floor that the stairs, ladder or entrance `way` on `floor` leads to and where it comes out
    /// there, once the character has seen both ends of it.
    pub fn beyond(&self, floor: Floor, way: EntityId) -> Option<(Floor, Pos)> {
        let seen = |floor, end: &dyn Fn((EntityId, Pos)) -> bool| {
            self.remembered(floor, |_, memory| memory.known_ways().any(end))
        };
        seen(floor, &|(id, _)| id == way)?.then_some(())?;
        let (plane, arrival) = floor.0.way(&self.area, way)?;
        seen(Floor(plane), &|(_, at)| at == arrival)?.then_some((Floor(plane), arrival))
    }

    #[cfg(test)]
    pub(in crate::explore) fn floor_at(&self, plane: Plane) -> Floor {
        Floor(plane)
    }

    pub fn floor_size(&self, floor: Floor) -> Option<Cell> {
        self.remembered(floor, |area, _| Cell::new(area.width(), area.height()))
    }

    /// The kind of place `floor` is below, or None above ground, as [`Self::place_below`].
    pub fn floor_place(&self, floor: Floor) -> Option<EntranceKind> {
        self.remembered(floor, |_, _| self.kind_of(floor.0))?
    }

    /// As [`Self::terrain`].
    pub fn floor_terrain(&self, floor: Floor, origin: Cell, size: Cell) -> Option<Terrain> {
        self.remembered(floor, |area, memory| {
            let terrain = area.terrain(origin, size)?;
            Some(match floor.0 == Plane::default() {
                true => terrain,
                false => terrain.remembered(|cell| memory.known(area, cell)),
            })
        })?
    }

    /// As [`Self::land_since`] tells everything known. Only on the floor the character is on is any
    /// of it in sight.
    pub fn floor_land(&self, floor: Floor) -> Option<Vec<LandView>> {
        let here = floor == self.floor();
        let mut land = self.remembered(floor, |_, memory| memory.land_since(0))?;
        land.iter_mut().for_each(|l| l.visible &= here);
        Some(land)
    }

    /// Known cells of `floor` only ever noticed from afar, in row-major order.
    pub fn floor_afar(&self, floor: Floor) -> Option<Vec<Cell>> {
        self.remembered(floor, |_, memory| memory.land_afar())
    }

    /// The places known there, with the same of what is in sight.
    pub fn floor_places(&self, floor: Floor) -> Option<Vec<EntityView>> {
        let here = floor == self.floor();
        let mut places = self.remembered(floor, |_, memory| memory.entities())?;
        places.iter_mut().for_each(|p| p.visible &= here);
        Some(places)
    }

    /// The sacks known there.
    pub fn floor_sacks(&self, floor: Floor) -> Option<Vec<SackView>> {
        self.remembered(floor, |_, _| ())?;
        let id = self.control.0;
        Some(super::super::step::sacks(&self.individuals, id, floor.0))
    }

    fn remembered<R>(&self, floor: Floor, read: impl FnOnce(&Area, &Knowledge) -> R) -> Option<R> {
        let area = floor.0.area(&self.area)?;
        let here = self.floor();
        self.individuals
            .read_character(self.control.0, |_, _, knowledge| {
                Some(read(area, knowledge.recall(here.0, floor.0)?))
            })
    }
}
