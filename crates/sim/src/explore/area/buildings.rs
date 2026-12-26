//! What stands on the land and has a door. Whoever asks where a building is or how one gets in
//! asks here, never the place or the role it is saved by.
use super::*;
use crate::explore::house::{self, SHIPPED};
use crate::explore::surface::{BuildingRole, Settlement};
use goccha_map::{Barrier, Building};
use std::collections::BTreeSet;

/// A building of a settlement.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(in crate::explore) struct Standing {
    pub id: EntityId,
    pub settlement: Settlement,
    pub role: BuildingRole,
    /// The one of its cells the door is in.
    pub door: Cell,
    /// The way out of the door.
    pub out: (i32, i32),
    /// Longest drawn side in position units, for noticing from afar (#265).
    pub longest: i32,
}

impl Standing {
    /// The cell before the door. Nothing promises that one can stand there.
    pub fn front(&self) -> Cell {
        Cell::new(self.door.x + self.out.0, self.door.y + self.out.1)
    }
}

/// How each building of the land is built, and which cells each covers.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub(super) struct Buildings {
    built: BTreeMap<EntityId, (Standing, Building)>,
    over: BTreeMap<usize, EntityId>,
}

impl Buildings {
    /// The one over the cell with this index.
    pub(super) fn over(&self, i: usize) -> Option<&Standing> {
        self.over.get(&i).map(|id| &self.built[id].0)
    }
}

/// Why buildings do not stand on a land.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(in crate::explore) enum Misfit {
    /// It is used for what no building of its role is, by the definitions of this build.
    Use,
    /// It is not where the land has it.
    Place,
}

/// The cells of the land a building covers.
pub(in crate::explore) fn covered(building: &Building) -> impl Iterator<Item = Cell> {
    let at = building.at;
    let ground = building.storeys.iter().take(1);
    ground.flat_map(move |storey| {
        let cells = storey.plan.cells();
        cells.map(move |c| Cell::new(at.x + c.x, at.y + c.y))
    })
}

/// The cell of the land with the door to the outside and the way out of it, unless there is another
/// number of them than one.
pub(in crate::explore) fn way_in(building: &Building) -> Option<(Cell, (i32, i32))> {
    let plan = &building.storeys.first()?.plan;
    let walls = plan.walls();
    let sides = [(0, -1), (-1, 0), (1, 0), (0, 1)];
    let all = plan.cells().flat_map(|cell| sides.map(|side| (cell, side)));
    let mut doors = all.filter(|&(cell, (x, y))| {
        let next = Cell::new(cell.x + x, cell.y + y);
        !plan.covers(next) && walls.between(cell, next) == Some(Barrier::Door)
    });
    let (c, out) = doors.next()?;
    let door = Cell::new(
        building.at.x.checked_add(c.x)?,
        building.at.y.checked_add(c.y)?,
    );
    doors.next().is_none().then_some((door, out))
}

impl Area {
    /// Puts up the buildings of the land, each at the place with this ID, and one at every place
    /// that is a building's. Where the land says
    /// something of a building as well, both have to agree: the place is at the door, the land is
    /// marked as built on and is level under all of it.
    pub(in crate::explore) fn raise(
        &mut self,
        buildings: impl IntoIterator<Item = (EntityId, Building)>,
    ) -> Result<(), Misfit> {
        let mut all = Buildings::default();
        for (id, building) in buildings {
            if self.index(building.at).is_none() {
                return Err(Misfit::Place);
            }
            let Some(SiteRole::Building { settlement, role }) = self.role(id) else {
                return Err(Misfit::Place);
            };
            let uses = &SHIPPED.houses.get(house::kind(role)).exteriors;
            if !uses.iter().any(|name| name.as_str() == building.purpose) {
                return Err(Misfit::Use);
            }
            let (door, out) = way_in(&building).ok_or(Misfit::Place)?;
            let nth = self.places.binary_search_by_key(&id, |p| p.id);
            let place = &self.places[nth.map_err(|_| Misfit::Place)?];
            if place.position.cell() != door {
                return Err(Misfit::Place);
            }
            let mut floor = BTreeSet::new();
            let (mut min_x, mut max_x) = (i32::MAX, i32::MIN);
            let (mut min_y, mut max_y) = (i32::MAX, i32::MIN);
            for cell in covered(&building) {
                let i = self.index(cell).ok_or(Misfit::Place)?;
                let c = self.corners(cell).ok_or(Misfit::Place)?;
                floor.extend([c.nw, c.ne, c.sw, c.se]);
                if self.tiles[i].feature != Some(Feature::House) || all.over.insert(i, id).is_some()
                {
                    return Err(Misfit::Place);
                }
                min_x = min_x.min(cell.x);
                max_x = max_x.max(cell.x);
                min_y = min_y.min(cell.y);
                max_y = max_y.max(cell.y);
            }
            let has_porch = building.look.get("porch").is_some_and(|v| !v.is_null());
            let longest = noticing::building(
                max_x - min_x + 1,
                max_y - min_y + 1,
                building.storeys.len() as i32,
                out,
                has_porch,
            );
            let standing = Standing {
                id,
                settlement,
                role,
                door,
                out,
                longest,
            };
            let again = all.built.insert(id, (standing, building)).is_some();
            if floor.len() != 1 || again {
                return Err(Misfit::Place);
            }
        }
        let is_building = |role: &&SiteRole| matches!(role, SiteRole::Building { .. });
        if self.roles.values().filter(is_building).count() != all.built.len() {
            return Err(Misfit::Place);
        }
        self.buildings = Arc::new(all);
        self.index_standing();
        Ok(())
    }

    /// Every building, in the order of their IDs.
    pub(in crate::explore) fn buildings(&self) -> impl Iterator<Item = Standing> + '_ {
        self.buildings.built.values().map(|(standing, _)| *standing)
    }

    pub(in crate::explore) fn building(&self, id: EntityId) -> Option<(&Standing, &Building)> {
        let (standing, building) = self.buildings.built.get(&id)?;
        Some((standing, building))
    }

    /// The building over a cell.
    pub(in crate::explore) fn building_over(&self, cell: Cell) -> Option<&Standing> {
        self.buildings.over(self.index(cell)?)
    }

    /// How each building is built, in the order of their IDs.
    pub(in crate::explore) fn built(&self) -> impl Iterator<Item = (EntityId, &Building)> {
        self.buildings.built.iter().map(|(&id, (_, b))| (id, b))
    }
}

/// Level grass, `wide` by `high` cells, with the places of these buildings of a town, and how each
/// is built: its use, its north-west cell, its front and what is drawn for it.
#[cfg(test)]
pub(in crate::explore) fn level_town(
    (wide, high): (i32, i32),
    houses: &[(BuildingRole, Cell, goccha_map::Facing, u64)],
) -> (Area, Vec<(EntityId, Building)>) {
    let grass = Tile {
        ground: Ground::Grass,
        feature: None,
    };
    let mut tiles = vec![grass; (wide * high) as usize];
    let (mut places, mut roles, mut all) = (Vec::new(), BTreeMap::new(), Vec::new());
    for (&(role, at, front, draw), id) in houses.iter().zip((1..).map(EntityId)) {
        let house = SHIPPED.houses.get(house::kind(role));
        let built = house::build(house, at, front, draw, &SHIPPED.known).unwrap();
        for cell in covered(&built) {
            tiles[(cell.y * wide + cell.x) as usize].feature = Some(Feature::House);
        }
        places.push(Place {
            id,
            kind: EntityKind::Site,
            position: way_in(&built).unwrap().0.center(),
        });
        let settlement = Settlement::Town;
        roles.insert(id, SiteRole::Building { settlement, role });
        all.push((id, built));
    }
    let heights = vec![4; ((wide + 1) * (high + 1)) as usize];
    let area = Area::new(wide, high, tiles, heights, places, Cell::new(1, 1)).unwrap();
    (area.with_roles(roles), all)
}
