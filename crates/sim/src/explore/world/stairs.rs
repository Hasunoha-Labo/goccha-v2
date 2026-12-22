use super::*;
use crate::explore::spatial::{Plane, clear_segment, within};
use crate::explore::{EntranceKind, SiteRole};

pub(super) struct Passage {
    plane: Plane,
    arrival: Pos,
}

impl World {
    pub(super) fn current_area(&self) -> &Area {
        self.individuals
            .plane(self.control.0)
            .area(&self.area)
            .expect("live plane")
    }

    /// The return stair is known because the character arrived there.
    /// Surface entrances are reported through the usual place observations.
    pub fn return_stair(&self) -> Option<Pos> {
        let plane = self.individuals.plane(self.control.0);
        (plane.floor == -1).then(|| self.current_area().start().center())
    }

    /// The kind of place the character is below, or None above ground. They saw its
    /// entrance on the way down; no other place is told of.
    pub fn place_below(&self) -> Option<EntranceKind> {
        let exit = self.individuals.plane(self.control.0).exit(&self.area)?;
        match self.area.role(exit.id)? {
            SiteRole::Entrance(kind) => Some(kind),
            _ => None,
        }
    }

    pub(super) fn passage(&self) -> Result<Passage, Rejected> {
        let id = self.control.0;
        let plane = self.individuals.plane(id);
        let area = self.current_area();
        self.individuals
            .read_character(id, |at, _, knowledge| {
                let reachable = |point| {
                    within(at, point, UNITS_PER_TILE)
                        && clear_segment(at, point, |c| !knowledge.clear_for_objects(area, c))
                };
                if let Some(exit) = plane.exit(&self.area) {
                    return reachable(area.start().center()).then_some(Passage {
                        plane: Plane::default(),
                        arrival: exit.position,
                    });
                }
                knowledge.visible_entrances().find_map(|(id, point)| {
                    if !reachable(point) {
                        return None;
                    }
                    let plane = Plane::below(id);
                    Some(Passage {
                        plane,
                        arrival: plane.area(area)?.start().center(),
                    })
                })
            })
            .ok_or(Rejected::NoStairs)
    }

    pub(super) fn use_stairs(&mut self) -> Result<(), Rejected> {
        let Passage { plane, arrival } = self.passage()?;
        let area = plane.area(&self.area).expect("validated passage");
        self.individuals
            .change_plane(self.control.0, plane, arrival, |from, knowledge| {
                knowledge.change_plane(from, plane, area, self.tuning);
                knowledge.perceive(area, arrival.cell(), self.tick);
            });
        self.refresh_objects();
        Ok(())
    }
}

#[cfg(test)]
mod tests;
