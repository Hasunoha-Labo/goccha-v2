use super::*;
use crate::explore::spatial::{Plane, clear_segment, within};
use crate::explore::{EntranceKind, Leads, SiteRole, Steps, Stone};

/// A way off the floor the character is on, as far as they have seen it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Stair {
    pub at: Pos,
    pub leads: Leads,
    /// Whether it comes out above the ground, and not on another floor.
    pub outside: bool,
    /// None for a ladder, and for stairs that fill the one cell.
    pub steps: Option<Steps>,
}

pub(super) enum Passage {
    Way {
        plane: Plane,
        arrival: Pos,
    },
    /// Down through this entrance, into a place that nobody has been in.
    Unmade(EntityId),
}

impl World {
    pub(super) fn current_area(&self) -> &Area {
        self.individuals
            .plane(self.control.0)
            .area(&self.area)
            .expect("live plane")
    }

    /// The stairs and ladders of a floor below that the character has seen, of which the one
    /// they arrived by is always one. Surface entrances are reported through the usual place
    /// observations.
    pub fn stairs(&self) -> Vec<Stair> {
        let plane = self.individuals.plane(self.control.0);
        let ways = plane.ways(&self.area);
        self.individuals
            .read_character(self.control.0, |_, _, knowledge| {
                let known = knowledge.known_stairs();
                known
                    .map(|(id, at)| {
                        let way = ways[id.0 as usize - 1];
                        Stair {
                            at,
                            leads: way.leads,
                            outside: way.to == Plane::default(),
                            steps: way.steps,
                        }
                    })
                    .collect()
            })
    }

    /// The seen way back towards the ground, or None above it.
    pub fn return_stair(&self) -> Option<Pos> {
        let mut stairs = self.stairs().into_iter();
        stairs.find(|s| s.leads == Leads::Up).map(|s| s.at)
    }

    /// The kind of place the character is below, or None above ground. They saw its
    /// entrance on the way down; no other place is told of.
    pub fn place_below(&self) -> Option<EntranceKind> {
        self.kind_of(self.individuals.plane(self.control.0))
    }

    pub(super) fn kind_of(&self, plane: Plane) -> Option<EntranceKind> {
        let exit = plane.exit(&self.area)?;
        match self.area.role(exit.id)? {
            SiteRole::Entrance(kind) => Some(kind),
            _ => None,
        }
    }

    /// What the wall at `cell` of the floor the character is on is, once they have seen it.
    pub fn stone_at(&self, cell: Cell) -> Option<Stone> {
        let plane = self.individuals.plane(self.control.0);
        let area = self.current_area();
        let seen = self
            .individuals
            .read_character(self.control.0, |_, _, knowledge| {
                knowledge.known(area, cell)
            });
        seen.then(|| plane.stone(&self.area, cell))?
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
                knowledge.visible_ways().find_map(|(id, point)| {
                    if !reachable(point) {
                        return None;
                    }
                    if plane == Plane::default() && self.awaits_visit(id) {
                        return Some(Passage::Unmade(id));
                    }
                    let (plane, arrival) = plane.way(&self.area, id)?;
                    Some(Passage::Way { plane, arrival })
                })
            })
            .ok_or(Rejected::NoStairs)
    }

    pub(super) fn use_stairs(&mut self) -> Result<(), Rejected> {
        let (plane, arrival) = match self.passage()? {
            Passage::Way { plane, arrival } => (plane, arrival),
            Passage::Unmade(entrance) => {
                self.make_place(entrance);
                let way = Plane::default().way(&self.area, entrance);
                way.expect("the way down it was dug by")
            }
        };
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
