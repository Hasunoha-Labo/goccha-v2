//! Only remembered values cross this boundary. Rebuild search masks,
//! visibility, bounds and the latest delta from the same area and eye.
use super::*;
use crate::explore::MAX_HEIGHT_STEPS;

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(in crate::explore) struct Memory {
    radius: i32,
    far: i32,
    revision: u64,
    cells: Vec<(u64, LandView)>,
    places: Vec<(EntityId, EntityMemory)>,
}

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(in crate::explore) struct Memories {
    active: Memory,
    elsewhere: Vec<(Plane, Cell, Memory)>,
}

impl Memories {
    pub(in crate::explore) fn rebuild(
        self,
        surface: &Area,
        active: Plane,
        origin: Plane,
        eye: Cell,
        tick: u64,
    ) -> Option<Knowledge> {
        // Only a creature begins below ground, and it keeps the eyes it has.
        let traveller = origin == Plane::default();
        let below = |plane: Plane| traveller && plane != Plane::default();
        let mut k = self
            .active
            .rebuild(active.area(surface)?, eye, tick, below(active))?;
        for (plane, last_eye, memory) in self.elsewhere {
            if plane == active || k.elsewhere.contains_key(&plane) {
                return None;
            }
            let other = memory.rebuild(plane.area(surface)?, last_eye, tick, below(plane))?;
            k.elsewhere.insert(plane, other);
        }
        if active != origin && !k.elsewhere.contains_key(&origin) {
            return None;
        }
        Some(k)
    }
}

impl Knowledge {
    pub(in crate::explore) fn memories(&self) -> Memories {
        Memories {
            active: self.memory(),
            elsewhere: self
                .elsewhere
                .iter()
                .map(|(&plane, k)| (plane, k.eye.expect("previously visited"), k.memory()))
                .collect(),
        }
    }

    pub(in crate::explore) fn memory(&self) -> Memory {
        Memory {
            radius: self.sight.radius,
            far: self.far_radius,
            revision: self.revision,
            cells: self.land.records(),
            places: self.entities.iter().map(|(&id, &m)| (id, m)).collect(),
        }
    }
}

impl Memory {
    /// `below` for a floor a traveller remembers.
    ///
    /// How it sees from the next look on follows from the radius in the
    /// record and from where it is, and from nothing else: a floor recorded
    /// at the radius floors have now shows its walls, any other keeps its
    /// radius without them. Comparing footprints only tells which build
    /// recorded the cells in view. Never let it choose the sight: where both
    /// footprints are the same, reopening would change the journey.
    fn rebuild(mut self, area: &Area, eye: Cell, tick: u64, below: bool) -> Option<Knowledge> {
        let tuning = SurfaceTuning {
            sight_radius: self.radius,
            far_sight_radius: self.far,
            ..SurfaceTuning::STANDARD
        };
        tuning.validate_motion().ok()?;
        if !area.contains(eye) || self.revision == u64::MAX {
            return None;
        }
        // A scratch perception supplies only the current footprint. Never add
        // a newly noticed place or cell to a saved observer's history.
        let look = |sight| {
            let mut k = Knowledge::with_sight(area, sight, self.far);
            k.perceive(area, eye, tick);
            k
        };
        let surface = Sight::surface(tuning);
        let sight = if below && self.radius == Sight::BELOW.radius {
            Sight::BELOW
        } else {
            surface
        };
        let mut k = look(sight);
        let recorded = self.cells.iter().filter(|(_, v)| v.visible).count();
        if sight != surface && k.visible_list.len() != recorded {
            // An earlier build tuned to this radius recorded no walls.
            k = look(surface);
            k.sight = sight;
        }
        let mut current = std::mem::take(&mut k.entities);
        k.land = land::Land::new(area.height() as usize);
        k.latest.clear();
        k.revision = self.revision;
        // Land::update builds revision ranges in chronological order.
        self.cells
            .sort_unstable_by_key(|(rev, v)| (*rev, v.cell.y, v.cell.x));
        let mut visible = 0;
        for (rev, mut view) in self.cells {
            let cell = view.cell;
            let index = area.index(cell)?;
            let Corners { nw, ne, sw, se } = view.corners;
            if !(1..=self.revision).contains(&rev)
                || k.land.known(cell)
                || [nw, ne, sw, se].into_iter().any(|h| h > MAX_HEIGHT_STEPS)
            {
                return None;
            }
            view.visible = k.visible_list.binary_search(&index).is_ok();
            if view.visible {
                visible += 1;
                if view.tile != area.tile(cell)? || view.corners != area.corners(cell)? {
                    return None;
                }
            }
            k.low.x = k.low.x.min(cell.x);
            k.low.y = k.low.y.min(cell.y);
            k.high.x = k.high.x.max(cell.x);
            k.high.y = k.high.y.max(cell.y);
            k.land
                .update(area.width() as usize, cell, Some(view), rev, &mut k.latest);
            if rev != self.revision {
                k.latest.clear();
            }
        }
        if visible != k.visible_list.len() || k.latest.is_empty() {
            return None;
        }
        for (id, memory) in self.places {
            let i = area.places().binary_search_by_key(&id, |p| p.id).ok()?;
            let place = area.places()[i];
            if place.position != memory.position
                || place.kind != memory.kind
                || !k.land.known(memory.position.cell())
                || memory.last_seen_tick > tick
                || k.entities.insert(id, memory).is_some()
            {
                return None;
            }
            // A non-controlled walker may have last sampled land on an earlier tick.
            if let Some(now) = current.remove(&id)
                && now.detail != memory.detail
            {
                return None;
            }
        }
        current.is_empty().then_some(k)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::explore::fixture;

    #[test]
    fn invalid_land_or_place_history_is_rejected() {
        let area = fixture::frontier();
        let eye = area.start();
        let mut k = Knowledge::new(&area, SurfaceTuning::STANDARD);
        k.perceive(&area, eye, 0);
        let reject = |edit: fn(&mut Memory)| {
            let mut m = k.memory();
            edit(&mut m);
            assert!(m.rebuild(&area, eye, 0, false).is_none());
        };
        reject(|m| m.radius = i32::MAX);
        reject(|m| m.revision = u64::MAX);
        reject(|m| m.cells[0].0 = 0);
        reject(|m| m.cells[0].0 = 2);
        reject(|m| m.cells[0].1.cell.x = -1);
        reject(|m| m.cells.push(m.cells[0]));
        reject(|m| {
            m.cells.pop();
        });
        reject(|m| m.places.push(m.places[0]));
        reject(|m| m.places[0].1.last_seen_tick = 1);
        reject(|m| m.places.clear());
    }

    #[test]
    fn hidden_cell_keeps_its_old_tile_and_revision_until_rediscovery() {
        use crate::explore::Ground;
        let mut area = fixture::frontier();
        let start = area.start();
        let mut k = Knowledge::new(&area, SurfaceTuning::STANDARD);
        k.perceive(&area, start, 0);
        let away = Cell::new(30, 34);
        k.perceive(&area, away, 1);
        let before = k.land_since(0);
        assert!(before.iter().any(|v| v.cell == start && !v.visible));
        area.set_tile(
            start,
            Tile {
                ground: Ground::Rock,
                feature: None,
            },
        );
        let mut b = k.memory().rebuild(&area, away, 1, false).unwrap();
        assert_eq!(b.land_since(0), before);
        assert!(b.walkable(&area, start));
        for seen in [&mut k, &mut b] {
            seen.perceive(&area, Cell::new(start.x + 1, start.y), 2);
        }
        assert!(!b.walkable(&area, start));
        assert_eq!(b.land_since(2), k.land_since(2));
    }
}
