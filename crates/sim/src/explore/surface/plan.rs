//! Plan roads and occupied lots on a single regional grid. Only once all
//! destinations are connected do we dress the districts and build Area.
use super::*;
use crate::explore::{EntityId, EntityKind, Feature, MAX_HEIGHT_STEPS, Place, SLOPE_LIMIT_STEPS};
use SurfaceTuning as T;
use std::collections::BTreeMap;

mod access;
mod input;
mod land;
mod landscape;
use landscape::{Channel, Growth};
mod roads;
mod settlements;
mod town;
use town::{Plot, Use};

const AXES: [(i32, i32); 4] = [(1, 0), (0, 1), (-1, 0), (0, -1)];

fn offset(c: Cell, (dx, dy): (i32, i32), forward: i32, right: i32) -> Cell {
    Cell::new(
        c.x + dx * forward - dy * right,
        c.y + dy * forward + dx * right,
    )
}

// SplitMix64 finalizer. Independent coordinate draws keep later decoration
// changes from perturbing the macro layout.
fn mix(mut n: u64) -> u64 {
    n = n.wrapping_add(0x9e3779b97f4a7c15);
    n = (n ^ (n >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    n = (n ^ (n >> 27)).wrapping_mul(0x94d049bb133111eb);
    n ^ (n >> 31)
}

#[derive(Clone)]
struct Plan {
    side: i32,
    t: T,
    seed: u64,
    tiles: Vec<Tile>,
    heights: Vec<u8>,
    sites: BTreeMap<Cell, SiteRole>,
    destinations: Vec<Cell>,
    roads: Vec<Cell>,
    town: Cell,
    start: Cell,
    axis: (i32, i32),
    channel: Option<Channel>,
    growth: Growth,
    /// What the settlements use every cell for.
    uses: Vec<Use>,
    plots: Vec<Plot>,
    /// Each by the cell its door is in.
    buildings: Vec<(Cell, goccha_map::Building)>,
}

pub(super) fn generate(input: &RegionInput, seed: u64) -> Result<Area, RegionError> {
    // Some district permutations leave no unoccupied shore or cut a
    // village approach. Search a bounded deterministic sequence of whole
    // layouts, keeping the caller's geometry and timing constraints fixed.
    // Separate world seeds before combining a layout key with a cell
    // index or hill number. Adjacent seeds must not shift a draw stream.
    // Hand-authored flat or treeless maps may have different goals.
    let played = input.tuning == T::for_radius(input.tuning.radius_m)
        && *input == RegionInput::from_seed(seed, input.tuning);
    let mut layout = mix(seed);
    for _ in 0..T::LAYOUT_CANDIDATES {
        match candidate(input, layout) {
            Ok(area) if played && !starting_walk(&area, input.tuning) => layout = mix(layout),
            Err(RegionError::Layout) => layout = mix(layout),
            result => return result,
        }
    }
    Err(RegionError::Layout)
}

/// Whether [`candidate`] is asked for every kind of dungeon: it digs a mine only for ore, and
/// builds the watchtower and the ruins only by a river.
pub(super) fn asks_for_every_dungeon(input: &RegionInput) -> bool {
    input.resources.contains(&Resource::Ore) && !input.rivers.is_empty()
}

fn starting_walk(area: &Area, t: T) -> bool {
    let (seconds, minimum) = T::START_LANDSCAPE;
    let r = t.walking_tiles(seconds);
    let start = area.start();
    let h = area.elevation(start.center()).unwrap();
    let mut kinds = [false; 3];
    for y in (start.y - r).max(0)..=(start.y + r).min(area.height() - 1) {
        for x in (start.x - r).max(0)..=(start.x + r).min(area.width() - 1) {
            let c = Cell::new(x, y);
            if start.distance_squared(c) > i64::from(r).pow(2) {
                continue;
            }
            let tile = area.tile(c).unwrap();
            kinds[0] |= tile.feature == Some(Feature::Tree);
            kinds[1] |= tile.ground == Ground::Water;
            kinds[2] |= (area.elevation(c.center()).unwrap() - h).abs()
                >= crate::explore::ELEVATION_UNITS_PER_STEP;
            if kinds.into_iter().filter(|v| *v).count() >= minimum {
                return true;
            }
        }
    }
    false
}

fn candidate(input: &RegionInput, seed: u64) -> Result<Area, RegionError> {
    let t = input.tuning;
    let r = t.radius_m;
    let side = r * 2;
    let town = Cell::new(r, r);
    let channel = Channel::new(input, seed);
    let mut p = Plan {
        side,
        t,
        seed,
        tiles: vec![
            Tile {
                ground: Ground::Grass,
                feature: None
            };
            (side * side) as usize
        ],
        heights: Vec::new(),
        sites: BTreeMap::new(),
        destinations: Vec::new(),
        roads: Vec::new(),
        town,
        start: town,
        axis: channel
            .as_ref()
            .map_or(AXES[(mix(seed) % 4) as usize], |river| river.axis(seed)),
        channel: None,
        growth: Growth::new(seed, side),
        uses: vec![Use::Open; (side * side) as usize],
        plots: Vec::new(),
        buildings: Vec::new(),
    };
    let districts = p.districts();
    let [ridge, forest, fields, old] = districts;
    let width = r / T::DISTRICT_RADIUS_DIVISOR;
    let bank = if let Some(river) = channel {
        let c = river.paint(&mut p);
        p.channel = Some(river);
        Some(c)
    } else {
        p.rivers(&input.rivers)
    };
    p.relief(input.elevation_slope);
    p.foothills(input.climate);
    p.raise(ridge, T::RIDGE_STEPS);
    p.grade();

    let timber = input.resources.contains(&Resource::Timber);
    let ore = input.resources.contains(&Resource::Ore);
    let farm = input.resources.contains(&Resource::Farmland);

    p.outskirts(input)?;
    let mut jobs = Vec::new();
    if ore {
        jobs.push((ridge, Livelihood::Mining));
    }
    if timber {
        jobs.push((forest, Livelihood::Forestry));
    }
    if farm {
        jobs.push((fields, Livelihood::Farming));
    }
    if let Some(c) = bank {
        jobs.push((c, Livelihood::Fishing));
    }
    let count = (T::HAMLETS.0 + p.draw(town, T::HAMLETS.1 - T::HAMLETS.0 + 1)).max(jobs.len());
    for c in districts {
        if jobs.len() >= count {
            break;
        }
        if jobs.iter().all(|&(at, _)| at != c) {
            jobs.push((c, Livelihood::Trade));
        }
    }
    jobs.sort_by_key(|&(c, _)| mix(seed ^ p.index(c) as u64));
    for (i, &(c, job)) in jobs.iter().enumerate() {
        p.hamlet(c, job, i as u8)?;
    }
    for &edge in &input.roads {
        p.connect(p.edge(edge), Ground::Road);
    }
    if let Some(c) = bank {
        let along = offset(c, p.axis, T::BANK_GAP * 2, 0);
        if p.routable(along) {
            p.connect(along, Ground::Road);
        }
    }
    if ore {
        p.mine(ridge)?;
    }
    let dress = |p: &mut Plan| -> Result<(), RegionError> {
        if bank.is_some() {
            p.watchtower()?;
            p.history(old)?;
            p.fords();
        }
        p.signposts()?;
        p.dress(input, districts, width);
        Ok(())
    };
    if timber {
        p = p.with_logging(forest, width, dress)?;
    } else {
        dress(&mut p)?;
    }
    // A new ford can itself create another fork. Recheck after
    // repairs, stopping as soon as no new crossing was required.
    let paths = loop {
        let n = p.roads.len();
        let paths = p.complete_access()?;
        if p.roads.len() == n {
            break paths;
        }
        p.signposts()?;
    };
    p.scatter(ridge, forest, if timber { width } else { 0 })?;
    p.trails(paths);
    p.finish()
}

impl Plan {
    fn index(&self, c: Cell) -> usize {
        (c.y * self.side + c.x) as usize
    }
    fn draw(&self, c: Cell, n: usize) -> usize {
        (mix(self.seed ^ self.index(c) as u64) % n as u64) as usize
    }
    fn inside(&self, c: Cell, margin: i32) -> bool {
        (margin..self.side - margin).contains(&c.x) && (margin..self.side - margin).contains(&c.y)
    }
    fn tile(&self, c: Cell) -> Tile {
        self.tiles[self.index(c)]
    }
    fn paint(&mut self, c: Cell, ground: Ground, feature: Option<Feature>) {
        let i = self.index(c);
        self.tiles[i] = Tile { ground, feature };
    }
    fn free(&self, c: Cell) -> bool {
        self.inside(c, 1)
            && self.tile(c).ground == Ground::Grass
            && self.tile(c).feature.is_none()
            && self.vacant(c)
            && !self.sites.contains_key(&c)
    }
    fn site(&mut self, c: Cell, role: SiteRole, feature: Option<Feature>) {
        assert!(
            self.sites.insert(c, role).is_none(),
            "overlapping {role:?} at {c:?}"
        );
        let i = self.index(c);
        self.tiles[i].feature = feature;
    }
    fn spaced(&self, c: Cell) -> bool {
        let limit = i64::from(self.t.minimum_spacing()).pow(2);
        self.destinations
            .iter()
            .all(|&other| c.distance_squared(other) >= limit)
    }
    fn entrance(&mut self, c: Cell, kind: EntranceKind) {
        self.destinations.push(c);
        self.site(c, SiteRole::Entrance(kind), Some(Feature::Entrance));
    }
    fn finish(self) -> Result<Area, RegionError> {
        let id = |c| EntityId(self.index(c) as u32 + 1);
        let raised: Vec<_> = (self.buildings.iter())
            .map(|(door, building)| (id(*door), building.clone()))
            .collect();
        let mut places = Vec::new();
        let mut roles = BTreeMap::new();
        for (&c, &role) in &self.sites {
            // Identity depends only on the visible cell, never on insertion
            // order or how many other sites exist behind the fog.
            let id = id(c);
            let kind = match self.tile(c).feature {
                Some(Feature::Entrance) => EntityKind::DungeonEntrance,
                Some(Feature::Landmark) => EntityKind::Landmark,
                _ => EntityKind::Site,
            };
            roles.insert(id, role);
            places.push(Place {
                id,
                kind,
                position: c.center(),
            });
        }
        let mut area = Area::new(
            self.side,
            self.side,
            self.tiles,
            self.heights,
            places,
            self.start,
        )
        .map_err(RegionError::Area)?
        .with_roles(roles);
        area.raise(raised).map_err(|_| RegionError::Layout)?;
        // Prefer the outbound road in a tie. Only inspect the immediate
        // approaches, so unseen obstacles cannot turn the character.
        area.facing = AXES
            .into_iter()
            .max_by_key(|&d| {
                let clear = (1..=self.t.sight_radius)
                    .take_while(|&i| area.walkable(offset(self.start, d, i, 0)))
                    .count();
                (clear, d == self.axis)
            })
            .unwrap();
        Ok(area)
    }
}
