//! Living bodies in the way of a step that the ground already allows.

use super::{Collision, Exact, WALK_DENOMINATOR, segment_distance_below, shown};
use crate::explore::area::{Cell, Pos};

/// From a body's centre to a walker's.
fn away(body: Pos, p: Pos) -> (i128, i128) {
    (
        i128::from(p.x) - i128::from(body.x),
        i128::from(p.y) - i128::from(body.y),
    )
}

/// Whether the straight step comes nearer to `body` than `apart`. Two bodies
/// that already overlap may part in any direction that does not close in.
fn bars(apart: i32, body: Pos, from: Pos, to: Pos) -> bool {
    let (ax, ay) = away(body, from);
    let (bx, by) = away(body, to);
    let nearing = (bx - ax) * ax + (by - ay) * ay < 0;
    nearing && segment_distance_below(from, to, (body.x, body.y), i128::from(apart).pow(2))
}

/// A step is cut to a multiple of this part of itself.
const PARTS: i64 = 64;

impl<F: Fn(Cell) -> bool> Collision<F> {
    /// What `bodies`, round and each of its own radius, leave of the step to
    /// `to`, which is clear of the ground.
    /// The walker comes up to the body. Leaning on it more than along it, the
    /// walker then stands there; otherwise the rest of the step goes round.
    pub(in crate::explore) fn past(&self, bodies: &[(Pos, i32)], from: Exact, to: Exact) -> Exact {
        let bars =
            |&(body, radius): &(Pos, i32), a: Pos, b: Pos| bars(self.radius + radius, body, a, b);
        let barred = |a: Exact, b: Exact| bodies.iter().any(|o| bars(o, shown(a), shown(b)));
        if !barred(from, to) {
            return to;
        }
        let farthest = |a: Exact, by: Exact| {
            (1..=PARTS)
                .rev()
                .map(|k| (k, (a.0 + by.0 / PARTS * k, a.1 + by.1 / PARTS * k)))
                .find(|&(_, b)| self.clear(a, b) && !barred(a, b))
                .unwrap_or((0, a))
        };
        let by = (to.0 - from.0, to.1 - from.1);
        let (used, stop) = farthest(from, by);
        let here = shown(stop);
        let on = shown((stop.0 + by.0, stop.1 + by.1));
        let Some((nx, ny)) = bodies
            .iter()
            .filter(|o| bars(o, here, on))
            .map(|&(body, _)| away(body, here))
            .min_by_key(|(x, y)| x * x + y * y)
        else {
            return stop;
        };
        let left = |part: i64| i128::from(part / PARTS * (PARTS - used));
        let (rx, ry) = (left(by.0), left(by.1));
        let into = -(rx * nx + ry * ny);
        let along = rx * ny - ry * nx;
        if along.abs() < into {
            return stop;
        }
        // The tangent of the contact, opened by 1 in 24 so that whole units
        // never round back into the body, and shortened to stay in the step.
        // A short step opens too little for that: it goes up to two units
        // further out, as round a corner, and still stays in the step.
        let n2 = nx * nx + ny * ny;
        let (tx, ty) = (along * ny / n2, -along * nx / n2);
        let open = along.abs() / n2 / 24;
        let out = i128::from(WALK_DENOMINATOR) * 1024 / (n2 * 1024 * 1024).isqrt().max(1);
        let part = |t: i128, n: i128, k: i128, units: i128| {
            ((t * 63 / 64 + n * open) * k / i128::from(PARTS) + n * units * out) as i64
        };
        let full = rx * rx + ry * ry;
        (1..=i128::from(PARTS))
            .rev()
            .flat_map(|k| (0..=2).map(move |units| (k, units)))
            .map(|(k, units)| (part(tx, nx, k, units), part(ty, ny, k, units)))
            .filter(|&(x, y)| i128::from(x).pow(2) + i128::from(y).pow(2) <= full)
            .map(|(x, y)| (stop.0 + x, stop.1 + y))
            .find(|&b| self.clear(stop, b) && !barred(stop, b))
            .unwrap_or(stop)
    }
}

/// How far off a body begins to go round another, and how much room it leaves beside them.
const AHEAD: i128 = 1024;
const ROOM: i128 = 32;

/// Whether a body of that radius at `at` is past the edge of one of `crowd`.
pub(in crate::explore) fn squeezes(radius: i32, at: Pos, crowd: &[(Pos, i32)]) -> bool {
    crowd.iter().any(|&(body, other)| {
        let (x, y) = away(body, at);
        x * x + y * y < (i128::from(radius + other) - ROOM).pow(2)
    })
}

impl<F: Fn(Cell) -> bool> Collision<F> {
    /// The way round those of `crowd` who stand on `way`, for a body of `radius`. None with
    /// nobody there, with no room beside them, or if they are on the `goal`, where `way` ends.
    /// It keeps to the side it is on.
    pub(in crate::explore) fn beside(
        &self,
        radius: i32,
        crowd: &[(Pos, i32)],
        from: Pos,
        way: Exact,
        goal: Option<Pos>,
    ) -> Option<Exact> {
        let square = |(x, y): (i128, i128)| x * x + y * y;
        let wide = |other: i32| i128::from(radius + other);
        let far = goal.map_or(i128::MAX, |goal| square(away(goal, from)));
        let stands = |&&(body, other): &&(Pos, i32)| {
            goal.is_none_or(|goal| square(away(body, goal)) >= wide(other).pow(2))
        };
        // `units` along `way` from `at`.
        let along = |at: Pos, way: Exact, units: i128| {
            let long = super::length_up(way.0, way.1) as i128;
            let part = |v: i64| (i128::from(v) * units / long) as i32;
            Pos {
                x: at.x + part(way.0),
                y: at.y + part(way.1),
            }
        };
        let clear = |a: Pos, b: Pos| super::sweep_clear(&self.walkable, self.radius, a, b);
        // The nearest it would walk into, going straight on.
        let struck = |way: Exact| {
            let bars = |&&(body, other): &&(Pos, i32)| {
                let reach = AHEAD + wide(other);
                let end = along(from, way, reach.min(far.isqrt()));
                let (x, y) = away(body, from);
                x * i128::from(way.0) + y * i128::from(way.1) < 0
                    && segment_distance_below(from, end, (body.x, body.y), wide(other).pow(2))
            };
            let bodies = crowd.iter().filter(stands).filter(bars);
            bodies.min_by_key(|(body, _)| square(away(*body, from)))
        };
        let first = struck(way)?;
        let apart = wide(first.1);
        let d = square(away(first.0, from)).isqrt().max(1);
        // The way past them all to that hand, if the ground lets it, and how far that turns, in
        // thousandths: the sine, and what it lacks of 2 beyond a right angle. Whoever leaves too little room between them counts as one.
        let past = |hand: i64| {
            let mut body = first;
            for _ in 0..crowd.len() {
                // Along the tangent to them, or about them from too near.
                let (x, y) = away(body.0, from);
                let apart = wide(body.1) + ROOM;
                let d = (x * x + y * y).isqrt().max(1);
                let into = (d * d - apart * apart).max(0).isqrt();
                let scale = |v: i128| (v * i128::from(WALK_DENOMINATOR) / d) as i64;
                let hand = i128::from(hand);
                let turned = (
                    scale(hand * y * apart - x * into),
                    scale(-hand * x * apart - y * into),
                );
                if let Some(next) = struck(turned).filter(|next| *next != body) {
                    body = next;
                    continue;
                }
                let (dot, cross) = super::turn(way, turned);
                // Turning any further on the way to a place, it could go about a ring of people for
                // ever. Who only follows a direction may, but does not turn back.
                if goal.is_some() && dot * 4 < cross.abs() || dot < -cross.abs() {
                    return None;
                }
                let long = |way: Exact| super::length_up(way.0, way.1) as i128;
                let sine = cross.abs() * 1000 / (long(way) * long(turned));
                let at = along(from, turned, into.max(apart / 2));
                let side = (-way.1 * hand as i64, way.0 * hand as i64);
                let abreast = along(body.0, side, apart);
                let open = clear(from, at) && clear(at, abreast);
                let turn = if dot < 0 { 2000 - sine } else { sine };
                return Some((turn, open.then_some(turned)));
            }
            None
        };
        let [left, right] = [1, -1].map(past);
        let turn = |side: Option<(i128, _)>| side.map_or(3000, |(turn, _)| turn);
        let lead = turn(right) - turn(left);
        let ahead = lead.abs() * 2 * d < 1000 * apart;
        let touches = d < apart + 2 * ROOM;
        let (near, other) = if lead > 0 || ahead {
            (left, right)
        } else {
            (right, left)
        };
        let open = |side: Option<(i128, Option<Exact>)>| side.and_then(|(_, way)| way);
        // Two that come upon each other in the narrow could step to the same side for ever. So
        // nobody changes sides once they touch, and both bear left where that is too narrow.
        if touches {
            let bear = (way.0 - way.1, way.1 + way.0);
            let on = along(from, bear, 2 * ROOM);
            open(near).or((ahead && clear(from, on)).then_some(bear))
        } else {
            open(near).or(open(other))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::super::{BODY_RADIUS_UNITS, UNITS_PER_TILE, WALK_DENOMINATOR, whole};
    use super::*;
    use crate::explore::travel::{PLAN_RADIUS_UNITS, Route};

    const U: i64 = WALK_DENOMINATOR;
    const APART: i32 = 2 * BODY_RADIUS_UNITS;
    const CENTRE: Pos = Pos { x: 5000, y: 5000 };

    fn square(v: (i128, i128)) -> i128 {
        v.0 * v.0 + v.1 * v.1
    }

    /// Full walking steps, 36 units long, every 15 degrees.
    fn steps() -> Vec<Exact> {
        [(36, 0), (35, 9), (31, 18), (25, 25), (18, 31), (9, 35)]
            .into_iter()
            .flat_map(|(x, y)| [(x, y), (-y, x), (-x, -y), (y, -x)])
            .map(|(x, y)| (x * U + x * 7, y * U - y * 5))
            .collect()
    }

    /// Everywhere around a body, on open ground and wedged against walls:
    /// no step closes in, crosses a wall or outruns itself, and a step that
    /// nothing bars is untouched.
    #[test]
    fn no_step_enters_a_body_or_the_wall_behind_the_walker() {
        let tile = CENTRE.cell();
        let open = |_: Cell| true;
        let lane = |c: Cell| c.y == tile.y;
        let nook = |c: Cell| c.y == tile.y && c.x >= tile.x;
        let grounds: [&dyn Fn(Cell) -> bool; 3] = [&open, &lane, &nook];
        let (mut held, mut turned, mut free) = (0, 0, 0);
        for walkable in grounds {
            let ground = Collision {
                radius: BODY_RADIUS_UNITS,
                walkable,
            };
            for x in (-900..=900).step_by(25) {
                for y in (-900..=900).step_by(25) {
                    let start = Pos {
                        x: CENTRE.x + x,
                        y: CENTRE.y + y,
                    };
                    let from = (whole(start).0 + U / 3, whole(start).1 + U / 5);
                    if !ground.clear(from, from) {
                        continue;
                    }
                    for by in steps() {
                        let to = ground.walk(from, by);
                        let end = ground.past(&[(CENTRE, BODY_RADIUS_UNITS)], from, to);
                        let gap = square(away(CENTRE, shown(end)));
                        let least = square(away(CENTRE, start)).min(i128::from(APART).pow(2));
                        assert!(gap >= least, "{start:?} {by:?}");
                        assert!(ground.clear(end, end), "{start:?} {by:?}");
                        let moved = |e: Exact| {
                            (e.0 - from.0).pow(2) as i128 + (e.1 - from.1).pow(2) as i128
                        };
                        assert!(moved(end) <= moved(to), "{start:?} {by:?}");
                        if end == to {
                            free += 1;
                        } else if shown(end) == start {
                            held += 1;
                        } else {
                            turned += 1;
                        }
                        assert_eq!(end == to, !bars(APART, CENTRE, start, shown(to)));
                    }
                }
            }
        }
        assert!(held > 1000 && turned > 1000 && free > 1000);
    }

    #[test]
    fn a_push_into_the_body_stands_and_one_along_it_goes_round() {
        let ground = Collision {
            radius: BODY_RADIUS_UNITS,
            walkable: |_| true,
        };
        let walk = |mut at: Exact, by: Exact, ticks: usize| {
            for _ in 0..ticks {
                at = ground.past(
                    &[(CENTRE, BODY_RADIUS_UNITS)],
                    at,
                    (at.0 + by.0, at.1 + by.1),
                );
            }
            shown(at)
        };
        let west = |y: i32| {
            whole(Pos {
                x: CENTRE.x - 980,
                y: CENTRE.y + y,
            })
        };
        // Up to 45 degrees off the middle the walker stands at the contact.
        for y in [0, 200, 450] {
            let at = walk(west(y), (36 * U, 0), 40);
            assert_eq!(at, walk(west(y), (36 * U, 0), 400), "{y}");
            assert_eq!(at.y, CENTRE.y + y);
            let gap = square(away(CENTRE, at));
            assert!(gap < i128::from(APART + 2).pow(2), "{y}: {at:?}");
        }
        // Nearer the side it goes round, and wide of the body straight by.
        for y in [480, 600, APART] {
            let at = walk(west(y), (36 * U, 0), 80);
            assert!(at.x > CENTRE.x + APART, "{y}: {at:?}");
        }
    }

    /// SplitMix64.
    struct Draw(u64);

    impl Draw {
        fn from(&mut self, low: i32, high: i32) -> i32 {
            self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
            let mut z = self.0;
            z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
            z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
            low + ((z ^ (z >> 31)) % (high - low + 1) as u64) as i32
        }
    }

    #[derive(Clone, Debug)]
    struct Walker {
        at: Exact,
        radius: i32,
        /// Units a tick.
        pace: i32,
        goal: Option<Pos>,
        route: Option<Route>,
    }

    fn length(a: Pos, b: Pos) -> i32 {
        square(away(a, b)).isqrt() as i32
    }

    /// Up to six of any width and pace, some of them standing, on both sides of a wall with a
    /// door of any width: whoever goes somewhere gets there.
    #[test]
    fn everybody_gets_past_everybody() {
        let mut draw = Draw(115);
        let (mut slowest, mut squeezed, mut walked) = (0, 0u64, 0u64);
        for case in 0..1000 {
            // Rows 0 to 8; the wall is column 6.
            let wide = draw.from(1, 9);
            let first = draw.from(0, 9 - wide);
            let door = |c: Cell| (first..first + wide).contains(&c.y);
            let free =
                |c: Cell| (0..13).contains(&c.x) && (0..9).contains(&c.y) && (c.x != 6 || door(c));
            let spot = |draw: &mut Draw| loop {
                let at = Pos {
                    x: draw.from(0, 13 * UNITS_PER_TILE),
                    y: draw.from(0, 9 * UNITS_PER_TILE),
                };
                if super::super::sweep_clear(free, PLAN_RADIUS_UNITS, at, at) {
                    return at;
                }
            };
            let mut all: Vec<Walker> = Vec::new();
            for _ in 0..draw.from(2, 6) {
                // In every other case all are as people are.
                let grown = case % 2 == 0;
                let radius = if grown { 328 } else { draw.from(100, 328) };
                let at = spot(&mut draw);
                all.push(Walker {
                    at: whole(at),
                    radius,
                    pace: if grown { 38 } else { draw.from(4, 38) },
                    goal: (draw.from(0, 3) > 0).then(|| spot(&mut draw)),
                    route: None,
                });
            }
            let mut left: Vec<Option<i32>> = Vec::new();
            let count = all.len() as i32;
            let plan = |from: Pos, goal: Pos| {
                let cells = (0..9).flat_map(|y| (0..13).map(move |x| Cell::new(x, y)));
                let all = (Cell::new(0, 0), Cell::new(12, 8));
                Route::plan(all, cells.filter(|&c| free(c)), free, |_| true, from, goal).unwrap()
            };
            for w in &mut all {
                left.push(w.goal.map(|goal| {
                    let mut at = shown(w.at);
                    let mut route = plan(at, goal);
                    w.route = Some(route.clone());
                    let mut far = 0;
                    loop {
                        far += length(at, route.heading());
                        at = route.heading();
                        if route.at_goal() {
                            break;
                        }
                        route.advance(free, at);
                    }
                    // Now and then it waits for a way or squeezes past each of the others.
                    (far + count * 2 * 656) * 3 / 2 / w.pace + 64
                }));
            }
            let most = left.iter().flatten().max().copied().unwrap_or(0);
            for tick in 0..most {
                let seen: Vec<_> = all.iter().map(|w| (shown(w.at), w.radius)).collect();
                for (i, w) in all.iter_mut().enumerate() {
                    let Some(goal) = w.goal.filter(|&goal| shown(w.at) != goal) else {
                        continue;
                    };
                    let mut crowd = seen.clone();
                    crowd.remove(i);
                    let at = shown(w.at);
                    let slow = squeezes(w.radius, at, &crowd);
                    squeezed += u64::from(slow);
                    walked += 1;
                    let pace = (i64::from(w.pace) * U / if slow { 2 } else { 1 }) as u128;
                    let route = w.route.as_mut().unwrap();
                    if route.heading() == at {
                        route.advance(free, at);
                    }
                    if !super::super::sweep_clear(free, PLAN_RADIUS_UNITS, at, route.heading()) {
                        *route = plan(at, goal);
                    }
                    let next = route.heading();
                    let gap = (whole(next).0 - w.at.0, whole(next).1 - w.at.1);
                    let ground = |radius| Collision {
                        radius,
                        walkable: free,
                    };
                    let round =
                        ground(PLAN_RADIUS_UNITS).beside(w.radius, &crowd, at, gap, Some(next));
                    let round = round.map(|way| super::super::towards(w.at, way, pace).0);
                    let round = round.filter(|&to| ground(w.radius).clear(w.at, to));
                    let to = round.unwrap_or_else(|| super::super::towards(w.at, gap, pace).0);
                    assert!(ground(w.radius).clear(w.at, to), "{case} {tick} {i}");
                    w.at = to;
                }
                for (w, left) in all.iter().zip(&left) {
                    if let (Some(goal), Some(left)) = (w.goal, left)
                        && shown(w.at) != goal
                    {
                        assert!(
                            tick + 1 < *left,
                            "{case} door {first} {wide}: {w:?} of {all:#?}"
                        );
                        slowest = slowest.max(tick * 100 / left);
                    }
                }
            }
        }
        println!("{squeezed} of {walked} steps squeezed, the slowest took {slowest} % of its time");
    }

    /// Any overlap, down to the same spot, can always be left.
    #[test]
    fn an_overlap_parts_and_never_deepens() {
        let ground = Collision {
            radius: BODY_RADIUS_UNITS,
            walkable: |_| true,
        };
        for (x, y) in [(0, 0), (1, 0), (-200, 100), (0, 460)] {
            let start = Pos {
                x: CENTRE.x + x,
                y: CENTRE.y + y,
            };
            let from = whole(start);
            for by in steps() {
                let to = (from.0 + by.0, from.1 + by.1);
                let out = i128::from(by.0) * i128::from(x) + i128::from(by.1) * i128::from(y);
                let end = ground.past(&[(CENTRE, BODY_RADIUS_UNITS)], from, to);
                if out >= 0 && !bars(APART, CENTRE, start, shown(to)) {
                    assert_eq!(end, to, "{start:?} {by:?}");
                }
                assert!(square(away(CENTRE, shown(end))) >= square(away(CENTRE, start)));
            }
        }
    }

    /// Two bodies a step apart from each other leave no way between them,
    /// and every way back.
    #[test]
    fn a_gap_too_narrow_between_two_bodies_holds_but_lets_go() {
        let ground = Collision {
            radius: BODY_RADIUS_UNITS,
            walkable: |_| true,
        };
        let other = Pos {
            x: CENTRE.x,
            y: CENTRE.y + UNITS_PER_TILE / 2,
        };
        let both = [CENTRE, other].map(|at| (at, BODY_RADIUS_UNITS));
        let mut at = whole(Pos {
            x: CENTRE.x - 900,
            y: CENTRE.y + UNITS_PER_TILE / 4,
        });
        for _ in 0..200 {
            at = ground.past(&both, at, (at.0 + 36 * U, at.1));
        }
        let stood = shown(at);
        assert!(stood.x < CENTRE.x, "{stood:?}");
        let back = (at.0 - 36 * U, at.1);
        assert_eq!(ground.past(&both, at, back), back);
    }
}
