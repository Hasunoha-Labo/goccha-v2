//! Where the small caves of a land open. Every cell draws a number, and the land around it says
//! how much luck comes with it: stone, a steep place and the side of a path draw one, open ground
//! hardly ever, and where one may not be there is none. The best draw for as far as `apart`
//! around it is a mouth. So one number sets how many there are, no kind of place has a rule of its
//! own, and what one land gets asks nothing of the lands beside it.
//!
//! They are laid on the finished land, which they change nowhere but in their own cells.
use super::{EntranceKind, SiteRole};
use crate::explore::area::{Area, Cell, Feature, Ground};
use crate::explore::dungeon::mix;
use std::collections::{BTreeMap, BTreeSet};

#[cfg(test)]
mod tests;

/// From the start of a journey, straight: at least a minute's walk [m].
const FROM_START: i32 = 144;
/// From any other entrance, where `apart` is no more [m].
const FROM_ENTRANCE: i32 = 112;
/// Further than this from a house, from water, and from a way, worked ground and the banks of
/// those who lived here before [m].
const FROM_HOUSE: i32 = 39;
const FROM_WATER: i32 = 7;
const FROM_WAY: i32 = 4;
/// Surrounding cells turned into solid rock for each mouth's hillside outcrop (3 wide x 2 behind
/// plus both sides; the mouth cell (0, 0) stays walkable).
pub(in crate::explore) const OUTCROP: [(i32, i32); 8] = [
    (-1, -2),
    (0, -2),
    (1, -2),
    (-1, -1),
    (0, -1),
    (1, -1),
    (-1, 0),
    (1, 0),
];
/// Maximum corner height span [steps] across the 3x3 outcrop footprint.
const MAX_SPAN: u8 = 2;
/// As far as stone and a path draw one [m].
const BY_STONE: i32 = 12;
const BY_PATH: i32 = 7;
/// Ground that rises by as many steps over eight metres is steep.
const STEEP: i32 = 3;
/// Open ground is as good as any where nothing as far off is lower [m].
const HOLLOW: i32 = 24;
/// How much better a draw is beside stone, a steep place or a path than on open ground.
const DRAWN: u64 = 64;

/// Above every draw.
const WORST: u64 = 1 << 56;
const SALT: u64 = 0x736d_616c_6c21;
const SIDES: [(i32, i32); 4] = [(1, 0), (0, 1), (-1, 0), (0, -1)];

/// What opens there.
pub(in crate::explore) const KIND: EntranceKind = EntranceKind::RockCave;

/// Opens the caves of `area`. [`Area::trace`] has told what lies in the ground.
pub(in crate::explore) fn open(area: &mut Area, seed: u64, apart: i32) {
    let mouths = mouths(area, seed, apart);
    area.open_entrances(mouths, SiteRole::Entrance(KIND), &OUTCROP);
}

/// The lower, the better. The cell settles a draw that two have.
type Key = (u64, usize);

/// Asks the best draws first, everywhere, and ever worse ones after that, but only where nothing
/// asked so far is near: hardly one cell in a hundred is looked at.
fn mouths(area: &Area, seed: u64, apart: i32) -> Vec<Cell> {
    let ground = Lay::of(area, apart);
    let first = mix(seed ^ SALT);
    let draw = |i: usize| mix(first ^ i as u64) >> 8;
    // The key of a cell where it is below `limit`.
    let key = |i: usize, limit: u64| -> Option<Key> {
        let drawn = draw(i);
        if drawn / DRAWN >= limit {
            return None;
        }
        let luck = ground.luck(area.cell_at(i), drawn >= limit);
        let key = drawn.checked_div(luck)?;
        (key < limit).then_some((key, i))
    };
    let cells = |low: Cell, high: Cell| {
        let row = move |y| (low.x.max(0)..=high.x.min(area.width() - 1)).map(move |x| (x, y));
        (low.y.max(0)..=high.y.min(area.height() - 1)).flat_map(row)
    };
    let index = |(x, y): (i32, i32)| (y * area.width() + x) as usize;

    // Among as many cells as lie within `apart` of one, a dozen draw below this.
    let around = 355 * i128::from(apart).pow(2) / 113;
    let mut limit = (12 * i128::from(WORST) / around) as u64;
    let mut asked: Vec<Key> = (0..(area.width() * area.height()) as usize)
        .filter_map(|i| key(i, limit))
        .collect();
    let mut near = Near::new(area, &asked, apart);
    let mut mouths: Vec<Key> = asked
        .iter()
        .copied()
        .filter(|&own| !near.better(own, area.cell_at(own.1), apart))
        .collect();

    // One further off than this from the middle of a square may leave some of it alone.
    let whole = apart - SQUARE * 3 / 4;
    let mut open: Vec<Cell> = ground.squares().collect();
    // Once eight times as far as before, and then all there is: few squares are left by then.
    for further in [limit.saturating_mul(8).min(WORST), WORST] {
        const NONE: Key = (u64::MAX, usize::MAX);
        open.retain(|c| !near.better(NONE, Cell::new(c.x + SQUARE / 2, c.y + SQUARE / 2), whole));
        let before = limit;
        limit = further;
        let mut more = Vec::new();
        for &corner in &open {
            let last = Cell::new(corner.x + SQUARE - 1, corner.y + SQUARE - 1);
            more.extend(cells(corner, last).filter_map(|(x, y)| {
                let own = key(index((x, y)), limit).filter(|own| own.0 >= before)?;
                (!near.better(NONE, Cell::new(x, y), apart)).then_some(own)
            }));
        }
        let among = Near::new(area, &more, apart);
        // Those passed over, for something is near them, may still be better than one of these.
        let best = |own: Key| {
            let at = area.cell_at(own.1);
            let (low, high) = (
                Cell::new(at.x - apart, at.y - apart),
                Cell::new(at.x + apart, at.y + apart),
            );
            let mut around = cells(low, high);
            !among.better(own, at, apart)
                && !around.any(|(x, y)| {
                    let i = index((x, y));
                    (draw(i) / DRAWN, i) < own
                        && at.distance_squared(Cell::new(x, y)) <= i64::from(apart).pow(2)
                        && key(i, own.0 + 1).is_some_and(|other| other < own)
                })
        };
        mouths.extend(more.iter().copied().filter(|&own| best(own)));
        asked.extend(more);
        near = Near::new(area, &asked, apart);
    }
    let mut mouths: Vec<_> = mouths.into_iter().map(|own| own.1).collect();
    mouths.sort_unstable();
    mouths.into_iter().map(|i| area.cell_at(i)).collect()
}

/// Side of the squares the land is asked about first [cells].
const SQUARE: i32 = 8;

const WATER: u8 = 1;
const HOUSE: u8 = 2;
const STONE: u8 = 4;
const BARE: u8 = 8;
const BANK: u8 = 16;

/// The land, and what there is of it in each square, so that most of it is never looked at.
struct Lay<'a> {
    area: &'a Area,
    wide: i32,
    holds: Vec<u8>,
    banks: BTreeSet<Cell>,
    /// The start and the other entrances, and how far to stay from each.
    clear_of: Vec<(Cell, i64)>,
    /// Half of `apart`, so that a mouth keeps its distance from any on the land beside this one.
    edge: i32,
}

impl<'a> Lay<'a> {
    fn of(area: &'a Area, apart: i32) -> Self {
        let wide = (area.width() + SQUARE - 1) / SQUARE;
        let high = (area.height() + SQUARE - 1) / SQUARE;
        let square = |c: Cell| (c.y / SQUARE * wide + c.x / SQUARE) as usize;
        let mut holds = vec![0; (wide * high) as usize];
        for i in 0..(area.width() * area.height()) as usize {
            let cell = area.cell_at(i);
            let tile = area.tile(cell).expect("a cell of the land");
            let ground = match tile.ground {
                Ground::Water => WATER,
                Ground::Rock => STONE,
                Ground::Road | Ground::Cartway | Ground::Footway | Ground::Dirt => BARE,
                Ground::Grass | Ground::Stone => 0,
            };
            let house = u8::from(tile.feature == Some(Feature::House)) * HOUSE;
            holds[square(cell)] |= ground | house;
        }
        let banks: BTreeSet<_> = area.old().cells().chain(area.old().way_cells()).collect();
        for &bank in &banks {
            holds[square(bank)] |= BANK;
        }
        let from_entrance = i64::from(FROM_ENTRANCE.max(apart)).pow(2);
        let entrances = area.places().iter();
        let entrances = entrances
            .filter(|p| matches!(area.role(p.id), Some(SiteRole::Entrance(_))))
            .map(|p| (p.position.cell(), from_entrance));
        let start = (area.start(), i64::from(FROM_START).pow(2));
        Self {
            area,
            wide,
            holds,
            banks,
            clear_of: std::iter::once(start).chain(entrances).collect(),
            edge: apart / 2,
        }
    }

    /// The first cell of each square that may have a mouth in it.
    fn squares(&self) -> impl Iterator<Item = Cell> {
        let corners = (0..self.holds.len() as i32)
            .map(|n| Cell::new(n % self.wide * SQUARE, n / self.wide * SQUARE));
        corners.filter(|&c| {
            let last = SQUARE - 1;
            let corners = [(0, 0), (last, 0), (0, last), (last, last)];
            let corners = corners.map(|(x, y)| Cell::new(c.x + x, c.y + y));
            let near = |&(from, r)| corners.iter().all(|c| c.distance_squared(from) < r);
            corners.iter().any(|&c| self.inland(c)) && !self.clear_of.iter().any(near)
        })
    }

    fn inland(&self, c: Cell) -> bool {
        let inside = |v: i32, side: i32| (self.edge..side - self.edge).contains(&v);
        inside(c.x, self.area.width()) && inside(c.y, self.area.height())
    }

    /// What a draw is divided by: 0 where no mouth may be. `well` asks only for the best.
    fn luck(&self, c: Cell, well: bool) -> u64 {
        if !self.free(c) || !self.inland(c) {
            return 0;
        }
        let drawn = self.drawn(c);
        if (!drawn && (well || !self.hollow(c))) || !self.allowed(c) {
            return 0;
        }
        if drawn { DRAWN } else { 1 }
    }

    /// Whether `found` holds for a cell within `r`, of those in squares that hold any `of` it.
    fn within(&self, c: Cell, r: i32, of: u8, found: impl Fn(Cell) -> bool) -> bool {
        let span = |v: i32, side: i32| (v - r).max(0)..=(v + r).min(side - 1);
        let (across, down) = (span(c.x, self.area.width()), span(c.y, self.area.height()));
        let part = |all: &std::ops::RangeInclusive<i32>, nth: i32| {
            (nth * SQUARE).max(*all.start())..=(nth * SQUARE + SQUARE - 1).min(*all.end())
        };
        (down.start() / SQUARE..=down.end() / SQUARE).any(|y| {
            (across.start() / SQUARE..=across.end() / SQUARE).any(|x| {
                self.holds[(y * self.wide + x) as usize] & of != 0
                    && part(&down, y).any(|y| {
                        part(&across, x).any(|x| {
                            let at = Cell::new(x, y);
                            c.distance_squared(at) <= i64::from(r).pow(2) && found(at)
                        })
                    })
            })
        })
    }

    fn is(&self, c: Cell, ground: Ground) -> bool {
        self.area.tile(c).is_some_and(|tile| tile.ground == ground)
    }

    fn road(&self, c: Cell) -> bool {
        let road = |ground: Ground| ground.is_road() || ground == Ground::Footway;
        self.area.tile(c).is_some_and(|tile| road(tile.ground))
    }

    fn bare(&self, c: Cell) -> bool {
        self.road(c) || self.is(c, Ground::Dirt)
    }

    /// Whether feet made it bare, and not a plough: a path is narrow.
    fn path(&self, c: Cell) -> bool {
        let around = (-2..=2).flat_map(|y| (-2..=2).map(move |x| (x, y)));
        let bare = |&(x, y): &(i32, i32)| self.bare(Cell::new(c.x + x, c.y + y));
        self.road(c) || self.bare(c) && around.filter(bare).count() <= 10
    }

    fn free(&self, c: Cell) -> bool {
        let Some(tile) = self.area.tile(c) else {
            return false;
        };
        let place = |i| self.area.places_at(i).next().is_some();
        tile.feature.is_none()
            && matches!(tile.ground, Ground::Grass | Ground::Dirt)
            && self.area.walkable(c)
            && !self.area.index(c).is_some_and(place)
    }

    fn level(&self, x: i32, y: i32) -> i32 {
        let inside = Cell::new(
            x.clamp(0, self.area.width() - 1),
            y.clamp(0, self.area.height() - 1),
        );
        let corners = self.area.corners(inside).expect("clamped to the land");
        i32::from(corners.nw)
    }

    fn drawn(&self, c: Cell) -> bool {
        let rises = |&(x, y): &(i32, i32)| {
            let above = self.level(c.x + 6 * x, c.y + 6 * y);
            above - self.level(c.x - 2 * x, c.y - 2 * y) >= STEEP
        };
        SIDES.iter().any(rises)
            || self.within(c, BY_STONE, STONE, |c| self.is(c, Ground::Rock))
            || self.within(c, BY_PATH, BARE, |c| self.path(c))
    }

    fn hollow(&self, c: Cell) -> bool {
        let own = self.level(c.x, c.y);
        let far = SIDES
            .iter()
            .map(|(x, y)| (c.x + HOLLOW * x, c.y + HOLLOW * y));
        far.into_iter().all(|(x, y)| self.level(x, y) <= own)
    }

    fn even_ground(&self, c: Cell) -> bool {
        let (mut low, mut high) = (u8::MAX, 0u8);
        for dy in -2..=0 {
            for dx in -1..=1 {
                let Some(corners) = self.area.corners(Cell::new(c.x + dx, c.y + dy)) else {
                    return false;
                };
                for h in [corners.nw, corners.ne, corners.sw, corners.se] {
                    low = low.min(h);
                    high = high.max(h);
                }
            }
        }
        high.saturating_sub(low) <= MAX_SPAN
    }

    fn allowed(&self, c: Cell) -> bool {
        let house = |c| {
            let tile = self.area.tile(c);
            tile.is_some_and(|tile| tile.feature == Some(Feature::House))
        };
        self.clear_of
            .iter()
            .all(|&(from, r)| c.distance_squared(from) >= r)
            && (-3..=1).all(|y| (-2..=2).all(|x| self.free(Cell::new(c.x + x, c.y + y))))
            && self.even_ground(c)
            && !self.within(c, FROM_WATER, WATER, |c| self.is(c, Ground::Water))
            && !self.within(c, FROM_WAY, BARE, |c| self.bare(c))
            && !self.within(c, FROM_WAY, BANK, |c| self.banks.contains(&c))
            && !self.within(c, FROM_HOUSE, HOUSE, house)
    }
}

/// The keys of each square of the land, the best first.
struct Near<'a> {
    area: &'a Area,
    side: i32,
    squares: BTreeMap<(i32, i32), Vec<Key>>,
}

impl<'a> Near<'a> {
    fn new(area: &'a Area, keys: &[Key], apart: i32) -> Self {
        let side = (apart / 2).max(1);
        let mut squares = BTreeMap::<_, Vec<_>>::new();
        for &key in keys {
            let at = area.cell_at(key.1);
            let square = squares.entry((at.y / side, at.x / side)).or_default();
            square.push(key);
        }
        for square in squares.values_mut() {
            square.sort_unstable();
        }
        Self {
            area,
            side,
            squares,
        }
    }

    /// Whether one better than `own` lies within `r` of `at`.
    fn better(&self, own: Key, at: Cell, r: i32) -> bool {
        let span = |v: i32| (v - r).div_euclid(self.side)..=(v + r).div_euclid(self.side);
        span(at.y).any(|y| {
            let row = self
                .squares
                .range((y, *span(at.x).start())..=(y, *span(at.x).end()));
            row.flat_map(|(_, keys)| keys.iter().take_while(|&&key| key < own))
                .any(|key| self.area.cell_at(key.1).distance_squared(at) <= i64::from(r).pow(2))
        })
    }
}
