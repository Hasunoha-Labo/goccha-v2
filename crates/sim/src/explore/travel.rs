//! Route search and shortcuts use the character's knowledge. The actual
//! walk uses the same swept-disc geometry against the terrain.

use std::collections::VecDeque;

use super::area::{Cell, Pos};
use super::motion::BODY_RADIUS_UNITS;
pub(crate) use super::motion::{sweep_clear, sweep_touches};

/// How many route points ahead one straight leg may reach.
pub(crate) const SHORTCUT_POINTS: usize = 32;

/// The radius routes are planned for: the body's and a margin for where a
/// body moving exactly along a leg is shown. A shown position is the exact
/// one rounded down to whole units (under sqrt 2 away), and the exact path
/// starts from a shown position (under sqrt 2 off the planned leg), so
/// positions shown along a leg planned clear at this radius are clear at
/// the body's.
pub(crate) const PLAN_RADIUS_UNITS: i32 = BODY_RADIUS_UNITS + 4;

#[cfg(test)]
thread_local! {
    pub(crate) static VISITS: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

/// Replacements are known walkable cell centres, all of which fit the
/// planning disc. Minimize squared Euclidean distance to the *click*, then
/// row (north first), then column (west first). Widen before subtraction:
/// an outside click may have two i32::MIN components.
fn rank(click: Pos, centre: Pos) -> (i128, i32, i32) {
    let dx = i128::from(click.x) - i128::from(centre.x);
    let dy = i128::from(click.y) - i128::from(centre.y);
    (dx * dx + dy * dy, centre.y, centre.x)
}

/// A Manhattan-length route cannot backtrack. In BFS order (east, west,
/// south, north), prefer a horizontal step whenever open. When blocked
/// only a vertical step can keep the same length. If these choices reach
/// a dead end, let the flood resolve ties from the original start.
fn horizontal_first(
    mut at: Cell,
    goal: Cell,
    walkable: impl Fn(Cell) -> bool,
) -> Option<Vec<Cell>> {
    let steps = at.x.abs_diff(goal.x) + at.y.abs_diff(goal.y);
    let mut route = Vec::with_capacity(steps as usize + 1);
    route.push(at);
    while at != goal {
        if at.x != goal.x {
            let next = Cell::new(at.x + (goal.x - at.x).signum(), at.y);
            if walkable(next) {
                route.push(next);
                at = next;
                continue;
            }
        }
        if at.y == goal.y {
            return None;
        }
        at.y += (goal.y - at.y).signum();
        if !walkable(at) {
            return None;
        }
        route.push(at);
    }
    Some(route)
}

/// One four-connected BFS both selects the best reachable stop and
/// records its shortest path. Unknown cells can connect known stops.
/// Search only the remembered rectangle plus one unknown ring. Projecting
/// any path into this box preserves passability: each side that can be
/// crossed is entirely unknown. For endpoints inside, an excursion would
/// strictly lengthen the route, so every shortest path is retained.
///
/// For an exact goal beyond the ring, projection removes at least its
/// Manhattan distance to the box. This bound is tight: extend a shortest
/// path to the projected goal along the open exterior. Thus the original
/// BFS tie-break (east, west, south, north) is preserved by inserting the
/// extra horizontal steps at the first visit to that column (all remaining
/// projected steps must be vertical on the clear ring), and the vertical
/// steps last. A shortest path cannot backtrack outside the box.
fn search(
    bounds: (Cell, Cell),
    stops: impl Iterator<Item = Cell> + Clone,
    walkable: impl Fn(Cell) -> bool,
    known: impl Fn(Cell) -> bool,
    from: Cell,
    click: Pos,
    exact: bool,
) -> Option<Vec<Cell>> {
    let (low, high) = bounds;
    let width = high.x - low.x + 1;
    let height = high.y - low.y + 1;
    let goal = click.cell();
    let projected = Cell::new(goal.x.clamp(low.x, high.x), goal.y.clamp(low.y, high.y));
    // Beyond both axes the clamped corner is the unique closest centre.
    // Otherwise pre-rank only sparse memories. If the best stop is
    // isolated, the completed flood still selects a reachable alternative.
    let optimum = if exact {
        Some(goal)
    } else if projected.x != goal.x
        && projected.y != goal.y
        && known(projected)
        && walkable(projected)
    {
        Some(projected)
    } else if stops
        .size_hint()
        .1
        .is_some_and(|n| n < (width * height) as usize / 2)
    {
        stops.clone().min_by_key(|c| rank(click, c.center()))
    } else {
        None
    };
    // A path to the globally best stop proves reachability. Avoid
    // flooding a mostly unknown rectangle when its first path is clear.
    if let Some(stop) = optimum
        && let Some(route) = horizontal_first(from, stop, &walkable)
    {
        // The successful search visited exactly these cells. Failed
        // probes count toward work, but only the flood then decides the path.
        #[cfg(test)]
        VISITS.set(VISITS.get() + route.len());
        return Some(route);
    }
    let target = if exact { Some(projected) } else { optimum };
    let aim = Aim {
        target,
        click,
        exact,
    };
    let mut route = plan_route(bounds, stops, walkable, known, from, aim)?;
    if exact && projected != goal {
        if projected.x != goal.x {
            let first = route
                .iter()
                .position(|c| c.x == projected.x)
                .expect("route reaches ring");
            route.truncate(first + 1);
        }
        let mut at = *route.last().expect("route includes start");
        while at.x != goal.x {
            at.x += (goal.x - at.x).signum();
            growth!(route);
            route.push(at);
        }
        while at.y != goal.y {
            at.y += (goal.y - at.y).signum();
            growth!(route);
            route.push(at);
        }
    }
    Some(route)
}

struct Aim {
    target: Option<Cell>,
    click: Pos,
    exact: bool,
}

const UNVISITED: u8 = u8::MAX;

// Specialize the flood once per layout. A read after the flood must
// not allocate missing rows when testing an isolated stop's alternatives.
trait Steps {
    const LOCAL: bool;
    fn reached(&self, row: usize, col: usize, width: usize) -> bool;
    fn slot(&mut self, row: usize, col: usize, width: usize) -> &mut u8;
}

impl Steps for Vec<u8> {
    const LOCAL: bool = false;

    fn reached(&self, row: usize, col: usize, width: usize) -> bool {
        self[row * width + col] != UNVISITED
    }

    fn slot(&mut self, row: usize, col: usize, width: usize) -> &mut u8 {
        &mut self[row * width + col]
    }
}

struct Rows(Vec<Option<Vec<u8>>>);

impl Rows {
    fn into_flat(self, width: usize) -> Vec<u8> {
        let mut flat = vec![UNVISITED; self.0.len() * width];
        overhead!(self.0.len());
        for (dest, row) in flat.chunks_exact_mut(width).zip(self.0) {
            if let Some(row) = row {
                overhead!(width);
                dest.copy_from_slice(&row);
            }
        }
        flat
    }
}

impl Steps for Rows {
    const LOCAL: bool = true;

    fn reached(&self, row: usize, col: usize, _: usize) -> bool {
        overhead!(1);
        self.0[row].as_ref().is_some_and(|r| r[col] != UNVISITED)
    }

    fn slot(&mut self, row: usize, col: usize, width: usize) -> &mut u8 {
        overhead!(1);
        &mut self.0[row].get_or_insert_with(|| vec![UNVISITED; width])[col]
    }
}

const STEPS: [(i32, i32); 4] = [(1, 0), (-1, 0), (0, 1), (0, -1)];

// Distance only predicts the initial layout. If the local search grows,
// carry its queue and predecessors into the flat flood without revisiting
// cells or changing the order of equally short paths.
fn plan_route(
    bounds: (Cell, Cell),
    stops: impl Iterator<Item = Cell>,
    walkable: impl Fn(Cell) -> bool,
    known: impl Fn(Cell) -> bool,
    from: Cell,
    aim: Aim,
) -> Option<Vec<Cell>> {
    let (low, high) = bounds;
    let width = (high.x - low.x + 1) as usize;
    let height = (high.y - low.y + 1) as usize;
    let row = (from.y - low.y) as usize;
    let col = (from.x - low.x) as usize;
    // A short detour in a large remembered box should pay for only
    // the rows it reaches. A flood without a target must exhaust the
    // component. For distant targets the wave spans most rows anyway.
    let local = aim.target.is_some_and(|c| {
        let radius = from.x.abs_diff(c.x) + from.y.abs_diff(c.y);
        2 * radius + 1 < height as u32
    });
    let mut queue = VecDeque::from([from]);
    let mut flat = if local {
        let mut rows = Rows(vec![None; height]);
        *rows.slot(row, col, width) = 0;
        let best = flood(bounds, &walkable, &known, &aim, &mut rows, &mut queue);
        if best.is_some() || queue.is_empty() {
            return finish(bounds, stops, from, aim, rows, best);
        }
        rows.into_flat(width)
    } else {
        let mut flat = vec![UNVISITED; width * height];
        flat[row * width + col] = 0;
        flat
    };
    let best = flood(bounds, walkable, known, &aim, &mut flat, &mut queue);
    finish(bounds, stops, from, aim, flat, best)
}

// Keep the two hot loops separate from setup and route reconstruction.
#[inline(never)]
fn flood<S: Steps>(
    bounds: (Cell, Cell),
    walkable: impl Fn(Cell) -> bool,
    known: impl Fn(Cell) -> bool,
    &Aim { target, click, .. }: &Aim,
    previous: &mut S,
    queue: &mut VecDeque<Cell>,
) -> Option<Cell> {
    let (low, high) = bounds;
    let width = (high.x - low.x + 1) as usize;
    let row = |c: Cell| (c.y - low.y) as usize;
    let col = |c: Cell| (c.x - low.x) as usize;

    let mut best: Option<Cell> = None;
    // A radius-ten diamond fits in 221 visits. Leave room for short
    // detours without paying for the full remembered rectangle.
    const LOCAL_VISITS: usize = 256;
    let mut remaining = LOCAL_VISITS;
    while let Some(cell) = queue.pop_front() {
        #[cfg(test)]
        VISITS.set(VISITS.get() + 1);
        work!(1);
        if let Some(target) = target {
            if cell == target {
                best = Some(cell);
                break;
            }
        } else if known(cell)
            && best.is_none_or(|old| rank(click, cell.center()) < rank(click, old.center()))
        {
            best = Some(cell);
        }
        let inside = [
            cell.x < high.x,
            cell.x > low.x,
            cell.y < high.y,
            cell.y > low.y,
        ];
        for (step, (dx, dy)) in STEPS.into_iter().enumerate() {
            if !inside[step] {
                continue;
            }
            let next = Cell::new(cell.x + dx, cell.y + dy);
            let slot = previous.slot(row(next), col(next), width);
            if *slot == UNVISITED && walkable(next) {
                *slot = step as u8;
                growth!(queue);
                queue.push_back(next);
            }
        }
        if S::LOCAL {
            remaining -= 1;
            if remaining == 0 {
                break;
            }
        }
    }
    best
}

fn finish(
    bounds: (Cell, Cell),
    stops: impl Iterator<Item = Cell>,
    from: Cell,
    Aim {
        target,
        click,
        exact,
    }: Aim,
    mut previous: impl Steps,
    mut best: Option<Cell>,
) -> Option<Vec<Cell>> {
    let (low, high) = bounds;
    let width = (high.x - low.x + 1) as usize;
    let row = |c: Cell| (c.y - low.y) as usize;
    let col = |c: Cell| (c.x - low.x) as usize;

    // For a sparse memory, avoid probing knownness throughout the
    // unknown interior. Only an isolated optimum needs a second scan
    // of the remembered stops, using the completed flood for reachability.
    if target.is_some() && best.is_none() && !exact {
        best = stops
            .filter(|&c| previous.reached(row(c), col(c), width))
            .min_by_key(|c| rank(click, c.center()));
    }
    let mut cell = best?;
    let mut route = vec![cell];
    while cell != from {
        let step = *previous.slot(row(cell), col(cell), width);
        let (dx, dy) = STEPS[step as usize];
        cell = Cell::new(cell.x - dx, cell.y - dy);
        growth!(route);
        route.push(cell);
    }
    route.reverse();
    Some(route)
}

/// The current plan for reaching a destination.
#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(crate) struct Route {
    /// The requested point or its current reachable replacement.
    pub(crate) goal: Pos,
    /// Tiles from the start of the plan to the goal's tile; empty when the
    /// goal was in a straight line.
    pub(crate) cells: Vec<Cell>,
    /// Centres of `cells` followed by the goal.
    pub(crate) points: Vec<Pos>,
    /// Index into `points` of the point the body is heading for.
    pub(crate) next: usize,
}

impl Route {
    /// Check the saved cursor and geometry without replanning or consulting
    /// unseen obstacles. Only the original click may be outside the area.
    pub(super) fn valid_for(&self, area: &super::Area) -> bool {
        self.next < self.points.len()
            && area.contains(self.goal.cell())
            && self.points.last() == Some(&self.goal)
            && self.points.len() == self.cells.len() + 1
            && self
                .cells
                .last()
                .is_none_or(|&cell| cell == self.goal.cell())
            && self
                .cells
                .iter()
                .zip(&self.points)
                .all(|(&cell, &point)| area.contains(cell) && cell.center() == point)
            && self
                .cells
                .windows(2)
                .all(|pair| pair[0].x.abs_diff(pair[1].x) + pair[0].y.abs_diff(pair[1].y) == 1)
    }

    /// Keep unseen clicks exact until their tile is seen, even at the
    /// area edge. A known point must also fit the disc with its margin.
    /// An isolated player can still reach their own centre. No stop is
    /// possible if the ground under the player itself ceases to be usable.
    pub(crate) fn plan(
        bounds: (Cell, Cell),
        stops: impl Iterator<Item = Cell> + Clone,
        walkable: impl Fn(Cell) -> bool + Copy,
        known: impl Fn(Cell) -> bool,
        here: Pos,
        click: Pos,
    ) -> Option<Route> {
        if !walkable(here.cell()) {
            return None;
        }
        let r = PLAN_RADIUS_UNITS;
        let exact = walkable(click.cell())
            && (!known(click.cell()) || sweep_clear(walkable, r, click, click));
        let straight = |goal| Route {
            goal,
            cells: Vec::new(),
            points: vec![goal],
            next: 0,
        };
        if exact && sweep_clear(walkable, r, here, click) {
            return Some(straight(click));
        }
        let cells = search(bounds, stops, walkable, known, here.cell(), click, exact)?;
        let goal = if exact {
            click
        } else {
            let centre = cells.last()?.center();
            if sweep_clear(walkable, r, here, centre) {
                return Some(straight(centre));
            }
            centre
        };
        work!(cells.len());
        let mut points = Vec::with_capacity(cells.len() + 1);
        points.extend(cells.iter().map(|c| c.center()));
        points.push(goal);
        let next = farthest_leg(walkable, here, &points, 0);
        Some(Route {
            goal,
            cells,
            points,
            next,
        })
    }

    /// Moves on to the farthest point after the one just reached that a
    /// straight leg from `here` can take.
    pub(crate) fn advance(&mut self, walkable: impl Fn(Cell) -> bool + Copy, here: Pos) {
        self.next = farthest_leg(walkable, here, &self.points, self.next + 1);
    }

    /// The point it will move on to from the one it is heading for, short of the goal.
    pub(crate) fn after(&self, walkable: impl Fn(Cell) -> bool + Copy) -> Pos {
        self.points[farthest_leg(walkable, self.heading(), &self.points, self.next + 1)]
    }

    pub(crate) fn heading(&self) -> Pos {
        self.points[self.next]
    }

    pub(crate) fn at_goal(&self) -> bool {
        self.next + 1 == self.points.len()
    }

    /// A new obstacle can invalidate the path or the clearance at its end.
    /// Only the in-bounds goal, never an outside click, enters geometry.
    pub(crate) fn spoiled_by(&self, here: Pos, cell: Cell) -> bool {
        let remaining = &self.cells[self.next.min(self.cells.len())..];
        work!(
            remaining
                .iter()
                .position(|&c| c == cell)
                .map_or(remaining.len(), |i| i + 1)
        );
        remaining.contains(&cell)
            || sweep_touches(PLAN_RADIUS_UNITS, here, self.heading(), cell)
            || sweep_touches(PLAN_RADIUS_UNITS, self.goal, self.goal, cell)
    }

    /// A newly discovered open cell may beat the current replacement.
    /// On first seeing the clicked cell itself, check its clearance too.
    pub(crate) fn reconsider(
        &self,
        click: Pos,
        cell: Cell,
        walkable: impl Fn(Cell) -> bool,
    ) -> bool {
        if self.goal == click {
            cell == click.cell() && !sweep_clear(walkable, PLAN_RADIUS_UNITS, click, click)
        } else {
            rank(click, cell.center()) < rank(click, self.goal)
        }
    }
}

/// The farthest of the next `SHORTCUT_POINTS` points from `first` that a
/// straight leg from `here` reaches, or else `first`. A leg to `first` is
/// always clear: right after planning it is the centre of `here`'s own
/// tile, and after reaching a point it is the next tile's centre or, from
/// the goal tile's centre, the goal.
fn farthest_leg(
    walkable: impl Fn(Cell) -> bool + Copy,
    here: Pos,
    points: &[Pos],
    first: usize,
) -> usize {
    let last = (first + SHORTCUT_POINTS).min(points.len()) - 1;
    (first..=last)
        .rev()
        .find(|&i| sweep_clear(walkable, PLAN_RADIUS_UNITS, here, points[i]))
        .unwrap_or(first)
}
