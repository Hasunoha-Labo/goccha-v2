//! Where the houses of a settlement stand, and the ways between them.
//!
//! A town has a square in the middle of its high street. The four most visited stand on the square,
//! the others along the ways, from the square outwards. No built-up way is longer than
//! [`T::WAY_CELLS`]: when the next house finds no room on one, it is full and a lane is opened, the
//! first from the square and the later ones from the ends of the street.
use super::*;
use crate::explore::area::{covered, way_in};
use crate::explore::house::{self, SHIPPED};
use goccha_definitions::house::House;
use goccha_map::{Building, Facing};
use std::cmp::Reverse;
use std::collections::VecDeque;

impl T {
    /// How long a built-up way may be: whoever stands at one end still sees the other.
    pub(in crate::explore::surface) const WAY_CELLS: i32 = T::STANDARD.planned_sight_radius + 1;
    /// Two carts pass each other.
    const CARRIAGEWAY_CELLS: i32 = 3;
    /// On either side of the high street.
    const FOOTWAY_CELLS: i32 = 2;
    /// The square on either side of the high street.
    const SQUARE_CELLS: i32 = 3;
    /// One can walk around every house.
    const HOUSE_GAP: i32 = 1;
    /// A hamlet looks no further once no house needs more of a step cut into the ground.
    const GENTLE_STEPS: i32 = 2;
    /// From one place looked at for a hamlet to the next.
    const HAMLET_STRIDE: i32 = 4;
}

/// From the middle of the high street to the last cell of its carriageway, of its paving and of
/// the square.
const CARRIAGE: i32 = T::CARRIAGEWAY_CELLS / 2;
const PAVED: i32 = CARRIAGE + T::FOOTWAY_CELLS;
const SQUARE: i32 = PAVED + T::SQUARE_CELLS;

/// What the settlements use a cell for.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(super) enum Use {
    #[default]
    Open,
    /// Kept clear in front of a house and around it. No road runs here.
    Kept,
    /// The middle of a way between houses. Only at its ends do other roads leave it.
    Middle,
    /// It widens a way.
    Side,
}

/// The rectangle a building stands in, the high ends exclusive, and the height of its floor.
#[derive(Clone, Copy, Debug)]
pub(super) struct Plot {
    pub low: Cell,
    pub high: Cell,
    pub level: i32,
}

impl Plot {
    /// The one with these two cells in opposite corners.
    pub fn of(a: Cell, b: Cell, level: i32) -> Self {
        Self {
            low: Cell::new(a.x.min(b.x), a.y.min(b.y)),
            high: Cell::new(a.x.max(b.x) + 1, a.y.max(b.y) + 1),
            level,
        }
    }

    pub fn cells(self) -> impl Iterator<Item = Cell> {
        let columns = self.low.x..self.high.x;
        (self.low.y..self.high.y).flat_map(move |y| columns.clone().map(move |x| Cell::new(x, y)))
    }

    /// The corners of its cells.
    pub fn corners(self) -> impl Iterator<Item = Cell> {
        let high = Cell::new(self.high.x + 1, self.high.y + 1);
        Self { high, ..self }.cells()
    }

    pub fn wider(self, by: i32) -> Self {
        Self {
            low: Cell::new(self.low.x - by, self.low.y - by),
            high: Cell::new(self.high.x + by, self.high.y + by),
            ..self
        }
    }

    /// The corner of its cells that is nearest to one of the land.
    pub fn nearest(&self, corner: Cell) -> Cell {
        Cell::new(
            corner.x.clamp(self.low.x, self.high.x),
            corner.y.clamp(self.low.y, self.high.y),
        )
    }

    /// How far a slope one can walk leads up or down between it and a corner of the land.
    fn slope(&self, corner: Cell) -> i32 {
        let near = self.nearest(corner);
        let steps = (corner.x - near.x).abs() + (corner.y - near.y).abs();
        steps * i32::from(SLOPE_LIMIT_STEPS)
    }

    /// How many cells lie between the two along either axis, less than none where they overlap.
    fn between(&self, other: &Self) -> [i32; 2] {
        [
            (other.low.x - self.high.x).max(self.low.x - other.high.x),
            (other.low.y - self.high.y).max(self.low.y - other.high.y),
        ]
    }

    /// Whether one can walk between them on a slope, and at least `cells` lie between them.
    pub fn agrees_with(&self, other: &Self, cells: i32) -> bool {
        let steps = self.between(other).map(|n| n.max(0)).iter().sum::<i32>();
        self.apart(other, cells)
            && (self.level - other.level).abs() <= steps * i32::from(SLOPE_LIMIT_STEPS)
    }

    fn apart(&self, other: &Self, cells: i32) -> bool {
        self.between(other).into_iter().any(|n| n >= cells)
    }
}

/// A building that has no place yet.
struct Wanted {
    role: BuildingRole,
    house: &'static House,
    draw: u64,
    /// Along the street.
    wide: i32,
}

impl Wanted {
    fn new(role: BuildingRole, draw: u64) -> Self {
        let mut wanted = Self {
            role,
            house: SHIPPED.houses.get(house::kind(role)),
            draw,
            wide: 0,
        };
        wanted.wide = wanted.built(Facing::South).1.x;
        wanted
    }

    /// It with this front and its corner at the origin, and how large it is.
    fn built(&self, front: Facing) -> (Building, Cell) {
        let origin = Cell::new(0, 0);
        let built = house::build(self.house, origin, front, self.draw, &SHIPPED.known);
        let built = built.expect("a shipped house can be built");
        let size = covered(&built).fold(origin, |size, c| {
            Cell::new(size.x.max(c.x + 1), size.y.max(c.y + 1))
        });
        (built, size)
    }
}

/// A building where it is to stand.
struct Lot {
    role: BuildingRole,
    building: Building,
    plot: Plot,
    door: Cell,
    front: Cell,
    /// The first cell on its row after it.
    end: i32,
    /// The difference in height of the ground under it.
    fall: i32,
}

/// One side of a way: houses stand `set` cells off the middle line through `from`, between `next`
/// and `end` along it.
#[derive(Clone, Copy)]
struct Row {
    from: Cell,
    along: (i32, i32),
    side: i32,
    set: i32,
    next: i32,
    end: i32,
}

/// The last cell of a way with these rows: one past the last house, if the land goes on.
fn last(rows: &[Row]) -> i32 {
    let ends = rows.iter().map(|row| row.next.min(row.end - 1));
    ends.max().expect("a way has two sides")
}

/// A narrow way off the high street with houses on both sides.
struct Lane {
    rows: [Row; 2],
    /// Where the first house may begin.
    first: i32,
}

impl Lane {
    fn built_up(&self) -> bool {
        self.rows.iter().any(|row| row.next > self.first)
    }

    fn ground(&self) -> Plot {
        let Row { from, along, .. } = self.rows[0];
        let far = offset(from, along, last(&self.rows), CARRIAGE);
        Plot::of(offset(from, along, -CARRIAGE, -CARRIAGE), far, 0)
    }
}

/// Where a lane leaves the high street.
#[derive(Clone, Copy)]
enum Mouth {
    Square,
    /// Where the street ends, away from the gate.
    Back,
    Gate,
}

impl Plan {
    fn using(&self, c: Cell) -> Use {
        self.uses[self.index(c)]
    }

    /// Whether the settlements leave a cell alone.
    pub(super) fn vacant(&self, c: Cell) -> bool {
        self.using(c) == Use::Open
    }

    /// Whether a road may run over a cell, as far as the settlements go.
    pub(super) fn passable(&self, c: Cell) -> bool {
        self.using(c) != Use::Kept
    }

    /// Whether a cell only widens a way: no fork is counted there.
    pub(super) fn widens(&self, c: Cell) -> bool {
        self.using(c) == Use::Side
    }

    fn dry(&self, c: Cell) -> bool {
        self.inside(c, 1) && self.tile(c).ground != Ground::Water
    }

    /// `wanted` with its front to a row, at the first place on it where it fits.
    fn fit(&self, row: &Row, wanted: &Wanted, lots: &[Lot], paved: &[Plot]) -> Option<Lot> {
        let (back, along) = (row.side, row.along);
        let front = match (back * along.1, -back * along.0) {
            (0, 1) => Facing::South,
            (1, 0) => Facing::East,
            (0, _) => Facing::North,
            _ => Facing::West,
        };
        let (building, size) = wanted.built(front);
        let deep = if along.0 == 0 { size.x } else { size.y };
        let (door, out) = way_in(&building).expect("a house has one door");
        (row.next..=row.end - wanted.wide).find_map(|at| {
            let corner = |n, m| offset(row.from, along, at + n, back * (row.set + m));
            let mut plot = Plot::of(corner(0, 0), corner(wanted.wide - 1, deep - 1), 0);
            if !paved.iter().all(|way| plot.apart(way, 0)) {
                return None;
            }
            let fall;
            (plot.level, fall) = self.level(&plot, lots)?;
            let door = Cell::new(plot.low.x + door.x, plot.low.y + door.y);
            let front = Cell::new(door.x + out.0, door.y + out.1);
            let mut building = building.clone();
            building.at = plot.low;
            self.dry(front).then_some(Lot {
                role: wanted.role,
                building,
                plot,
                door,
                front,
                end: at + wanted.wide,
                fall,
            })
        })
    }

    /// The height for a floor on `plot` that is nearest to that of the ground there and from which
    /// one can still walk to the other houses and to the water, which keeps its own, and how much
    /// the ground falls there. `None` where nothing can be built.
    fn level(&self, plot: &Plot, lots: &[Lot]) -> Option<(i32, i32)> {
        const MARGIN: i32 = 3;
        let others = || self.plots.iter().chain(lots.iter().map(|lot| &lot.plot));
        if !self.inside(plot.low, MARGIN)
            || !self.inside(plot.high, MARGIN)
            || !others().all(|other| plot.apart(other, T::HOUSE_GAP))
            || !plot.cells().all(|c| self.free(c))
        {
            return None;
        }
        let heights: Vec<_> = plot.corners().map(|c| self.height(c)).collect();
        let (low, high) = (*heights.iter().min()?, *heights.iter().max()?);
        let (sum, count) = (heights.iter().sum::<i32>(), heights.len() as i32);
        let (mut floor, mut top) = (0, i32::from(MAX_HEIGHT_STEPS));
        let mut hold = |level: i32, slope: i32| {
            (floor, top) = (floor.max(level - slope), top.min(level + slope));
        };
        for other in others() {
            let steps = plot.between(other).map(|n| n.max(0)).iter().sum::<i32>();
            hold(other.level, steps * i32::from(SLOPE_LIMIT_STEPS));
        }
        let near = plot.wider(i32::from(MAX_HEIGHT_STEPS));
        for c in near.cells().filter(|&c| self.inside(c, 0)) {
            if self.tile(c).ground == Ground::Water {
                for corner in Plot::of(c, c, 0).corners() {
                    hold(self.height(corner), plot.slope(corner));
                }
            }
        }
        let mean = (2 * sum + count) / (2 * count);
        (floor <= top).then(|| (mean.clamp(floor, top), high - low))
    }

    /// Puts these buildings up and levels the ground under them.
    fn build(&mut self, lots: Vec<Lot>, settlement: Settlement) {
        for lot in lots {
            for c in covered(&lot.building) {
                self.paint(c, Ground::Grass, Some(Feature::House));
            }
            let role = lot.role;
            let role = SiteRole::Building { settlement, role };
            self.site(lot.door, role, Some(Feature::House));
            self.buildings.push((lot.door, lot.building));
            for c in lot.plot.wider(T::HOUSE_GAP).cells() {
                let i = self.index(c);
                self.uses[i] = Use::Kept;
            }
            self.grade_to(&lot.plot);
            self.plots.push(lot.plot);
        }
    }

    /// Whether a corner of the land may stay as high as it is when a plot is levelled.
    pub(super) fn reaches(&self, plot: &Plot, corner: Cell) -> bool {
        (self.height(corner) - plot.level).abs() <= plot.slope(corner)
    }

    /// Levels a plot, and the ground around it only as far as one could not walk there otherwise.
    pub(super) fn grade_to(&mut self, plot: &Plot) {
        for corner in plot.wider(i32::from(MAX_HEIGHT_STEPS)).corners() {
            if (0..=self.side).contains(&corner.x) && (0..=self.side).contains(&corner.y) {
                let slope = plot.slope(corner);
                let i = (corner.y * (self.side + 1) + corner.x) as usize;
                let height = i32::from(self.heights[i]);
                self.heights[i] = height.clamp(plot.level - slope, plot.level + slope) as u8;
            }
        }
    }

    /// Lays out the town, its gate no further than `far` from the middle of the square, and gives
    /// how far that is.
    pub(super) fn town(
        &mut self,
        mut roles: Vec<BuildingRole>,
        far: i32,
    ) -> Result<i32, RegionError> {
        let visitors = |role| SHIPPED.houses.get(house::kind(role)).visitors_per_day;
        roles.sort_by_key(|&role| Reverse(visitors(role)));
        let mut wanted: VecDeque<_> = (0..)
            .zip(roles)
            .map(|(n, role)| Wanted::new(role, mix(self.seed ^ mix(0x746f_776e ^ n))))
            .collect();
        let (town, axis, back) = (self.town, self.axis, (-self.axis.0, -self.axis.1));
        // Lanes leave on the side with more land before the water.
        let land = |side: i32| {
            let cells = (1..=T::WAY_CELLS).map(|n| offset(town, axis, 0, side * n));
            cells.take_while(|&c| self.dry(c)).count()
        };
        let open = if land(1) >= land(-1) { 1 } else { -1 };

        // The square: two on the one side, and two on the other with room for a lane between.
        let on_square: Vec<_> = wanted.drain(..4).collect();
        let [a, b, c, d] = [0, 1, 2, 3].map(|i: usize| on_square[i].wide);
        let (pair, beside) = (a + T::HOUSE_GAP + b, CARRIAGE + T::HOUSE_GAP);
        let places = [
            (-open, -pair / 2),
            (-open, -pair / 2 + a + T::HOUSE_GAP),
            (open, -beside - c),
            (open, beside + 1),
        ];
        let half = (pair + 1) / 2;
        let half = half.max(beside + c).max(beside + d);
        let square = Plot::of(
            offset(town, axis, -half, -SQUARE),
            offset(town, axis, half, SQUARE),
            0,
        );
        let (mut lots, mut paved) = (Vec::new(), vec![square]);
        let mut elsewhere = Vec::new();
        for ((side, next), house) in places.into_iter().zip(on_square) {
            let row = Row {
                from: town,
                along: axis,
                side,
                set: SQUARE + 1,
                next,
                end: next + house.wide,
            };
            match self.fit(&row, &house, &lots, &paved) {
                Some(lot) => lots.push(lot),
                None => elsewhere.push(house),
            }
        }
        elsewhere
            .into_iter()
            .rev()
            .for_each(|house| wanted.push_front(house));

        // Both halves of the high street, and then one lane after the other.
        let mut street = [(axis, far + 1), (back, T::WAY_CELLS)].map(|(along, most)| {
            let across = |n| (-PAVED..=PAVED).all(|w| self.dry(offset(town, along, n, w)));
            let dry = (0..=T::WAY_CELLS / 2).take_while(|&n| across(n)).count() as i32;
            [1, -1].map(|side| Row {
                from: town,
                along,
                side,
                set: PAVED + 1,
                next: half + 1,
                end: dry.min(most),
            })
        });
        let mut lanes: Vec<Lane> = Vec::new();
        let mut mouths = [
            (open, Mouth::Square),
            (open, Mouth::Back),
            (open, Mouth::Gate),
            (-open, Mouth::Back),
            (-open, Mouth::Gate),
        ]
        .into_iter();
        while let Some(house) = wanted.front() {
            let mut rows: Vec<&mut Row> = match lanes.last_mut() {
                Some(lane) => lane.rows.iter_mut().collect(),
                None => street.iter_mut().flatten().collect(),
            };
            // The nearest to the square first.
            rows.sort_by_key(|row| row.next);
            let found = rows.into_iter().find_map(|row| {
                let lot = self.fit(row, house, &lots, &paved)?;
                row.next = lot.end + T::HOUSE_GAP;
                Some(lot)
            });
            if let Some(lot) = found {
                lots.push(lot);
                wanted.pop_front();
                continue;
            }
            // The way is full.
            paved.extend(
                lanes
                    .last()
                    .filter(|lane| lane.built_up())
                    .map(Lane::ground),
            );
            let (side, mouth) = mouths.next().ok_or(RegionError::Layout)?;
            let [gate, tail] = street.each_ref().map(|rows| last(rows));
            let (at, first) = match mouth {
                Mouth::Square => (0, SQUARE + 1),
                Mouth::Back => (-tail - 1 - CARRIAGE, PAVED + 1 + T::HOUSE_GAP),
                Mouth::Gate => (gate + 1 + CARRIAGE, PAVED + 1 + T::HOUSE_GAP),
            };
            let (from, along) = (offset(town, axis, at, 0), (-axis.1 * side, axis.0 * side));
            let clear = |n: &i32| {
                (-CARRIAGE..=CARRIAGE).all(|w| {
                    let c = offset(from, along, *n, w);
                    let cell = Plot::of(c, c, 0);
                    self.dry(c) && lots.iter().all(|lot| lot.plot.apart(&cell, 0))
                })
            };
            let end = (-CARRIAGE..T::WAY_CELLS).take_while(clear).count() as i32 - CARRIAGE;
            let rows = [1, -1].map(|side| Row {
                from,
                along,
                side,
                set: CARRIAGE + 1,
                next: first,
                end,
            });
            lanes.push(Lane { rows, first });
        }
        lanes.retain(Lane::built_up);
        self.build(lots, Settlement::Town);

        let [gate, tail] = street.each_ref().map(|rows| last(rows));
        let high_street = Plot::of(
            offset(town, axis, -tail, -PAVED),
            offset(town, axis, gate, PAVED),
            0,
        );
        for c in square.cells().chain(high_street.cells()) {
            self.pave(c, Ground::Footway, Use::Kept);
        }
        // The street goes on across the lanes at its ends.
        let crossed = |end: i32| {
            let beyond = |lane: &Lane| {
                let from = lane.rows[0].from;
                let at = (from.x - town.x) * axis.0 + (from.y - town.y) * axis.1;
                at * end.signum() > end.abs()
            };
            let more = lanes.iter().any(beyond);
            end + end.signum() * if more { T::CARRIAGEWAY_CELLS } else { 0 }
        };
        let mut ways = vec![(town, axis, crossed(-tail)..=crossed(gate))];
        let ends = [crossed(-tail), crossed(gate)].map(|n| offset(town, axis, n, 0));
        let mut ends = ends.to_vec();
        for Lane { rows, .. } in &lanes {
            let Row { from, along, .. } = rows[0];
            ways.push((from, along, 1..=last(rows)));
            ends.push(offset(from, along, last(rows), 0));
        }
        for (from, along, cells) in &ways {
            for n in cells.clone() {
                for w in -CARRIAGE..=CARRIAGE {
                    self.pave(offset(*from, *along, n, w), Ground::Cartway, Use::Side);
                }
            }
        }
        for (from, along, cells) in ways {
            for n in cells {
                let c = offset(from, along, n, 0);
                self.pave(c, Ground::Cartway, Use::Middle);
                self.roads.push(c);
            }
        }
        for c in ends {
            self.pave(c, Ground::Cartway, Use::Open);
        }
        let well = offset(town, axis, 0, -open * (PAVED + T::SQUARE_CELLS / 2 + 1));
        self.site(well, SiteRole::PlazaWell, None);
        Ok(gate)
    }

    fn pave(&mut self, c: Cell, ground: Ground, used: Use) {
        let i = self.index(c);
        if self.dry(c) {
            self.paint(c, ground, None);
            self.uses[i] = used;
        }
    }

    /// Lays out a hamlet at the nearest place around `c` where its houses need no deep step, on one
    /// street that begins at the roads there are.
    pub(super) fn hamlet(&mut self, c: Cell, job: Livelihood, id: u8) -> Result<(), RegionError> {
        let (min, max) = T::HAMLET_HOUSES;
        let houses = min + self.draw(c, max - min + 1);
        let roles = std::iter::once(BuildingRole::Workshop(job));
        let roles = roles.chain(std::iter::repeat_n(BuildingRole::House, houses));
        let wanted: Vec<_> = (0..)
            .zip(roles)
            .map(|(n, role)| Wanted::new(role, mix(self.seed ^ mix(self.index(c) as u64) ^ n)))
            .collect();
        let along = match job {
            Livelihood::Fishing => self.axis,
            _ => AXES[self.draw(c, AXES.len())],
        };
        let ring = |r: i32| {
            let square = (-r..=r).flat_map(move |x| (-r..=r).map(move |y| (x, y)));
            let on_it = move |&(x, y): &(i32, i32)| {
                x.abs().max(y.abs()) == r && x % T::HAMLET_STRIDE == 0 && y % T::HAMLET_STRIDE == 0
            };
            square
                .filter(on_it)
                .map(move |(x, y)| Cell::new(c.x + x, c.y + y))
        };
        let reach = (self.t.radius_m / 4).min(T::STANDARD.radius_m / 16);
        let places = (0..=reach)
            .step_by(T::HAMLET_STRIDE as usize)
            .flat_map(ring)
            .flat_map(|at| [(at, along), (at, (-along.1, along.0))]);
        let mut best: Option<(i32, Vec<Lot>, Row)> = None;
        for (at, along) in places {
            let Some((lots, street)) = self.along_a_street(at, along, &wanted) else {
                continue;
            };
            let fall = lots.iter().map(|lot| lot.fall).max().unwrap_or(0);
            if best.as_ref().is_none_or(|&(least, ..)| fall < least) {
                best = Some((fall, lots, street));
            }
            if fall <= T::GENTLE_STEPS {
                break;
            }
        }
        let (_, lots, street) = best.ok_or(RegionError::Layout)?;
        let doors: Vec<_> = lots.iter().map(|lot| lot.front).collect();
        self.build(lots, Settlement::Hamlet(id));
        let cell = |n| offset(street.from, street.along, n, 0);
        let near = |n: &i32| self.nearest(cell(*n)).distance_squared(cell(*n));
        let start = [street.next, street.end].into_iter().min_by_key(near);
        let start = start.expect("a street has two ends");
        self.connect(cell(start), Ground::Road);
        // As far as the last door.
        let step = |door: &Cell| {
            let (x, y) = (door.x - street.from.x, door.y - street.from.y);
            x * street.along.0 + y * street.along.1
        };
        let last = doors.iter().map(step).max_by_key(|n| (n - start).abs());
        for n in start.min(last.unwrap_or(start))..=start.max(last.unwrap_or(start)) {
            self.road(cell(n), Ground::Road);
        }
        for door in doors {
            self.road(door, Ground::Road);
        }
        Ok(())
    }

    /// `wanted` by turns on both sides of a street through `at`, and that street from the cell
    /// before its first house to the one after its last.
    fn along_a_street(
        &self,
        at: Cell,
        along: (i32, i32),
        wanted: &[Wanted],
    ) -> Option<(Vec<Lot>, Row)> {
        const BEFORE: i32 = -5;
        let mut lots = Vec::new();
        let mut rows = [1, -1].map(|side| Row {
            from: at,
            along,
            side,
            set: 2,
            next: BEFORE + 1,
            end: 0,
        });
        for (house, side) in wanted.iter().zip([0, 1].into_iter().cycle()) {
            let row = &mut rows[side];
            row.end = row.next + house.wide;
            let lot = self.fit(row, house, &lots, &[])?;
            row.next = lot.end + T::HOUSE_GAP;
            lots.push(lot);
        }
        let end = rows.iter().map(|row| row.next).max()?;
        let clear = |c| self.free(c) || self.inside(c, 1) && self.vacant(c) && self.on_road(c);
        let next = BEFORE;
        (next..=end)
            .all(|n| clear(offset(at, along, n, 0)))
            .then_some((
                lots,
                Row {
                    next,
                    end,
                    ..rows[0]
                },
            ))
    }
}
