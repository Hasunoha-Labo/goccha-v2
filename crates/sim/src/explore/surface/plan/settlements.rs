use super::roads::line;
use super::*;

impl Plan {
    pub(super) fn outskirts(&mut self, input: &RegionInput) -> Result<(), RegionError> {
        use BuildingRole::*;
        let r = self.t.radius_m;
        let d = self.axis;
        let mut roles = vec![GeneralStore, TavernInn, TownHall, Chapel];
        let mut jobs = vec![Livelihood::Trade];
        for resource in &input.resources {
            jobs.push(match resource {
                Resource::Ore => Livelihood::Mining,
                Resource::Timber => Livelihood::Forestry,
                Resource::Farmland => Livelihood::Farming,
            });
        }
        if !input.rivers.is_empty() {
            jobs.push(Livelihood::Fishing);
        }
        roles.extend(jobs.into_iter().map(Workshop));
        let (min, max) = T::TOWN_BUILDINGS;
        let band = (max - min) / [Resource::Ore, Resource::Timber, Resource::Farmland].len();
        let count = min + band * input.resources.len() + self.draw(self.town, band);
        roles.resize(count.min(max), House);
        let bank = r * T::BANK_RADIUS_PERCENT / 100;
        let gate = self.town(roles, (bank - self.t.sight_radius - 2).max(1))?;
        self.start = offset(self.town, d, gate, 0);
        let limit = self.t.walking_tiles(self.t.first_crypt_seconds);
        let visible = self.t.walking_tiles(self.t.destination_visible_seconds);
        let range = (bank - gate - 1)
            .min(limit)
            .min(visible)
            .min(self.t.planned_sight_radius);
        let low = self.t.sight_radius + 1;
        let distance = low + self.draw(self.start, (range - low).max(1) as usize) as i32;
        let crypt = offset(self.start, d, distance, 0);
        let cemetery = offset(self.start, d, distance - 1, 0);
        for c in line(self.start, cemetery) {
            self.road(c, Ground::Road);
        }
        self.site(cemetery, SiteRole::Cemetery, None);
        self.entrance(crypt, EntranceKind::Crypt);
        let marker = if distance == self.t.planned_sight_radius {
            offset(cemetery, d, 0, 1)
        } else {
            offset(crypt, d, 0, 1)
        };
        self.site(marker, SiteRole::Memorial, Some(Feature::Landmark));
        self.site(
            offset(self.start, d, distance / 2, -1),
            SiteRole::Gathering,
            None,
        );
        self.site(
            offset(self.start, d, distance / 2, 1),
            SiteRole::Rockfall,
            Some(Feature::Fence),
        );
        Ok(())
    }

    // Approach the actual timber boundary on the preferred side. If
    // the road or lots occupy it, search along the contour for a gap.
    pub(super) fn with_logging(
        &self,
        forest: Cell,
        width: i32,
        dress: impl Fn(&mut Self) -> Result<(), RegionError>,
    ) -> Result<Self, RegionError> {
        let woods = |c| self.in_district(c, forest, width, self.growth.at(c));
        let edge = (1..=2 * width)
            .map(|i| offset(forest, self.axis, i, 0))
            .find(|&c| !self.inside(c, 1) || !woods(c))
            .ok_or(RegionError::Layout)?;
        // The belt extends at most 1.5 widths to either side.
        let rings = (1..=4 * width).flat_map(|r| {
            AXES.into_iter()
                .flat_map(move |d| (-r..r).map(move |i| offset(edge, d, r, i)))
        });
        for yard in std::iter::once(edge).chain(rings) {
            if !self.free(yard) || !self.spaced(yard) || woods(yard) {
                continue;
            }
            if let Some(tree) = AXES
                .into_iter()
                .map(|d| offset(yard, d, 1, 0))
                .find(|&c| self.free(c) && woods(c))
            {
                // The approach can clear the very trees that made this
                // edge attractive. Keep rejected spurs out of the next plan.
                let mut trial = self.clone();
                trial.paint(tree, Ground::Grass, Some(Feature::Tree));
                trial.site(yard, SiteRole::LoggingSite, None);
                trial.destinations.push(yard);
                trial.connect(yard, Ground::Road);
                dress(&mut trial)?;
                // Tiny custom districts can be smaller than the sight circle.
                if width < T::STANDARD.sight_radius || trial.has_stand(yard, forest, width) {
                    return Ok(trial);
                }
            }
        }
        Err(RegionError::Layout)
    }

    // Roads and settlements can consume a whole patch. Check the trees
    // that survived beyond the one reserved against the road approach.
    fn has_stand(&self, yard: Cell, forest: Cell, width: i32) -> bool {
        // Require a group of three within normal sight, even in arid woods.
        const MIN_TREES: usize = 3;
        let r = T::STANDARD.sight_radius;
        (yard.y - r..=yard.y + r)
            .flat_map(|y| (yard.x - r..=yard.x + r).map(move |x| Cell::new(x, y)))
            .filter(|&c| {
                (2..=i64::from(r).pow(2)).contains(&yard.distance_squared(c))
                    && self.inside(c, 1)
                    && self.tile(c).feature == Some(Feature::Tree)
                    && self.in_district(c, forest, width, self.growth.at(c))
            })
            .take(MIN_TREES)
            .count()
            == MIN_TREES
    }

    fn elevation(&self, c: Cell) -> i32 {
        // Twice the height of the centre on the NW-SE diagonal.
        self.height(c) + self.height(Cell::new(c.x + 1, c.y + 1))
    }

    fn on_slope(&self, c: Cell) -> bool {
        let h = self.height(c);
        AXES.iter()
            .any(|&d| self.elevation(offset(c, d, 1, 0)) > self.elevation(c))
            && [
                Cell::new(c.x + 1, c.y),
                Cell::new(c.x, c.y + 1),
                Cell::new(c.x + 1, c.y + 1),
            ]
            .iter()
            .any(|&v| self.height(v) != h)
    }

    pub(super) fn mine(&mut self, ridge: Cell) -> Result<(), RegionError> {
        // Search both sides of the exposed seam, never the summit or
        // the saturated terrain beyond it. Both portals need a back slope.
        for radius in 1..=T::RIDGE_STEPS {
            for d in AXES {
                for i in -radius..radius {
                    let mine = offset(ridge, d, radius, i);
                    if !self.free(mine) || !self.spaced(mine) || !self.on_slope(mine) {
                        continue;
                    }
                    for dir in AXES {
                        let mouth = offset(mine, dir, 1, 0);
                        if !self.free(mouth) || !self.on_slope(mouth) {
                            continue;
                        }
                        self.paint(mine, Ground::Footway, None);
                        self.entrance(mine, EntranceKind::AbandonedMine);
                        self.site(mouth, SiteRole::MineMouth, None);
                        self.connect(mouth, Ground::Road);
                        return Ok(());
                    }
                }
            }
        }
        Err(RegionError::Layout)
    }

    // Retain a level terrace beside the old water supply. A constant
    // rectangle with slope-limited surroundings also works on steep maps.
    pub(super) fn history(&mut self, old: Cell) -> Result<(), RegionError> {
        // Keep the existing slope under both mine portals and their
        // neighbours, plus the sight line at the pass, when grading.
        let protected: Vec<_> = self
            .sites
            .iter()
            .filter_map(|(&c, role)| {
                matches!(
                    role,
                    SiteRole::MineMouth
                        | SiteRole::Entrance(
                            EntranceKind::AbandonedMine | EntranceKind::Watchtower
                        )
                        | SiteRole::Ford
                )
                .then_some(c)
            })
            .collect();
        let mut best = None;
        for (i, tile) in self.tiles.iter().enumerate() {
            if tile.ground != Ground::Water {
                continue;
            }
            let water = self.cell(i);
            for d in AXES {
                let c = offset(water, d, 1, 0);
                if !self.free(c) || !self.spaced(c) {
                    continue;
                }
                for dir in AXES {
                    let neighbour = offset(c, dir, 1, 0);
                    if !self.free(neighbour)
                        || neighbour.distance_squared(water) > i64::from(self.t.sight_radius).pow(2)
                    {
                        continue;
                    }
                    let score = c.distance_squared(old);
                    if best.is_some_and(|(s, _, _, _)| score >= s) {
                        continue;
                    }
                    let terrace = Plot::of(c, neighbour, self.height(c));
                    let kept =
                        |corner: Cell| !self.inside(corner, 0) || self.reaches(&terrace, corner);
                    // A through-river already has a graded bank. Choose
                    // a terrace there without changing the channel.
                    let even = |corner| self.height(corner) == terrace.level;
                    if self.channel.is_some() && !terrace.corners().all(even) {
                        continue;
                    }
                    let houses = &self.plots;
                    if houses.iter().all(|house| terrace.agrees_with(house, 1))
                        && (protected.iter())
                            .all(|&p| Plot::of(p, p, 0).wider(1).corners().all(kept))
                    {
                        best = Some((score, c, neighbour, terrace));
                    }
                }
            }
        }
        let Some((_, ruins, settlement, terrace)) = best else {
            return Err(RegionError::Layout);
        };
        self.grade_to(&terrace);
        self.entrance(ruins, EntranceKind::Ruins);
        self.site(settlement, SiteRole::FormerSettlement, None);
        self.connect(settlement, Ground::Dirt);
        Ok(())
    }

    pub(super) fn watchtower(&mut self) -> Result<(), RegionError> {
        // Select the crossing and overlook together. Prefer existing
        // fords, but extend a road to a new crossing if those are crowded.
        let mut best = None;
        for (i, tile) in self.tiles.iter().enumerate() {
            if tile.ground != Ground::Water {
                continue;
            }
            let ford = self.cell(i);
            for d in AXES {
                let other = offset(ford, d, -1, 0);
                let shore = offset(ford, d, 1, 0);
                if !self.inside(other, 0)
                    || !self.inside(shore, 0)
                    || !self.routable(other)
                    || !self.routable(shore)
                    || self.tile(other).ground == Ground::Water
                    || self.tile(shore).ground == Ground::Water
                {
                    continue;
                }
                for gap in 2..=T::LOOKOUT_STEPS.min(self.t.sight_radius) {
                    let c = offset(ford, d, gap, 0);
                    let back = offset(c, d, 1, 0);
                    if !self.free(c)
                        || self.floodplain_at(c)
                        || !self.free(back)
                        || back.distance_squared(self.start)
                            <= i64::from(self.t.sight_radius).pow(2)
                        || !self.spaced(c)
                        || 2 * (self.height(c) + T::LOOKOUT_STEPS).min(i32::from(MAX_HEIGHT_STEPS))
                            - 1
                            <= self.elevation(ford)
                        || !(1..gap).all(|j| self.routable(offset(ford, d, j, 0)))
                    {
                        continue;
                    }
                    let score = (
                        tile.feature == Some(Feature::Stones),
                        self.height(c) - self.height(ford),
                        gap,
                        self.draw(c, self.side as usize),
                    );
                    if best.is_none_or(|(old, _, _, _, _)| score > old) {
                        best = Some((score, c, back, ford, d));
                    }
                }
            }
        }
        let Some((_, c, back, ford, d)) = best else {
            return Err(RegionError::Layout);
        };
        self.raise_lookout(c);
        if self.elevation(c) <= self.elevation(ford)
            || self.elevation(back) <= self.elevation(ford)
            || self.sites.iter().any(|(&p, role)| {
                matches!(
                    role,
                    SiteRole::MineMouth | SiteRole::Entrance(EntranceKind::AbandonedMine)
                ) && !self.on_slope(p)
            })
        {
            return Err(RegionError::Layout);
        }
        for approach in line(ford, c).skip(1) {
            if self.free(approach) {
                self.paint(approach, Ground::Footway, None);
            }
        }
        self.entrance(c, EntranceKind::Watchtower);
        self.site(back, SiteRole::Lookout, Some(Feature::Landmark));
        self.connect(ford, Ground::Road);
        for sign in [-1, 1] {
            self.road(offset(ford, d, sign, 0), Ground::Road);
        }
        Ok(())
    }
}
