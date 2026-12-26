//! One basement floor from a style and a seed, after v1 `dungeon_gen.gd`.
//! Rooms sit one per grid cell, a spanning tree joins neighbouring cells and
//! extra joins close loops. The landing is a random kept cell, the farthest
//! room by joins is the far end and other dead ends are vaults. Every floor
//! tile is connected to the landing. The relic lies where no floor of the
//! landing room can see it, so arrival never reveals it.
use super::super::{Area, Cell, Ground, Tile};
use super::{Guard, catalog::Style};
use std::collections::{BTreeMap, BTreeSet, VecDeque};

/// SplitMix64. Each basement owns one stream, and so does each graded piece.
pub struct Draw(u64);

impl Draw {
    pub fn new(seed: u64) -> Self {
        Self(seed)
    }

    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e3779b97f4a7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
        z ^ (z >> 31)
    }

    pub fn below(&mut self, n: usize) -> usize {
        (self.next() % n as u64) as usize
    }

    /// Inclusive.
    pub(super) fn range(&mut self, low: i32, high: i32) -> i32 {
        low + self.below((high - low + 1) as usize) as i32
    }
}

/// A readable room: the carved rectangle (a cavern lies inside it).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Room {
    pub origin: Cell,
    pub size: Cell,
    pub centre: Cell,
    /// Fewest joins from the landing room.
    pub hops: u32,
    grid: (i32, i32),
}

impl Room {
    pub fn contains(&self, c: Cell) -> bool {
        (self.origin.x..self.origin.x + self.size.x).contains(&c.x)
            && (self.origin.y..self.origin.y + self.size.y).contains(&c.y)
    }
}

/// A join between two rooms. `cells` are its corridor tiles outside rooms;
/// a hall join has none because the two rooms open into each other.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Link {
    pub rooms: (usize, usize),
    pub cells: Vec<Cell>,
}

/// Stable encounter geometry of one basement, derived with its terrain.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Layout {
    pub rooms: Vec<Room>,
    pub links: Vec<Link>,
    pub landing: usize,
    /// Farthest room from the landing by joins.
    pub far: usize,
    /// Dead ends other than the landing and the far room, deepest first,
    /// at most the style's count.
    pub vaults: Vec<usize>,
    /// The room holding the relic. Past the landing's own corridor it is
    /// reached two ways. It is often, but not always, one of `vaults`.
    pub treasure: usize,
    /// Pairs of joined rooms opened into one hall.
    pub halls: Vec<(usize, usize)>,
    /// Where the entrance's relic lies, hidden from the landing room.
    pub relic: Cell,
    /// Open floor straight ahead of the landing (`Area::facing`) and in view
    /// of it. Given a guard, it stands at least `near` tiles away and a walk
    /// to the relic exists that never comes into its view within `watch`.
    pub post: Cell,
}

struct Grid {
    width: i32,
    height: i32,
    ground: Vec<Ground>,
}

impl Grid {
    fn index(&self, c: Cell) -> Option<usize> {
        ((0..self.width).contains(&c.x) && (0..self.height).contains(&c.y))
            .then(|| (c.y * self.width + c.x) as usize)
    }

    fn open(&self, c: Cell) -> bool {
        self.index(c)
            .is_some_and(|i| self.ground[i] != Ground::Rock)
    }

    fn dig(&mut self, c: Cell, floor: Ground) -> bool {
        let inner = (1..self.width - 1).contains(&c.x) && (1..self.height - 1).contains(&c.y);
        let i = (c.y * self.width + c.x) as usize;
        if inner && self.ground[i] == Ground::Rock {
            self.ground[i] = floor;
            return true;
        }
        false
    }

    fn solid(style: &Style) -> Self {
        let (width, height) = style.size;
        Self {
            width,
            height,
            ground: vec![Ground::Rock; (width * height) as usize],
        }
    }

    /// Whether a walk by 4-neighbour steps avoids every `shut` tile.
    fn reaches(&self, from: Cell, to: Cell, shut: impl Fn(Cell) -> bool) -> bool {
        let mut seen = vec![false; self.ground.len()];
        let mut stack = vec![from];
        while let Some(at) = stack.pop() {
            let i = self.index(at).unwrap();
            if seen[i] || shut(at) {
                continue;
            }
            seen[i] = true;
            if at == to {
                return true;
            }
            for (dx, dy) in STEPS {
                let next = Cell::new(at.x + dx, at.y + dy);
                if self.open(next) {
                    stack.push(next);
                }
            }
        }
        false
    }

    /// Floor tiles by 4-neighbour steps from `from`; `None` where unreached.
    fn steps(&self, from: Cell) -> Vec<Option<u32>> {
        let mut steps = vec![None; self.ground.len()];
        let mut queue = VecDeque::from([from]);
        steps[self.index(from).unwrap()] = Some(0);
        while let Some(at) = queue.pop_front() {
            let here = steps[self.index(at).unwrap()].unwrap();
            for (dx, dy) in STEPS {
                let next = Cell::new(at.x + dx, at.y + dy);
                if self.open(next) && steps[self.index(next).unwrap()].is_none() {
                    steps[self.index(next).unwrap()] = Some(here + 1);
                    queue.push_back(next);
                }
            }
        }
        steps
    }
}

const STEPS: [(i32, i32); 4] = [(1, 0), (0, 1), (-1, 0), (0, -1)];

fn connected(cells: &BTreeSet<(i32, i32)>) -> bool {
    let Some(&first) = cells.first() else {
        return false;
    };
    let mut seen = BTreeSet::from([first]);
    let mut stack = vec![first];
    while let Some((x, y)) = stack.pop() {
        for (dx, dy) in STEPS {
            let next = (x + dx, y + dy);
            if cells.contains(&next) && seen.insert(next) {
                stack.push(next);
            }
        }
    }
    seen.len() == cells.len()
}

fn adjacencies(cells: &BTreeSet<(i32, i32)>) -> usize {
    cells
        .iter()
        .flat_map(|&(x, y)| [(x + 1, y), (x, y + 1)])
        .filter(|c| cells.contains(c))
        .count()
}

/// Keep cells while the rest stays connected, can still close a loop and
/// leaves the landing two ways out.
fn kept_cells(draw: &mut Draw, style: &Style, start: (i32, i32)) -> BTreeSet<(i32, i32)> {
    let mut cells: BTreeSet<_> = (0..style.grid.1)
        .flat_map(|y| (0..style.grid.0).map(move |x| (x, y)))
        .collect();
    for cell in cells.clone() {
        if cell == start || (draw.below(1000) as u32) < style.keep_permille {
            continue;
        }
        let mut trial = cells.clone();
        trial.remove(&cell);
        let exits = STEPS
            .iter()
            .filter(|&&(x, y)| trial.contains(&(start.0 + x, start.1 + y)));
        if connected(&trial) && adjacencies(&trial) >= trial.len() && exits.count() >= 2 {
            cells = trial;
        }
    }
    cells
}

fn room_in_cell(draw: &mut Draw, style: &Style, cell: (i32, i32)) -> Room {
    let (span_x, span_y) = style.span();
    let origin = (1 + cell.0 * span_x, 1 + cell.1 * span_y);
    let most = (span_x - 2, span_y - 2);
    let size = (
        draw.range(style.room_min.0.min(most.0), most.0),
        draw.range(style.room_min.1.min(most.1), most.1),
    );
    let corner = Cell::new(
        origin.0 + 1 + draw.range(0, most.0 - size.0),
        origin.1 + 1 + draw.range(0, most.1 - size.1),
    );
    Room {
        origin: corner,
        size: Cell::new(size.0, size.1),
        centre: Cell::new(corner.x + size.0 / 2, corner.y + size.1 / 2),
        hops: 0,
        grid: cell,
    }
}

struct Plan {
    rooms: Vec<Room>,
    joins: Vec<(usize, usize)>,
    landing: usize,
    far: usize,
    vaults: Vec<usize>,
    halls: Vec<(usize, usize)>,
    /// Where the relic should lie, if any room is reached two ways.
    treasure: Option<usize>,
}

fn plan(draw: &mut Draw, style: &Style, wall_entry: bool) -> Plan {
    let start = if wall_entry {
        (style.grid.0 - 1, style.grid.1 - 1)
    } else {
        (
            draw.below(style.grid.0 as usize) as i32,
            draw.below(style.grid.1 as usize) as i32,
        )
    };
    let cells = kept_cells(draw, style, start);
    let mut rooms = Vec::new();
    let mut index_of = BTreeMap::new();
    for &cell in &cells {
        index_of.insert(cell, rooms.len());
        rooms.push(room_in_cell(draw, style, cell));
    }
    let mut joins = Vec::new();
    let mut joined = BTreeSet::new();
    let join = |joins: &mut Vec<_>, joined: &mut BTreeSet<_>, a: usize, b: usize| {
        joins.push((a, b));
        joined.insert((a.min(b), a.max(b)));
    };
    let mut visited = BTreeSet::from([start]);
    let mut frontier = vec![start];
    while !frontier.is_empty() {
        let pick = draw.below(frontier.len());
        let (x, y) = frontier[pick];
        let options: Vec<_> = STEPS
            .iter()
            .map(|&(dx, dy)| (x + dx, y + dy))
            .filter(|c| cells.contains(c) && !visited.contains(c))
            .collect();
        if options.is_empty() {
            frontier.remove(pick);
            continue;
        }
        let next = options[draw.below(options.len())];
        visited.insert(next);
        frontier.push(next);
        join(&mut joins, &mut joined, index_of[&(x, y)], index_of[&next]);
    }
    let mut extra: Vec<_> = cells
        .iter()
        .flat_map(|&(x, y)| [((x, y), (x + 1, y)), ((x, y), (x, y + 1))])
        .filter_map(|(a, b)| Some((index_of[&a], *index_of.get(&b)?)))
        .filter(|&(a, b)| !joined.contains(&(a.min(b), a.max(b))))
        .collect();
    for _ in 0..style.loops {
        if extra.is_empty() {
            break;
        }
        let (a, b) = extra.remove(draw.below(extra.len()));
        join(&mut joins, &mut joined, a, b);
    }
    let landing = index_of[&start];
    // Past the landing's own corridor, the treasure is reached two ways, so
    // the way back can avoid the way in. Prefer the deepest dead end, then the far
    // room, then the deepest other room whose bridges can be closed by loops
    // that do not pass through it.
    let (hops, far, vaults) = rank(rooms.len(), &joins, landing, style.vaults);
    let mut candidates = vaults.clone();
    let mut rest: Vec<usize> = (0..rooms.len())
        .filter(|r| *r != landing && !vaults.contains(r))
        .collect();
    rest.sort_by_key(|&r| (r != far, std::cmp::Reverse(hops[r]), r));
    candidates.extend(rest);
    let treasure = candidates.iter().find_map(|&room| {
        let added = close_loops(draw, rooms.len(), &joins, &extra, landing, room)?;
        joins.extend(added);
        Some(room)
    });
    let (hops, far, vaults) = rank(rooms.len(), &joins, landing, style.vaults);
    for (room, &h) in rooms.iter_mut().zip(&hops) {
        room.hops = h;
    }
    let mut halls = Vec::new();
    if !style.blob && style.hall_rooms > 0 && rooms.len() >= style.hall_rooms {
        let options: Vec<_> = joins
            .iter()
            .copied()
            .filter(|&(a, b)| {
                [a, b]
                    .iter()
                    .all(|r| *r != landing && *r != far && !vaults.contains(r))
            })
            .collect();
        if !options.is_empty() {
            halls.push(options[draw.below(options.len())]);
        }
    }
    Plan {
        rooms,
        joins,
        landing,
        far,
        vaults,
        halls,
        treasure,
    }
}

/// Extra joins, none touching `treasure`, after which no single lost join
/// separates the landing from the room the treasure is reached through. A
/// creature holding one passage out of the landing never holds the only one.
fn close_loops(
    draw: &mut Draw,
    count: usize,
    joins: &[(usize, usize)],
    extra: &[(usize, usize)],
    landing: usize,
    treasure: usize,
) -> Option<Vec<(usize, usize)>> {
    let mut joins = joins.to_vec();
    let mut extra: Vec<_> = extra
        .iter()
        .copied()
        .filter(|&(a, b)| a != treasure && b != treasure)
        .collect();
    let mut added = Vec::new();
    loop {
        let bridges = bridges_between(count, &joins, landing, attach(&joins, treasure));
        if bridges == 0 {
            return Some(added);
        }
        let mut options: Vec<usize> = (0..extra.len()).collect();
        let closing = loop {
            if options.is_empty() {
                return None;
            }
            let i = options.remove(draw.below(options.len()));
            let mut trial = joins.clone();
            trial.push(extra[i]);
            if bridges_between(count, &trial, landing, attach(&trial, treasure)) < bridges {
                break extra.remove(i);
            }
        };
        joins.push(closing);
        added.push(closing);
    }
}

/// Joins from the landing, the farthest room and the dead ends, deepest first.
fn rank(
    count: usize,
    joins: &[(usize, usize)],
    landing: usize,
    most: usize,
) -> (Vec<u32>, usize, Vec<usize>) {
    let hops = room_hops(count, joins, landing);
    let far = (0..count).max_by_key(|&i| (hops[i], i)).unwrap();
    let mut vaults: Vec<_> = (0..count)
        .filter(|&i| i != landing && i != far && neighbours(joins, i).count() == 1)
        .collect();
    vaults.sort_by_key(|&v| (std::cmp::Reverse(hops[v]), v));
    vaults.truncate(most);
    (hops, far, vaults)
}

fn neighbours(joins: &[(usize, usize)], room: usize) -> impl Iterator<Item = usize> + '_ {
    joins.iter().filter_map(move |&(a, b)| match () {
        _ if a == room => Some(b),
        _ if b == room => Some(a),
        _ => None,
    })
}

/// A dead end is reached through the room it hangs off.
fn attach(joins: &[(usize, usize)], room: usize) -> usize {
    let mut next = neighbours(joins, room);
    match (next.next(), next.next()) {
        (Some(only), None) => only,
        _ => room,
    }
}

/// Joins whose loss alone would cut `to` off from `from`.
fn bridges_between(count: usize, joins: &[(usize, usize)], from: usize, to: usize) -> usize {
    (0..joins.len())
        .filter(|&skip| {
            let rest: Vec<_> = joins
                .iter()
                .enumerate()
                .filter_map(|(i, &j)| (i != skip).then_some(j))
                .collect();
            room_hops(count, &rest, from)[to] == u32::MAX
        })
        .count()
}

fn room_hops(count: usize, joins: &[(usize, usize)], from: usize) -> Vec<u32> {
    let mut hops = vec![u32::MAX; count];
    hops[from] = 0;
    let mut queue = VecDeque::from([from]);
    while let Some(at) = queue.pop_front() {
        for &(a, b) in joins {
            let other = if a == at {
                b
            } else if b == at {
                a
            } else {
                continue;
            };
            if hops[other] == u32::MAX {
                hops[other] = hops[at] + 1;
                queue.push_back(other);
            }
        }
    }
    hops
}

/// Jittered ellipse; the centre lines are always inside.
fn in_cavern(draw: &mut Draw, (dx, dy): (i32, i32), (rx, ry): (i32, i32)) -> bool {
    if dx == 0 || dy == 0 {
        return dx.abs() <= rx && dy.abs() <= ry;
    }
    let (rx, ry) = (i64::from(rx.max(1)), i64::from(ry.max(1)));
    let reach = rx * rx * ry * ry * (850 + draw.range(0, 300) as i64) / 1000;
    i64::from(dx * dx) * ry * ry + i64::from(dy * dy) * rx * rx <= reach
}

/// Dig a rectangle, or the cavern inscribed in it around `cavern`.
fn carve(
    grid: &mut Grid,
    draw: &mut Draw,
    style: &Style,
    origin: Cell,
    size: Cell,
    cavern: Option<Cell>,
) {
    let radius = (size.x / 2, size.y / 2);
    for y in origin.y..origin.y + size.y {
        for x in origin.x..origin.x + size.x {
            if let Some(centre) = cavern
                && !in_cavern(draw, (x - centre.x, y - centre.y), radius)
            {
                continue;
            }
            let floor = if (draw.below(1000) as u32) < style.alt_permille {
                style.alt_floor
            } else {
                style.floor
            };
            grid.dig(Cell::new(x, y), floor);
        }
    }
}

fn line(from: Cell, to: Cell) -> impl Iterator<Item = Cell> {
    let (sx, sy) = ((to.x - from.x).signum(), (to.y - from.y).signum());
    let n = (to.x - from.x).abs().max((to.y - from.y).abs());
    (0..=n).map(move |i| Cell::new(from.x + sx * i, from.y + sy * i))
}

/// Bend at the seam between the two grid cells, as v1 does. When a south-wall
/// landing room joins west or north, keep the west passage along its south edge
/// (past the north-facing guard) and widen the north passage west (off the east
/// rock cliff). Also the way the passage widens from that path.
fn corridor(a: &Room, b: &Room, wall_landing: (bool, bool), width: i32) -> (Vec<Cell>, Cell) {
    let mut s = a.centre;
    let mut e = b.centre;
    let (bend1, bend2, widen) = if a.grid.1 == b.grid.1 {
        if wall_landing.0 {
            s.y = a.origin.y + a.size.y - width.min(2);
        }
        if wall_landing.1 {
            e.y = b.origin.y + b.size.y - width.min(2);
        }
        let (left, right) = if a.origin.x < b.origin.x {
            (a, b)
        } else {
            (b, a)
        };
        let seam = (left.origin.x + left.size.x + right.origin.x) / 2;
        (Cell::new(seam, s.y), Cell::new(seam, e.y), 1)
    } else {
        let (top, bottom) = if a.origin.y < b.origin.y {
            (a, b)
        } else {
            (b, a)
        };
        let seam = (top.origin.y + top.size.y + bottom.origin.y) / 2;
        let wx = if wall_landing.0 || wall_landing.1 {
            -1
        } else {
            1
        };
        (Cell::new(s.x, seam), Cell::new(e.x, seam), wx)
    };
    let path = line(s, bend1)
        .chain(line(bend1, bend2))
        .chain(line(bend2, e))
        .collect();
    (path, Cell::new(widen, 1))
}

/// Whether the ray between two cell centres meets rock, using the same
/// lattice walk as perception (a corner between two open sides is clear).
fn hidden(grid: &Grid, from: Cell, to: Cell) -> bool {
    let (dx, dy) = (to.x - from.x, to.y - from.y);
    let (sx, sy) = (dx.signum(), dy.signum());
    let (nx, ny) = (i64::from(dx.abs()), i64::from(dy.abs()));
    let open =
        |x: i64, y: i64| grid.open(Cell::new(from.x + sx * x as i32, from.y + sy * y as i32));
    let (mut x, mut y) = (0, 0);
    while (x, y) != (nx, ny) {
        let turn = (2 * x + 1) * ny - (2 * y + 1) * nx;
        if turn < 0 {
            x += 1;
        } else if turn > 0 {
            y += 1;
        } else {
            if !open(x + 1, y) && !open(x, y + 1) {
                return true;
            }
            x += 1;
            y += 1;
        }
        if (x, y) != (nx, ny) && !open(x, y) {
            return true;
        }
    }
    false
}

/// Build the floor, or `None` when the draw lacks a room reached two ways, a
/// spot in it hidden from the landing, or a guard's post with a way past it.
/// With `wall_entry`, the landing sits in a one-tile alcove cut into the south
/// rock wall of its room so entry steps climb straight into solid rock.
pub(super) fn generate(
    draw: &mut Draw,
    style: &Style,
    guard: Option<&Guard>,
    wall_entry: bool,
) -> Option<(Area, Layout)> {
    let Plan {
        rooms,
        joins,
        landing,
        far,
        vaults,
        halls,
        treasure,
    } = plan(draw, style, wall_entry);
    let treasure = treasure?;
    let mut grid = Grid::solid(style);
    for room in &rooms {
        let cavern = style.blob.then_some(room.centre);
        carve(&mut grid, draw, style, room.origin, room.size, cavern);
    }
    for &(a, b) in &halls {
        let (ra, rb) = (&rooms[a], &rooms[b]);
        let origin = Cell::new(ra.origin.x.min(rb.origin.x), ra.origin.y.min(rb.origin.y));
        let end = Cell::new(
            (ra.origin.x + ra.size.x).max(rb.origin.x + rb.size.x),
            (ra.origin.y + ra.size.y).max(rb.origin.y + rb.size.y),
        );
        let size = Cell::new(end.x - origin.x, end.y - origin.y);
        carve(&mut grid, draw, style, origin, size, None);
    }
    let mut links = Vec::new();
    for &(a, b) in &joins {
        if halls.contains(&(a, b)) {
            links.push(Link {
                rooms: (a, b),
                cells: Vec::new(),
            });
            continue;
        }
        let wl = (wall_entry && a == landing, wall_entry && b == landing);
        let (path, widen) = corridor(&rooms[a], &rooms[b], wl, style.corridor);
        links.push(dig_link(&mut grid, style, &rooms, (a, b), path, widen));
    }
    finish(
        grid,
        Layout {
            rooms,
            links,
            landing,
            far,
            vaults,
            halls,
            treasure,
            relic: Cell::new(0, 0),
            post: Cell::new(0, 0),
        },
        guard,
        wall_entry.then_some(style.floor),
    )
}

/// Digs along `path` as wide as the style has its passages, the legs that step aside too. `widen` is
/// the diagonal way each cell of the path grows to a block.
fn dig_link(
    grid: &mut Grid,
    style: &Style,
    rooms: &[Room],
    (a, b): (usize, usize),
    path: Vec<Cell>,
    widen: Cell,
) -> Link {
    let mut cells = Vec::new();
    for c in path {
        let block = (0..style.corridor.pow(2)).map(|i| (i % style.corridor, i / style.corridor));
        for c in block.map(|(x, y)| Cell::new(c.x + x * widen.x, c.y + y * widen.y)) {
            grid.dig(c, style.floor);
            let outside = !rooms[a].contains(c) && !rooms[b].contains(c);
            if outside && grid.open(c) && !cells.contains(&c) {
                cells.push(c);
            }
        }
    }
    Link {
        rooms: (a, b),
        cells,
    }
}

/// A plain floor for a style whose draws were all rejected, so an entrance
/// is never dead. Four smallest rooms stand on the corners of a ring. The
/// way out of the landing runs along its centre line and the way into the
/// treasure room along the near wall of the next room, at a right angle.
/// A straight line that stays in the first passage cannot also turn down
/// the second, so no floor of the landing sees the treasure. Tests cover
/// the tightest and widest accepted rooms and gaps. None only where the
/// guard's post or the way past it does not fit.
pub(super) fn ring(
    style: &Style,
    guard: Option<&Guard>,
    wall_entry: bool,
) -> Option<(Area, Layout)> {
    let (span_x, span_y) = style.span();
    let size = Cell::new(style.room_min.0, style.room_min.1);
    let rooms: Vec<Room> = [(0, 0), (1, 0), (0, 1), (1, 1)]
        .into_iter()
        .map(|(x, y): (i32, i32)| {
            let origin = Cell::new(
                2 + x * (style.grid.0 - 1) * span_x,
                2 + y * (style.grid.1 - 1) * span_y,
            );
            Room {
                origin,
                size,
                centre: Cell::new(origin.x + size.x / 2, origin.y + size.y / 2),
                hops: (x + y) as u32,
                grid: (x, y),
            }
        })
        .collect();
    let mut grid = Grid::solid(style);
    for room in &rooms {
        cells_of(room).for_each(|c| {
            grid.dig(c, style.floor);
        });
    }
    let (onward, west, north) = (Cell::new(1, 1), Cell::new(-1, 1), Cell::new(1, -1));
    let mut rooms = rooms;
    let (landing, far, specs) = if wall_entry {
        // Landing in SE room (3), treasure in NW room (0); north passage on east column widening
        // west and west passage on south row widening north leave the east rock cliff unbroken.
        for (i, h) in [(3, 0), (1, 1), (2, 1), (0, 2)] {
            rooms[i].hops = h;
        }
        let rx = rooms[3].origin.x + size.x - 1;
        let sy = rooms[3].origin.y + size.y - 1;
        (
            3,
            0,
            [
                (
                    (3, 1),
                    Cell::new(rx, rooms[3].origin.y),
                    Cell::new(rx, rooms[1].origin.y + size.y - 1),
                    west,
                ),
                (
                    (3, 2),
                    Cell::new(rooms[3].origin.x, sy),
                    Cell::new(rooms[2].origin.x + size.x - 1, sy),
                    north,
                ),
                (
                    (1, 0),
                    rooms[1].origin,
                    Cell::new(rooms[0].origin.x + size.x - 1, rooms[1].origin.y),
                    onward,
                ),
                (
                    (2, 0),
                    rooms[2].origin,
                    Cell::new(rooms[2].origin.x, rooms[0].origin.y + size.y - 1),
                    onward,
                ),
            ],
        )
    } else {
        (
            0,
            3,
            [
                (
                    (0, 1),
                    rooms[0].centre,
                    Cell::new(rooms[1].origin.x, rooms[0].centre.y),
                    onward,
                ),
                (
                    (0, 2),
                    rooms[0].centre,
                    Cell::new(rooms[0].centre.x, rooms[2].origin.y),
                    onward,
                ),
                (
                    (1, 3),
                    rooms[1].origin,
                    Cell::new(rooms[1].origin.x, rooms[3].origin.y),
                    onward,
                ),
                (
                    (2, 3),
                    rooms[2].origin,
                    Cell::new(rooms[3].origin.x, rooms[2].origin.y),
                    onward,
                ),
            ],
        )
    };
    let links = specs.map(|(pair, from, to, widen)| {
        dig_link(
            &mut grid,
            style,
            &rooms,
            pair,
            line(from, to).collect(),
            widen,
        )
    });
    finish(
        grid,
        Layout {
            rooms,
            links: links.into(),
            landing,
            far,
            vaults: Vec::new(),
            halls: Vec::new(),
            treasure: far,
            relic: Cell::new(0, 0),
            post: Cell::new(0, 0),
        },
        guard,
        wall_entry.then_some(style.floor),
    )
}

/// Seal stray floor, then place the relic and the guard's post.
fn finish(
    mut grid: Grid,
    layout: Layout,
    guard: Option<&Guard>,
    wall_floor: Option<Ground>,
) -> Option<(Area, Layout)> {
    // Jittered cavern edges can leave floor that only touches diagonally.
    let centre = layout.rooms[layout.landing].centre;
    let steps = grid.steps(centre);
    for (i, s) in steps.iter().enumerate() {
        if s.is_none() {
            grid.ground[i] = Ground::Rock;
        }
    }
    if let Some(floor) = wall_floor {
        for cand in south_alcoves(&grid, &layout.rooms[layout.landing], guard) {
            let mut trial = Grid {
                width: grid.width,
                height: grid.height,
                ground: grid.ground.clone(),
            };
            for c in &cand.seal {
                if let Some(i) = trial.index(*c) {
                    trial.ground[i] = Ground::Rock;
                }
            }
            let dug = cand
                .dig
                .iter()
                .copied()
                .chain([cand.alcove])
                .all(|c| trial.dig(c, floor));
            if !dug || !alcove_framed(&trial, cand.alcove) {
                continue;
            }
            let trial_steps = trial.steps(cand.alcove);
            if !cand.seal.is_empty() {
                let all_reach = layout.rooms.iter().all(|r| {
                    trial
                        .index(r.centre)
                        .is_some_and(|i| trial_steps[i].is_some())
                });
                if !all_reach {
                    continue;
                }
                for (i, s) in trial_steps.iter().enumerate() {
                    if s.is_none() {
                        trial.ground[i] = Ground::Rock;
                    }
                }
            }
            if let Some(done) = place_and_build(
                trial,
                layout.clone(),
                &trial_steps,
                cand.alcove,
                guard,
                true,
            ) {
                return Some(done);
            }
        }
        return None;
    }
    place_and_build(grid, layout, &steps, centre, guard, false)
}

/// Five rock sides around a south alcove (W, E, SW, S, SE) plus the unbroken east cliff
/// (NE, ENE, EE) so camera-side wall cutting keeps the flanking rock wall intact.
const ALCOVE_ROCK: [(i32, i32); 8] = [
    (-1, 0),
    (1, 0),
    (-1, 1),
    (0, 1),
    (1, 1),
    (1, -1),
    (2, -1),
    (2, 0),
];

struct AlcoveCandidate {
    alcove: Cell,
    dig: Vec<Cell>,
    seal: Vec<Cell>,
}

fn alcove_in_bounds(grid: &Grid, c: Cell) -> bool {
    c.x >= 1 && c.x <= grid.width - 3 && c.y >= 2 && c.y <= grid.height - 2
}

fn alcove_rock_solid(grid: &Grid, c: Cell) -> bool {
    ALCOVE_ROCK
        .into_iter()
        .all(|(dx, dy)| !grid.open(Cell::new(c.x + dx, c.y + dy)))
}

fn alcove_framed(grid: &Grid, alcove: Cell) -> bool {
    alcove_in_bounds(grid, alcove)
        && grid.open(Cell::new(alcove.x, alcove.y - 1))
        && alcove_rock_solid(grid, alcove)
}

/// Candidate south-wall alcoves for `room`, best first: natural d=1 (tier 2), d=2 throat (tier 1),
/// or d=1 leaving 1-5 room-edge cells uncarved (tier 0). Every candidate meets `ALCOVE_ROCK`.
fn south_alcoves(grid: &Grid, room: &Room, guard: Option<&Guard>) -> Vec<AlcoveCandidate> {
    let (need, want) = guard.map_or((2, 2), |g| (g.near + 1, g.far.max(g.near + 1)));
    let mut found = Vec::new();
    for x in room.origin.x..room.origin.x + room.size.x {
        let Some(south_y) = (room.origin.y..room.origin.y + room.size.y)
            .rev()
            .find(|&y| grid.open(Cell::new(x, y)))
        else {
            continue;
        };
        if !grid.open(Cell::new(x, south_y - 1)) {
            continue;
        }
        let run_base = (0..)
            .take_while(|&i| grid.open(Cell::new(x, south_y - i)))
            .count() as i32;
        let bias = -(x - room.centre.x).abs();
        let nw_open = grid.open(Cell::new(x - 1, south_y));

        // Tier 2 (natural d=1) and Tier 0 (d=1 sealing room-edge flank cells).
        let a1 = Cell::new(x, south_y + 1);
        if run_base >= need && alcove_in_bounds(grid, a1) && !grid.open(a1) {
            if alcove_rock_solid(grid, a1) {
                found.push((
                    (2i32, nw_open, run_base >= want, run_base, bias),
                    AlcoveCandidate {
                        alcove: a1,
                        dig: Vec::new(),
                        seal: Vec::new(),
                    },
                ));
            } else if [(-1, 1), (0, 1), (1, 1)]
                .into_iter()
                .all(|(dx, dy)| !grid.open(Cell::new(a1.x + dx, a1.y + dy)))
            {
                let mut seal = Vec::new();
                let ok = [(-1, 0), (1, -1), (2, -1), (1, 0), (2, 0)]
                    .into_iter()
                    .all(|(dx, dy)| {
                        let c = Cell::new(a1.x + dx, a1.y + dy);
                        if !grid.open(c) {
                            true
                        } else if room.contains(c) && c != room.centre {
                            seal.push(c);
                            true
                        } else {
                            false
                        }
                    });
                if ok && !seal.is_empty() {
                    found.push((
                        (0i32, nw_open, run_base >= want, run_base, bias),
                        AlcoveCandidate {
                            alcove: a1,
                            dig: Vec::new(),
                            seal,
                        },
                    ));
                }
            }
        }

        // Tier 1: d=2 throat stepped deeper into the south rock mass.
        let a2 = Cell::new(x, south_y + 2);
        let neck = Cell::new(x, south_y + 1);
        let run2 = run_base + 1;
        if run2 >= need
            && alcove_in_bounds(grid, a2)
            && !grid.open(neck)
            && !grid.open(a2)
            && alcove_rock_solid(grid, a2)
        {
            let nw = Cell::new(x - 1, south_y + 1);
            let open_nw = x > room.origin.x
                && nw_open
                && !grid.open(nw)
                && !grid.open(Cell::new(x - 2, south_y + 1))
                && !grid.open(Cell::new(x - 1, south_y + 2));
            let dig = if open_nw { vec![neck, nw] } else { vec![neck] };
            found.push((
                (1i32, open_nw, run2 >= want, run2, bias),
                AlcoveCandidate {
                    alcove: a2,
                    dig,
                    seal: Vec::new(),
                },
            ));
        }
    }
    found.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| a.1.alcove.cmp(&b.1.alcove)));
    found.into_iter().map(|(_, c)| c).collect()
}

fn place_and_build(
    grid: Grid,
    mut layout: Layout,
    steps: &[Option<u32>],
    start: Cell,
    guard: Option<&Guard>,
    walled: bool,
) -> Option<(Area, Layout)> {
    layout.relic = relic_spot(&grid, &layout, steps, start)?;
    let run = |(dx, dy): (i32, i32)| {
        (1..)
            .take_while(|&i| grid.open(Cell::new(start.x + dx * i, start.y + dy * i)))
            .count() as i32
    };
    let facing = STEPS.into_iter().max_by_key(|&way| run(way)).unwrap();
    // A one-tile rock alcove opens only into `start + facing`, so a guard needs one extra tile
    // of clearance from `start` to keep the room threshold unwatched when `far == near`.
    let min_ahead = guard.map_or(0, |g| g.near + i32::from(walled));
    let ahead = guard.map_or(run(facing), |g| run(facing).min(g.far.max(min_ahead)));
    layout.post = Cell::new(start.x + facing.0 * ahead, start.y + facing.1 * ahead);
    if let Some(guard) = guard {
        let watched = |c: Cell| {
            crate::explore::spatial::within(layout.post.center(), c.center(), guard.watch)
                && !hidden(&grid, layout.post, c)
        };
        if ahead < min_ahead || !grid.reaches(start, layout.relic, watched) {
            return None;
        }
    }
    let (width, height) = (grid.width, grid.height);
    let tiles = grid
        .ground
        .iter()
        .map(|&ground| Tile {
            ground,
            feature: None,
        })
        .collect();
    let heights = vec![0; ((width + 1) * (height + 1)) as usize];
    let mut area = Area::new(width, height, tiles, heights, Vec::new(), start).ok()?;
    area.facing = facing;
    Some((area, layout))
}

/// The floor of the treasure room nearest its centre that no landing floor
/// can see.
fn relic_spot(grid: &Grid, layout: &Layout, steps: &[Option<u32>], start: Cell) -> Option<Cell> {
    let mut lookouts: Vec<Cell> = cells_of(&layout.rooms[layout.landing])
        .filter(|&c| grid.open(c))
        .collect();
    if !lookouts.contains(&start) {
        lookouts.push(start);
    }
    let room = &layout.rooms[layout.treasure];
    let mut spots: Vec<Cell> = cells_of(room)
        .filter(|&c| steps[grid.index(c).unwrap()].is_some())
        .collect();
    spots.sort_by_key(|&c| (c.distance_squared(room.centre), c));
    spots
        .into_iter()
        .find(|&spot| lookouts.iter().all(|&eye| hidden(grid, eye, spot)))
}

fn cells_of(room: &Room) -> impl Iterator<Item = Cell> + '_ {
    (room.origin.y..room.origin.y + room.size.y).flat_map(move |y| {
        (room.origin.x..room.origin.x + room.size.x).map(move |x| Cell::new(x, y))
    })
}
