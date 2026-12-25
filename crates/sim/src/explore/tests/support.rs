//! Test worlds, a scripted client, and oracles derived independently of the
//! rules they check.

use std::collections::{BTreeMap, BTreeSet, VecDeque};

use super::super::*;

/// What the traveller takes to turn right about from a stand, a third of a second.
pub(super) const TURN_TICKS: u64 = 22;

pub const SEED: u64 = 7;
pub const FULL: i64 = MOVE_FULL as i64;

/// One recorded client input.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Input {
    Command(Command),
    Advance(u64),
}

/// What a client holds after each input: the observation and the land
/// entries that changed since the previous one.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Frame {
    pub observation: Observation,
    pub land: Vec<LandView>,
}

/// Every world a rule test runs on: two small built worlds unlike each
/// other and the fixture, so no rule test leans on the fixture's layout.
pub fn worlds() -> Vec<(&'static str, Area)> {
    vec![("glade", glade()), ("ridge", ridge())]
}

/// Builds an area from rows of symbols with a legend independent of the
/// fixture: . grass, , low hill, : hill, ! plateau ringed by cliffs,
/// ~ water, o stepping stones, # rock, R rock at grass height, q stepping
/// stones on such rock, F fence, T tree, H house, L landmark,
/// E entrance, S start. Corners take the lowest target height around them.
pub fn build(rows: &[&str]) -> Area {
    let (width, height) = (rows[0].len(), rows.len());
    let mut tiles = Vec::new();
    let mut targets = Vec::new();
    let mut places = Vec::new();
    let mut start = None;
    for (y, row) in rows.iter().enumerate() {
        assert_eq!(row.len(), width);
        for (x, symbol) in row.chars().enumerate() {
            let cell = Cell::new(x as i32, y as i32);
            let (ground, target, feature) = match symbol {
                '.' | 'S' => (Ground::Grass, 1, None),
                ',' => (Ground::Grass, 2, None),
                ':' => (Ground::Grass, 3, None),
                '!' => (Ground::Grass, 6, None),
                '~' => (Ground::Water, 0, None),
                'o' => (Ground::Water, 0, Some(Feature::Stones)),
                '#' => (Ground::Rock, 6, None),
                'R' => (Ground::Rock, 1, None),
                'q' => (Ground::Rock, 1, Some(Feature::Stones)),
                'F' => (Ground::Grass, 1, Some(Feature::Fence)),
                'T' => (Ground::Grass, 1, Some(Feature::Tree)),
                'H' => (Ground::Road, 1, Some(Feature::House)),
                'L' => (Ground::Stone, 1, Some(Feature::Landmark)),
                'E' => (Ground::Dirt, 1, Some(Feature::Entrance)),
                other => panic!("{other:?}"),
            };
            match symbol {
                'S' => start = Some(cell),
                'L' => places.push(Place {
                    id: EntityId(10),
                    kind: EntityKind::Landmark,
                    position: cell.center(),
                }),
                'E' => places.push(Place {
                    id: EntityId(20),
                    kind: EntityKind::DungeonEntrance,
                    position: cell.center(),
                }),
                _ => {}
            }
            tiles.push(Tile { ground, feature });
            targets.push(target);
        }
    }
    let mut heights = Vec::new();
    for y in 0..=height {
        for x in 0..=width {
            let mut lowest = u8::MAX;
            for (tx, ty) in [(x, y), (x.wrapping_sub(1), y), (x, y.wrapping_sub(1))]
                .into_iter()
                .chain([(x.wrapping_sub(1), y.wrapping_sub(1))])
            {
                if tx < width && ty < height {
                    lowest = lowest.min(targets[ty * width + tx]);
                }
            }
            heights.push(lowest);
        }
    }
    Area::new(
        width as i32,
        height as i32,
        tiles,
        heights,
        places,
        start.unwrap(),
    )
    .unwrap()
}

/// A small deterministic random source for generated test worlds.
pub struct Lcg(pub u64);

impl Lcg {
    pub fn below(&mut self, n: u64) -> u64 {
        self.0 = self
            .0
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        (self.0 >> 33) % n
    }
}

/// Rows of a random hilly world with rock, fences, trees and water, the
/// start in the top-left corner.
pub fn random_rows(rng: &mut Lcg, width: usize, height: usize) -> Vec<String> {
    (0..height)
        .map(|y| {
            (0..width)
                .map(|x| match ((x, y), rng.below(24)) {
                    ((0, 0), _) => 'S',
                    (_, 0..=2) => 'R',
                    (_, 3) => '#',
                    (_, 4..=5) => 'F',
                    (_, 6) => 'T',
                    (_, 7..=8) => ',',
                    (_, 9) => ':',
                    (_, 10) => '!',
                    (_, 11) => '~',
                    _ => '.',
                })
                .collect()
        })
        .collect()
}

/// Builds an area from owned rows.
pub fn build_owned(rows: &[String]) -> Area {
    build(&rows.iter().map(String::as_str).collect::<Vec<_>>())
}

/// A small world unlike the fixture: an entrance inside a ring of trees, a
/// river with stepping stones, a hill, a cliff plateau, a meadow walled in
/// by rock and a far landmark.
pub fn glade() -> Area {
    build(&[
        "...........~~......L",
        "..TTTT.....~~.......",
        "..T..T.....~~..,,,..",
        "..T.ET.....~~.,,:,,.",
        "..T..T.....oo.,:::,.",
        "..TT.T.....~~.,,:,,.",
        "...........~~..,,,..",
        "....,,,,...~~.......",
        "...,,!!,,..~~..H....",
        "...,,!!,,..~~.......",
        "....,,,,...~~.......",
        "...........~~...###.",
        ".S.........~~...#.#.",
        "...........~~...###.",
    ])
}

/// A second small world: a river crossed only on stepping stones, an
/// entrance in a ring of rock with one gap, a hill, a cliff plateau, a
/// fence, houses, a rock pocket nobody can enter, a lone rock and a landmark
/// near the start.
pub fn ridge() -> Area {
    build(&[
        "....................TT....",
        ".RRRRR..............T.....",
        ".R...R......,,,...........",
        ".R.E.R.....,,:,,......H...",
        ".R...R.....,:::,......HH..",
        ".RR.RR.....,,:,,..........",
        "............,,,....RRR....",
        "...................R.R....",
        "..T................RRR....",
        "~~~~~~~oo~~~~~~~~~~~~~~~~~",
        "..........................",
        "....,,,,.........F........",
        "...,,!!,,........F........",
        "...,,!!,,........FFFF.....",
        "....,,,,..................",
        "...............#..........",
        "..........................",
        ".......................S..",
        "L.........................",
        "..........................",
    ])
}

/// A cell whose 5x5 neighbourhood is walkable, so short walks stay in the open.
pub fn open_spot(area: &Area) -> Cell {
    all_cells(area)
        .find(|c| {
            (-2..=2).all(|dy| (-2..=2).all(|dx| area.walkable(Cell::new(c.x + dx, c.y + dy))))
        })
        .expect("every test world has open ground")
}

/// The same area starting somewhere else.
pub fn restart(area: &Area, start: Cell) -> Area {
    rebuild(area, start, area.places().to_vec())
}

/// The same land with another start and other places.
pub fn rebuild(area: &Area, start: Cell, places: Vec<Place>) -> Area {
    let (w, h) = (area.width(), area.height());
    let cells = || (0..h).flat_map(move |y| (0..w).map(move |x| Cell::new(x, y)));
    let tiles = cells().map(|c| area.tile(c).unwrap()).collect();
    let mut heights = Vec::new();
    for y in 0..=h {
        for x in 0..=w {
            let c = area.corners(Cell::new(x.min(w - 1), y.min(h - 1))).unwrap();
            heights.push(match (x == w, y == h) {
                (false, false) => c.nw,
                (true, false) => c.ne,
                (false, true) => c.sw,
                (true, true) => c.se,
            });
        }
    }
    Area::new(w, h, tiles, heights, places, start).unwrap()
}

pub fn all_cells(area: &Area) -> impl Iterator<Item = Cell> + '_ {
    (0..area.height()).flat_map(move |y| (0..area.width()).map(move |x| Cell::new(x, y)))
}

/// What a client reads after an input: the observation, and land only when
/// its revision moved past `since`, as a client is meant to ask.
pub fn frame(world: &World, since: u64) -> Frame {
    let observation = world.observe();
    let land = if observation.land_revision == since {
        Vec::new()
    } else {
        world.land_since(since)
    };
    Frame { observation, land }
}

pub fn apply(world: &mut World, input: Input) -> Vec<Event> {
    match input {
        Input::Command(command) => {
            world.apply(command).expect("scripted commands are valid");
            Vec::new()
        }
        Input::Advance(micros) => world.advance(micros),
    }
}

/// Runs inputs and returns the frame at the start and after each input.
pub fn replay(world: &mut World, inputs: &[Input]) -> (Vec<Frame>, Vec<Event>) {
    let mut frames = vec![frame(world, 0)];
    let mut events = Vec::new();
    for &input in inputs {
        let since = world.observe().land_revision;
        events.extend(apply(world, input));
        frames.push(frame(world, since));
    }
    (frames, events)
}

pub fn advance_ticks(world: &mut World, ticks: u64) -> Vec<Event> {
    (0..ticks)
        .flat_map(|_| world.advance(TICK_MICROS))
        .collect()
}

/// Shortest 4-connected route over walkable tiles, found by breadth-first
/// search over the area description.
pub fn path(area: &Area, from: Cell, to: Cell) -> Option<Vec<Cell>> {
    let mut previous = BTreeMap::from([(from, from)]);
    let mut queue = VecDeque::from([from]);
    while let Some(cell) = queue.pop_front() {
        if cell == to {
            let mut route = vec![to];
            while *route.last().unwrap() != from {
                route.push(previous[route.last().unwrap()]);
            }
            route.reverse();
            return Some(route);
        }
        for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
            let next = Cell::new(cell.x + dx, cell.y + dy);
            if area.walkable(next) && !previous.contains_key(&next) {
                previous.insert(next, cell);
                queue.push_back(next);
            }
        }
    }
    None
}

/// Every cell reachable on foot from `from`, by flood fill.
pub fn reachable(area: &Area, from: Cell) -> BTreeSet<Cell> {
    let mut seen = BTreeSet::from([from]);
    let mut queue = VecDeque::from([from]);
    while let Some(cell) = queue.pop_front() {
        for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
            let next = Cell::new(cell.x + dx, cell.y + dy);
            if area.walkable(next) && seen.insert(next) {
                queue.push_back(next);
            }
        }
    }
    seen
}

/// A client that steers through cell centres at any angle using only what
/// it observes, one tick per step. Returns the recorded inputs.
pub fn walk(world: &mut World, waypoints: &[Cell], max_ticks: usize) -> Vec<Input> {
    let mut inputs = Vec::new();
    let mut remaining = waypoints.iter().copied().peekable();
    // At full speed a tick covers 38.4 units; nearer than that, ask for
    // exactly the remaining distance.
    let per_tick = WALK_MILLIMETRES_PER_SECOND * i64::from(UNITS_PER_TILE)
        / (i64::from(MILLIMETRES_PER_TILE) * TICKS_PER_SECOND as i64);
    for _ in 0..max_ticks {
        let seen = world.observe();
        let Some(&target) = remaining.peek() else {
            break;
        };
        let goal = target.center();
        let (dx, dy) = (
            goal.x - seen.player.position.x,
            goal.y - seen.player.position.y,
        );
        if dx.abs() <= 2 && dy.abs() <= 2 {
            remaining.next();
            continue;
        }
        let intent = MoveIntent::new(
            i64::from(dx) * FULL / per_tick,
            i64::from(dy) * FULL / per_tick,
        );
        if intent != seen.player.intent {
            inputs.push(Input::Command(Command::SetMove(intent)));
            apply(world, *inputs.last().unwrap());
        }
        inputs.push(Input::Advance(TICK_MICROS));
        world.advance(TICK_MICROS);
    }
    assert!(
        remaining.peek().is_none(),
        "walk did not reach its waypoints"
    );
    inputs.push(Input::Command(Command::SetMove(MoveIntent::STOP)));
    apply(world, *inputs.last().unwrap());
    inputs
}

pub fn entrance(area: &Area) -> Place {
    *area
        .places()
        .iter()
        .find(|p| p.kind == EntityKind::DungeonEntrance)
        .expect("every test world has an entrance")
}

pub fn route_to_entrance(area: &Area) -> Vec<Cell> {
    path(area, area.start(), entrance(area).position.cell()).expect("the entrance is reachable")
}

pub fn record(area: &Area, waypoints: &[Cell]) -> Vec<Input> {
    walk(&mut World::new(area.clone(), SEED), waypoints, 20_000)
}

/// Deterministic pseudo-random wandering at any angle and speed, including
/// pushing into walls and cliffs.
pub fn wander(seed: u64, steps: usize) -> Vec<Input> {
    let mut state = seed;
    let mut next = || {
        state = state
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        (state >> 33) as i64
    };
    let mut inputs = Vec::new();
    for _ in 0..steps {
        let intent = MoveIntent::new(next() % 2401 - 1200, next() % 2401 - 1200);
        inputs.push(Input::Command(Command::SetMove(intent)));
        for _ in 0..(next() % 60 + 1) {
            inputs.push(Input::Advance(TICK_MICROS));
        }
    }
    inputs
}

/// Re-slices every run of advances into uneven pieces of the same total.
pub fn reslice(inputs: &[Input], pieces: &[u64]) -> Vec<Input> {
    let mut out = Vec::new();
    let mut pending = 0u64;
    let mut cycle = pieces.iter().copied().cycle();
    let mut flush = |pending: &mut u64, out: &mut Vec<Input>| {
        while *pending > 0 {
            let piece = cycle.next().unwrap().min(*pending);
            out.push(Input::Advance(piece));
            *pending -= piece;
        }
    };
    for input in inputs {
        match *input {
            Input::Advance(micros) => pending += micros,
            Input::Command(_) => {
                flush(&mut pending, &mut out);
                out.push(*input);
            }
        }
    }
    flush(&mut pending, &mut out);
    out
}

/// The observation and all known land right after each command and at the
/// end; these are the points where two slicings of the same inputs agree.
pub fn at_commands(area: &Area, inputs: &[Input]) -> Vec<(Observation, Vec<LandView>)> {
    let mut world = World::new(area.clone(), SEED);
    let mut out = Vec::new();
    for &input in inputs {
        apply(&mut world, input);
        if let Input::Command(_) = input {
            out.push((world.observe(), world.land_since(0)));
        }
    }
    out.push((world.observe(), world.land_since(0)));
    out
}

/// Integer microsecond deltas of a client rendering at `fps`, rounded on
/// the cumulative time so no fraction is lost between frames.
/// The same inputs with each advance split so that none runs more than
/// one tick (at normal or slower time).
pub fn one_tick_each(inputs: &[Input]) -> Vec<Input> {
    inputs
        .iter()
        .flat_map(|&input| match input {
            Input::Advance(micros) => {
                let mut pieces = vec![Input::Advance(TICK_MICROS); (micros / TICK_MICROS) as usize];
                pieces.push(Input::Advance(micros % TICK_MICROS));
                pieces
            }
            command => vec![command],
        })
        .collect()
}

pub fn frame_deltas(fps: u64, seconds: u64) -> Vec<u64> {
    (1..=fps * seconds)
        .map(|i| (i * 1_000_000).div_ceil(fps) - ((i - 1) * 1_000_000).div_ceil(fps))
        .collect()
}

/// Whether a tile hides what lies behind it, by this test's own table.
pub fn hides(tile: Tile) -> bool {
    tile.ground == Ground::Rock
        || matches!(
            tile.feature,
            Some(Feature::Tree | Feature::House | Feature::Landmark)
        )
}

/// What the open segment between the centres of `eye` and `target`
/// touches, by exact rational clipping against each cell's open square:
/// the cells it passes through (not counting the two ends) and, for every
/// lattice corner it passes through, the two cells beside it there.
pub fn crossing(eye: Cell, target: Cell) -> (Vec<Cell>, Vec<(Cell, Cell)>) {
    // Doubled coordinates: centres are even, cell edges odd.
    let (ax, ay) = (2 * i64::from(eye.x), 2 * i64::from(eye.y));
    let (dx, dy) = (
        2 * i64::from(target.x - eye.x),
        2 * i64::from(target.y - eye.y),
    );
    // The parameter range (as fractions over positive denominators) where
    // `a + t d` lies strictly between `lo` and `hi`, or None if never.
    let range = |a: i64, d: i64, lo: i64, hi: i64| -> Option<((i64, i64), (i64, i64))> {
        match d.signum() {
            0 => (lo < a && a < hi).then_some(((0, 1), (1, 1))),
            1 => Some(((lo - a, d), (hi - a, d))),
            _ => Some(((a - hi, -d), (a - lo, -d))),
        }
    };
    let less = |(a, b): (i64, i64), (c, d): (i64, i64)| a * d < c * b;
    let max = |p, q| if less(p, q) { q } else { p };
    let min = |p, q| if less(p, q) { p } else { q };
    let hit = |c: Cell| {
        let (cx, cy) = (2 * i64::from(c.x), 2 * i64::from(c.y));
        let (Some((x0, x1)), Some((y0, y1))) =
            (range(ax, dx, cx - 1, cx + 1), range(ay, dy, cy - 1, cy + 1))
        else {
            return false;
        };
        less(max(max(x0, y0), (0, 1)), min(min(x1, y1), (1, 1)))
    };
    let xs = eye.x.min(target.x)..=eye.x.max(target.x);
    let ys = eye.y.min(target.y)..=eye.y.max(target.y);
    let boxed: Vec<Cell> = ys
        .clone()
        .flat_map(|y| xs.clone().map(move |x| Cell::new(x, y)))
        .collect();
    let touched: BTreeSet<Cell> = boxed.iter().copied().filter(|&c| hit(c)).collect();
    let between = touched
        .iter()
        .copied()
        .filter(|&c| c != eye && c != target)
        .collect();
    let mut beside = Vec::new();
    for c in &boxed {
        // The corner at the cell's lower-right, (2x + 1, 2y + 1) doubled.
        let (px, py) = (2 * i64::from(c.x) + 1 - ax, 2 * i64::from(c.y) + 1 - ay);
        let along = px * dx + py * dy;
        if px * dy != py * dx || along <= 0 || along >= dx * dx + dy * dy {
            continue;
        }
        let around = [
            *c,
            Cell::new(c.x + 1, c.y),
            Cell::new(c.x, c.y + 1),
            Cell::new(c.x + 1, c.y + 1),
        ];
        let sides: Vec<Cell> = around
            .into_iter()
            .filter(|a| !touched.contains(a))
            .collect();
        assert_eq!(sides.len(), 2, "{eye:?} -> {target:?} at {c:?}");
        beside.push((sides[0], sides[1]));
    }
    (between, beside)
}

/// Cells seen in detail from `eye`: within the sight radius, and the
/// segment between centres passes only through seen cells that do not hide
/// what lies behind, with one such cell beside every corner it passes
/// through. Decided nearest first.
pub fn seen_in_detail(area: &Area, eye: Cell) -> BTreeSet<Cell> {
    seen_within(area, eye, SIGHT_RADIUS)
}

/// The same within `radius` tiles.
pub fn seen_within(area: &Area, eye: Cell, radius: i32) -> BTreeSet<Cell> {
    let r = i64::from(radius);
    let mut cells: Vec<Cell> = all_cells(area)
        .filter(|c| eye.distance_squared(*c) <= r * r)
        .collect();
    cells.sort_by_key(|c| eye.distance_squared(*c));
    let mut clear = BTreeSet::new();
    let mut seen = BTreeSet::new();
    for target in cells {
        let (between, beside) = crossing(eye, target);
        if target == eye
            || (between.iter().all(|c| clear.contains(c))
                && beside
                    .iter()
                    .all(|(a, b)| clear.contains(a) || clear.contains(b)))
        {
            seen.insert(target);
            if !hides(area.tile(target).unwrap()) {
                clear.insert(target);
            }
        }
    }
    seen
}

/// The longest side of what stands on `cell` and is told of only once it is seen, in millimetres,
/// by this test's own table.
fn drawn_length(area: &Area, cell: Cell) -> i64 {
    let feature = match area.tile(cell).unwrap().feature {
        Some(Feature::House) => 2375,
        Some(Feature::Fence) => 1000,
        Some(Feature::Stones) => 918,
        Some(Feature::Landmark) => 8875,
        Some(Feature::Entrance) => 2187,
        Some(Feature::Shaft) => 1200,
        Some(Feature::CaveMouth) => 1000,
        _ => 0,
    };
    let places = area.places().iter().filter(|p| p.position.cell() == cell);
    let sites = places.map(|p| match area.role(p.id) {
        Some(SiteRole::Camp) => 1188,
        Some(SiteRole::Cairn) => 1406,
        _ => 0,
    });
    sites.max().unwrap_or(0).max(feature)
}

/// Whether nothing between the two hides, by this test's own ray.
fn clear_line(area: &Area, eye: Cell, cell: Cell) -> bool {
    let hidden = |c: &Cell| hides(area.tile(*c).unwrap());
    let (between, beside) = crossing(eye, cell);
    !between.iter().any(hidden) && !beside.iter().any(|(a, b)| hidden(a) && hidden(b))
}

/// Tiles noticed for what stands on them, by its size alone: within 73 times its longest side and
/// 160 tiles, along a clear line, or over anything between for a landmark. What is so near that
/// everything there is seen is left to that look.
pub fn noticed_by_size(area: &Area, eye: Cell) -> BTreeSet<Cell> {
    let far = i64::from(FAR_SIGHT_RADIUS);
    all_cells(area)
        .filter(|&c| {
            let length = drawn_length(area, c);
            let tall = area.tile(c).unwrap().feature == Some(Feature::Landmark);
            let reach = (73 * length).min(1000 * far);
            length > 0
                && (tall || eye.distance_squared(c) > i64::from(SIGHT_RADIUS).pow(2))
                && eye.distance_squared(c) * 1_000_000 <= reach * reach
                && (tall || clear_line(area, eye, c))
        })
        .collect()
}

/// Whether the character notices `place`, given the cells it sees everything on and those it
/// notices for what stands there. Over the trees only the landmark itself is noticed.
pub fn notices_place(
    area: &Area,
    eye: Cell,
    place: &Place,
    detail: &BTreeSet<Cell>,
    far: &BTreeSet<Cell>,
) -> bool {
    let cell = place.position.cell();
    let landmark = place.kind == EntityKind::Landmark;
    detail.contains(&cell) || far.contains(&cell) && (landmark || clear_line(area, eye, cell))
}

/// Land as a client holds it after merging every delta it was sent.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Known {
    pub land: BTreeMap<Cell, LandView>,
}

impl Known {
    pub fn merge(&mut self, deltas: &[LandView]) {
        for entry in deltas {
            self.land.insert(entry.cell, *entry);
        }
    }

    /// Walkable as far as this land shows: unknown tiles count as walkable,
    /// tiles outside the area do not.
    pub fn walkable(&self, area: &Area, cell: Cell) -> bool {
        area.contains(cell)
            && self
                .land
                .get(&cell)
                .is_none_or(|l| l.tile.walkable(l.corners))
    }

    /// Whether a 4-connected chain of tiles walkable as far as this land
    /// shows joins `from` to `to`, by flood fill.
    pub fn joins(&self, area: &Area, from: Cell, to: Cell) -> bool {
        if !self.walkable(area, to) {
            return false;
        }
        let mut seen = BTreeSet::from([from]);
        let mut queue = VecDeque::from([from]);
        while let Some(cell) = queue.pop_front() {
            if cell == to {
                return true;
            }
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let next = Cell::new(cell.x + dx, cell.y + dy);
                if self.walkable(area, next) && seen.insert(next) {
                    queue.push_back(next);
                }
            }
        }
        false
    }

    /// Reference oracle: rank the known stops first, then try a separate
    /// flood fill for each. Only a click on known land can need clearance.
    pub fn stop_point(&self, area: &Area, from: Cell, point: Pos) -> Option<Pos> {
        if area.contains(point.cell())
            && (!self.land.contains_key(&point.cell())
                || disc_fits(|c| self.walkable(area, c), BODY_RADIUS_UNITS + 4, point))
        {
            return self.joins(area, from, point.cell()).then_some(point);
        }
        let mut cells: Vec<_> = self.land.keys().copied().collect();
        cells.sort_by_key(|c| {
            let p = c.center();
            let dx = u64::from(point.x.abs_diff(p.x));
            let dy = u64::from(point.y.abs_diff(p.y));
            (dx * dx + dy * dy, c.y, c.x)
        });
        cells
            .into_iter()
            .find(|&c| self.joins(area, from, c))
            .map(Cell::center)
    }
}

/// Whether a disc of the body's radius at `at` stays out of the inside of
/// every tile `walkable` refuses, checking the nearest point of each tile.
pub fn body_fits(walkable: impl Fn(Cell) -> bool, at: Pos) -> bool {
    disc_fits(walkable, BODY_RADIUS_UNITS, at)
}

/// Whether a disc of radius `r` at `at` stays out of the inside of every
/// tile `walkable` refuses.
pub fn disc_fits(walkable: impl Fn(Cell) -> bool, r: i32, at: Pos) -> bool {
    let r = i64::from(r);
    let home = at.cell();
    (-1..=1).all(|dy| {
        (-1..=1).all(|dx| {
            let cell = Cell::new(home.x + dx, home.y + dy);
            let (x0, y0) = (cell.x * UNITS_PER_TILE, cell.y * UNITS_PER_TILE);
            let nx = i64::from(at.x.clamp(x0, x0 + UNITS_PER_TILE) - at.x);
            let ny = i64::from(at.y.clamp(y0, y0 + UNITS_PER_TILE) - at.y);
            walkable(cell) || nx * nx + ny * ny >= r * r
        })
    })
}

/// One tick-by-tick run: the frame before the first tick and after each
/// tick, and each event with the index of the frame it arrived with.
pub struct Trip {
    pub frames: Vec<Frame>,
    pub events: Vec<(usize, Event)>,
}

impl Trip {
    /// Runs one tick at a time until the travel ends or `max_ticks` pass.
    pub fn run(world: &mut World, max_ticks: usize) -> Trip {
        let mut trip = Trip {
            frames: vec![frame(world, 0)],
            events: Vec::new(),
        };
        for _ in 0..max_ticks {
            if trip.ended() {
                break;
            }
            let since = world.observe().land_revision;
            let events = world.advance(TICK_MICROS);
            trip.frames.push(frame(world, since));
            let index = trip.frames.len() - 1;
            trip.events.extend(events.into_iter().map(|e| (index, e)));
        }
        trip
    }

    /// Visits each frame with the land a client holds after merging it.
    pub fn each_known(&self, mut visit: impl FnMut(usize, &Frame, &Known)) {
        let mut known = Known::default();
        for (i, f) in self.frames.iter().enumerate() {
            known.merge(&f.land);
            visit(i, f, &known);
        }
    }

    /// The land a client holds after frame `index`.
    pub fn known_at(&self, index: usize) -> Known {
        let mut known = Known::default();
        for f in &self.frames[..=index] {
            known.merge(&f.land);
        }
        known
    }

    /// The `Reached` or `Unreachable` event that ended the travel, if any.
    pub fn end(&self) -> Option<(usize, Event)> {
        self.events
            .iter()
            .find(|(_, e)| matches!(e, Event::Reached { .. } | Event::Unreachable { .. }))
            .cloned()
    }

    pub fn ended(&self) -> bool {
        self.end().is_some()
    }

    pub fn positions(&self) -> Vec<Pos> {
        self.frames
            .iter()
            .map(|f| f.observation.player.position)
            .collect()
    }
}

/// The time to walk `units` at full speed, rounded up to whole ticks.
pub fn ticks_to_walk(units: i64) -> i64 {
    let per_second = WALK_MILLIMETRES_PER_SECOND * i64::from(UNITS_PER_TILE);
    let scaled = units * i64::from(MILLIMETRES_PER_TILE) * TICKS_PER_SECOND as i64;
    (scaled + per_second - 1) / per_second
}

/// Fails if two observed positions `k` ticks apart are farther apart than
/// full walking speed covers in `k` ticks (38.4 units each) plus the
/// rounding of two positions to whole units (under sqrt 2), for every `k`
/// up to `window`. Exact in integers: 10^6 |d|^2 <= (38400 k + 1415)^2.
pub fn assert_walking_speed(positions: &[Pos], window: usize, what: &str) {
    for (i, a) in positions.iter().enumerate() {
        for k in 1..=window.min(positions.len() - 1 - i) {
            let b = positions[i + k];
            let (dx, dy) = (i128::from(b.x - a.x), i128::from(b.y - a.y));
            let limit = 38_400 * k as i128 + 1415;
            assert!(
                1_000_000 * (dx * dx + dy * dy) <= limit * limit,
                "{what}: {a:?} to {b:?} in {k} ticks is faster than walking"
            );
        }
    }
}

/// Squared distance from the segment `a`-`b` to the closed square of
/// `cell`, as an exact fraction (numerator, denominator > 0): the nearest
/// point of the segment is found by clamping the projection of each of the
/// square's nearest candidates, and the segment is tested for crossing.
pub fn segment_to_cell_squared(a: Pos, b: Pos, cell: Cell) -> (i128, i128) {
    let side = i128::from(UNITS_PER_TILE);
    let (x0, y0) = (i128::from(cell.x) * side, i128::from(cell.y) * side);
    let (x1, y1) = (x0 + side, y0 + side);
    let (ax, ay, bx, by) = (
        i128::from(a.x),
        i128::from(a.y),
        i128::from(b.x),
        i128::from(b.y),
    );
    // A point's squared distance to the square.
    let to_square = |px: i128, py: i128| {
        let dx = (x0 - px).max(0).max(px - x1);
        let dy = (y0 - py).max(0).max(py - y1);
        dx * dx + dy * dy
    };
    // Crossing: some point of the segment inside, found by sampling the
    // segment at the parameters where it meets each side's line.
    let (dx, dy) = (bx - ax, by - ay);
    let length2 = dx * dx + dy * dy;
    let mut best = (to_square(ax, ay).min(to_square(bx, by)), 1);
    let inside = |num: i128, den: i128| {
        // Point a + (num/den) d, scaled by den, inside the square?
        let (px, py) = (ax * den + dx * num, ay * den + dy * num);
        x0 * den <= px && px <= x1 * den && y0 * den <= py && py <= y1 * den
    };
    for (edge, along, start) in [(x0, dx, ax), (x1, dx, ax), (y0, dy, ay), (y1, dy, ay)] {
        if along != 0 {
            let (num, den) = if along > 0 {
                (edge - start, along)
            } else {
                (start - edge, -along)
            };
            if 0 <= num && num <= den && inside(num, den) {
                return (0, 1);
            }
        }
    }
    // Otherwise the nearest points pair a corner with the segment.
    for (qx, qy) in [(x0, y0), (x1, y0), (x0, y1), (x1, y1)] {
        if length2 == 0 {
            break;
        }
        let t = (qx - ax) * dx + (qy - ay) * dy;
        if 0 < t && t < length2 {
            // Distance from the corner to the line, squared, over length2.
            let cross = (qx - ax) * dy - (qy - ay) * dx;
            let candidate = (cross * cross, length2);
            if candidate.0 * best.1 < best.0 * candidate.1 {
                best = candidate;
            }
        }
    }
    best
}

/// Whether a body may stand on `cell`, by this test's own table: inside the
/// area, dry (or water under stepping stones), not rock, nothing standing
/// on it, and no two neighbouring corners two or more steps apart.
pub fn standable(area: &Area, cell: Cell) -> bool {
    let (Some(tile), Some(c)) = (area.tile(cell), area.corners(cell)) else {
        return false;
    };
    let steep = [(c.nw, c.ne), (c.sw, c.se), (c.nw, c.sw), (c.ne, c.se)]
        .iter()
        .any(|&(a, b)| a.abs_diff(b) >= 2);
    let blocked = matches!(
        tile.feature,
        Some(Feature::Tree | Feature::House | Feature::Fence | Feature::Landmark)
    );
    let dry = tile.ground != Ground::Water || tile.feature == Some(Feature::Stones);
    !steep && !blocked && dry && tile.ground != Ground::Rock
}

/// Fails if the body, moving straight between consecutive observed
/// positions, ever comes closer than its radius to a tile [`standable`]
/// refuses.
pub fn assert_swept_clear(area: &Area, positions: &[Pos], what: &str) {
    let r2 = i128::from(BODY_RADIUS_UNITS).pow(2);
    for pair in positions.windows(2) {
        let (a, b) = (pair[0], pair[1]);
        let low = Cell::new(
            a.x.min(b.x).div_euclid(UNITS_PER_TILE) - 1,
            a.y.min(b.y).div_euclid(UNITS_PER_TILE) - 1,
        );
        let high = Cell::new(
            a.x.max(b.x).div_euclid(UNITS_PER_TILE) + 1,
            a.y.max(b.y).div_euclid(UNITS_PER_TILE) + 1,
        );
        for y in low.y..=high.y {
            for x in low.x..=high.x {
                let cell = Cell::new(x, y);
                if standable(area, cell) {
                    continue;
                }
                let (num, den) = segment_to_cell_squared(a, b, cell);
                assert!(num >= r2 * den, "{what}: {a:?} to {b:?} clips {cell:?}");
            }
        }
    }
}
