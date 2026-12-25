use super::*;

// Rounded Euclidean distance changes by at most one per cardinal step.
pub(super) fn radius(a: Cell, b: Cell) -> i32 {
    ((4 * a.distance_squared(b)).isqrt() as i32 + 1) / 2
}

impl Plan {
    pub(super) fn height(&self, c: Cell) -> i32 {
        i32::from(self.heights[(c.y * (self.side + 1) + c.x) as usize])
    }
    // A maximum of slope-limited surfaces is itself slope limited.
    pub(super) fn raise(&mut self, center: Cell, rise: i32) {
        let peak = (self.height(center) + rise).min(i32::from(MAX_HEIGHT_STEPS));
        self.summit(center, peak);
    }
    fn summit(&mut self, center: Cell, peak: i32) {
        for y in (center.y - peak).max(0)..=(center.y + peak).min(self.side) {
            for x in (center.x - peak).max(0)..=(center.x + peak).min(self.side) {
                let d = radius(center, Cell::new(x, y));
                let h = peak - d * i32::from(SLOPE_LIMIT_STEPS);
                let slot = &mut self.heights[(y * (self.side + 1) + x) as usize];
                *slot = (*slot).max(h.max(0) as u8);
            }
        }
    }
    pub(super) fn foothills(&mut self, climate: Climate) {
        let count = T::HILL_COUNT * self.t.radius_m as usize / T::STANDARD.radius_m as usize;
        let rise = match climate {
            Climate::Arid => T::RIDGE_STEPS,
            Climate::Cool => T::LOOKOUT_STEPS,
            Climate::Temperate => T::RIDGE_STEPS / 2,
        };
        for i in 0..count {
            let draw = mix(self.seed ^ (i as u64).wrapping_mul(0xd1b54a32d192ed03));
            let c = Cell::new(
                (draw % self.side as u64) as i32,
                (mix(draw) % self.side as u64) as i32,
            );
            if c.distance_squared(self.town)
                > i64::from(self.t.planned_sight_radius.min(self.t.radius_m / 2)).pow(2)
                && !self.floodplain_at(c)
            {
                // Extend one flank without raising a second full summit.
                let peak = (self.height(c) + rise).min(i32::from(MAX_HEIGHT_STEPS));
                let axis = AXES[(mix(draw ^ 1) % 4) as usize];
                let shift = self.draw(c, rise as usize) as i32 - rise / 2;
                let spur = offset(c, axis, rise / 2, shift);
                self.summit(c, peak);
                self.summit(spur, peak - rise / 3);
            }
        }
    }
    pub(super) fn districts(&self) -> [Cell; 4] {
        let r = self.t.radius_m;
        let jitter = r / T::DISTRICT_JITTER_DIVISOR;
        let mut corners = AXES.map(|d| {
            let reach = (r / 2)
                .max(self.t.minimum_spacing())
                .min(r * T::DISTRICT_PERCENT / 100);
            let c = offset(self.town, d, reach, reach);
            let shift = |at| self.draw(at, (2 * jitter + 1) as usize) as i32 - jitter;
            Cell::new(c.x + shift(c), c.y + shift(offset(c, d, 1, 0)))
        });
        corners.sort_by_key(|&c| mix(self.seed ^ self.index(c) as u64));
        corners
    }
    pub(super) fn edge(&self, c: Crossing) -> Cell {
        let last = self.side - 1;
        match c {
            Crossing::North(x) => Cell::new(x, 0),
            Crossing::South(x) => Cell::new(x, last),
            Crossing::East(y) => Cell::new(last, y),
            Crossing::West(y) => Cell::new(0, y),
        }
    }

    // Tributaries descend to a common bend around the central upland.
    // Project to the nearest bank segment and follow the shorter arc.
    pub(super) fn rivers(&mut self, edges: &[Crossing]) -> Option<Cell> {
        if edges.is_empty() {
            return None;
        }
        let r = self.t.radius_m;
        let b = r * T::BANK_RADIUS_PERCENT / 100;
        let mut bend = Vec::new();
        for d in AXES {
            for i in -b..b {
                bend.push(offset(self.town, d, b, i));
            }
        }
        let ford = offset(self.town, self.axis, b, r / 3);
        let end = bend.iter().position(|&c| c == ford).unwrap();
        for &e in edges {
            let at = self.edge(e);
            let mut i = (0..bend.len())
                .min_by_key(|&i| at.distance_squared(bend[i]))
                .unwrap();
            for c in super::roads::line(at, bend[i]) {
                self.paint(c, Ground::Water, None);
            }
            let step = if (end + bend.len() - i) % bend.len() <= bend.len() / 2 {
                1
            } else {
                bend.len() - 1
            };
            while i != end {
                self.paint(bend[i], Ground::Water, None);
                i = (i + step) % bend.len();
            }
        }
        // Continue the main channel upstream along the bank. Even if
        // boundary tributaries meet at one corner, the crossing and the
        // former settlement need separate stretches of waterfront.
        let reach = self.t.minimum_spacing() as usize;
        for step in 0..=3 * reach {
            for i in [
                (end + step) % bend.len(),
                (end + bend.len() - step) % bend.len(),
            ] {
                self.paint(bend[i], Ground::Water, None);
            }
        }
        Some(offset(ford, self.axis, -T::BANK_GAP, 0))
    }

    // Break up long detours on each straight reach independently. This
    // is only the first pass: the final flood also checks every pocket.
    pub(super) fn fords(&mut self) {
        // Reserve both legs of the walk along the banks. The approach
        // may start just upstream of a bend or at the map boundary.
        let stride =
            (self.t.walking_tiles(self.t.max_spacing_seconds) / (2 * T::DETOUR_FACTOR)).max(1);
        for i in 0..self.tiles.len() {
            if self.tiles[i].ground != Ground::Water {
                continue;
            }
            let c = self.cell(i);
            let bank = |d| {
                let n = offset(c, d, 1, 0);
                self.inside(n, 0) && self.tile(n).ground != Ground::Water && self.routable(n)
            };
            for d in [AXES[0], AXES[1]] {
                if (c.y * d.0 + c.x * d.1) % stride != 0 || !bank(d) || !bank((-d.0, -d.1)) {
                    continue;
                }
                // A crossing alone does not imply a trail on either bank.
                self.road(c, Ground::Dirt);
                break;
            }
        }
    }
    pub(super) fn isolated(&self, c: Cell) -> bool {
        c.x % 2 == 0
            && c.y % 2 == 0
            && AXES.iter().all(|&d| {
                [offset(c, d, 1, 0), offset(c, d, 1, 1)]
                    .into_iter()
                    .all(|n| {
                        let tile = self.tile(n);
                        !tile.ground.is_road()
                            && tile.ground != Ground::Water
                            && tile.feature != Some(Feature::House)
                            && !self.sites.contains_key(&n)
                    })
            })
    }

    pub(super) fn dress(
        &mut self,
        input: &RegionInput,
        [ridge, forest, fields, old]: [Cell; 4],
        width: i32,
    ) {
        let trees = T::TREE_PERCENT[match input.climate {
            Climate::Cool => 0,
            Climate::Temperate => 1,
            Climate::Arid => 2,
        }];

        // A cliff is an isolated exposed vertex, only where its entire
        // footprint and the bypass around it are clear of planned routes.
        let crag = offset(ridge, self.axis, width / 2, 0);
        if (-2..=1).all(|x| (-2..=1).all(|y| self.free(Cell::new(crag.x + x, crag.y + y)))) {
            let i = (crag.y * (self.side + 1) + crag.x) as usize;
            self.heights[i] =
                (self.height(crag) + T::CLIFF_RISE).min(i32::from(MAX_HEIGHT_STEPS)) as u8;
            for dx in -1..=0 {
                for dy in -1..=0 {
                    self.paint(Cell::new(crag.x + dx, crag.y + dy), Ground::Rock, None);
                }
            }
        }
        self.vegetation(input, [ridge, forest, fields, old], width, trees);
    }
}
