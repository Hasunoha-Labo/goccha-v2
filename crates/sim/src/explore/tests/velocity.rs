//! The velocity of the body, including motion below one position unit.
use super::super::*;
use super::support::*;

#[test]
fn crawling_reports_the_exact_rate_even_between_whole_units() {
    let mut unchanged = 0;
    for (name, area) in worlds() {
        for (x, y) in [(5, 0), (5, 5), (-5, -5)] {
            let mut w = World::new(area.clone(), SEED);
            assert_eq!(w.observe().player.velocity, Velocity::default());
            w.apply(Command::SetMove(MoveIntent::new(x, y))).unwrap();
            // Once it points there.
            advance_ticks(&mut w, TURN_TICKS);
            for _ in 0..128 {
                let before = w.observe().player;
                w.advance(TICK_MICROS);
                let p = w.observe().player;
                unchanged += usize::from(before.position == p.position);
                // Each component of intent 5 gives 12 mm per simulated second.
                for (v, input) in [(p.velocity.x, x), (p.velocity.y, y)] {
                    assert_eq!(
                        v * TICKS_PER_SECOND as i64 * i64::from(MILLIMETRES_PER_TILE),
                        input
                            * WALK_MILLIMETRES_PER_SECOND
                            * i64::from(UNITS_PER_TILE)
                            * Velocity::SUBUNITS_PER_UNIT
                            / FULL,
                        "{name}"
                    );
                }
            }
        }
    }
    assert!(unchanged > 0);
    println!("velocity: {unchanged} crawl ticks without a whole-unit step");
}

#[test]
fn the_slowest_held_directions_report_their_exact_rate_too() {
    // Issue #20, PR #36 review: zeroing a component below some size passed
    // every test, since the crawl above starts at intent 5.
    let mut samples = 0;
    for (name, area) in worlds() {
        for (x, y) in [(1, 0), (0, 1), (-1, 1), (1, -2), (3, 4), (-4, -1)] {
            let mut w = World::new(area.clone(), SEED);
            w.apply(Command::SetMove(MoveIntent::new(x, y))).unwrap();
            // Once it points there.
            advance_ticks(&mut w, TURN_TICKS);
            for _ in 0..16 {
                w.advance(TICK_MICROS);
                let p = w.observe().player;
                for (v, input) in [(p.velocity.x, x), (p.velocity.y, y)] {
                    assert_eq!(
                        v * TICKS_PER_SECOND as i64 * i64::from(MILLIMETRES_PER_TILE) * FULL,
                        input
                            * WALK_MILLIMETRES_PER_SECOND
                            * i64::from(UNITS_PER_TILE)
                            * Velocity::SUBUNITS_PER_UNIT,
                        "{name} ({x}, {y})"
                    );
                    samples += usize::from(input != 0);
                }
            }
        }
    }
    assert_eq!(samples, 2 * 10 * 16);
}

#[test]
fn scale_changes_preserve_the_sample_and_a_pause_hides_it() {
    let mut cases = 0;
    for (_, area) in worlds() {
        let mut w = World::new(area, SEED).at_once();
        w.apply(Command::SetMove(MoveIntent::new(FULL, 0))).unwrap();
        w.advance(TICK_MICROS);
        let east = w.observe().player.velocity;
        assert!(east.x > 0);
        for (num, den) in [(1, 2), (3, 4)] {
            w.apply(Command::SetTimeScale { num, den }).unwrap();
            w.advance(TICK_MICROS * u64::from(den));
            assert_eq!(w.observe().player.velocity, east);
            w.apply(Command::SetPaused(true)).unwrap();
            w.advance(TICK_MICROS);
            assert_eq!(w.observe().player.velocity, Velocity::default());
            w.apply(Command::SetPaused(false)).unwrap();
            w.advance(1);
            assert_eq!(w.observe().player.velocity, east, "as it was before");
            w.advance(TICK_MICROS * u64::from(den) - 1);
            assert_eq!(w.observe().player.velocity, east);
            cases += 1;
        }
        w.apply(Command::Stop).unwrap();
        w.advance(1);
        assert_eq!(w.observe().player.velocity, east);
        w.advance(TICK_MICROS * 2);
        assert_eq!(w.observe().player.velocity, Velocity::default());
    }
    assert!(cases > 0);
    println!("velocity: {cases} scale and pause cases");
}

#[test]
fn velocity_integrates_to_each_position_and_the_exact_travel_endpoint() {
    let mut ticks = 0;
    for (rows, click, goal) in [
        (vec!["S...F"], Cell::new(4, 0), Cell::new(3, 0)),
        (
            vec!["....S", "..F..", "....."],
            Cell::new(0, 2),
            Cell::new(0, 2),
        ),
    ] {
        let mut w = World::new(build(&rows), SEED);
        let start = w.observe().player.position;
        let unit = Velocity::SUBUNITS_PER_UNIT;
        let (mut x, mut y) = (0, 0);
        w.apply(Command::SetMove(MoveIntent::new(5, 5))).unwrap();
        for step in 0..512 {
            if step == 3 {
                w.apply(Command::MoveTo(click.center())).unwrap();
                assert_eq!(w.observe().player.destination, Some(goal.center()));
            }
            let events = w.advance(TICK_MICROS);
            let p = w.observe().player;
            x += p.velocity.x;
            y += p.velocity.y;
            ticks += 1;
            assert_eq!(x.div_euclid(unit), i64::from(p.position.x - start.x));
            assert_eq!(y.div_euclid(unit), i64::from(p.position.y - start.y));
            if !events.is_empty() {
                assert!(matches!(events.as_slice(), [Event::Reached { .. }]));
                assert_ne!(p.velocity, Velocity::default());
                break;
            }
        }
        assert_eq!(x, i64::from(goal.center().x - start.x) * unit);
        assert_eq!(y, i64::from(goal.center().y - start.y) * unit);
        assert_eq!(w.observe().player.destination, None);
        w.advance(TICK_MICROS);
        assert_eq!(w.observe().player.velocity, Velocity::default());
    }
    assert!(ticks > 0);
    println!("velocity: integrated {ticks} ticks");
}

#[test]
fn a_batch_ending_on_arrival_differs_from_one_ending_a_tick_later() {
    let mut cases = 0;
    for (_, area) in worlds() {
        let mut w = World::new(area, SEED).at_once();
        let mut goal = w.observe().player.position;
        goal.x += 40; // 38.4 units, then 1.6, then none.
        w.apply(Command::MoveTo(goal)).unwrap();
        let mut later = w.clone();
        let arrival = [Event::Reached {
            position: goal,
            tick: 2,
        }];
        assert_eq!(w.advance(2 * TICK_MICROS), arrival);
        assert_eq!(later.advance(3 * TICK_MICROS), arrival);
        assert_eq!(
            w.observe().player.velocity,
            Velocity {
                x: 8 * Velocity::SUBUNITS_PER_UNIT / 5,
                y: 0
            }
        );
        assert_eq!(later.observe().player.velocity, Velocity::default());
        cases += 1;
    }
    assert!(cases > 0);
    println!("velocity: {cases} batches across arrival");
}

#[test]
fn hidden_obstacles_do_not_change_velocity_until_the_body_is_affected() {
    let mut hidden = 0;
    let mut pairs = 0;
    for obstacle in ["~", "T"] {
        for command in [
            Command::SetMove(MoveIntent::new(FULL, 0)),
            Command::MoveTo(Cell::new(12, 0).center()),
        ] {
            let mut a = World::new(build(&["S..............."]), SEED).at_once();
            let mut b = World::new(build(&[&format!("S...........{obstacle}...")]), SEED).at_once();
            let cell = Cell::new(12, 0);
            for w in [&mut a, &mut b] {
                assert!(!w.land_since(0).iter().any(|l| l.cell == cell));
                w.apply(command).unwrap();
            }
            let mut affected = false;
            for _ in 0..310 {
                a.advance(TICK_MICROS);
                b.advance(TICK_MICROS);
                let (p, q) = (a.observe().player, b.observe().player);
                if p.position == q.position {
                    assert_eq!(p.velocity, q.velocity);
                    assert!(p.velocity.x > 0);
                    if !b.land_since(0).iter().any(|l| l.cell == cell) {
                        hidden += 1;
                    }
                } else {
                    assert!(b.land_since(0).iter().any(|l| l.cell == cell));
                    assert!(q.velocity.x < p.velocity.x);
                    affected = true;
                }
            }
            assert!(affected);
            pairs += 1;
            assert_eq!(b.observe().player.velocity, Velocity::default());
        }
    }
    assert_eq!(pairs, 4);
    assert!(hidden > 0);
    println!("velocity: {pairs} pairs, {hidden} paired ticks before discovery");
}

// Fixed two-row scene recorded on 604c6b3. The initial straight route
// changes on sight of the water. Entering the goal cell and reaching
// its centre are separate events, with a partial final step.
#[test]
fn arrival_after_discovering_water_keeps_the_last_fractional_step() {
    let area = build(&["S...........~...E", "................."]);
    let mut world = World::new(area, SEED).at_once();
    let goal = Cell::new(16, 0).center();
    world.apply(Command::MoveTo(goal)).unwrap();
    let mut events = Vec::new();
    for tick in 1..=433 {
        events.extend(world.advance(TICK_MICROS));
        if tick <= 94 {
            assert_eq!(world.observe().player.velocity.y, 0, "tick {tick}");
        } else if tick == 95 {
            assert_eq!(world.observe().player.facing, MoveIntent::new(994, 104));
        }
    }
    assert_eq!(
        events,
        [
            Event::Arrived {
                entity: EntityId(20),
                tick: 419
            },
            Event::Reached {
                position: goal,
                tick: 433
            },
        ]
    );
    let player = world.observe().player;
    assert_eq!(player.position, goal);
    assert_eq!(player.facing, MoveIntent::new(948, -316));
    assert_eq!(
        player.velocity,
        Velocity {
            x: 926_498_919,
            y: -308_832_974
        }
    );
}

#[test]
fn commands_between_ticks_keep_the_sample_and_only_pausing_clears_it() {
    // Issue #20, PR #36 review: clearing the sample on a redundant resume,
    // an accepted order or a scale change passed every test, because each
    // of them looked only after a further tick.
    let mut cases = 0;
    for (name, area) in worlds() {
        let mut moving = World::new(area, SEED);
        moving
            .apply(Command::SetMove(MoveIntent::new(FULL, 0)))
            .unwrap();
        moving.advance(TICK_MICROS);
        let player = moving.observe().player;
        assert!(player.velocity.x > 0, "{name}");
        for command in [
            Command::SetPaused(false),
            Command::SetTimeScale { num: 1, den: 2 },
            Command::MoveTo(player.position),
            Command::SetMove(MoveIntent::new(-FULL, 0)),
            Command::Stop,
        ] {
            let mut w = moving.clone();
            w.apply(command).unwrap();
            assert_eq!(
                w.observe().player.velocity,
                player.velocity,
                "{name} {command:?}"
            );
            cases += 1;
        }
        // Twin: pausing is the one command that clears the sample at once.
        let mut w = moving.clone();
        w.apply(Command::SetPaused(true)).unwrap();
        assert_eq!(w.observe().player.velocity, Velocity::default(), "{name}");
    }
    assert_eq!(cases, 10);
}
