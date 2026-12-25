//! The traveller takes 0.40 s from standing to walking speed and back (#15, #136), and turns no
//! faster than a body can: over generated land and orders, upright and crouched, whatever it runs
//! against and wherever a file cuts it.
use super::support::*;
use crate::explore::*;

const FULL: i64 = MOVE_FULL as i64;
/// What a tick covers at walking speed, and by how much the speed changes in one, in subunits.
const PACE: i64 = WALK_MILLIMETRES_PER_SECOND * UNITS_PER_TILE as i64 * FULL;
const RATE: i64 = PACE * 5 / 128;
/// Rounding, in subunits: far below a millionth of a unit.
const SLACK: i64 = 8;
/// Two squares of 0.40 s of slowing down: 26 ticks, 0.48 m.
const STOP_TICKS: u64 = 26;
const STOP_UNITS: i64 = 480 * UNITS_PER_TILE as i64 / 1000;

/// The fastest the traveller turns and by how much that changes, in degrees a tick (14 radians a
/// second, taken up in a tenth of one). The directions seen are rounded to a thousandth.
const TURN: f64 = 802.0 / 64.0;
const TWIST: f64 = 8021.0 / 4096.0;
const ROUNDED: f64 = 0.25;

fn degrees(way: MoveIntent) -> f64 {
    f64::from(way.y()).atan2(way.x().into()).to_degrees()
}

/// From one direction to another, the shorter way round.
fn between(from: f64, to: f64) -> f64 {
    (to - from + 540.0).rem_euclid(360.0) - 180.0
}

fn way(rng: &mut Lcg, full: i64) -> MoveIntent {
    let turn = rng.below(3600) as f64 / 10.0;
    let (sin, cos) = turn.to_radians().sin_cos();
    MoveIntent::new((cos * full as f64) as i64, (sin * full as f64) as i64)
}

fn length((x, y): (i64, i64)) -> i64 {
    (i128::from(x).pow(2) + i128::from(y).pow(2)).isqrt() as i64
}

fn velocity(w: &World) -> (i64, i64) {
    let v = w.observe().player.velocity;
    (v.x, v.y)
}

fn at(w: &World) -> Pos {
    w.observe().player.position
}

fn apart(a: Pos, b: Pos) -> i64 {
    length((i64::from(a.x - b.x), i64::from(a.y - b.y)))
}

/// Something to do for one who stands at `here`.
fn order(rng: &mut Lcg, here: Pos) -> Command {
    let near = |rng: &mut Lcg, far: i32| far - rng.below(2 * far as u64) as i32;
    match rng.below(9) {
        0..=2 => Command::SetMove(way(rng, FULL)),
        3 => {
            let part = 1 + rng.below(1000) as i64;
            Command::SetMove(way(rng, part))
        }
        4 => Command::Stop,
        8 => Command::Crouch(rng.below(2) == 0),
        kind => {
            let far = if kind == 5 { 600 } else { 8000 };
            Command::MoveTo(Pos {
                x: here.x + near(rng, far),
                y: here.y + near(rng, far),
            })
        }
    }
}

/// Any orders, one after another, on land full of corners. Each case runs twice, once cut by a
/// file now and then, in the middle of a pause.
#[test]
fn no_order_makes_it_too_fast_or_carries_it_through_a_wall() {
    let mut rng = Lcg(136);
    let (mut files, mut reached) = (0, 0);
    for case in 0..60 {
        let area = match case % 3 {
            0 => glade(),
            1 => ridge(),
            _ => build_owned(&random_rows(&mut rng, 24, 24)),
        };
        let mut w = World::new(area.clone(), SEED);
        let mut other = w.clone();
        let mut path = vec![at(&w)];
        let (mut points, mut turned) = (degrees(w.observe().player.facing), 0.0);
        for _ in 0..40 {
            let command = order(&mut rng, at(&w));
            assert_eq!(w.apply(command), other.apply(command));
            for _ in 0..rng.below(50) {
                if rng.below(12) == 0 {
                    other.apply(Command::SetPaused(true)).unwrap();
                    other.advance(TICK_MICROS);
                    other = other.save_state().rebuild().unwrap();
                    other.apply(Command::SetPaused(false)).unwrap();
                    files += 1;
                }
                let events = w.advance(TICK_MICROS);
                assert_eq!(events, other.advance(TICK_MICROS), "{case} {command:?}");
                assert_eq!(w.observe(), other.observe(), "{case} {command:?}");
                assert!(length(velocity(&w)) <= PACE, "{case} {command:?}");
                let now = degrees(w.observe().player.facing);
                let by = between(points, now);
                assert!(
                    by.abs() <= TURN + ROUNDED && (by - turned).abs() <= TWIST + ROUNDED,
                    "{case} {command:?}: turned {by} after {turned}"
                );
                (points, turned) = (now, by);
                reached += events
                    .iter()
                    .filter(|e| matches!(e, Event::Reached { .. }))
                    .count();
                path.push(at(&w));
            }
        }
        assert_swept_clear(&area, &path, &format!("case {case}"));
    }
    println!("{files} files, {reached} arrivals");
    assert!(files > 1000 && reached > 100);
}

/// The same orders where nothing stands in the way. The speed changes by no more than a
/// 25.6th of walking speed a tick. Only a goal too near to slow down for in time may take more
/// of it away, and the next order may lead another way off.
#[test]
fn in_the_open_its_speed_changes_evenly() {
    let mut rng = Lcg(15);
    let area = build_owned(
        &vec![format!("S{}", ".".repeat(63)); 1]
            .into_iter()
            .chain(vec![".".repeat(64); 63])
            .collect::<Vec<_>>(),
    );
    let area = restart(&area, Cell::new(32, 32));
    let (mut stops, mut goals, mut hard, mut back) = (0, 0, 0, 0);
    for case in 0..1200 {
        let mut w = World::new(area.clone(), SEED);
        for _ in 0..3 {
            let command = order(&mut rng, at(&w));
            w.apply(command).unwrap();
            let goal = w.observe().player.destination;
            let start = velocity(&w);
            let (from, mut left) = (at(&w), i64::MAX - 1);
            // Straight there, or first to a stand where it runs the other way.
            let mut turning = goal.is_some_and(|goal| {
                let to = (i64::from(goal.x - from.x), i64::from(goal.y - from.y));
                i128::from(to.0) * i128::from(start.0) + i128::from(to.1) * i128::from(start.1) < 0
            });
            let too_near = goal.is_some_and(|goal| {
                let unit = i128::from(Velocity::SUBUNITS_PER_UNIT);
                let speed = i128::from(length(start));
                speed * (speed + i128::from(RATE))
                    > i128::from(2 * RATE) * i128::from(apart(from, goal) - 1) * unit
            });
            back += usize::from(turning);
            for tick in 1..=5 + rng.below(200) {
                let before = velocity(&w);
                let events = w.advance(TICK_MICROS);
                let now = velocity(&w);
                let case = format!("{case} {command:?} tick {tick}: {before:?} to {now:?}");
                // It goes no faster than one who points that far off can, or slows down to that.
                let p = w.observe().player;
                let off = between(degrees(p.facing), degrees(p.bound));
                let share = (1.0 + off.to_radians().cos()) / 2.0;
                let may = (PACE as f64 * share) as i64 + PACE / 200;
                let change = length((now.0 - before.0, now.1 - before.1));
                assert!(
                    length(now) <= may || change >= RATE - SLACK,
                    "{case}: {off} degrees off"
                );
                if let (Some(goal), false) = (goal, turning) {
                    assert!(length(now) <= length(before) + RATE + SLACK, "{case}");
                    let slower = length(before) - length(now);
                    if slower > RATE + SLACK {
                        hard += 1;
                        assert!(too_near, "{case}");
                    }
                    let next = apart(at(&w), goal);
                    assert!(next <= left + 1, "{case}: past the goal");
                    left = next;
                } else {
                    let change = length((now.0 - before.0, now.1 - before.1));
                    assert!(change <= RATE + SLACK, "{case}");
                    turning &= now != (0, 0);
                }
                if let [Event::Reached { position, .. }] = events[..] {
                    assert_eq!((Some(position), at(&w)), (goal, position), "{case}");
                    for _ in 0..STOP_TICKS {
                        w.advance(TICK_MICROS);
                        assert_eq!(at(&w), position, "{case}: on past the goal");
                    }
                    goals += 1;
                    break;
                }
            }
            if rng.below(3) == 0 {
                // Told to stop, or let go of, it stands within 0.48 m.
                let from = at(&w);
                let still = [Command::Stop, Command::SetMove(MoveIntent::STOP)];
                w.apply(still[rng.below(2) as usize]).unwrap();
                w.apply(Command::Stop).unwrap();
                for _ in 0..STOP_TICKS {
                    w.advance(TICK_MICROS);
                }
                let there = at(&w);
                assert!(
                    apart(from, there) <= STOP_UNITS,
                    "{case}: {from:?} {there:?}"
                );
                w.advance(TICK_MICROS);
                assert_eq!((velocity(&w), at(&w)), ((0, 0), there), "{case}");
                stops += 1;
            }
        }
    }
    println!("{stops} stops, {goals} goals, {back} turned back, {hard} ticks of hard braking");
    assert!(stops > 200 && goals > 200 && back > 100 && hard > 20);
}

/// From standing to walking speed, back to standing and right about, as the owner chose it.
#[test]
fn setting_out_and_stopping_take_what_was_chosen() {
    let mut w = World::new(build(&["S..............."]), SEED);
    let start = at(&w);
    let ticks = |w: &mut World, done: &dyn Fn((i64, i64)) -> bool| {
        (1..200)
            .find(|_| {
                w.advance(TICK_MICROS);
                done(velocity(w))
            })
            .unwrap()
    };
    w.apply(Command::SetMove(MoveIntent::new(FULL, 0))).unwrap();
    assert_eq!(ticks(&mut w, &|v| v.0 == PACE), 26);
    let ramp = apart(start, at(&w));
    let mut back = w.clone();
    let from = at(&w);
    w.apply(Command::SetMove(MoveIntent::STOP)).unwrap();
    assert_eq!(ticks(&mut w, &|v| v == (0, 0)), 26);
    let coast = apart(from, at(&w));
    back.apply(Command::SetMove(MoveIntent::new(-FULL, 0)))
        .unwrap();
    assert_eq!(back.observe().player.facing, MoveIntent::new(FULL, 0));
    let about = ticks(&mut back, &|v| v.0 == -PACE);
    assert_eq!(back.observe().player.facing, MoveIntent::new(-FULL, 0));
    println!("{ramp} units to walking speed, {coast} to a stand, {about} ticks about");
    assert_eq!((ramp, coast, about), (525, 473, 52));
}

/// Along a wall it comes to the speed it slides at today, as evenly as in the open; and once it
/// leaves off pushing, nothing of what the wall held back carries it on.
#[test]
fn a_wall_costs_no_time_and_stores_no_speed() {
    let mut w = World::new(build(&["RRRRRRRRRRRRRRRR", "S..............."]), SEED);
    let push = |w: &mut World, x, y, ticks| {
        w.apply(Command::SetMove(MoveIntent::new(x, y))).unwrap();
        for _ in 0..ticks {
            let before = velocity(w);
            w.advance(TICK_MICROS);
            let now = velocity(w);
            assert!(
                (now.0 - before.0).abs() <= RATE + SLACK,
                "{before:?} to {now:?}"
            );
        }
        velocity(w)
    };
    assert_eq!(push(&mut w, 0, -FULL, 60), (0, 0));
    assert_eq!(push(&mut w, 600, -800, 40), (PACE * 6 / 10, 0));
    assert_eq!(push(&mut w, 0, -FULL, 26), (0, 0));
    let here = at(&w);
    assert_eq!(push(&mut w, 0, 0, 5), (0, 0));
    assert_eq!(at(&w), here);
}

/// The ticks from an order until the body points there within 10 degrees and until it has gone
/// half a metre that way, from a stand and from a run, as the owner played it (#136); and how far
/// one who only taps the key goes.
#[test]
fn a_turn_takes_what_was_chosen() {
    let area = build_owned(
        &vec![".".repeat(24); 23]
            .into_iter()
            .chain([format!("S{}", ".".repeat(23))])
            .collect::<Vec<_>>(),
    );
    let area = restart(&area, Cell::new(12, 12));
    let half = i64::from(UNITS_PER_TILE) / 2;
    let turn = |runs: bool, (x, y): (i64, i64), tap: Option<u64>| {
        let mut w = World::new(area.clone(), SEED);
        let ahead = MoveIntent::new(0, FULL);
        w.apply(Command::SetMove(ahead)).unwrap();
        advance_ticks(&mut w, 45);
        if !runs {
            w.apply(Command::Stop).unwrap();
            advance_ticks(&mut w, 45);
        }
        assert_eq!(w.observe().player.facing, ahead);
        let way = MoveIntent::new(x, y);
        let from = at(&w);
        let gone = |w: &World| {
            let to = at(w);
            (i64::from(to.x - from.x) * x + i64::from(to.y - from.y) * y) / FULL
        };
        w.apply(Command::SetMove(way)).unwrap();
        let (mut points, mut there) = (0, 0);
        for tick in 1..=90 {
            if tap.is_some_and(|tap| tick == tap + 1) {
                w.apply(Command::Stop).unwrap();
            }
            w.advance(TICK_MICROS);
            let off = between(degrees(w.observe().player.facing), degrees(way)).abs();
            if points == 0 && off <= 10.0 {
                points = tick;
            }
            if there == 0 && gone(&w) >= half {
                there = tick;
            }
        }
        // It ends where it was told to point, also after a tap.
        assert_eq!(w.observe().player.facing, way);
        (points, there, gone(&w))
    };
    let (aside, back) = ((FULL, 0), (0, -FULL));
    let cases = [
        (turn(false, aside, None), (11, 26)),
        (turn(false, back, None), (18, 29)),
        (turn(true, aside, None), (11, 32)),
        (turn(true, back, None), (18, 64)),
    ];
    for ((points, there, _), told) in cases {
        println!("points there after {points} ticks, half a metre on after {there}");
        assert_eq!((points, there), told);
    }
    let taps = [aside, back].map(|way| turn(false, way, Some(6)).2);
    println!("a tap of a tenth of a second goes {taps:?} units");
}
