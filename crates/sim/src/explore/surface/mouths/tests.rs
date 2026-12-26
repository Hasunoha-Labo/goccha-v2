//! The rule again, told from each thing outwards, against what the game works out from each place
//! inwards. Whether a mouth may be somewhere, and what draws one there, depends only on what is
//! near. So it is asked of every cell of small lands, drawn with a little of everything about as
//! far off as it matters. Only what belongs to a whole land is asked of a few of the real size.
use super::*;
use crate::explore::area::{EntityId, EntityKind, Place, Tile};
use crate::explore::dungeon::{Dungeons, WalkSteps};
use crate::explore::fixture::start_text;
use crate::explore::items::shipped::CONTENT;
use crate::explore::surface::SurfaceTuning;
use crate::explore::surface::old::tests::lying;
use crate::explore::time::Start;
use crate::explore::world::under_way::{Given, UnderWay};
use crate::explore::{MAX_HEIGHT_STEPS, RegionInput};
use std::collections::VecDeque;

const APPRAISAL: &str = include_str!("../../../../../../content/knowledge/appraisal.tsv");
const COMBAT: &str = include_str!("../../../../../../client/combat.tsv");
const VITALS: &str = include_str!("../../../../../../content/vitals/metabolism.tsv");

fn land(seed: u64) -> Area {
    let region = RegionInput::from_seed(seed, SurfaceTuning::STANDARD);
    let mut area = region.surface(seed).unwrap();
    area.trace();
    area
}

fn off(c: Cell, (x, y): (i32, i32)) -> Cell {
    Cell::new(c.x + x, c.y + y)
}

fn reachable(area: &Area) -> Vec<bool> {
    let mut seen = vec![false; (area.width() * area.height()) as usize];
    seen[area.index(area.start()).unwrap()] = true;
    let mut next = VecDeque::from([area.start()]);
    while let Some(c) = next.pop_front() {
        for n in SIDES.map(|side| off(c, side)) {
            if let Some(i) = area.index(n)
                && !seen[i]
                && area.walkable(n)
            {
                seen[i] = true;
                next.push_back(n);
            }
        }
    }
    seen
}

/// The cells no further than the root of `most` from one of `things`.
fn near(area: &Area, things: &[Cell], most: i64) -> Vec<bool> {
    let wide = area.width() + 1;
    let reach: Vec<i32> = (0..=most.isqrt())
        .map(|down| (most - down * down).isqrt() as i32)
        .collect();
    // How many more things reach each cell than the one before it in its row.
    let mut more = vec![0; (wide * area.height()) as usize];
    for c in things {
        for (down, across) in (0..).zip(&reach) {
            for y in [c.y - down, c.y + down] {
                if (0..area.height()).contains(&y) {
                    more[(y * wide + (c.x - across).max(0)) as usize] += 1;
                    more[(y * wide + (c.x + across + 1).min(wide - 1)) as usize] -= 1;
                }
            }
        }
    }
    let mut there = Vec::new();
    for row in more.chunks(wide as usize) {
        let mut reached = 0;
        there.extend(row[1..].iter().zip(row).map(|(_, more)| {
            reached += more;
            reached > 0
        }));
    }
    there
}

/// What keeps a mouth off each cell and what draws one there: a bit for each of the names.
#[derive(Default)]
struct Told {
    refusing: Vec<&'static str>,
    refused: Vec<u32>,
    drawing: Vec<&'static str>,
    drawn: Vec<u32>,
}

/// The name of what draws a mouth to a place that has nothing else to draw it.
const OPEN: &str = "open ground";

fn add(names: &mut Vec<&'static str>, bits: &mut Vec<u32>, name: &'static str, there: Vec<bool>) {
    bits.resize(there.len(), 0);
    for (bits, there) in bits.iter_mut().zip(there) {
        *bits |= u32::from(there) << names.len();
    }
    names.push(name);
}

impl Told {
    fn of(area: &Area, apart: i32) -> Self {
        let (width, height) = (area.width(), area.height());
        let all: Vec<Cell> = (0..(width * height) as usize)
            .map(|i| area.cell_at(i))
            .collect();
        let which = |holds: &dyn Fn(Tile, Cell) -> bool| -> Vec<Cell> {
            let holds = |c: &Cell| holds(area.tile(*c).unwrap(), *c);
            all.iter().copied().filter(holds).collect()
        };
        let on = |ground: Ground| which(&|tile, _| tile.ground == ground);
        let within = |m: i32| i64::from(m).pow(2);
        let mut told = Self::default();
        let mut refuse = |name, there| add(&mut told.refusing, &mut told.refused, name, there);

        // From these, as far as the rule says is far enough. From all others, further than that.
        let start = near(area, &[area.start()], within(FROM_START) - 1);
        refuse("the start", start);
        let entrances = area.places().iter();
        let entrances: Vec<Cell> = entrances
            .filter(|p| matches!(area.role(p.id), Some(SiteRole::Entrance(_))))
            .map(|p| p.position.cell())
            .collect();
        let from_entrance = within(FROM_ENTRANCE.max(apart)) - 1;
        refuse("an entrance", near(area, &entrances, from_entrance));
        let beyond = |c: &Cell| c.x.min(c.y).min(width - 1 - c.x).min(height - 1 - c.y);
        let edge = all.iter().map(|c| beyond(c) < apart / 2).collect();
        refuse("the edge", edge);
        let houses = which(&|tile, _| tile.feature == Some(Feature::House));
        refuse("a house", near(area, &houses, within(FROM_HOUSE)));
        let water = on(Ground::Water);
        refuse("water", near(area, &water, within(FROM_WATER)));
        let banks: Vec<_> = area.old().cells().collect();
        let old_ways: Vec<_> = area.old().way_cells().collect();
        for (name, way) in [
            ("a road", on(Ground::Road)),
            ("a cartway", on(Ground::Cartway)),
            ("a footway", on(Ground::Footway)),
            ("dirt", on(Ground::Dirt)),
            ("an old bank", banks),
            ("an old road", old_ways),
        ] {
            refuse(name, near(area, &way, within(FROM_WAY)));
        }

        // Under the outcrop and on the way round it, which starts in front of the mouth.
        let places = area.places().iter().map(|p| p.position.cell()).collect();
        let soil = [Ground::Grass, Ground::Dirt];
        for (name, taken) in [
            ("something there", which(&|tile, _| tile.feature.is_some())),
            ("a place", places),
            (
                "other ground",
                which(&|tile, _| !soil.contains(&tile.ground)),
            ),
            ("a cliff", which(&|_, c| area.corners(c).unwrap().cliff())),
        ] {
            let mut there = vec![false; all.len()];
            for c in taken {
                let below = (-1..=3).flat_map(|y| (-2..=2).map(move |x| (x, y)));
                for i in below.filter_map(|by| area.index(off(c, by))) {
                    there[i] = true;
                }
            }
            refuse(name, there);
        }
        let heights: Vec<_> = all
            .iter()
            .map(|&c| {
                let c = area.corners(c).unwrap();
                let c = [c.nw, c.ne, c.sw, c.se];
                (c.into_iter().min().unwrap(), c.into_iter().max().unwrap())
            })
            .collect();
        let uneven = |&c: &Cell| {
            let under = (-2..=0).flat_map(|y| (-1..=1).map(move |x| (x, y)));
            let under = under.filter_map(|by| Some(heights[area.index(off(c, by))?]));
            let (low, high) = under.fold((u8::MAX, 0), |a, b| (a.0.min(b.0), a.1.max(b.1)));
            high.saturating_sub(low) > MAX_SPAN
        };
        refuse("uneven ground", all.iter().map(uneven).collect());

        let mut draw = |name, there| add(&mut told.drawing, &mut told.drawn, name, there);
        draw("stone", near(area, &on(Ground::Rock), within(BY_STONE)));
        // One can walk along a path, but only across a field.
        let paved = [Ground::Road, Ground::Cartway, Ground::Footway];
        let bare = |c: Cell| {
            let ground = area.tile(c).map(|tile| tile.ground);
            ground.is_some_and(|ground| ground == Ground::Dirt || paved.contains(&ground))
        };
        let narrow = |c: Cell| {
            let around = (-2..=2).flat_map(|y| (-2..=2).map(move |x| (x, y)));
            around.filter(|&by| bare(off(c, by))).count() <= 10
        };
        let paths = which(&|tile, c| {
            paved.contains(&tile.ground) || tile.ground == Ground::Dirt && narrow(c)
        });
        draw("a path", near(area, &paths, within(BY_PATH)));
        // Beyond the edge the land goes on as high as it is there.
        let level = |c: Cell| {
            let c = Cell::new(c.x.clamp(0, width - 1), c.y.clamp(0, height - 1));
            i32::from(area.corners(c).unwrap().nw)
        };
        let rises = |c: Cell, (x, y): (i32, i32)| {
            level(off(c, (6 * x, 6 * y))) - level(off(c, (-2 * x, -2 * y))) >= STEEP
        };
        let steep = |&c: &Cell| SIDES.iter().any(|&side| rises(c, side));
        draw("a steep place", all.iter().map(steep).collect());
        let over = |c: Cell, (x, y): (i32, i32)| level(off(c, (HOLLOW * x, HOLLOW * y)));
        let highest = |&c: &Cell| SIDES.iter().all(|&side| over(c, side) <= level(c));
        draw(OPEN, all.iter().map(highest).collect());
        told
    }

    fn luck(&self, i: usize) -> u64 {
        let open = 1 << (self.drawing.len() - 1);
        match (self.refused[i], self.drawn[i]) {
            (0, 0) => 0,
            (0, drawn) if drawn == open => 1,
            (0, _) => DRAWN,
            _ => 0,
        }
    }

    /// The least of all within `apart`, with nothing left out.
    fn mouths(&self, area: &Area, seed: u64, apart: i32) -> Vec<Cell> {
        const NONE: Key = (u64::MAX, usize::MAX);
        let first = mix(seed ^ SALT);
        let key = |i: usize| {
            let drawn = (mix(first ^ i as u64) >> 8).checked_div(self.luck(i));
            drawn.map_or(NONE, |drawn| (drawn, i))
        };
        let keys: Vec<Key> = (0..self.refused.len()).map(key).collect();
        let around = (-apart..=apart).flat_map(|y| (-apart..=apart).map(move |x| (x, y)));
        let far = |&(x, y): &(i32, i32)| i64::from(x).pow(2) + i64::from(y).pow(2);
        let mut around: Vec<_> = around
            .filter(|by| far(by) <= i64::from(apart).pow(2))
            .collect();
        around.sort_by_key(far);
        let best = |&own: &Key| {
            let at = area.cell_at(own.1);
            let mut others = around.iter().filter_map(|&by| area.index(off(at, by)));
            others.all(|i| keys[i] >= own)
        };
        let may = keys.iter().filter(|&&own| own != NONE);
        may.filter(|own| best(own))
            .map(|own| area.cell_at(own.1))
            .collect()
    }

    fn names(&self, i: usize) -> String {
        let named = |names: &[&'static str], bits: u32| -> Vec<&str> {
            let bit = |n: &usize| bits >> n & 1 == 1;
            (0..names.len()).filter(bit).map(|n| names[n]).collect()
        };
        let refusing = named(&self.refusing, self.refused[i]);
        format!("{refusing:?}, {:?}", named(&self.drawing, self.drawn[i]))
    }
}

/// Numbers drawn in turn from a seed.
struct Draws(u64);

impl Draws {
    fn from(&mut self, low: i32, high: i32) -> i32 {
        self.0 = mix(self.0);
        low + (self.0 % (high - low + 1) as u64) as i32
    }

    fn one_in(&mut self, many: i32) -> bool {
        self.from(1, many) == 1
    }

    fn of<T: Copy>(&mut self, all: &[T]) -> T {
        all[self.from(0, all.len() as i32 - 1) as usize]
    }
}

/// A land being made, `long` by `across`, laid down in one of the eight ways it can lie.
struct Small {
    long: i32,
    across: i32,
    lies: i32,
    tiles: Vec<Tile>,
    heights: Vec<u8>,
    places: BTreeMap<Cell, SiteRole>,
    banks: Vec<Cell>,
    old_ways: Vec<Cell>,
}

impl Small {
    fn new(long: i32, across: i32, lies: i32, ground: Ground) -> Self {
        let tile = Tile {
            ground,
            feature: None,
        };
        Self {
            long,
            across,
            lies,
            tiles: vec![tile; (long * across) as usize],
            heights: vec![MAX_HEIGHT_STEPS / 2; ((long + 1) * (across + 1)) as usize],
            places: BTreeMap::new(),
            banks: Vec::new(),
            old_ways: Vec::new(),
        }
    }

    fn sides(&self) -> (i32, i32) {
        if self.lies & 4 == 0 {
            (self.long, self.across)
        } else {
            (self.across, self.long)
        }
    }

    /// Where what is `x` along and `y` across comes to lie, if that is on the land.
    fn at(&self, (x, y): (i32, i32)) -> Option<Cell> {
        if !(0..self.long).contains(&x) || !(0..self.across).contains(&y) {
            return None;
        }
        let x = if self.lies & 1 == 0 {
            x
        } else {
            self.long - 1 - x
        };
        let y = if self.lies & 2 == 0 {
            y
        } else {
            self.across - 1 - y
        };
        Some(if self.lies & 4 == 0 {
            Cell::new(x, y)
        } else {
            Cell::new(y, x)
        })
    }

    fn lay(&mut self, at: (i32, i32), ground: Ground, feature: Option<Feature>) {
        if let Some(c) = self.at(at) {
            let i = c.y * self.sides().0 + c.x;
            self.tiles[i as usize] = Tile { ground, feature };
        }
    }

    /// `ground` with nothing on it, over so much of the land.
    fn lay_all(&mut self, (x, y): (i32, i32), (long, across): (i32, i32), ground: Ground) {
        for (x, y) in (y..y + across).flat_map(|y| (x..x + long).map(move |x| (x, y))) {
            self.lay((x, y), ground, None);
        }
    }

    /// Raises or lowers the land around `at`, by a step less for each `run` of the way from there.
    fn raise(&mut self, at: (i32, i32), steps: i32, run: i32, round: bool, cliff: bool) {
        let (Some(middle), row) = (self.at(at), self.sides().0 + 1) else {
            return;
        };
        for (i, height) in (0..).zip(&mut self.heights) {
            let (x, y) = ((i % row - middle.x).abs(), (i / row - middle.y).abs());
            let away = if round {
                (x * x + y * y).isqrt()
            } else {
                x.max(y)
            };
            let left = (steps.abs() - away / run).max(0) * steps.signum();
            let left = if cliff { left * 2 } else { left };
            *height = (i32::from(*height) + left).clamp(0, i32::from(MAX_HEIGHT_STEPS)) as u8;
        }
    }

    /// The land, where a journey starts at `start`, which is always bare.
    fn area(mut self, start: (i32, i32)) -> Area {
        let (width, height) = self.sides();
        self.lay(start, Ground::Grass, None);
        let start = self.at(start).unwrap();
        let corner = (start.y * (width + 1) + start.x) as usize;
        for next in [
            corner + 1,
            corner + width as usize + 1,
            corner + width as usize + 2,
        ] {
            self.heights[next] = self.heights[corner];
        }
        let id = |c: Cell| EntityId((c.y * width + c.x) as u32 + 1);
        let places = self.places.keys().map(|&c| Place {
            id: id(c),
            kind: EntityKind::Site,
            position: c.center(),
        });
        let roles = self.places.iter().map(|(&c, &role)| (id(c), role));
        let (places, roles) = (places.collect(), roles.collect());
        let mut area = Area::new(width, height, self.tiles, self.heights, places, start)
            .unwrap()
            .with_roles(roles);
        area.set_old(lying(&self.banks, &self.old_ways));
        area
    }
}

/// What a small land is strewn with.
#[derive(Clone, Copy)]
enum Thing {
    House,
    Water,
    Paved(Ground),
    Path,
    Field,
    Bank,
    OldWay,
    Rock,
    Standing,
    Place,
    OtherGround,
    Mound,
    Cliff,
}

const THINGS: [Thing; 15] = [
    Thing::House,
    Thing::Water,
    Thing::Paved(Ground::Road),
    Thing::Paved(Ground::Cartway),
    Thing::Paved(Ground::Footway),
    Thing::Path,
    Thing::Field,
    Thing::Bank,
    Thing::OldWay,
    Thing::Rock,
    Thing::Standing,
    Thing::Place,
    Thing::OtherGround,
    Thing::Mound,
    Thing::Cliff,
];

impl Thing {
    /// The furthest that it matters.
    fn matters(self) -> i32 {
        match self {
            Self::House => FROM_HOUSE,
            Self::Water => FROM_WATER,
            Self::Paved(_) | Self::Path | Self::Field => BY_PATH,
            Self::Bank | Self::OldWay => FROM_WAY,
            Self::Rock => BY_STONE,
            _ => 2,
        }
    }

    fn put(self, land: &mut Small, at: (i32, i32), draws: &mut Draws) {
        let strip = match draws.from(1, 12) {
            length if draws.one_in(2) => (length, 1),
            length => (1, length),
        };
        match self {
            Self::House => land.lay(at, Ground::Grass, Some(Feature::House)),
            Self::Water => land.lay_all(at, strip, Ground::Water),
            Self::Paved(ground) => land.lay_all(at, strip, ground),
            Self::Path => land.lay_all(at, strip, Ground::Dirt),
            Self::Field => {
                let field = (draws.from(2, 8), draws.from(2, 8));
                land.lay_all(at, field, Ground::Dirt);
            }
            Self::Bank => land.banks.extend(land.at(at)),
            Self::OldWay => land.old_ways.extend(land.at(at)),
            Self::Rock => land.lay(at, Ground::Rock, None),
            Self::Standing => {
                let feature = draws.of(&[Feature::Tree, Feature::Fence, Feature::Entrance]);
                land.lay(at, Ground::Grass, Some(feature));
            }
            Self::Place => {
                let role = draws.of(&[SiteRole::Camp, SiteRole::Cairn, SiteRole::BackWay(KIND)]);
                land.places.extend(land.at(at).map(|at| (at, role)));
            }
            Self::OtherGround => land.lay(at, Ground::Stone, None),
            Self::Mound | Self::Cliff => {
                let (steps, cliff) = (draws.from(4, 8), matches!(self, Self::Cliff));
                let steps = steps * draws.of(&[-1, 1]);
                land.raise(at, steps, 1, draws.one_in(2), cliff);
            }
        }
    }
}

/// A small land and how far apart its mouths are to be. Most of it is just far enough from the
/// start and from the edge or just not, and so is what else there is from somewhere on it. Any
/// two kinds of thing lie side by side on one of as many lands as there are pairs of them.
fn drawn(seed: u64) -> (Area, i32) {
    let mut draws = Draws(seed);
    // The nearest that a journey may ask for, or about as far as mouths stay from entrances.
    let apart = match draws.one_in(6) {
        true => FROM_ENTRANCE + draws.from(-1, 20),
        false => draws.from(40, 56),
    };
    let edge = apart / 2;
    let (long, across) = (
        FROM_START + draws.from(12, 40) + edge,
        2 * edge + draws.from(12, 40),
    );
    let mut land = Small::new(long, across, draws.from(0, 7), Ground::Grass);
    let start = (draws.from(0, 2), draws.from(0, across - 1));
    for _ in 0..draws.from(0, 2) {
        let at = (
            draws.from(FROM_START - 20, long - 1),
            draws.from(0, across - 1),
        );
        let (steps, run) = (draws.from(-6, 6), draws.from(2, 5));
        land.raise(at, steps, run, draws.one_in(2), false);
    }
    if draws.one_in(3) {
        let from_entrance = FROM_ENTRANCE.max(apart);
        let x = FROM_START - from_entrance + draws.from(-2, 20);
        let at = land.at((x, draws.from(0, across - 1)));
        let kind = draws.of(&[EntranceKind::Crypt, EntranceKind::Ruins, KIND]);
        land.places
            .extend(at.map(|at| (at, SiteRole::Entrance(kind))));
    }
    let kinds = THINGS.len();
    let pair = [seed as usize % kinds, seed as usize / kinds % kinds].map(|n| THINGS[n]);
    let others: Vec<_> = (0..draws.from(0, 2)).map(|_| draws.of(&THINGS)).collect();
    let mut last = start;
    for (nth, thing) in pair.into_iter().chain(pair).chain(others).enumerate() {
        let away = match draws.one_in(2) {
            true => thing.matters() + draws.from(-2, 2),
            false => draws.from(0, thing.matters()),
        };
        let x = draws.from(-away, away);
        let y = (away * away - x * x).isqrt() * draws.of(&[-1, 1]);
        let somewhere = (
            draws.from(FROM_START - 8, long - edge),
            draws.from(edge, across - edge),
        );
        let from = if nth % 2 == 0 { somewhere } else { last };
        thing.put(&mut land, (from.0 + x, from.1 + y), &mut draws);
        last = from;
    }
    (land.area(start), apart)
}

/// How often the lands put each part of the rule to the test.
#[derive(Default)]
struct Seen {
    /// One cell where nothing but this decides, beside another where it just does not.
    borders: BTreeMap<&'static str, usize>,
    /// Cells which exactly these two refuse.
    pairs: BTreeMap<(&'static str, &'static str), usize>,
}

impl Seen {
    fn add(&mut self, area: &Area, told: &Told) {
        for (nth, name) in told.refusing.iter().enumerate() {
            self.borders.entry(name).or_default();
            for other in &told.refusing[nth + 1..] {
                self.pairs.entry((name, other)).or_default();
            }
        }
        for name in &told.drawing {
            self.borders.entry(name).or_default();
        }
        let open = 1 << (told.drawing.len() - 1);
        for i in 0..told.refused.len() {
            let (refused, drawn) = (told.refused[i], told.drawn[i]);
            if refused.count_ones() == 2 {
                let (a, b) = (refused.trailing_zeros(), refused.ilog2());
                let pair = (told.refusing[a as usize], told.refusing[b as usize]);
                *self.pairs.entry(pair).or_default() += 1;
            }
            // What alone keeps a mouth off here, or alone draws one more than open ground does.
            let decides = match (refused.count_ones(), (drawn & !open).count_ones()) {
                (1, _) if drawn != 0 => told.refusing[refused.trailing_zeros() as usize],
                (0, 1) => told.drawing[(drawn & !open).trailing_zeros() as usize],
                (0, 0) if drawn == open => OPEN,
                _ => continue,
            };
            let c = area.cell_at(i);
            let mut beside = SIDES.iter().filter_map(|&side| area.index(off(c, side)));
            let just_not = beside.any(|n| {
                if refused == 0 {
                    told.refused[n] == 0 && told.luck(n) < told.luck(i)
                } else {
                    told.luck(n) > 0
                }
            });
            *self.borders.entry(decides).or_default() += usize::from(just_not);
        }
    }
}

/// `after` is `before` with an outcrop and its mouth at each of `mouths`, and nothing else.
fn laid_and_nothing_else(before: &Area, after: &Area, mouths: &[Cell]) {
    let place = |&c: &Cell| Place {
        id: EntityId(before.index(c).unwrap() as u32 + 1),
        kind: EntityKind::DungeonEntrance,
        position: c.center(),
    };
    let new: BTreeMap<_, _> = mouths.iter().map(|c| (place(c).id, place(c))).collect();
    let mut places: Vec<_> = before
        .places()
        .iter()
        .chain(new.values())
        .copied()
        .collect();
    places.sort_by_key(|p| p.id);
    assert_eq!(after.places(), places);
    for p in &places {
        let role = match new.contains_key(&p.id) {
            true => Some(SiteRole::Entrance(KIND)),
            false => before.role(p.id),
        };
        assert_eq!(after.role(p.id), role, "{p:?}");
        let steps = match new.contains_key(&p.id) {
            true => Some(WalkSteps::DOWN_NORTH),
            false => before.walk_steps(p.id),
        };
        assert_eq!(after.walk_steps(p.id), steps, "{p:?}");
        assert_eq!(after.basements(p.id), before.basements(p.id), "{p:?}");
    }
    assert_eq!(after.start(), before.start());
    assert_eq!(after.facing, before.facing);
    assert!(after.old() == before.old());

    let sides = |area: &Area| (area.width(), area.height());
    assert_eq!(sides(after), sides(before));
    let outcrops = mouths.iter().flat_map(|&c| OUTCROP.map(|by| off(c, by)));
    let rock: BTreeSet<Cell> = outcrops.collect();
    assert_eq!(
        rock.len(),
        mouths.len() * OUTCROP.len(),
        "one outcrop in another"
    );
    let cells = 0..(before.width() * before.height()) as usize;
    let mut tiles: Vec<_> = cells
        .map(|i| before.tile(before.cell_at(i)).unwrap())
        .collect();
    for &c in &rock {
        tiles[before.index(c).unwrap()].ground = Ground::Rock;
    }
    for &c in mouths {
        tiles[before.index(c).unwrap()].feature = Some(Feature::CaveMouth);
    }
    for (i, tile) in tiles.into_iter().enumerate() {
        let c = before.cell_at(i);
        assert_eq!(after.tile(c), Some(tile), "{c:?}");
        assert_eq!(after.corners(c), before.corners(c), "{c:?}");
    }
    // Whoever came through where the outcrop is now can walk around it, and into its mouth. So
    // an outcrop cuts nothing off, whatever the rest of the land is like.
    for &mouth in mouths {
        for by in (-3..=1).flat_map(|y| (-2..=2).map(move |x| (x, y))) {
            let c = off(mouth, by);
            assert!(before.walkable(c), "{c:?} by the mouth at {mouth:?}");
            assert_eq!(after.walkable(c), !OUTCROP.contains(&by), "{c:?}");
        }
    }
}

#[test]
fn what_is_near_a_place_says_how_much_luck_it_has() {
    let mut seen = Seen::default();
    for seed in 0..2 * (THINGS.len() as u64).pow(2) {
        let (before, apart) = drawn(seed);
        let told = Told::of(&before, apart);
        let ground = Lay::of(&before, apart);
        for i in 0..told.refused.len() {
            let c = before.cell_at(i);
            let luck = told.luck(i);
            let best = if luck == DRAWN { luck } else { 0 };
            let found = (ground.luck(c, false), ground.luck(c, true));
            assert_eq!(
                found,
                (luck, best),
                "{seed}, {apart} apart, {c:?}: {}",
                told.names(i)
            );
        }
        let expected = told.mouths(&before, seed, apart);
        assert_eq!(
            mouths(&before, seed, apart),
            expected,
            "{seed}, {apart} apart"
        );
        let mut after = before.clone();
        open(&mut after, seed, apart);
        laid_and_nothing_else(&before, &after, &expected);
        seen.add(&before, &told);
    }
    println!("{:?}\n{:?}", seen.borders, seen.pairs);
    for (name, times) in seen.borders {
        assert!(times > 0, "no land has a place where only {name} decides");
    }
    let missing: Vec<_> = seen
        .pairs
        .iter()
        .filter(|(_, times)| **times == 0)
        .collect();
    assert!(
        missing.is_empty(),
        "no land has a place that only these refuse: {missing:?}"
    );
}

/// A land of other ground, with a few spots where a mouth may be, each just near enough to one
/// before it to ask which is better, or just not. Beside some or all of them is a stone.
fn spotted(seed: u64) -> (Area, i32) {
    let mut draws = Draws(seed);
    let most = if draws.one_in(6) { 150 } else { 80 };
    let apart = draws.from(40, most);
    let (edge, room) = (apart / 2, apart * 2);
    let (long, across) = (FROM_START + room + edge, 2 * edge + room);
    let mut land = Small::new(long, across, draws.from(0, 7), Ground::Stone);
    let square = i64::from(apart).pow(2);
    let far = |&(x, y): &(i32, i32)| i64::from(x).pow(2) + i64::from(y).pow(2) - square;
    let around =
        (-apart - 1..=apart + 1).flat_map(|y| (-apart - 1..=apart + 1).map(move |x| (x, y)));
    let mut around: Vec<_> = around
        .filter(|by| far(by).abs() <= 2 * i64::from(apart))
        .collect();
    around.sort_by_key(|by| far(by).abs());
    let exactly = around.partition_point(|by| far(by) == 0) as i32;
    let mut spots = vec![(FROM_START + apart, edge + apart)];
    for _ in 0..draws.from(1, 12) {
        let by = match draws.from(0, 3) {
            0 => around[draws.from(0, exactly - 1) as usize],
            1 | 2 => around[draws.from(exactly, 2 * exactly + 40) as usize],
            _ => (draws.from(-room, room), draws.from(-room, room)),
        };
        let from = draws.of(&spots);
        spots.push((from.0 + by.0, from.1 + by.1));
    }
    for &(x, y) in &spots {
        land.lay_all((x - 2, y - 3), (5, 5), Ground::Grass);
    }
    let all = draws.one_in(2);
    for &(x, y) in &spots {
        if all || draws.one_in(4) {
            land.lay((x + 5, y), Ground::Rock, None);
        }
    }
    (land.area((0, 0)), apart)
}

#[test]
fn the_best_draw_has_the_mouth_for_as_far_as_they_are_apart() {
    // Two that are exactly as far apart as they have to be, and two that ask nothing of each other.
    let (mut exactly, mut beyond, mut among) = (0, 0, BTreeSet::new());
    for land in 0..40 {
        let (area, apart) = spotted(land);
        let told = Told::of(&area, apart);
        let may: Vec<_> = (0..told.refused.len())
            .filter(|&i| told.luck(i) > 0)
            .collect();
        let square = i64::from(apart).pow(2);
        let mut seeds: Vec<u64> = (0..8).collect();
        for (nth, &a) in may.iter().enumerate() {
            for &b in &may[..nth] {
                let far = area.cell_at(a).distance_squared(area.cell_at(b));
                beyond += usize::from(far > square && far <= square + i64::from(apart));
                if far == square {
                    exactly += 1;
                    // A seed by which both have so good a draw that they are asked about first.
                    let worse = |seed: &u64| {
                        let first = mix(seed ^ SALT);
                        (mix(first ^ a as u64) >> 8).max(mix(first ^ b as u64) >> 8)
                    };
                    seeds.extend((8..1 << 14).min_by_key(worse));
                }
            }
        }
        for seed in seeds {
            let expected = told.mouths(&area, seed, apart);
            assert_eq!(
                mouths(&area, seed, apart),
                expected,
                "{land}, {seed}, {apart} apart"
            );
            among.insert(expected.len());
        }
    }
    println!("{exactly} exactly, {beyond} just beyond, {among:?} mouths");
    assert!(exactly > 0 && beyond > 0 && among.len() > 3);
}

/// Nothing small shows that everybody gets to a mouth, that the old roads stay where they were and
/// that the size of the land changes nothing. As the first is asked about every place where any
/// draw could put a mouth, a few lands tell more of it than one draw on each of many.
#[test]
fn a_whole_land_keeps_its_ways_wherever_its_mouths_are() {
    const LANDS: u64 = 3;
    std::thread::scope(|all| {
        for seed in 1..=LANDS {
            all.spawn(move || keeps_its_ways(seed));
        }
    });
}

fn keeps_its_ways(seed: u64) {
    let before = land(seed);
    let there = reachable(&before);
    let still_there = |after: &Area| {
        for (i, now) in reachable(after).into_iter().enumerate() {
            let c = before.cell_at(i);
            assert_eq!(now, there[i] && after.walkable(c), "{c:?} on {seed}");
        }
    };
    // The least that a journey may ask for, and in turn what the game is to have and far more.
    for apart in [40, [78, 150, 301][seed as usize % 3]] {
        let told = Told::of(&before, apart);
        let expected = told.mouths(&before, seed, apart);
        let found = mouths(&before, seed, apart);
        assert_eq!(found, expected, "{seed}, {apart} apart");
        let enough = if apart <= 78 { 25 } else { 0 };
        assert!(found.len() > enough, "{} on {seed}", found.len());
        let mut after = before.clone();
        open(&mut after, seed, apart);
        after.trace();
        laid_and_nothing_else(&before, &after, &expected);
        still_there(&after);
    }

    // As many outcrops at once as there is room for, more than any distance would allow.
    let told = Told::of(&before, 40);
    let mut taken = vec![false; there.len()];
    let mut crowd = Vec::new();
    for i in (0..there.len()).filter(|&i| told.luck(i) > 0) {
        let c = before.cell_at(i);
        assert!(there[i], "nobody gets to {c:?} on {seed}");
        let mut own = OUTCROP.into_iter().chain([(0, 0)]).map(|by| off(c, by));
        if own.all(|c| !taken[before.index(c).unwrap()]) {
            crowd.push(c);
            for by in (-3..=1).flat_map(|y| (-2..=2).map(move |x| (x, y))) {
                taken[before.index(off(c, by)).unwrap()] = true;
            }
        }
    }
    println!("{seed}: {} at once", crowd.len());
    let mut after = before.clone();
    after.open_entrances(crowd.clone(), SiteRole::Entrance(KIND), &OUTCROP);
    laid_and_nothing_else(&before, &after, &crowd);
    still_there(&after);
}

/// With caves enabled, nobody (player, residents, enemies) and nothing (items, carts, sites)
/// ever starts inside an outcrop rock cell.
#[test]
fn nobody_and_nothing_starts_inside_outcrop_rock() {
    for seed in [1_u64, 4, 7, 13, 21] {
        let mut given =
            Given::at_midnight(&CONTENT, APPRAISAL, COMBAT, VITALS, Dungeons::built_in());
        given.start = Start::read(&start_text(8, 0)).unwrap();
        given.start.cave_spacing = Some(78);
        let world = UnderWay::with_every_dungeon(seed, SurfaceTuning::STANDARD, &given)
            .unwrap()
            .arrive()
            .unwrap();
        let area = world.area();
        let caves: Vec<Cell> = area
            .places()
            .iter()
            .filter(|p| area.role(p.id) == Some(SiteRole::Entrance(KIND)))
            .map(|p| p.position.cell())
            .collect();
        assert!(!caves.is_empty(), "seed {seed} placed no caves");
        let rock_cells: BTreeSet<Cell> = caves
            .iter()
            .flat_map(|&c| {
                OUTCROP
                    .iter()
                    .map(move |&(dx, dy)| Cell::new(c.x + dx, c.y + dy))
            })
            .collect();
        let start_cell = world.observe().player.position.cell();
        assert!(
            !rock_cells.contains(&start_cell),
            "player in rock on {seed}"
        );
        for p in area.places() {
            assert!(
                !rock_cells.contains(&p.position.cell()),
                "place {:?} in rock on {seed}",
                p.position.cell()
            );
        }
        let placed = world.surface_placed_cells();
        assert!(!placed.is_empty(), "no surface entities placed on {seed}");
        for cell in placed {
            assert!(
                !rock_cells.contains(&cell) && area.walkable(cell),
                "actor or thing at {cell:?} inside rock on {seed}"
            );
        }
    }
}

/// Today's shipped start.json has cave_spacing_m: null, so a started journey has zero caves,
/// zero walk_steps, an untouched surface Area, and walks identically without triggering stepped
/// passages.
#[test]
fn null_cave_spacing_leaves_shipped_journey_untouched() {
    use crate::explore::{Command, Event, Pos, TICK_MICROS};
    let shipped = include_str!("../../../../../../content/journey/start.json");
    let start = Start::read(shipped).unwrap();
    assert!(!start.has_caves());
    let mut given = Given::at_midnight(&CONTENT, APPRAISAL, COMBAT, VITALS, Dungeons::built_in());
    given.start = start;
    let mut world = UnderWay::with_every_dungeon(7, SurfaceTuning::STANDARD, &given)
        .unwrap()
        .arrive()
        .unwrap();
    let area = world.area();
    for p in area.places() {
        assert_ne!(area.role(p.id), Some(SiteRole::Entrance(KIND)));
        assert_eq!(area.walk_steps(p.id), None);
    }
    let bare = land(7);
    assert_eq!(area.width(), bare.width());
    assert_eq!(area.height(), bare.height());
    for i in 0..(bare.width() * bare.height()) as usize {
        let c = bare.cell_at(i);
        assert_eq!(area.tile(c).unwrap().ground, bare.tile(c).unwrap().ground);
        assert_eq!(area.corners(c), bare.corners(c));
    }
    let start_pos = world.observe().player.position;
    let goal = Pos {
        x: start_pos.x,
        y: start_pos.y + 4 * crate::explore::UNITS_PER_TILE,
    };
    world.apply(Command::MoveTo(goal)).unwrap();
    for _ in 0..60 {
        let events = world.advance(TICK_MICROS);
        assert!(
            !events
                .iter()
                .any(|e| matches!(e, Event::FloorChanged { .. })),
            "null-cave journey emitted FloorChanged: {events:?}"
        );
    }
    assert_ne!(world.observe().player.position, start_pos);
    let rebuilt = world.save_state().rebuild().unwrap();
    assert_eq!(rebuilt.observe(), world.observe());
    assert_eq!(rebuilt.land_since(0), world.land_since(0));
}

#[test]
fn start_has_caves_follows_definition_spacing() {
    let shipped = include_str!("../../../../../../content/journey/start.json");
    assert!(!Start::read(shipped).unwrap().has_caves());
    for spacing in [40, 78, 1000] {
        let with = shipped.replace("null", &spacing.to_string());
        assert!(Start::read(&with).unwrap().has_caves(), "spacing {spacing}");
    }
}
