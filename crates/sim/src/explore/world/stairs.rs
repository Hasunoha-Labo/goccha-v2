use super::*;
use crate::explore::spatial::{Plane, clear_segment, within};
use crate::explore::{EntranceKind, Leads, SiteRole, Steps, Stone, WalkSteps};

/// How near its foot or its head the character has to stand to take a way.
pub const STAIRS_REACH: i32 = UNITS_PER_TILE;

/// A way off the floor the character is on, as far as they have seen it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Stair {
    pub at: Pos,
    pub leads: Leads,
    /// Whether it comes out above the ground, and not on another floor.
    pub outside: bool,
    /// None for a ladder, and for stairs that fill the one cell.
    pub steps: Option<Steps>,
    /// Present for steps one walks straight across without pressing a key.
    pub walk: Option<WalkSteps>,
}

pub(super) enum Passage {
    Way {
        plane: Plane,
        arrival: Pos,
        walk: Option<WalkSteps>,
    },
    /// Down through this entrance, into a place that nobody has been in.
    Unmade {
        entrance: EntityId,
        walk: Option<WalkSteps>,
    },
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
                            walk: way.walk,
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

    fn walk_of(&self, plane: Plane, id: EntityId) -> Option<WalkSteps> {
        if plane == Plane::default() {
            self.area.walk_steps(id)
        } else {
            plane.ways(&self.area).get(id.0 as usize - 1)?.walk
        }
    }

    /// Walked-steps geometry of the passage currently at hand, or None where a key is needed or no
    /// passage is in reach.
    pub fn passage_walk_steps(&self) -> Option<WalkSteps> {
        match self.passage().ok()? {
            Passage::Way { walk, .. } | Passage::Unmade { walk, .. } => walk,
        }
    }

    /// Walked-steps geometry of an already-observed passage entity on the current floor, or None.
    /// Above ground, stays None until the passage has been seen close enough to tell its kind.
    pub fn observed_walk_steps(&self, id: EntityId) -> Option<WalkSteps> {
        let plane = self.individuals.plane(self.control.0);
        if plane == Plane::default()
            && self
                .individuals
                .read_character(self.control.0, |_, _, k| k.entity_detail(id).is_none())
        {
            return None;
        }
        self.walk_of(plane, id)
    }

    fn way_passage(&self, plane: Plane, id: EntityId) -> Option<Passage> {
        let walk = self.walk_of(plane, id);
        if plane == Plane::default() && self.awaits_visit(id) {
            return Some(Passage::Unmade { entrance: id, walk });
        }
        let (plane, arrival) = plane.way(&self.area, id)?;
        Some(Passage::Way {
            plane,
            arrival,
            walk,
        })
    }

    fn resolve_passage(&mut self, passage: Passage) -> (Plane, Pos) {
        match passage {
            Passage::Way { plane, arrival, .. } => (plane, arrival),
            Passage::Unmade { entrance, .. } => {
                self.make_place(entrance);
                Plane::default()
                    .way(&self.area, entrance)
                    .expect("the way down it was dug by")
            }
        }
    }

    pub(super) fn passage(&self) -> Result<Passage, Rejected> {
        let id = self.control.0;
        let plane = self.individuals.plane(id);
        let area = self.current_area();
        self.individuals
            .read_character(id, |at, _, knowledge| {
                let reachable = |point| {
                    within(at, point, STAIRS_REACH)
                        && clear_segment(at, point, |c| !knowledge.clear_for_objects(area, c))
                };
                knowledge.visible_ways().find_map(|(way_id, point)| {
                    reachable(point).then(|| self.way_passage(plane, way_id))?
                })
            })
            .ok_or(Rejected::NoStairs)
    }

    pub(super) fn use_stairs(&mut self) -> Result<(), Rejected> {
        let passage = self.passage()?;
        let (plane, arrival) = self.resolve_passage(passage);
        let area = plane.area(&self.area).expect("validated passage");
        self.individuals
            .change_plane(self.control.0, plane, arrival, |from, knowledge| {
                knowledge.change_plane(from, plane, area, self.tuning);
                knowledge.perceive(area, arrival.cell(), self.tick);
            });
        self.refresh_objects();
        Ok(())
    }

    /// Move the controlled character across a visible walked-steps passage when `before -> after`
    /// crosses its threshold, keeping momentum and control.
    pub(super) fn step_across_passage(
        &mut self,
        before: Pos,
        after: Pos,
        had_travel: bool,
        events: &mut Vec<Event>,
    ) {
        if before == after || self.fallen() {
            return;
        }
        let id = self.control.0;
        let from_plane = self.individuals.plane(id);
        let crossed = self.individuals.read_character(id, |_, _, knowledge| {
            knowledge.visible_ways().find_map(|(way_id, point)| {
                let walk = self.walk_of(from_plane, way_id)?;
                let from_cell = point.cell();
                walk.crossed(from_cell, before, after)
                    .then(|| Some((from_cell, walk, self.way_passage(from_plane, way_id)?)))?
            })
        });
        let Some((from_cell, walk, passage)) = crossed else {
            return;
        };
        let (to_plane, base_arrival) = self.resolve_passage(passage);
        let to_area = to_plane.area(&self.area).expect("validated passage");
        let to_cell = base_arrival.cell();
        let landing = walk.landing(from_cell, to_cell, to_area, after);
        self.individuals
            .step_plane(id, to_plane, landing, |from, knowledge| {
                knowledge.change_plane(from, to_plane, to_area, self.tuning);
                knowledge.perceive(to_area, to_cell, self.tick);
            });
        self.disengage(id);
        let tick = self.tick;
        events.retain(|e| !matches!(e, Event::Reached { tick: t, .. } if *t == tick));
        events.push(Event::FloorChanged {
            tick,
            from: from_cell,
            to: to_cell,
            towards: walk.towards,
            shift: walk.shift,
            down: to_plane.floor < from_plane.floor,
        });
        if had_travel {
            events.push(Event::Reached {
                position: landing,
                tick,
            });
        }
    }
}

#[cfg(test)]
mod tests;
