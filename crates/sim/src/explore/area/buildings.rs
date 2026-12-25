//! What stands on the land and has a door. Whoever asks where a building is or how one gets in
//! asks here, never the place or the role it is saved by.
use super::*;
use crate::explore::surface::{BuildingRole, Settlement};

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
}

impl Standing {
    /// The cell before the door. Nothing promises that one can stand there.
    pub fn front(&self) -> Cell {
        Cell::new(self.door.x + self.out.0, self.door.y + self.out.1)
    }
}

impl Area {
    /// Every building, in the order of their IDs.
    pub(in crate::explore) fn buildings(&self) -> impl Iterator<Item = Standing> + '_ {
        self.places.iter().filter_map(|place| {
            let SiteRole::Building {
                settlement,
                role,
                frontage: out,
            } = self.role(place.id)?
            else {
                return None;
            };
            Some(Standing {
                id: place.id,
                settlement,
                role,
                door: place.position.cell(),
                out,
            })
        })
    }
}
