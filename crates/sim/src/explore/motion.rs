//! Fixed-point walking and swept-disc geometry. Callers supply passability
//! from the terrain for movement, or from knowledge for route planning.

use super::area::{Cell, MILLIMETRES_PER_TILE, Pos, UNITS_PER_TILE};
use super::time::TICKS_PER_SECOND;

mod contact;
pub(super) use contact::squeezes;
pub(super) mod turn;

/// Length of a full-speed `MoveIntent`.
pub const MOVE_FULL: i32 = 1000;

/// Radius of the walker's round body (320 mm).
pub const BODY_RADIUS_UNITS: i32 = 328;

/// Per-tick distance is intent * walk_numerator / WALK_DENOMINATOR units.
pub(super) const WALK_DENOMINATOR: i64 =
    MOVE_FULL as i64 * MILLIMETRES_PER_TILE as i64 * TICKS_PER_SECOND as i64;

/// Held movement: a direction at any angle whose length, at most
/// `MOVE_FULL`, sets the speed. +x is east, +y south.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(try_from = "(i32, i32)")]
pub struct MoveIntent {
    x: i32,
    y: i32,
}

impl TryFrom<(i32, i32)> for MoveIntent {
    type Error = &'static str;

    fn try_from((x, y): (i32, i32)) -> Result<Self, Self::Error> {
        let intent = Self::new(x.into(), y.into());
        ((intent.x, intent.y) == (x, y))
            .then_some(intent)
            .ok_or("invalid movement")
    }
}

impl MoveIntent {
    pub const STOP: MoveIntent = MoveIntent { x: 0, y: 0 };

    /// Longer vectors are shortened to `MOVE_FULL`, keeping their direction:
    /// each part is divided by the length rounded up and then cut toward
    /// zero, so the result is never longer. Total over all `i64` inputs.
    pub fn new(x: i64, y: i64) -> Self {
        let full = MOVE_FULL as u128;
        let (ax, ay) = (u128::from(x.unsigned_abs()), u128::from(y.unsigned_abs()));
        let squared = ax * ax + ay * ay;
        if squared <= full * full {
            return Self {
                x: x as i32,
                y: y as i32,
            };
        }
        let root = squared.isqrt();
        let length = root + u128::from(root * root < squared);
        let part = |a: u128, sign: i64| (a * full / length) as i32 * sign.signum() as i32;
        Self {
            x: part(ax, x),
            y: part(ay, y),
        }
    }

    pub fn x(self) -> i32 {
        self.x
    }

    pub fn y(self) -> i32 {
        self.y
    }
}

/// Exact ground-plane displacement per simulated tick, in subunits.
/// +x points east and +y south. One position unit contains
/// [`Self::SUBUNITS_PER_UNIT`] subunits.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct Velocity {
    pub x: i64,
    pub y: i64,
}

impl Velocity {
    pub const SUBUNITS_PER_UNIT: i64 = WALK_DENOMINATOR;
}

/// A position in 1/WALK_DENOMINATOR units.
pub(super) type Exact = (i64, i64);

/// A whole-unit position in exact units.
pub(super) fn whole(p: Pos) -> Exact {
    (
        i64::from(p.x) * WALK_DENOMINATOR,
        i64::from(p.y) * WALK_DENOMINATOR,
    )
}

/// Where an exact position is shown: rounded down to whole units.
pub(super) fn shown(at: Exact) -> Pos {
    Pos {
        x: at.0.div_euclid(WALK_DENOMINATOR) as i32,
        y: at.1.div_euclid(WALK_DENOMINATOR) as i32,
    }
}

/// What the body set out to do in a tick, and what it did of it. The two differ where something
/// was in its way.
#[derive(Clone, Copy, Debug, Default)]
pub(super) struct Gone {
    tried: Exact,
    done: Exact,
}

impl Gone {
    /// One that stands against something has gone nowhere: how it came there neither turns its
    /// next step aside nor makes it leap once that gives way.
    pub(super) fn new(tried: Exact, done: Exact) -> Self {
        let length = |v: Exact| length_up(v.0, v.1);
        if length(done) * 256 < length(tried) {
            return Self::default();
        }
        Self { tried, done }
    }

    /// What it carries on with once told to stop.
    pub(super) fn momentum(self) -> Exact {
        self.done
    }

    /// How far it tried to go along `way` where something held it back. The way to a goal turns a
    /// little with every step round a body.
    fn held(self, way: Exact) -> Option<u128> {
        let (dot, cross) = turn(self.tried, way);
        (self.tried != self.done && dot > 0 && cross.abs() * 20 <= dot)
            .then(|| length_up(self.tried.0, self.tried.1))
    }

    /// How long the next step along `way` may be, its speed growing by `rate`. Held back on that
    /// way before, a body goes on as it did there: what it loses against a wall costs no time.
    fn quickened(self, way: Exact, rate: u128) -> u128 {
        let done = length_up(self.done.0, self.done.1);
        match self.held(way) {
            None => done + rate,
            Some(tried) => tried + rate * tried / done,
        }
    }

    /// The next step of a body that is to go `wanted` in every tick.
    pub(super) fn steered(self, wanted: Exact, rate: u128) -> Exact {
        if self.held(wanted).is_some() {
            return towards((0, 0), wanted, self.quickened(wanted, rate)).0;
        }
        let gap = (wanted.0 - self.done.0, wanted.1 - self.done.1);
        let lost = (self.tried.0 - self.done.0, self.tried.1 - self.done.1);
        let (into, _) = turn(lost, gap);
        if into <= 0 {
            return towards(self.done, gap, rate).0;
        }
        // Pushing on against what held it back takes nothing from how fast it changes its way
        // along that.
        let part = |g: i64| (i128::from(g) * into / turn(lost, lost).0) as i64;
        let into = (part(lost.0), part(lost.1));
        let by = towards(self.done, (gap.0 - into.0, gap.1 - into.1), rate).0;
        let by = towards(by, into, rate).0;
        let most = length_up(wanted.0, wanted.1).max(length_up(self.done.0, self.done.1));
        towards((0, 0), by, most).0
    }

    /// The next step along a route with `left` to go: it slows by `rate` in time to come to rest
    /// at the end, and harder only where that is too near for it.
    pub(super) fn braked(self, way: Exact, left: u128, rate: u128) -> u128 {
        let quickest = self.quickened(way, rate);
        let now = quickest.saturating_sub(rate);
        let brake = rate.max(now * now / (2 * left + now).max(1));
        // The step v with v + (v - brake) + (v - 2 * brake) + ... = left, `more` of them after it.
        let more = ((8 * left / brake + 1).isqrt() - 1) / 2;
        quickest.min((left + brake * more * (more + 1) / 2).div_ceil(more + 1))
    }
}

/// How far `b` points along `a` and how far aside, both times their lengths.
pub(super) fn turn(a: Exact, b: Exact) -> (i128, i128) {
    let [ax, ay, bx, by] = [a.0, a.1, b.0, b.1].map(i128::from);
    (ax * bx + ay * by, ax * by - ay * bx)
}

/// The length of `(x, y)` rounded up.
pub(super) fn length_up(x: i64, y: i64) -> u128 {
    let squared = u128::from(x.unsigned_abs()).pow(2) + u128::from(y.unsigned_abs()).pow(2);
    let root = squared.isqrt();
    root + u128::from(root * root < squared)
}

/// Advance along a nonzero straight leg by at most `distance` subunits.
/// Charge the rounded-up length when the whole leg fits.
pub(super) fn towards(from: Exact, gap: Exact, distance: u128) -> (Exact, u128) {
    let length = length_up(gap.0, gap.1);
    if length <= distance {
        ((from.0 + gap.0, from.1 + gap.1), length)
    } else {
        // Each part cut toward zero: never longer than `distance`.
        let part = |g: i64| (i128::from(g) * distance as i128 / length as i128) as i64;
        ((from.0 + part(gap.0), from.1 + part(gap.1)), distance)
    }
}

/// Whether a disc of radius `r`, centred anywhere on the segment from `a`
/// to `b`, overlaps only tiles `walkable` accepts. Touching an edge is
/// allowed.
pub(crate) fn sweep_clear(walkable: impl Fn(Cell) -> bool, r: i32, a: Pos, b: Pos) -> bool {
    let low = Pos {
        x: a.x.min(b.x) - r,
        y: a.y.min(b.y) - r,
    }
    .cell();
    let high = Pos {
        x: a.x.max(b.x) + r,
        y: a.y.max(b.y) + r,
    }
    .cell();
    (low.y..=high.y).all(|y| {
        // For a long diagonal only inspect the part of the segment whose
        // centre can come within r of this row. Round down in position
        // units before converting to columns (the radius is integral).
        // The exact overlap test below still decides every borderline case.
        let columns = if high.y - low.y > 1 && high.x - low.x > 1 {
            let (top, bottom) = if a.y < b.y { (a, b) } else { (b, a) };
            let x_at = |v: i32| {
                let dy = v.clamp(top.y, bottom.y) - top.y;
                let offset = (i64::from(dy) * i64::from(bottom.x - top.x))
                    .div_euclid(i64::from(bottom.y - top.y));
                top.x + offset as i32
            };
            let x0 = x_at(y * UNITS_PER_TILE - r);
            let x1 = x_at((y + 1) * UNITS_PER_TILE + r);
            (x0.min(x1) - r).div_euclid(UNITS_PER_TILE)
                ..=(x0.max(x1) + r).div_euclid(UNITS_PER_TILE)
        } else {
            low.x..=high.x
        };
        columns.into_iter().all(|x| {
            let cell = Cell::new(x, y);
            walkable(cell) || !sweep_touches(r, a, b, cell)
        })
    })
}

/// Whether a disc of radius `r` swept from `a` to `b` overlaps the inside
/// of `cell`.
pub(crate) fn sweep_touches(r: i32, a: Pos, b: Pos, cell: Cell) -> bool {
    let r2 = i128::from(r).pow(2);
    let (x0, y0) = (cell.x * UNITS_PER_TILE, cell.y * UNITS_PER_TILE);
    let (x1, y1) = (x0 + UNITS_PER_TILE, y0 + UNITS_PER_TILE);
    if crosses(a, b, (x0, y0), (x1, y1)) {
        return true;
    }
    // Apart from a crossing, the nearest points are an endpoint of the
    // segment or a corner of the tile.
    let to_tile = |p: Pos| {
        let dx = i128::from((x0 - p.x).max(0).max(p.x - x1));
        let dy = i128::from((y0 - p.y).max(0).max(p.y - y1));
        dx * dx + dy * dy
    };
    to_tile(a) < r2
        || to_tile(b) < r2
        || [(x0, y0), (x1, y0), (x0, y1), (x1, y1)]
            .into_iter()
            .any(|q| segment_distance_below(a, b, q, r2))
}

/// Whether the segment meets the closed rectangle (Liang-Barsky clipping
/// with exact fractions).
fn crosses(a: Pos, b: Pos, low: (i32, i32), high: (i32, i32)) -> bool {
    let (dx, dy) = (i128::from(b.x - a.x), i128::from(b.y - a.y));
    let (ax, ay) = (i128::from(a.x), i128::from(a.y));
    // The segment is a + t (b - a) for t in [enter, leave], kept as
    // fractions with positive denominators.
    let (mut enter, mut leave) = ((0i128, 1i128), (1i128, 1i128));
    for (p, q) in [
        (-dx, ax - i128::from(low.0)),
        (dx, i128::from(high.0) - ax),
        (-dy, ay - i128::from(low.1)),
        (dy, i128::from(high.1) - ay),
    ] {
        // Inside this side means p t <= q.
        if p == 0 {
            if q < 0 {
                return false;
            }
        } else if p < 0 {
            let t = (-q, -p);
            if t.0 * enter.1 > enter.0 * t.1 {
                enter = t;
            }
        } else if q * leave.1 < leave.0 * p {
            leave = (q, p);
        }
    }
    enter.0 * leave.1 <= leave.0 * enter.1
}

fn segment_distance_below(a: Pos, b: Pos, q: (i32, i32), r2: i128) -> bool {
    let (dx, dy) = (i128::from(b.x - a.x), i128::from(b.y - a.y));
    let (qx, qy) = (i128::from(q.0 - a.x), i128::from(q.1 - a.y));
    let length2 = dx * dx + dy * dy;
    let along = qx * dx + qy * dy;
    if along <= 0 {
        qx * qx + qy * qy < r2
    } else if along >= length2 {
        let (ex, ey) = (qx - dx, qy - dy);
        ex * ex + ey * ey < r2
    } else {
        let cross = qx * dy - qy * dx;
        cross * cross < r2 * length2
    }
}

/// A round body on a caller-supplied map. Positions and displacements
/// include subunits, while collision uses the displayed whole units.
pub(super) struct Collision<F> {
    /// A positive radius in whole units, smaller than one tile so
    /// the neighbouring cells cover all contacts.
    pub(super) radius: i32,
    pub(super) walkable: F,
}

impl<F: Fn(Cell) -> bool> Collision<F> {
    pub(super) fn clear(&self, from: Exact, to: Exact) -> bool {
        sweep_clear(&self.walkable, self.radius, shown(from), shown(to))
    }

    /// Resolve one held step without modifying the starting position.
    pub(super) fn walk(&self, from: Exact, by: Exact) -> Exact {
        let to = (from.0 + by.0, from.1 + by.1);
        if self.clear(from, to) {
            return to;
        }
        // Round a corner the body slides. Its axes taken one by one would undo
        // what the slide gains.
        if let Some(slid) = self.slide(from, by) {
            return slid;
        }
        // Try x first, then y. The combined step must itself be clear
        // as a straight sweep, otherwise only the x step is taken.
        let along_x = self.farthest(from, (by.0, 0));
        let along_y = self.farthest(along_x, (0, by.1));
        if self.clear(from, along_y) {
            along_y
        } else {
            along_x
        }
    }

    /// Move as far as possible along one axis. On contact, snap only
    /// that axis to the last clear whole unit.
    fn farthest(&self, from: Exact, by: Exact) -> Exact {
        let to = (from.0 + by.0, from.1 + by.1);
        if by == (0, 0) || self.clear(from, to) {
            return to;
        }
        let (start, end) = (shown(from), shown(to));
        let at = |t: i32| Pos {
            x: start.x + (end.x - start.x).signum() * t,
            y: start.y + (end.y - start.y).signum() * t,
        };
        let (mut lo, mut hi) = (0, (end.x - start.x).abs().max((end.y - start.y).abs()));
        while hi - lo > 1 {
            let mid = (lo + hi) / 2;
            if self.clear(from, whole(at(mid))) {
                lo = mid;
            } else {
                hi = mid;
            }
        }
        let stop = at(lo);
        // The other axis keeps its fraction.
        let (whole_x, whole_y) = whole(stop);
        if by.0 != 0 {
            (whole_x, from.1)
        } else {
            (from.0, whole_y)
        }
    }

    /// Where the body gets sliding along the tangent of the one corner it
    /// touches, by the part of `by` along that tangent; None if it touches
    /// a face, nothing or more than one blocked tile, or `by` does not lean
    /// on it.
    fn slide(&self, from: Exact, by: Exact) -> Option<Exact> {
        let at = shown(from);
        let reach = i64::from(self.radius) + 2;
        let mut contact = None;
        for dy in -1..=1 {
            for dx in -1..=1 {
                let cell = Cell::new(at.cell().x + dx, at.cell().y + dy);
                if (self.walkable)(cell) {
                    continue;
                }
                let (x0, y0) = (cell.x * UNITS_PER_TILE, cell.y * UNITS_PER_TILE);
                let away = (
                    i64::from(at.x - at.x.clamp(x0, x0 + UNITS_PER_TILE)),
                    i64::from(at.y - at.y.clamp(y0, y0 + UNITS_PER_TILE)),
                );
                if away.0 * away.0 + away.1 * away.1 <= reach * reach {
                    if contact.is_some() {
                        return None;
                    }
                    contact = Some(away);
                }
            }
        }
        let (nx, ny) = contact.map(|(x, y)| (i128::from(x), i128::from(y)))?;
        let (bx, by) = (i128::from(by.0), i128::from(by.1));
        let lean = bx * nx + by * ny;
        let n2 = nx * nx + ny * ny;
        if lean >= 0 || nx == 0 || ny == 0 {
            return None;
        }
        let tangent = ((bx - nx * lean / n2) as i64, (by - ny * lean / n2) as i64);
        // The straight tangent clears the corner, but whole units round down,
        // on its south and east sides back into it. Stepping out by up to
        // two units makes up for that, within the length of `by`.
        let out =
            |n: i128, units: i128| (n * units * i128::from(WALK_DENOMINATOR) / n2.isqrt()) as i64;
        let full = bx * bx + by * by;
        (1..=64)
            .rev()
            .flat_map(|k| (0..=2).map(move |units| (k, units)))
            .map(|(k, units)| {
                (
                    tangent.0 / 64 * k + out(nx, units),
                    tangent.1 / 64 * k + out(ny, units),
                )
            })
            .filter(|&(x, y)| i128::from(x).pow(2) + i128::from(y).pow(2) <= full)
            .map(|(x, y)| (from.0 + x, from.1 + y))
            .find(|&to| self.clear(from, to))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wall_stops_only_the_blocked_axis_and_only_for_a_large_enough_body() {
        let u = WALK_DENOMINATOR;
        let wall = |cell: Cell| cell.x < 2;
        let from = (1750 * u + 5, 1510 * u + 7);
        let by = (60 * u, -17 * u - 3);
        let small = Collision {
            radius: 128,
            walkable: wall,
        };
        let large = Collision {
            radius: 256,
            walkable: wall,
        };
        assert_eq!(small.walk(from, by), (1810 * u + 5, 1493 * u + 4));
        // The wall starts at 2048. The larger body stops at 2048 - 256.
        assert_eq!(large.walk(from, by), (1792 * u, 1493 * u + 4));
    }

    #[test]
    fn a_lone_corner_preserves_the_tangential_part_of_a_step() {
        let corner = Collision {
            radius: 250,
            walkable: |c| c != Cell::new(2, 2),
        };
        // At the north-west corner the normal is (-150, -200).
        // Neither axis alone can advance. The step is a push (18, 24)
        // into the corner plus a slide (12, -9) perpendicular to it.
        let u = WALK_DENOMINATOR;
        let from = (1898 * u, 1848 * u);
        assert_eq!(corner.walk(from, (18 * u, 24 * u)), from);
        assert_eq!(corner.walk(from, (30 * u, 15 * u)), (1910 * u, 1839 * u));
    }

    /// Whatever stands in the way, a held direction only ends where nothing
    /// leads on: against a face, between two solids, or aimed at the middle
    /// of a corner to within the one unit positions are rounded to.
    #[test]
    fn a_held_step_stops_only_where_no_way_leads_on() {
        let lone = [(0, 0)];
        let wall = [(-1, 0), (0, 0), (1, 0)];
        let nook = [(0, 0), (1, 0), (0, 1)];
        let diagonal = [(0, 0), (1, 1)];
        let gate = [(-1, 0), (1, 0)];
        let solids: [&[(i32, i32)]; 5] = [&lone, &wall, &nook, &diagonal, &gate];
        let (mut faces, mut wedged, mut rounded) = (0, 0, 0);
        // At walking speed at once, and speeding up to it over 0.4 s: a body
        // that sets out takes far shorter steps.
        let rates = [2000 * 128, 1000 * 5];
        for (solid, rate) in solids.into_iter().flat_map(|s| rates.map(|r| (s, r))) {
            let ground = Collision {
                radius: BODY_RADIUS_UNITS,
                walkable: |c: Cell| !solid.contains(&(c.x, c.y)),
            };
            for angle in (0..360).step_by(5) {
                let (sin, cos) = f64::from(angle).to_radians().sin_cos();
                let intent =
                    MoveIntent::new((cos * 1000.0).round() as i64, (sin * 1000.0).round() as i64);
                // 38.4 units a tick at full speed.
                let pace = WALK_DENOMINATOR * 384 / 10_000;
                let by = (i64::from(intent.x()) * pace, i64::from(intent.y()) * pace);
                let length = |v: Exact| i128::from(v.0).pow(2) + i128::from(v.1).pow(2);
                // Lines of approach on both sides of the middle of (0, 0).
                for aside in (-1000..=1000).step_by(41) {
                    let along = |far: f64, side: f64| (512.0 + far + side).round() as i32;
                    let aside = f64::from(aside);
                    let start = Pos {
                        x: along(-1500.0 * cos, -aside * sin),
                        y: along(-1500.0 * sin, aside * cos),
                    };
                    let mut at = whole(start);
                    if !ground.clear(at, at) {
                        continue;
                    }
                    let case = format!("{solid:?} from {start:?} holding {intent:?} by {rate}");
                    let (mut touched, mut settled) = (false, true);
                    let mut then = start;
                    let mut gone = Gone::default();
                    for tick in 0..300 {
                        if tick == 240 {
                            then = shown(at);
                        }
                        let wanted = by;
                        let by = gone.steered(wanted, (pace * rate / 128) as u128);
                        assert!(length(by) <= length(wanted).max(1), "{case}: too fast");
                        let to = ground.walk(at, by);
                        assert_eq!(to, ground.walk(at, by), "{case}");
                        gone = Gone::new(by, (to.0 - at.0, to.1 - at.1));
                        assert!(ground.clear(at, to), "{case}: through a solid");
                        if let Some(slid) = ground.slide(at, by) {
                            let step = (slid.0 - at.0, slid.1 - at.1);
                            assert!(length(step) <= length(by), "{case}: too fast");
                        }
                        touched |= to != (at.0 + by.0, at.1 + by.1);
                        at = to;
                        settled &= tick < 240 || shown(at) == then;
                    }
                    let here = shown(at);
                    // Going to and fro on the spot is standing too.
                    let gone = (here.x - then.x).pow(2) + (here.y - then.y).pow(2);
                    if gone >= 20 * 20 {
                        rounded += usize::from(touched);
                        continue;
                    }
                    assert!(settled, "{case}: never comes to rest");
                    let push = (-i64::from(intent.x()), -i64::from(intent.y()));
                    let turn = |a: (i64, i64), b: (i64, i64)| a.0 * b.1 - a.1 * b.0;
                    let contacts: Vec<(i64, i64)> = solid
                        .iter()
                        .map(|&(x, y)| {
                            let (x, y) = (x * UNITS_PER_TILE, y * UNITS_PER_TILE);
                            (
                                i64::from(here.x - here.x.clamp(x, x + UNITS_PER_TILE)),
                                i64::from(here.y - here.y.clamp(y, y + UNITS_PER_TILE)),
                            )
                        })
                        .filter(|&(x, y)| x * x + y * y <= i64::from(BODY_RADIUS_UNITS + 2).pow(2))
                        .collect();
                    let held = |&a: &(i64, i64)| {
                        a.0 * push.0 + a.1 * push.1 > 0
                            && turn(a, push).abs() <= i64::from(MOVE_FULL)
                    };
                    let between = |&a: &(i64, i64)| {
                        let other = |&b: &(i64, i64)| {
                            turn(a, b) > 0 && turn(a, push) >= 0 && turn(push, b) >= 0
                        };
                        contacts.iter().any(other)
                    };
                    if contacts.iter().any(held) {
                        faces += 1;
                    } else {
                        assert!(
                            contacts.iter().any(between),
                            "{case}: stopped at {here:?} with a way round"
                        );
                        wedged += 1;
                    }
                }
            }
        }
        println!("stopped against {faces}, between {wedged}, went round {rounded}");
        assert!(faces > 50 && wedged > 50 && rounded > 5000);
    }
}
