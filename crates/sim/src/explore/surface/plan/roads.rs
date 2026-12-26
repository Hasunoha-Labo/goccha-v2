use super::*;
use std::collections::VecDeque;

pub(super) fn line(a: Cell, b: Cell) -> impl Iterator<Item = Cell> {
    let dx = (b.x - a.x).signum();
    let dy = (b.y - a.y).signum();
    (0..=(a.x - b.x).abs())
        .map(move |i| Cell::new(a.x + i * dx, a.y))
        .chain((1..=(a.y - b.y).abs()).map(move |i| Cell::new(b.x, a.y + i * dy)))
}

// Sample a quadratic bend by distance along a four-connected path.
// The bow is bounded by the shorter leg so horizontal progress per
// sample stays in [0, 1]. The remaining progress is vertical.
fn bend(from: Cell, to: Cell, bow: i32) -> Vec<Cell> {
    let dx = to.x - from.x;
    let dy = to.y - from.y;
    let n = i64::from(dx.abs() + dy.abs());
    let shift = i64::from(dx.abs().min(dy.abs()) * bow);
    let scale = i64::from(T::ROUTE_SAMPLES) * n;
    (0..=n)
        .map(|i| {
            let x =
                (i * (i64::from(dx.abs()) * scale + shift * (n - i)) + n * scale / 2) / (n * scale);
            Cell::new(
                from.x + dx.signum() * x as i32,
                from.y + dy.signum() * (i - x) as i32,
            )
        })
        .collect()
}

impl Plan {
    pub(super) fn road(&mut self, c: Cell, ground: Ground) {
        let tile = self.tile(c);
        if tile.ground == Ground::Water {
            if tile.feature.is_none() {
                self.site(c, SiteRole::Ford, Some(Feature::Stones));
                self.roads.push(c);
            }
        } else if !tile.ground.is_road() {
            if tile.ground != Ground::Dirt {
                self.roads.push(c);
            }
            self.paint(c, ground, tile.feature);
        }
    }
    /// A road goes on over the stones of a ford.
    pub(super) fn on_road(&self, c: Cell) -> bool {
        let tile = self.tile(c);
        tile.ground.is_road() || tile.feature == Some(Feature::Stones)
    }
    pub(super) fn routable(&self, c: Cell) -> bool {
        self.passable(c) && self.clear(c)
    }
    /// Nothing stands in the way there.
    fn clear(&self, c: Cell) -> bool {
        let tile = self.tile(c);
        tile.ground != Ground::Rock
            && !tile.feature.is_some_and(Feature::blocks_walking)
            && tile.feature != Some(Feature::Entrance)
    }
    fn cost(&self, path: &[Cell]) -> Option<i32> {
        let mut total = 0;
        for pair in path.windows(2) {
            let (a, b) = (pair[0], pair[1]);
            if !self.routable(b) {
                return None;
            }
            let tile = self.tile(b);
            total += match tile.ground {
                ground if ground.is_road() || ground == Ground::Dirt => T::REUSE_COST,
                Ground::Water if tile.feature.is_none() => T::CROSSING_COST,
                _ => T::ROAD_COST,
            } + (self.height(b) - self.height(a)).max(0) * T::CLIMB_COST;
        }
        Some(total)
    }
    pub(super) fn nearest(&self, to: Cell) -> Cell {
        *self
            .roads
            .iter()
            .filter(|&&c| self.vacant(c))
            .min_by_key(|&&c| c.distance_squared(to))
            .unwrap()
    }
    // Start long branches on an open stretch of the existing road.
    // Leaving its side before bending keeps the new arm from running
    // alongside the parent road, turning a fork into a block of paving.
    fn turnout(&self, near: Cell, to: Cell) -> Option<(Cell, Cell)> {
        let lead = T::ROAD_LEAD;
        let clear = 2 * lead;
        let reach = (self.t.walking_tiles(self.t.destination_visible_seconds) / 2).max(clear);
        if near.distance_squared(to) <= i64::from(reach).pow(2) {
            return None;
        }
        let road = |c: Cell| self.inside(c, 0) && self.on_road(c);
        let mut candidates: Vec<_> = self
            .roads
            .iter()
            .copied()
            .filter(|&c| {
                c.distance_squared(near) <= i64::from(reach).pow(2)
                    && self.tile(c).ground.is_road()
                    && !self.sites.contains_key(&c)
            })
            .collect();
        candidates.sort_by_key(|c| c.distance_squared(to));
        for c in candidates {
            let mut arms = AXES
                .into_iter()
                .map(|d| offset(c, d, 1, 0))
                .filter(|&n| road(n));
            let (Some(a), Some(b), None) = (arms.next(), arms.next(), arms.next()) else {
                continue;
            };
            let open_arm = |mut at: Cell| {
                let mut prev = c;
                for _ in 1..clear {
                    let mut next = AXES
                        .into_iter()
                        .map(|d| offset(at, d, 1, 0))
                        .filter(|&n| n != prev && road(n));
                    let (Some(n), None) = (next.next(), next.next()) else {
                        return false;
                    };
                    prev = at;
                    at = n;
                }
                true
            };
            if !open_arm(a) || !open_arm(b) {
                continue;
            }
            let direction = AXES
                .into_iter()
                .filter(|&d| {
                    let end = offset(c, d, lead, 0);
                    end.distance_squared(to) < c.distance_squared(to)
                        && (1..=lead).all(|i| (-1..=1).all(|j| self.free(offset(c, d, i, j))))
                })
                .min_by_key(|&d| offset(c, d, lead, 0).distance_squared(to));
            if let Some(d) = direction {
                return Some((c, offset(c, d, lead, 0)));
            }
        }
        None
    }
    // A side exit followed immediately by a run along the parent makes
    // a square hook. Keep two steps of clearance, then spread the last
    // lateral step over the turn. Never move a crossing or pay more.
    fn round_exit(&self, path: &mut [Cell]) {
        let lead = T::ROAD_LEAD as usize;
        if path.len() <= 2 * lead + 1 {
            return;
        }
        let corner = path[lead];
        let before = path[lead - 1];
        let after = path[lead + 1];
        let along = (after.x - corner.x, after.y - corner.y);
        if before.x == after.x
            || before.y == after.y
            || path[2 * lead + 1] != offset(corner, along, T::ROAD_LEAD + 1, 0)
        {
            return;
        }
        // A house may leave room for just the first step inside the bend.
        let old = &mut path[lead - 1..=lead + 2];
        let inside = offset(before, along, 1, 0);
        for next in [offset(before, along, 2, 0), after] {
            let turn = [before, inside, next, old[3]];
            // Do not add or remove a connection to another street.
            let clear = |&c: &Cell| {
                self.free(c)
                    && AXES.iter().all(|&d| {
                        let tile = self.tile(offset(c, d, 1, 0));
                        !tile.ground.is_road()
                            && tile.ground != Ground::Dirt
                            && tile.feature != Some(Feature::Stones)
                    })
            };
            if old.iter().chain(&turn).all(clear)
                && let (Some(new), Some(previous)) = (self.cost(&turn), self.cost(old))
                && new <= previous
            {
                old.copy_from_slice(&turn);
                break;
            }
        }
    }

    // Compare both orientations of each bend, charging less for existing
    // tracks. The connected network is the source of every new branch.
    pub(super) fn connect(&mut self, to: Cell, ground: Ground) {
        let from = self.nearest(to);
        if from == to {
            return;
        }
        let (junction, from) = if ground.is_road() {
            self.turnout(from, to).unwrap_or((from, from))
        } else {
            (from, from)
        };
        let mut best = None;
        for bow in -T::ROUTE_SAMPLES..=T::ROUTE_SAMPLES {
            let path = bend(from, to, bow);
            if let Some(cost) = self.cost(&path)
                && best.as_ref().is_none_or(|&(old, _)| cost < old)
            {
                best = Some((cost, path));
            }
            if from.x == to.x || from.y == to.y {
                break;
            }
        }
        if let Some((_, mut path)) = best {
            if junction != from {
                path.splice(..1, line(junction, from));
                self.round_exit(&mut path);
            }
            for c in path {
                self.road(c, ground);
            }
        } else {
            for c in self.detour(to) {
                self.road(c, ground);
            }
        }
    }
    // Packed lots may obstruct every sampled bend. Search outwards until
    // meeting any existing branch, preserving every occupied site.
    fn detour(&self, to: Cell) -> Vec<Cell> {
        let mut q = VecDeque::from([to]);
        let mut previous = BTreeMap::from([(to, to)]);
        while let Some(c) = q.pop_front() {
            if self.on_road(c) || self.tile(c).ground == Ground::Dirt {
                let mut path = vec![c];
                let mut here = c;
                while here != to {
                    here = previous[&here];
                    path.push(here);
                }
                return path;
            }
            for d in AXES {
                let n = offset(c, d, 1, 0);
                if self.inside(n, 0) && self.routable(n) && !previous.contains_key(&n) {
                    previous.insert(n, c);
                    q.push_back(n);
                }
            }
        }
        unreachable!("all lots have open frontage")
    }
    /// Open grass, or the paving of a street, but not before a door.
    fn takes_a_sign(&self, c: Cell) -> bool {
        let door = |d| {
            let role = self.sites.get(&offset(c, d, 1, 0));
            matches!(role, Some(SiteRole::Building { .. }))
        };
        match self.tile(c).ground {
            Ground::Grass => self.vacant(c),
            Ground::Footway => !AXES.into_iter().any(door),
            _ => false,
        }
    }
    pub(super) fn signposts(&mut self) -> Result<(), RegionError> {
        let near = i64::from(self.t.sight_radius).pow(2);
        let far = i64::from(self.t.planned_sight_radius).pow(2);
        let mut tall: Vec<_> = self
            .sites
            .keys()
            .copied()
            .filter(|&c| self.tile(c).feature == Some(Feature::Landmark))
            .collect();
        for i in 0..self.roads.len() {
            let c = self.roads[i];
            let branches = AXES
                .iter()
                .filter(|&&d| {
                    let n = offset(c, d, 1, 0);
                    self.inside(n, 0) && self.on_road(n) && !self.widens(n)
                })
                .count();
            if branches < 3
                || tall
                    .iter()
                    .any(|&at| (near + 1..=far).contains(&c.distance_squared(at)))
            {
                continue;
            }
            // Roads often occupy the entire cardinal ray at a junction.
            // Search the annulus, including the land between branches.
            let max = self.t.planned_sight_radius.min(self.side);
            let at = (1..=max)
                .rev()
                .flat_map(|i| (-i..i).flat_map(move |j| AXES.map(|d| offset(c, d, i, j))))
                .find(|&at| {
                    (near + 1..=far).contains(&c.distance_squared(at))
                        && self.inside(at, 0)
                        && !self.sites.contains_key(&at)
                        && self.takes_a_sign(at)
                        && self.tile(at).feature.is_none()
                        && at.distance_squared(self.start) > near
                        && AXES.iter().all(|&d| {
                            let n = offset(at, d, 1, 0);
                            !self.inside(n, 0)
                                || AXES.iter().any(|&dir| {
                                    let other = offset(n, dir, 1, 0);
                                    self.inside(other, 0)
                                        && other != at
                                        && self.clear(other)
                                        && self.tile(other).ground != Ground::Water
                                })
                        })
                        && AXES.iter().any(|&d| {
                            let n = offset(at, d, 1, 0);
                            self.inside(n, 0)
                                && self.clear(n)
                                && self.tile(n).ground != Ground::Water
                        })
                })
                .ok_or(RegionError::Layout)?;
            self.site(at, SiteRole::Waymark, Some(Feature::Landmark));
            tall.push(at);
        }
        Ok(())
    }
}

#[test]
fn bends_stay_connected_in_every_direction() {
    let start = Cell::new(0, 0);
    for end in [
        Cell::new(1, 0),
        Cell::new(5, -9),
        Cell::new(-32, 32),
        Cell::new(-1, -768),
        Cell::new(1535, 1535),
    ] {
        for bow in -T::ROUTE_SAMPLES..=T::ROUTE_SAMPLES {
            let path = bend(start, end, bow);
            assert_eq!(path.first(), Some(&start));
            assert_eq!(path.last(), Some(&end));
            assert_eq!(path.len() as i32, 1 + end.x.abs() + end.y.abs());
            assert!(path.windows(2).all(|w| w[0].distance_squared(w[1]) == 1));
        }
    }
}
