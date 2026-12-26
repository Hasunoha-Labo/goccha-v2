//! Work on the final walking graph, after all blocking features. The
//! only cliffs are the four rock cells sharing a dressed crag vertex.
use super::*;
use crate::explore::travel::{PLAN_RADIUS_UNITS, sweep_clear};
use crate::explore::{Command, Event, MAX_TICKS_PER_ADVANCE, TICK_MICROS, TICKS_PER_SECOND};
use std::collections::VecDeque;

#[cfg(test)]
mod tests;

impl Plan {
    pub(super) fn cell(&self, i: usize) -> Cell {
        Cell::new(i as i32 % self.side, i as i32 / self.side)
    }
    fn open(&self, i: usize) -> bool {
        let t = self.tiles[i];
        t.feature == Some(Feature::Stones)
            || (t.ground.walkable() && !t.feature.is_some_and(Feature::blocks_walking))
    }
    fn neighbours(&self, i: usize) -> impl Iterator<Item = usize> {
        let side = self.side as usize;
        let x = i % side;
        [
            i.wrapping_sub(side),
            i + side,
            if x == 0 { usize::MAX } else { i - 1 },
            if x + 1 == side { usize::MAX } else { i + 1 },
        ]
        .into_iter()
        .filter(|&n| n < self.tiles.len())
    }
    // Relax only cells improved by the new sources. Also used to flood
    // the entire connected component when the limit is unbounded.
    fn flood(&self, dist: &mut [i32], q: &mut VecDeque<usize>, limit: i32) {
        while let Some(i) = q.pop_front() {
            let next = dist[i] + 1;
            if next > limit {
                continue;
            }
            for n in self.neighbours(i) {
                if dist[n] > next && self.open(n) {
                    dist[n] = next;
                    q.push_back(n);
                }
            }
        }
    }

    pub(super) fn complete_access(&mut self) -> Result<Vec<i32>, RegionError> {
        let mut dist = vec![i32::MAX; self.tiles.len()];
        let start = self.index(self.start);
        dist[start] = 0;
        let mut q = VecDeque::from([start]);
        self.flood(&mut dist, &mut q, i32::MAX);
        for i in 0..dist.len() {
            if dist[i] != i32::MAX || !self.open(i) {
                continue;
            }
            // Search out of the pocket across water. Stop at the first
            // connected bank, retaining lots and every requested river tile.
            let mut previous = BTreeMap::from([(i, i)]);
            q.push_back(i);
            let mut end = None;
            while let Some(j) = q.pop_front() {
                if dist[j] != i32::MAX {
                    end = Some(j);
                    break;
                }
                for n in self.neighbours(j) {
                    if (self.open(n) || self.tiles[n].ground == Ground::Water)
                        && !previous.contains_key(&n)
                    {
                        previous.insert(n, j);
                        q.push_back(n);
                    }
                }
            }
            let mut j = end.ok_or(RegionError::Layout)?;
            q.clear();
            while j != i {
                j = previous[&j];
                let c = self.cell(j);
                if !self.sites.contains_key(&c) {
                    self.road(c, Ground::Dirt);
                }
                dist[j] = 0;
                q.push_back(j);
            }
            self.flood(&mut dist, &mut q, i32::MAX);
        }
        for &c in self.sites.keys() {
            let i = self.index(c);
            if !self.open(i) && !self.neighbours(i).any(|n| self.open(n)) {
                return Err(RegionError::Layout);
            }
        }
        Ok(dist)
    }

    // Grow a short path forest from actual roads, across only ground
    // we can mark. A site outside it gets no trail. Keep the distances
    // immutable while tracing: every step must be one closer to a road.
    pub(super) fn trails(&mut self, mut distance: Vec<i32>) {
        distance.fill(i32::MAX);
        let mut queue = VecDeque::new();
        for &c in &self.roads {
            let i = self.index(c);
            if self.tiles[i].ground.is_road() {
                distance[i] = 0;
                queue.push_back(i);
            }
        }
        let limit = self.t.walking_tiles(self.t.destination_visible_seconds);
        while let Some(i) = queue.pop_front() {
            if distance[i] >= limit {
                continue;
            }
            for n in self.neighbours(i) {
                if distance[n] == i32::MAX
                    && self.tiles[n].ground == Ground::Grass
                    && self.tiles[n].feature.is_none()
                    && self.vacant(self.cell(n))
                {
                    distance[n] = distance[i] + 1;
                    queue.push_back(n);
                }
            }
        }
        for (&c, role) in &self.sites {
            if !matches!(role, SiteRole::Camp | SiteRole::Cairn | SiteRole::Grove) {
                continue;
            }
            let mut i = self.index(c);
            while distance[i] != i32::MAX && self.tiles[i].ground == Ground::Grass {
                self.tiles[i].ground = Ground::Dirt;
                i = self
                    .neighbours(i)
                    .filter(|&n| distance[n] < distance[i])
                    .min_by_key(|&n| mix(self.seed ^ n as u64))
                    .expect("the road flood reached this cell");
            }
        }
    }

    // Exclude only the actual time disc. A straight-line lower bound
    // also holds when MoveTo cuts a corner in the four-connected graph.
    fn exclude(&self, excluded: &mut [bool], c: Cell) {
        let r = self.t.minimum_spacing();
        let mm = self.t.walk_mm_per_second * i64::from(self.t.min_spacing_seconds);
        for y in (c.y - r).max(0)..=(c.y + r).min(self.side - 1) {
            for x in (c.x - r).max(0)..=(c.x + r).min(self.side - 1) {
                let n = Cell::new(x, y);
                if n.distance_squared(c) * i64::from(MILLIMETRES_PER_TILE).pow(2) < mm * mm {
                    excluded[self.index(n)] = true;
                }
            }
        }
    }

    pub(super) fn scatter(
        &mut self,
        ridge: Cell,
        forest: Cell,
        wood: i32,
    ) -> Result<(), RegionError> {
        let max = self.t.walking_tiles(self.t.max_spacing_seconds);
        let pitch = (max / T::DETOUR_FACTOR).max(self.t.minimum_spacing());
        let count = (self.side + pitch - 1) / pitch;
        let jitter = (self.side / count - self.t.minimum_spacing()).max(0);
        // Nor does anyone camp between the houses.
        let mut excluded: Vec<_> = (0..self.tiles.len())
            .map(|i| !self.vacant(self.cell(i)))
            .collect();
        let mut dist = vec![i32::MAX; self.tiles.len()];
        let mut q = VecDeque::new();
        for &c in &self.destinations {
            self.exclude(&mut excluded, c);
            dist[self.index(c)] = 0;
            q.push_back(self.index(c));
        }
        let add = |plan: &mut Plan,
                   c: Cell,
                   excluded: &mut [bool],
                   dist: &mut [i32],
                   q: &mut VecDeque<usize>| {
            let role = if c.distance_squared(ridge)
                <= i64::from(plan.t.radius_m / T::DISTRICT_RADIUS_DIVISOR).pow(2)
            {
                SiteRole::Cairn
            } else if wood > 0 && c.distance_squared(forest) <= i64::from(wood).pow(2) {
                SiteRole::Grove
            } else {
                SiteRole::Camp
            };
            plan.site(c, role, None);
            plan.destinations.push(c);
            plan.exclude(excluded, c);
            dist[plan.index(c)] = 0;
            q.push_back(plan.index(c));
        };
        for row in 0..count {
            for col in 0..count {
                let center = Cell::new(
                    (2 * col + 1) * self.side / (2 * count),
                    (2 * row + 1) * self.side / (2 * count),
                );
                let mut draw = mix(self.seed ^ self.index(center) as u64);
                let mut shift = || {
                    draw = mix(draw);
                    (draw % (jitter + 1) as u64) as i32 - jitter / 2
                };
                for _ in 0..T::SCATTER_TRIALS {
                    let c = Cell::new(center.x + shift(), center.y + shift());
                    if !self.inside(c, 1) {
                        continue;
                    }
                    let i = self.index(c);
                    if self.open(i) && !excluded[i] && !self.sites.contains_key(&c) {
                        add(self, c, &mut excluded, &mut dist, &mut q);
                        break;
                    }
                }
            }
        }
        self.flood(&mut dist, &mut q, max);
        // Border cells and detours around obstructions need an actual
        // path certificate. Fill uncovered gaps without moving any site.
        for i in 0..dist.len() {
            if dist[i] <= pitch || !self.open(i) {
                continue;
            }
            // A river detour or an entrance displacing a scatter sample
            // can leave a whole district without a destination. Restore
            // the nominal spacing where possible, keeping the hard time
            // limit below for cells inside another site's exclusion disc.
            if !excluded[i] && !self.sites.contains_key(&self.cell(i)) {
                add(self, self.cell(i), &mut excluded, &mut dist, &mut q);
                self.flood(&mut dist, &mut q, max);
                continue;
            }
            if dist[i] <= max {
                continue;
            }
            q.push_back(i);
            let mut seen = BTreeSet::from([i]);
            let mut candidate = None;
            while let Some(n) = q.pop_front() {
                if !excluded[n] && !self.sites.contains_key(&self.cell(n)) {
                    candidate = Some(n);
                    break;
                }
                for next in self.neighbours(n) {
                    if self.open(next) && seen.insert(next) {
                        q.push_back(next);
                    }
                }
            }
            let c = self.cell(candidate.ok_or(RegionError::Layout)?);
            q.clear();
            add(self, c, &mut excluded, &mut dist, &mut q);
            self.flood(&mut dist, &mut q, max);
            if dist[i] > max {
                return Err(RegionError::Layout);
            }
        }
        self.check_spacing()
    }

    // Coverage of the land says nothing about leaving a destination:
    // its own distance in the flood is zero. Require a distinct, timed
    // onward journey from every site, including gap fillers.
    fn check_spacing(&mut self) -> Result<(), RegionError> {
        let range = self.t.walking_tiles(self.t.max_spacing_seconds);
        let mm = i128::from(self.t.walk_mm_per_second) * i128::from(self.t.max_spacing_seconds);
        let max_squared = mm.pow(2) / i128::from(MILLIMETRES_PER_TILE).pow(2);
        self.destinations.sort_unstable();
        let mut candidates = Vec::new();
        for &from in &self.destinations {
            candidates.clear();
            // Cell order is x then y. Restrict the scan to nearby columns
            // even on slow, densely populated maps.
            let first = self.destinations.partition_point(|c| c.x < from.x - range);
            let mut straight = false;
            for &to in &self.destinations[first..] {
                if to.x > from.x + range {
                    break;
                }
                let d = from.distance_squared(to);
                if to == from || i128::from(d) > max_squared {
                    continue;
                }
                if self.plainly_in_time(from, to) {
                    straight = true;
                    break;
                }
                candidates.push((d, to));
            }
            if !straight {
                candidates.sort_unstable();
                if !candidates
                    .iter()
                    .any(|&(_, to)| self.walk_in_time(from, to))
                {
                    return Err(RegionError::Layout);
                }
            }
        }
        Ok(())
    }

    // Whether nobody has to walk from `from` to `to` to know that it is
    // done in time: the way is short enough and nothing stands on it.
    fn plainly_in_time(&self, from: Cell, to: Cell) -> bool {
        // Allow the planner's rounding margin again for replans
        // from a rounded position as new obstacles enter sight.
        // Reserve a whole tile for fixed-point rounding. Orders
        // close to the deadline use the actual mover below.
        let range = self.t.walking_tiles(self.t.max_spacing_seconds);
        from.distance_squared(to) <= i64::from(range - 1).pow(2)
            && sweep_clear(
                |c| self.inside(c, 0) && self.open(self.index(c)),
                PLAN_RADIUS_UNITS + (PLAN_RADIUS_UNITS - BODY_RADIUS_UNITS),
                from.center(),
                to.center(),
            )
    }

    // A flood can miss shortcuts or underestimate the time spent replanning
    // at an unseen obstacle. For uncertain legs run the real MoveTo with
    // fresh knowledge at the departure point. Places do not affect motion.
    fn walk_in_time(&self, from: Cell, to: Cell) -> bool {
        let Ok(area) = Area::new(
            self.side,
            self.side,
            self.tiles.clone(),
            self.heights.clone(),
            Vec::new(),
            from,
        ) else {
            return false;
        };
        let mut world = World::from_surface(area, self.seed, self.t);
        let target = to.center();
        if world.apply(Command::MoveTo(target)).is_err() {
            return false;
        }
        let limit = u64::from(self.t.max_spacing_seconds) * TICKS_PER_SECOND;
        for _ in 0..limit.div_ceil(MAX_TICKS_PER_ADVANCE) {
            for event in world.advance(MAX_TICKS_PER_ADVANCE * TICK_MICROS) {
                match event {
                    Event::Reached { position, tick } => {
                        return position == target && tick <= limit;
                    }
                    Event::Unreachable { .. } => return false,
                    _ => {}
                }
            }
        }
        false
    }
}
