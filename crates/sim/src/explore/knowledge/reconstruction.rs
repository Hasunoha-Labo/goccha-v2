//! Only remembered values cross this boundary. Rebuild search masks,
//! visibility, bounds and the latest delta from the same area and eye.
use super::*;
use crate::explore::MAX_HEIGHT_STEPS;

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(in crate::explore) struct Memory {
    radius: i32,
    far: i32,
    by_size: bool,
    revision: u64,
    cells: Vec<(u64, LandView)>,
    /// Known cells only ever noticed from afar, in row-major order.
    afar: Vec<Cell>,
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
            by_size: self.sight.by_size,
            revision: self.revision,
            cells: self.land.records(),
            afar: self.land.afar(),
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
        if !area.contains(eye)
            || self.revision == u64::MAX
            || self
                .afar
                .windows(2)
                .any(|w| (w[0].y, w[0].x) >= (w[1].y, w[1].x))
        {
            return None;
        }
        // A scratch perception supplies only the current footprint. Never add
        // a newly noticed place or cell to a saved observer's history.
        let look = |sight| {
            let mut k = Knowledge::with_sight(area, sight, self.far);
            k.perceive(area, eye, tick);
            k
        };
        let surface = Sight {
            by_size: self.by_size,
            ..Sight::surface(tuning)
        };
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
        let current_far = std::mem::take(&mut k.far_visible);
        let mut current = std::mem::take(&mut k.entities);
        k.land = land::Land::new(area.height() as usize);
        k.latest.clear();
        k.revision = self.revision;
        k.looked = self.revision;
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
            let near = self
                .afar
                .binary_search_by_key(&(cell.y, cell.x), |c| (c.y, c.x))
                .is_err();
            view.visible = k.visible_list.binary_search(&index).is_ok();
            if view.visible {
                visible += 1;
                if view.tile != area.tile(cell)?
                    || view.corners != area.corners(cell)?
                    || (!near && current_far.binary_search(&index).is_err())
                {
                    return None;
                }
                if !near {
                    k.far_visible.push(index);
                }
            }
            k.extent.take(cell);
            k.land.update(
                area.width() as usize,
                cell,
                Some(view),
                rev,
                &mut k.latest,
                near,
            );
            if rev != self.revision {
                k.latest.clear();
            }
        }
        if visible != k.visible_list.len() || k.latest.is_empty() || k.land.afar() != self.afar {
            return None;
        }
        sort_visible(&mut k.far_visible);
        for (id, memory) in self.places {
            let i = area.places().binary_search_by_key(&id, |p| p.id).ok()?;
            let place = area.places()[i];
            if place.position != memory.position
                || place.kind != memory.kind
                || !match area.building(id) {
                    // Any of its walls, and both its door and front seen close by once it is known what it is for.
                    Some((standing, building)) => {
                        covered(building).any(|c| k.land.known(c))
                            && (memory.detail.is_none()
                                || (k.land.is_near(standing.door)
                                    && k.land.is_near(standing.front())))
                    }
                    None => k.land.known(memory.position.cell()),
                }
                || memory.last_seen_tick > tick
                || k.entities.insert(id, memory).is_some()
            {
                return None;
            }
            if let Some((_, building)) = area.building(id) {
                k.take_up(area, covered(building));
            }
            // A non-controlled walker may have last sampled land on an earlier tick.
            // A look from too far to tell a role says nothing against one told before.
            if let Some(now) = current.remove(&id)
                && now.detail.is_some_and(|role| memory.detail != Some(role))
            {
                return None;
            }
        }
        let unseen = |(id, building): (EntityId, _)| {
            k.entities.contains_key(&id) || !covered(building).any(|c| k.land.known(c))
        };
        (current.is_empty() && area.built().all(unseen)).then_some(k)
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
        let reject = |edit: &dyn Fn(&mut Memory)| {
            let mut m = k.memory();
            edit(&mut m);
            assert!(m.rebuild(&area, eye, 0, false).is_none());
        };
        reject(&|m| m.radius = i32::MAX);
        reject(&|m| m.revision = u64::MAX);
        reject(&|m| m.cells[0].0 = 0);
        reject(&|m| m.cells[0].0 = 2);
        reject(&|m| m.cells[0].1.cell.x = -1);
        reject(&|m| m.cells.push(m.cells[0]));
        reject(&|m| {
            m.cells.pop();
        });
        reject(&|m| m.places.push(m.places[0]));
        reject(&|m| m.places[0].1.last_seen_tick = 1);
        reject(&|m| m.places.clear());
        reject(&|m| {
            m.afar.push(eye);
            m.afar.sort_by_key(|c| (c.y, c.x));
        });
        reject(&|m| m.afar.push(Cell::new(999, 999)));
        reject(&|m| m.afar = vec![eye, eye]);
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

    /// #98: a walk takes up records in the order the land is first seen in, and a load in the order
    /// it last changed in. Both have to answer everything alike, now and later on.
    #[test]
    fn a_walk_and_its_save_remember_the_same_land_in_whatever_order_they_keep_it() {
        use crate::explore::{RegionInput, tests::support::Lcg};
        let tuning = SurfaceTuning::for_radius(128);
        let mut kept_otherwise = 0;
        for seed in 1..=4 {
            let area = RegionInput::from_seed(seed, tuning).surface(seed).unwrap();
            let mut rng = Lcg(seed);
            let mut k = if seed % 2 == 0 {
                Knowledge::of_traveller(&area, tuning)
            } else {
                Knowledge::new(&area, tuning)
            };
            let (mut eye, mut way) = (area.start(), Cell::new(1, 0));
            for tick in 0..240 {
                k.perceive(&area, eye, tick);
                if tick % 8 == 0 {
                    way = Cell::new(rng.below(7) as i32 - 3, rng.below(7) as i32 - 3);
                }
                let next = Cell::new(eye.x + way.x, eye.y + way.y);
                if area.walkable(next) {
                    eye = next;
                }
                if tick % 40 != 39 {
                    continue;
                }
                let memory = k.memory();
                let cells = memory.cells.clone();
                let afar = memory.afar.clone();
                let mut b = memory
                    .rebuild(&area, k.eye.unwrap(), tick, false)
                    .expect("a save");
                kept_otherwise += u32::from(!b.land.kept_like(&k.land));
                assert!(b.land == k.land);
                assert_eq!(b.far_visible, k.far_visible);
                // Nor is any other land taken for it: with one cell remembered otherwise, or changed
                // at another time.
                let of = |cells: &[(u64, LandView)], afar: &[Cell]| {
                    let mut land = land::Land::new(area.height() as usize);
                    for &(rev, view) in cells {
                        let width = area.width() as usize;
                        let near = !afar.contains(&view.cell);
                        land.update(width, view.cell, Some(view), rev, &mut Vec::new(), near);
                    }
                    land
                };
                assert!(of(&cells, &afar) == k.land);
                let i = rng.below(cells.len() as u64) as usize;
                for edit in [
                    |(_, view): &mut (u64, LandView)| view.visible = !view.visible,
                    |(rev, _): &mut (u64, LandView)| *rev += 1,
                ] {
                    let mut other = cells.clone();
                    edit(&mut other[i]);
                    assert!(of(&other, &afar) != k.land, "cell {i}");
                }
                let whole = k.revision;
                let mut a = k.clone();
                for tick in tick + 1..tick + 4 {
                    for seen in [&mut a, &mut b] {
                        seen.perceive(&area, eye, tick);
                    }
                    assert!(a.land == b.land);
                }
                for since in 0..=whole + 1 {
                    assert_eq!(a.land_since(since), b.land_since(since), "since {since}");
                }
                for y in 0..area.height() {
                    for x in 0..area.width() {
                        let cell = Cell::new(x, y);
                        assert_eq!(a.land.at(cell), b.land.at(cell));
                        assert_eq!(a.land.known(cell), b.land.known(cell));
                        assert_eq!(a.land.is_near(cell), b.land.is_near(cell));
                        assert_eq!(a.land.blocked(cell), b.land.blocked(cell));
                    }
                }
                let stops = |k: &Knowledge| {
                    k.land
                        .stops(k.extent.low, k.extent.high)
                        .collect::<Vec<_>>()
                };
                assert_eq!(stops(&a), stops(&b));
            }
        }
        assert!(
            kept_otherwise > 0,
            "no walk that tells the two orders apart"
        );
    }

    /// Seen from afar, close by and from afar again: only the close look tells what it is, and
    /// neither the last look nor a save takes it back.
    #[test]
    fn a_role_outlasts_a_farther_look_and_the_save() {
        let area = fixture::frontier();
        let id = {
            let mut all = area.places().iter();
            all.find(|p| p.kind == EntityKind::Landmark).unwrap().id
        };
        let area = area.with_roles(BTreeMap::from([(id, SiteRole::Memorial)]));
        let place = area.places().iter().find(|p| p.id == id).unwrap();
        let (afar, close) = (area.start(), place.position.cell());
        let mut k = Knowledge::new(&area, SurfaceTuning::STANDARD);
        for (tick, eye, told, near, emits_delta) in [
            (0, afar, None, false, true),
            (1, close, Some(SiteRole::Memorial), true, true),
            (2, afar, Some(SiteRole::Memorial), true, false),
        ] {
            let rev_before = k.revision;
            k.perceive(&area, eye, tick);
            let seen = k.entities().into_iter().find(|e| e.id == id).unwrap();
            assert_eq!((seen.visible, seen.detail), (true, told), "tick {tick}");
            assert_eq!(k.land.is_near(close), near, "tick {tick}");
            let delta = k.land_since(rev_before);
            assert_eq!(
                delta.iter().any(|v| v.cell == close),
                emits_delta,
                "tick {tick}"
            );
            let back = k.memory().rebuild(&area, eye, tick, false).expect("a save");
            assert_eq!(
                (&back.land, &back.far_visible, back.entities()),
                (&k.land, &k.far_visible, k.entities()),
                "tick {tick}"
            );
        }
        // What stands close by is never remembered as something else, or as nothing.
        k.perceive(&area, close, 3);
        assert!(k.memory().rebuild(&area, close, 3, false).is_some());
        for wrong in [None, Some(SiteRole::Cairn)] {
            let mut m = k.memory();
            let place = m.places.iter_mut().find(|(i, _)| *i == id).unwrap();
            place.1.detail = wrong;
            assert!(m.rebuild(&area, close, 3, false).is_none(), "{wrong:?}");
        }
    }

    #[test]
    fn a_building_role_in_a_save_needs_its_front_seen_close_by() {
        use crate::explore::area::level_town;
        use crate::explore::surface::{BuildingRole, Settlement};
        use goccha_map::Facing;

        let role = BuildingRole::GeneralStore;
        let (mut area, built) = level_town((44, 44), &[(role, Cell::new(26, 18), Facing::West, 0)]);
        area.raise(built.clone()).unwrap();
        let id = built[0].0;
        let standing = *area.building(id).unwrap().0;
        let far = Cell::new(5, 20);
        let mut k = Knowledge::of_traveller(&area, SurfaceTuning::STANDARD);
        k.perceive(&area, far, 0);
        assert!(
            k.entities()
                .iter()
                .any(|e| e.id == id && e.detail.is_none())
        );
        assert!(k.memory().rebuild(&area, far, 0, false).is_some());

        // Claiming the role when front() is unknown or only marked afar must be rejected.
        let mut claimed = k.memory();
        let entry = claimed.places.iter_mut().find(|(i, _)| *i == id).unwrap();
        entry.1.detail = Some(SiteRole::Building {
            settlement: Settlement::Town,
            role,
        });
        assert!(claimed.clone().rebuild(&area, far, 0, false).is_none());

        // Even if front() somehow sits in known land as afar, the role is still rejected.
        let front = standing.front();
        claimed.cells.push((
            claimed.revision,
            LandView {
                cell: front,
                tile: area.tile(front).unwrap(),
                corners: area.corners(front).unwrap(),
                visible: false,
            },
        ));
        claimed.afar.push(front);
        claimed.afar.sort_by_key(|c| (c.y, c.x));
        assert!(claimed.clone().rebuild(&area, far, 0, false).is_none());
    }
}
