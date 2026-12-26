//! What is left in the ground of those who lived here before: the roads the vanished village
//! took to the crypt where it buried its dead and to the town, the plots of its houses, and that
//! of whoever kept the graves. Low banks under the grass, too low to feel underfoot. Nobody
//! notices them but while the sun of the morning lies flat on the land.
//!
//! All of it follows from the finished land and its sites, so it is worked out whenever a world
//! is begun or resumed and no record holds it. No rule of movement or sight asks for it.
use super::{EntranceKind, SiteRole};
use crate::explore::area::{Area, Cell, Corners, Ground, Pos, UNITS_PER_TILE};
use crate::explore::dungeon::mix;
use crate::explore::spatial::clear_segment;
use crate::explore::time::CalendarTime;
use std::cmp::Reverse;
use std::collections::{BTreeSet, BinaryHeap};

/// What a bank was.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum OldKind {
    /// The raised edge of the road.
    Road,
    /// The outer wall of a house.
    Wall,
    /// A wall between its rooms.
    Partition,
}

/// A short straight piece of a bank, on bare grass from end to end.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub struct OldBank {
    pub kind: OldKind,
    pub from: Pos,
    pub to: Pos,
    /// How much of its height is left at either end, in percent. It runs out to nothing where the
    /// bank stops, and two pieces that meet are equally high there.
    pub left: [u8; 2],
}

impl OldBank {
    fn middle(self) -> Cell {
        let half = |a: i32, b: i32| a + (b - a) / 2;
        let (x, y) = (half(self.from.x, self.to.x), half(self.from.y, self.to.y));
        Pos { x, y }.cell()
    }
}

/// How far off the shadow of a bank is noticed. Land is seen in detail much nearer than that,
/// but a road is long: the eye follows it (#115).
pub const OLD_SIGHT_M: i32 = 32;
/// The minutes of the day the banks throw a shadow in: from sunrise until the owner's nine.
pub const OLD_MINUTES: std::ops::Range<u32> = 5 * 60..9 * 60;

const TILE: i64 = UNITS_PER_TILE as i64;
/// Length of one piece.
const PIECE: i64 = TILE / 2;
/// How many pieces on end went where the rain took one.
const WASHED: usize = 3;
/// A road swings this far to one side and then to the other, and turns again after so much.
const SWING: [i64; 2] = [TILE / 2, TILE];
const BENDS: [i64; 2] = [8 * TILE, 15 * TILE];
/// From the middle of the road to either edge, here less and there more.
const HALF_ROAD: [i64; 2] = [TILE, TILE * 13 / 10];
/// What time has left of a bank's height, in percent, and after how far that turns.
const LEFT: [i64; 2] = [70, 100];
const DELLS: [i64; 2] = [3 * TILE, 6 * TILE];
/// From the middle of the road to the front of a house.
const FRONT: i64 = TILE * 27 / 10;

#[derive(Debug, Default, PartialEq, Eq)]
pub(in crate::explore) struct OldGround {
    /// The middle of each road: from the village to the crypt, and from the town to where it met
    /// that one.
    ways: Vec<Vec<Pos>>,
    banks: Vec<OldBank>,
}

impl OldGround {
    pub(in crate::explore) fn of(area: &Area) -> Self {
        let site = |role| {
            let mut places = area.places().iter();
            places.find(|p| area.role(p.id) == Some(role))
        };
        let (Some(village), Some(crypt), Some(town)) = (
            site(SiteRole::FormerSettlement),
            site(SiteRole::Entrance(EntranceKind::Crypt)),
            site(SiteRole::PlazaWell),
        ) else {
            return Self::default();
        };
        let key = mix(u64::from(village.id.0) << 32 | u64::from(crypt.id.0));
        let graves = Trodden::default().road(area, village.position, crypt.position);
        let graves = swung(&graves, mix(key ^ 2));
        let fork = Trodden::along(area, &graves).road(area, town.position, village.position);
        let fork = swung(&fork, mix(key ^ 3));
        let ways = vec![graves, fork];
        let mut banks = Vec::new();
        for (n, way) in ways.iter().enumerate() {
            let key = mix(key ^ (4 + n as u64));
            let width = Drift::new(key, way.len(), BENDS, HALF_ROAD);
            for side in [-1, 1] {
                let key = mix(key ^ (side + 2) as u64);
                let left = Drift::new(key, way.len(), DELLS, LEFT);
                let point = |i| (beside(way, i, 0, side * width.at(i)), left.at(i));
                let edge = Line {
                    kind: OldKind::Road,
                    key,
                    points: (0..way.len()).map(point).collect(),
                };
                // Where they met, neither had an edge across the other.
                let other = &ways[1 - n];
                let off = |at| other.iter().all(|&p| apart(p, at) >= HALF_ROAD[0]);
                banks.extend(edge.pieces(area, off));
            }
        }
        for plot in plots(area, &ways, key) {
            for wall in plot.walls(key) {
                banks.extend(wall.pieces(area, |_| true));
            }
        }
        Self { ways, banks }
    }

    /// Where the banks are.
    pub(in crate::explore) fn cells(&self) -> impl Iterator<Item = Cell> {
        self.banks.iter().map(|bank| bank.middle())
    }

    /// Every cell along the vanished roads, including stretches where rain washed out the banks.
    pub(in crate::explore) fn way_cells(&self) -> impl Iterator<Item = Cell> {
        self.ways.iter().flatten().map(|p| p.cell())
    }

    #[cfg(test)]
    pub(in crate::explore) fn banks(&self) -> &[OldBank] {
        &self.banks
    }

    /// The pieces whose shadows someone standing in `eye` sees `now`.
    pub(in crate::explore) fn seen(
        &self,
        area: &Area,
        eye: Cell,
        now: CalendarTime,
    ) -> Vec<OldBank> {
        if !OLD_MINUTES.contains(&(u32::from(now.hour) * 60 + u32::from(now.minute))) {
            return Vec::new();
        }
        let near = i64::from(OLD_SIGHT_M).pow(2);
        let clear = |cell: Cell| {
            eye.distance_squared(cell) <= near
                && clear_segment(eye.center(), cell.center(), |c| area.opaque(c))
        };
        let banks = self.banks.iter().copied();
        banks.filter(|bank| clear(bank.middle())).collect()
    }
}

/// A number that changes slowly along a line of pieces: it turns now and again, and goes smoothly
/// from one turn to the next.
struct Drift(Vec<(i64, i64)>);

fn draw(key: u64, [low, high]: [i64; 2]) -> i64 {
    low + (mix(key) % (high - low + 1) as u64) as i64
}

impl Drift {
    /// Along `count` points, between two turns `every` so far, at each of them `within` those.
    fn new(key: u64, count: usize, every: [i64; 2], within: [i64; 2]) -> Self {
        let end = count as i64 * PIECE;
        let mut turns = Vec::new();
        let mut at = 0;
        for n in 0.. {
            turns.push((at, draw(key ^ (2 * n + 1), within)));
            if at >= end {
                break;
            }
            at += draw(key ^ (2 * n + 2), every);
        }
        Self(turns)
    }

    fn at(&self, point: usize) -> i64 {
        let along = point as i64 * PIECE;
        let next = self.0.partition_point(|turn| turn.0 <= along);
        let [Some(&(a, from)), Some(&(b, to))] = [self.0.get(next - 1), self.0.get(next)] else {
            return self.0[next - 1].1;
        };
        let t = (along - a) * 1024 / (b - a);
        from + (to - from) * ((t * t * (3 * 1024 - 2 * t)) >> 20) / 1024
    }
}

/// `way` as feet took it, never straight for long. Both ends stay where they are.
fn swung(way: &[Pos], key: u64) -> Vec<Pos> {
    let Drift(mut turns) = Drift::new(key, way.len(), BENDS, SWING);
    for (n, turn) in turns.iter_mut().enumerate() {
        turn.1 *= if (n as u64 ^ key).is_multiple_of(2) {
            1
        } else {
            -1
        };
    }
    turns[0].1 = 0;
    let end = (way.len() as i64 - 1) * PIECE;
    turns.retain(|&(at, _)| at == 0 || at + BENDS[0] <= end);
    turns.push((end, 0));
    let swing = Drift(turns);
    let line: Vec<_> = (0..way.len())
        .map(|i| beside(way, i, 0, swing.at(i)))
        .collect();
    paced(&line)
}

/// A bank from one of its ends to the other, with how much of its height is left at each point.
struct Line {
    kind: OldKind,
    key: u64,
    points: Vec<(Pos, i64)>,
}

impl Line {
    /// What still lies of it: where there `was` any, on bare grass, off today's ways, and with a
    /// stretch washed out here and there. It runs out over the last piece before each gap.
    fn pieces(&self, area: &Area, was: impl Fn(Pos) -> bool) -> Vec<OldBank> {
        let bare = |at: Pos| {
            let tile = area.tile(at.cell());
            tile.is_some_and(|t| t.ground == Ground::Grass && t.feature.is_none())
        };
        let bank = |i: usize, left| OldBank {
            kind: self.kind,
            from: self.points[i].0,
            to: self.points[i + 1].0,
            left,
        };
        let lies: Vec<bool> = (0..self.points.len() - 1)
            .map(|i| {
                let bank = bank(i, [0; 2]);
                let washed = mix(self.key ^ (i / WASHED) as u64).is_multiple_of(12);
                let middle = bank.middle();
                !washed
                    && was(bank.from)
                    && [bank.from, bank.to, middle.center()].into_iter().all(bare)
                    && !worn(area, middle)
            })
            .collect();
        let left = |i: usize| {
            let on = i > 0 && lies.get(i - 1..=i) == Some(&[true; 2]);
            if on { self.points[i].1 as u8 } else { 0 }
        };
        (0..lies.len())
            .filter(|&i| lies[i])
            .map(|i| bank(i, [left(i), left(i + 1)]))
            .filter(|bank| bank.left != [0; 2])
            .collect()
    }
}

/// Whether today's feet go through or past `cell`: they have levelled what was beside their way.
fn worn(area: &Area, cell: Cell) -> bool {
    let beside = (-1..=1).flat_map(|y| (-1..=1).map(move |x| Cell::new(cell.x + x, cell.y + y)));
    beside.filter_map(|c| area.tile(c)).any(|t| {
        t.ground.is_road() || matches!(t.ground, Ground::Dirt | Ground::Stone | Ground::Footway)
    })
}

/// Cells between two points the road is laid out by.
const GRID: i32 = 4;
/// What a stretch costs: straight on, across, for a step up or down, and over water or rock.
const STRAIGHT: i32 = 10;
const ACROSS: i32 = 14;
const CLIMB: i32 = 6;
const WATER: i32 = 40;
const ROCK: i32 = 60;

/// The nodes of the grid that have a road already.
#[derive(Default)]
struct Trodden<'a> {
    nodes: BTreeSet<i32>,
    way: &'a [Pos],
}

fn node(area: &Area, at: Pos) -> i32 {
    at.cell().y / GRID * columns(area) + at.cell().x / GRID
}

fn columns(area: &Area) -> i32 {
    (area.width() - 1) / GRID + 1
}

impl<'a> Trodden<'a> {
    fn along(area: &Area, way: &'a [Pos]) -> Self {
        let nodes = way.iter().map(|&p| node(area, p)).collect();
        Self { nodes, way }
    }

    /// The easiest way over the land, as feet wear it: round the hills rather than over them, and
    /// through water only to get across. Trees have grown since. It ends where it meets a road.
    /// Points half a metre apart.
    fn road(&self, area: &Area, from: Pos, to: Pos) -> Vec<Pos> {
        let (w, h) = (columns(area), (area.height() - 1) / GRID + 1);
        let last = Cell::new(area.width() - 1, area.height() - 1);
        let cell = |i: i32| {
            let middle = |n: i32, max: i32| (n * GRID + GRID / 2).min(max);
            Cell::new(middle(i % w, last.x), middle(i / w, last.y))
        };
        let (start, end) = (node(area, from), node(area, to));
        let left = |i: i32| {
            let (x, y) = ((i % w - end % w).abs(), (i / w - end / w).abs());
            // Never more than is left, or a road there already would not be found.
            let all = STRAIGHT * x.max(y) + (ACROSS - STRAIGHT) * x.min(y);
            if self.nodes.is_empty() { all } else { all / 2 }
        };
        let level = |c: Cell| area.corners(c).map_or(0, |c: Corners| i32::from(c.nw));
        let ground = |c: Cell| match area.tile(c).map(|t| t.ground) {
            Some(Ground::Water) => WATER,
            Some(Ground::Rock) => ROCK,
            _ => 0,
        };
        let mut cost = vec![i32::MAX; (w * h) as usize];
        let mut before = vec![start; cost.len()];
        cost[start as usize] = 0;
        let mut open = BinaryHeap::from([Reverse((left(start), start))]);
        while let Some(Reverse((guess, i))) = open.pop() {
            if i == end {
                break;
            }
            let so_far = cost[i as usize];
            if guess > so_far + left(i) {
                continue;
            }
            let here = cell(i);
            for (dx, dy) in (-1..=1).flat_map(|dy| (-1..=1).map(move |dx| (dx, dy))) {
                let (x, y) = (i % w + dx, i / w + dy);
                if (dx, dy) == (0, 0) || !(0..w).contains(&x) || !(0..h).contains(&y) {
                    continue;
                }
                let n = y * w + x;
                let there = cell(n);
                let between = Cell::new((here.x + there.x) / 2, (here.y + there.y) / 2);
                let stretch = if dx == 0 || dy == 0 { STRAIGHT } else { ACROSS };
                let next = so_far
                    + if self.nodes.contains(&i) && self.nodes.contains(&n) {
                        stretch / 2
                    } else {
                        stretch
                            + (level(there) - level(here)).abs() * CLIMB
                            + ground(between)
                            + ground(there)
                    };
                if next < cost[n as usize] {
                    cost[n as usize] = next;
                    before[n as usize] = i;
                    open.push(Reverse((next + left(n), n)));
                }
            }
        }
        let mut nodes = vec![end];
        while nodes.last() != Some(&start) {
            nodes.push(before[nodes[nodes.len() - 1] as usize]);
        }
        nodes.reverse();
        let mut to = to;
        if let Some(met) = nodes.iter().position(|n| self.nodes.contains(n)) {
            nodes.truncate(met + 1);
            let meeting = cell(nodes[met]).center();
            to = *self
                .way
                .iter()
                .min_by_key(|&&p| apart(p, meeting))
                .expect("a road has points");
        }
        let corners: Vec<Pos> = nodes.into_iter().map(|n| cell(n).center()).collect();
        // Every third point is enough to lead it, and rounding those off takes out the grid.
        let count = corners.len();
        let mut line: Vec<Pos> = std::iter::once(from)
            .chain(
                (1..count.max(1) - 1)
                    .filter(|i| i % 3 == 0)
                    .map(|i| corners[i]),
            )
            .chain([to])
            .collect();
        for _ in 0..3 {
            line = rounded(&line);
        }
        paced(&line)
    }
}

/// `line` with each corner cut off a quarter of the way along both its sides.
fn rounded(line: &[Pos]) -> Vec<Pos> {
    let part = |a: Pos, b: Pos| Pos {
        x: a.x + (b.x - a.x) / 4,
        y: a.y + (b.y - a.y) / 4,
    };
    let inner = line
        .windows(2)
        .flat_map(|w| [part(w[0], w[1]), part(w[1], w[0])]);
    std::iter::once(line[0])
        .chain(inner)
        .chain(line.last().copied())
        .collect()
}

fn length(x: i64, y: i64) -> i64 {
    (x * x + y * y).isqrt()
}

fn between(a: Pos, b: Pos) -> (i64, i64) {
    (
        i64::from(b.x) - i64::from(a.x),
        i64::from(b.y) - i64::from(a.y),
    )
}

fn apart(a: Pos, b: Pos) -> i64 {
    let (x, y) = between(a, b);
    length(x, y)
}

/// Points along `line` that cut it into equal pieces as near to the length of one as can be, both
/// of its ends among them. With a rest at the end, a bank would run out over next to nothing.
fn paced(line: &[Pos]) -> Vec<Pos> {
    let all: i64 = line.windows(2).map(|w| apart(w[0], w[1])).sum();
    let count = ((all + PIECE / 2) / PIECE).max(all.min(1));
    let mut points = vec![line[0]];
    let mut gone = 0;
    for pair in line.windows(2) {
        let (x, y) = between(pair[0], pair[1]);
        let whole = length(x, y);
        while points.len() as i64 <= count {
            let due = all * points.len() as i64 / count - gone;
            if due > whole {
                break;
            }
            points.push(shifted(pair[0], (x * due / whole, y * due / whole)));
        }
        gone += whole;
    }
    points
}

fn shifted(at: Pos, by: (i64, i64)) -> Pos {
    Pos {
        x: at.x + by.0 as i32,
        y: at.y + by.1 as i32,
    }
}

/// The point `along` and `aside` of the `i`th of `way`, by the direction the way takes there.
fn beside(way: &[Pos], i: usize, along: i64, aside: i64) -> Pos {
    let (x, y) = between(way[i.saturating_sub(2)], way[(i + 2).min(way.len() - 1)]);
    let whole = length(x, y).max(1);
    let by = (x * along - y * aside, y * along + x * aside);
    shifted(way[i], (by.0 / whole, by.1 / whole))
}

/// Where a house stood by the road, its front along it.
struct Plot<'a> {
    way: &'a [Pos],
    /// The point of the way before the middle of its front.
    at: usize,
    side: i64,
    width: i64,
    depth: i64,
    /// Where along its front the wall between its rooms met it, if it had two.
    partition: Option<i64>,
}

impl Plot<'_> {
    /// `u` across the front and `v` away from the road, from its front left corner.
    fn point(&self, u: i64, v: i64) -> Pos {
        beside(
            self.way,
            self.at,
            u - self.width / 2,
            self.side * (FRONT + v),
        )
    }

    /// The outer wall from one side of the door round to the other, and the wall between the
    /// rooms. Corners went first and one of them altogether, and one side lies lower than the rest.
    fn walls(&self, key: u64) -> Vec<Line> {
        let (w, d) = (self.width, self.depth);
        let key = mix(key ^ self.at as u64 ^ (self.side as u64) << 32);
        let corner = |n: usize| [0, 60, 45, 70][(n + key as usize % 4) % 4];
        let low = (key >> 8) as usize % 4;
        let stops = [
            (w * 12 / 20, 0),
            (w, 0),
            (w, d),
            (0, d),
            (0, 0),
            (w * 7 / 20, 0),
        ];
        let mut points = Vec::new();
        for (n, ends) in stops.windows(2).enumerate() {
            let [from, to] = [ends[0], ends[1]].map(|(u, v)| self.point(u, v));
            let whole = apart(from, to);
            let side = if n % 4 == low { 60 } else { 100 };
            for at in paced(&[from, to]) {
                // The first and the last end at the door, all others at a corner.
                let corners = [(n > 0).then(|| (n - 1, from)), (n < 4).then_some((n, to))];
                let near = corners
                    .into_iter()
                    .flatten()
                    .map(|(n, c)| (apart(at, c), n));
                let (off, nearest) = near.min().expect("every side has a corner");
                let reach = (whole / 2).min(TILE * 3 / 2);
                let sunk = (reach - off).max(0);
                points.push((at, side + (corner(nearest) - side) * sunk / reach));
            }
            if n < 4 {
                points.pop();
            }
        }
        let left = Drift::new(key, points.len(), DELLS, LEFT);
        for (i, point) in points.iter_mut().enumerate() {
            point.1 = point.1 * left.at(i) / 100;
        }
        let mut walls = vec![Line {
            kind: OldKind::Wall,
            key,
            points,
        }];
        if let Some(u) = self.partition {
            let key = mix(key);
            let points = paced(&[self.point(u, 0), self.point(u, d)]);
            let left = Drift::new(key, points.len(), DELLS, LEFT);
            let points = points.into_iter().enumerate();
            walls.push(Line {
                kind: OldKind::Partition,
                key,
                points: points.map(|(i, at)| (at, left.at(i))).collect(),
            });
        }
        walls
    }

    /// Whether anyone would have built here: on nearly level ground, and off the road, which may
    /// bend back. Most of it has to be bare grass today, or nothing would tell of a house.
    fn stands(&self, area: &Area, ways: &[Vec<Pos>]) -> bool {
        let (mut bare, mut all) = (0, 0);
        let (mut low, mut high) = (u8::MAX, u8::MIN);
        for v in 0..=self.depth / TILE {
            for u in 0..=self.width / TILE {
                let cell = self.point(u * TILE, v * TILE).cell();
                let (Some(t), Some(c)) = (area.tile(cell), area.corners(cell)) else {
                    return false;
                };
                all += 1;
                bare += i32::from(t.ground == Ground::Grass && t.feature.is_none());
                low = low.min(c.nw).min(c.ne).min(c.sw).min(c.se);
                high = high.max(c.nw).max(c.ne).max(c.sw).max(c.se);
            }
        }
        let middle = self.point(self.width / 2, self.depth / 2);
        let off = self.depth / 2 + HALF_ROAD[1] + TILE / 2;
        let clear = ways.iter().flatten().all(|&p| apart(p, middle) >= off);
        clear && bare * 10 >= all * 8 && high - low <= 2
    }
}

/// The houses of the village, along its end of the road, and the one by the crypt. Fewer where
/// the land has no room for them.
fn plots<'a>(area: &Area, ways: &'a [Vec<Pos>], key: u64) -> Vec<Plot<'a>> {
    let way = &ways[0];
    let pieces = |metres: usize| metres * 2;
    let mut found: Vec<Plot> = Vec::new();
    let mut build = |spots: &mut dyn Iterator<Item = usize>, houses: usize, key: u64| {
        let wanted = found.len() + houses;
        for (n, at) in spots.enumerate() {
            for turn in 0..2 {
                if found.len() == wanted || at >= way.len() {
                    return;
                }
                let draw = |of: u64, salt: u64| (mix(key ^ mix(n as u64 * 8 + salt)) % of) as i64;
                let width = TILE * (10 + draw(5, 1)) / 2;
                let plot = Plot {
                    way,
                    at,
                    side: if draw(2, 0) == turn { 1 } else { -1 },
                    width,
                    depth: TILE * (8 + draw(3, 2)) / 2,
                    partition: (draw(3, 3) > 0).then(|| width * (9 + draw(4, 4)) / 20),
                };
                let middle = |p: &Plot| p.point(p.width / 2, p.depth / 2);
                let room = |other: &Plot| apart(middle(other), middle(&plot)) >= TILE * 10;
                if found.iter().all(room) && plot.stands(area, ways) {
                    found.push(plot);
                    break;
                }
            }
        }
    };
    let end = way.len();
    let near = |metres: usize| end.saturating_sub(pieces(metres));
    build(&mut (6..40).map(near).filter(|&i| i > 0), 1, mix(key));
    let houses = 3 + (mix(key ^ 1) % 3) as usize;
    let street = (0..12).map(|n| pieces(6 + n * 6));
    build(&mut street.filter(|&i| i < end / 2), houses, key);
    found
}

#[cfg(test)]
pub(super) mod tests;
