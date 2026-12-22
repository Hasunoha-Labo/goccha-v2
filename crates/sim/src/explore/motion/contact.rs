//! Living bodies in the way of a step that the ground already allows.

use super::{Collision, Exact, segment_distance_below, shown};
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
        let n2 = nx * nx + ny * ny;
        let (tx, ty) = (along * ny / n2, -along * nx / n2);
        let open = along.abs() / n2 / 24;
        let part = |t: i128, n: i128| (t * 63 / 64 + n * open) as i64;
        farthest(stop, (part(tx, nx), part(ty, ny))).1
    }
}

#[cfg(test)]
mod tests {
    use super::super::{BODY_RADIUS_UNITS, UNITS_PER_TILE, WALK_DENOMINATOR, whole};
    use super::*;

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
