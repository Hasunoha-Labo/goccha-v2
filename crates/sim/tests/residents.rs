mod shipped;

use goccha_sim::explore::*;
use shipped::CONTENT;

/// The shipped shopkeeper stays at the store nearly all day. These watch the walk both ways, so
/// theirs goes home after three seconds there.
fn generated(seed: u64, tuning: SurfaceTuning) -> World {
    let stay = Change::new(Kind::Shopkeeper, None, "/schedule/dwell_seconds", 3);
    let content = CONTENT.with(&[stay]).unwrap();
    let region = RegionInput::from_seed(seed, tuning);
    World::seeded(seed, &region, Some(&content)).unwrap()
}

fn frontage(world: &World, role: BuildingRole) -> Vec<Pos> {
    world
        .observe()
        .entities
        .into_iter()
        .filter_map(|e| {
            let SiteRole::Building {
                settlement: Settlement::Town,
                role: actual,
                frontage: (dx, dy),
            } = e.detail?
            else {
                return None;
            };
            (role == actual).then(|| Cell::new(e.cell.x + dx, e.cell.y + dy).center())
        })
        .collect()
}

#[test]
fn stationary_witness_sees_the_commuter_at_the_generated_store() {
    let mut world = generated(7, SurfaceTuning::STANDARD);
    let start = world.observe().player;
    let store = frontage(&world, BuildingRole::GeneralStore)[0];
    let mut seen_moving = false;
    for _ in 0..10 * TICKS_PER_SECOND {
        assert!(world.advance(TICK_MICROS).is_empty());
        assert_eq!(world.observe().player, start);
        if let Some(resident) = world.objects().residents.first().filter(|r| r.visible) {
            seen_moving |= resident.velocity != Velocity::default();
            if resident.position == store {
                assert!(seen_moving);
                return;
            }
        }
    }
    panic!("no visible commute to the store");
}

fn advance(world: &mut World, mut ticks: u64) {
    while ticks > 0 {
        let step = ticks.min(MAX_TICKS_PER_ADVANCE);
        world.advance(step * TICK_MICROS);
        ticks -= step;
    }
}

fn visible(world: &World) -> ResidentView {
    let [resident] = world.objects().residents.try_into().unwrap();
    assert!(
        resident.visible,
        "lost resident at {}",
        world.observe().tick
    );
    resident
}

#[test]
fn from_house_across_the_street_and_back_by_shared_movement() {
    for seed in [1, 7, 42] {
        let tuning = SurfaceTuning {
            sight_radius: 18,
            ..SurfaceTuning::for_radius(64)
        };
        let mut world = generated(seed, tuning);
        let start = world.observe().player;
        let home = visible(&world);
        // Adjacent facades can hide the building from the starting point.
        let mut survey = world.clone();
        survey.apply(Command::MoveTo(home.position)).unwrap();
        advance(&mut survey, 10 * TICKS_PER_SECOND);
        assert!(frontage(&survey, BuildingRole::House).contains(&home.position));
        let store = frontage(&world, BuildingRole::GeneralStore)[0];
        let mut before = home.clone();
        let mut arrived = None;
        let mut returned = None;
        let mut crossings = Vec::new();
        let side = |p: Pos| {
            let v = (store.x - start.position.x, store.y - start.position.y);
            ((p.x - start.position.x) * v.0 + (p.y - start.position.y) * v.1).signum()
        };
        for tick in 1..=20 * TICKS_PER_SECOND {
            assert!(world.advance(TICK_MICROS).is_empty());
            assert_eq!(world.observe().player, start);
            let now = visible(&world);
            assert_eq!(now.last_seen_tick, tick);
            assert_eq!(now.observed_id, home.observed_id);
            let dx = i64::from(now.position.x - before.position.x);
            let dy = i64::from(now.position.y - before.position.y);
            let bound = (tuning.walk_mm_per_second * i64::from(UNITS_PER_TILE))
                / (1000 * TICKS_PER_SECOND as i64)
                + 2;
            assert!(dx * dx + dy * dy <= bound * bound);
            if tick < TICKS_PER_SECOND {
                assert_eq!(now.position, home.position);
            } else if tick == TICKS_PER_SECOND {
                assert_ne!(now.position, home.position);
            }
            let half = side(now.position);
            if half != 0 && crossings.last() != Some(&half) {
                crossings.push(half);
            }
            if now.position == store {
                let first = *arrived.get_or_insert(tick);
                assert!(tick <= first + 3 * TICKS_PER_SECOND);
            } else if let Some(first) = arrived {
                assert!(tick > first + 3 * TICKS_PER_SECOND);
                if now.position == home.position {
                    returned.get_or_insert(tick);
                }
            }
            if returned.is_some() {
                assert_eq!(now.position, home.position);
            }
            before = now;
        }
        println!("seed={seed} store={arrived:?} home={returned:?} sides={crossings:?}");
        assert!(returned.is_some());
        assert_eq!(crossings, [-1, 1, -1]);
    }
}

#[test]
fn leaving_keeps_nothing_of_a_walker_until_the_same_tick_reunion() {
    // Sight as short as may be, so that a few steps lead out of it.
    let mut tuning = SurfaceTuning::for_radius(64);
    tuning.far_sight_radius = tuning.sight_radius + 1;
    let mut near = generated(7, tuning);
    advance(&mut near, 2 * TICKS_PER_SECOND);
    visible(&near);
    let mut far = near.clone();
    let start = near.observe().player.position;
    let store = frontage(&near, BuildingRole::GeneralStore)[0];
    let hall = frontage(&near, BuildingRole::TownHall)[0];
    let axis = MoveIntent::new((hall.x - store.x).into(), (hall.y - store.y).into());
    far.apply(Command::SetMove(axis)).unwrap();
    let mut hidden = 0;
    let mut different = false;
    let mut reunited_moving = false;
    let turn_back = 5 * TICKS_PER_SECOND;
    for elapsed in (0..2 * turn_back).step_by(MAX_TICKS_PER_ADVANCE as usize) {
        if elapsed == turn_back {
            far.apply(Command::MoveTo(start)).unwrap();
        }
        for _ in 0..MAX_TICKS_PER_ADVANCE {
            assert!(near.advance(TICK_MICROS).is_empty());
        }
        far.advance(MAX_TICKS_PER_ADVANCE * TICK_MICROS);
        assert_eq!(near.observe().tick, far.observe().tick);
        let current = near.objects().residents.into_iter().next();
        match far.objects().residents.into_iter().next() {
            None => {
                hidden += 1;
                different |= current.is_some();
            }
            // Near enough to know them by name, and met anew.
            Some(mut r) => {
                assert!(r.visible);
                let moves = r.velocity != Velocity::default();
                if hidden > 0 && moves && !r.name.is_empty() {
                    let current = current.unwrap();
                    assert_ne!(current.observed_id, r.observed_id);
                    r.observed_id = current.observed_id;
                    assert_eq!(current, r);
                    reunited_moving = true;
                    break;
                }
            }
        }
    }
    assert!(
        hidden > 1 && different && reunited_moving,
        "hidden={hidden} different={different} reunited={reunited_moving}"
    );
}

/// Someone at `home` who works at `store`: departure, dwell, day and retry in seconds.
fn commuter(home: Pos, store: Pos, times: [u32; 4]) -> resident::Placement {
    let [departure, dwell, day, retry] = times.map(|s| s.try_into().unwrap());
    resident::Placement {
        commute: Some(resident::Commute {
            store: resident::Point {
                x: store.x,
                y: store.y,
            },
            schedule: resident::Schedule {
                departure_seconds: departure,
                dwell_seconds: dwell,
                day_seconds: day,
                retry_seconds: retry,
            },
        }),
        ..fixture::resident(1, (home.x, home.y), "人")
    }
}

fn scenario(times: [u32; 4], store: Pos) -> World {
    let area = fixture::frontier();
    let home = area.start().center();
    World::from_definitions(area, 7, "", &[commuter(home, store, times)]).unwrap()
}

#[test]
fn runtime_timing_repeats_without_skipping_pause_or_replaying_arrivals() {
    let home = fixture::frontier().start().center();
    let store = Pos {
        x: home.x + UNITS_PER_TILE,
        y: home.y,
    };
    let mut world = scenario([2, 1, 6, 1], store);
    let mut control = world.clone();
    let mut stops = vec![];
    let mut previous = home;
    for tick in 1..=12 * TICKS_PER_SECOND {
        if tick == 2 * TICKS_PER_SECOND + 7 {
            world.apply(Command::SetPaused(true)).unwrap();
            let frozen = world.clone();
            advance(&mut world, 10 * TICKS_PER_SECOND);
            assert_eq!(world, frozen);
            world.apply(Command::SetPaused(false)).unwrap();
        }
        assert!(world.advance(TICK_MICROS).is_empty());
        let now = visible(&world).position;
        if now != previous && (now == store || now == home) {
            stops.push((tick, now));
        }
        if tick < 2 * TICKS_PER_SECOND {
            assert_eq!(now, home);
        }
        if tick == 2 * TICKS_PER_SECOND {
            assert_ne!(now, home);
        }
        previous = now;
    }
    advance(&mut control, 12 * TICKS_PER_SECOND);
    assert_eq!(control, world);
    assert_eq!(stops.len(), 4);
    assert_eq!(stops[0].1, store);
    assert_eq!(stops[1].1, home);
    for i in 0..2 {
        assert_eq!(
            stops[i + 2],
            (stops[i].0 + 6 * TICKS_PER_SECOND, stops[i].1)
        );
    }
}

#[test]
fn blocked_goal_is_not_an_arrival_and_recovery_walks_home() {
    // A wall in the frontier. Shared movement ends at an alternate stop.
    let wall = Cell::new(4, 32);
    assert!(!fixture::frontier().walkable(wall));
    let mut world = scenario([1, 1, 10, 1], wall.center());
    let home = visible(&world).position;
    advance(&mut world, 4 * TICKS_PER_SECOND);
    let stopped = visible(&world).position;
    assert_ne!(stopped, home);
    assert_ne!(stopped, wall.center());
    for _ in 4 * TICKS_PER_SECOND + 1..11 * TICKS_PER_SECOND {
        assert!(world.advance(TICK_MICROS).is_empty());
        assert_eq!(visible(&world).position, stopped);
    }
    world.advance(TICK_MICROS);
    let returning = visible(&world).position;
    assert_ne!(returning, stopped);
    assert_ne!(returning, home);
    advance(&mut world, 3 * TICKS_PER_SECOND);
    assert_eq!(visible(&world).position, home);
}

#[test]
fn interruption_requests_only_one_retry_per_leg() {
    use goccha_residents::{Phase, Turn, plan};
    let mut routine = waiting((0, 0), 1, 100);
    let mut requests = Vec::new();
    for tick in 1..=101 {
        let position = if tick == 1 { (0, 0) } else { (1, 0) };
        if let Some(change) = plan(Turn {
            routine: &routine,
            tick,
            position,
        }) {
            routine = change.routine;
            if let Some(goal) = change.destination {
                requests.push((tick, goal));
            }
        }
        if tick == 100 {
            let phase = routine.round.as_ref().unwrap().phase;
            assert_eq!(phase, Phase::Blocked { since: 8 });
        }
    }
    assert_eq!(requests, [(1, (10, 0)), (5, (10, 0)), (101, (0, 0))]);
}

#[test]
fn every_halt_on_the_way_gets_its_own_new_order() {
    use goccha_residents::{Turn, plan};
    for halts in 1..=8 {
        let mut routine = waiting((0, 0), 1, 1000);
        let mut x = 0;
        let mut requests = Vec::new();
        // One step, then long enough in one place for the order but not to give up.
        for tick in 1..=halts * 5 {
            let change = plan(Turn {
                routine: &routine,
                tick,
                position: (x, 0),
            });
            if let Some(change) = change {
                routine = change.routine;
                requests.extend(change.destination.map(|goal| (tick, goal)));
            }
            x += i32::from(tick % 5 == 1);
        }
        let expected = [1].into_iter().chain((0..halts).map(|n| 5 * n + 5));
        assert!(
            requests
                .into_iter()
                .eq(expected.map(|tick| (tick, (10, 0))))
        );
    }
}

/// Someone at home who sets out for (10, 0) every day.
fn waiting(end: (i32, i32), departure_tick: u64, day: u64) -> goccha_residents::Routine {
    use goccha_residents::{Daily, Phase, Round, Routine, Stop};
    Routine {
        name: "人".into(),
        round: Some(Round {
            stops: vec![Stop {
                place: (10, 0),
                stay_ticks: 5,
            }],
            end,
            daily: Some(Daily {
                departure_tick,
                day_ticks: day.try_into().unwrap(),
            }),
            retry_ticks: 3,
            at: 1,
            arrived_at: Some(0),
            phase: Phase::Standing,
        }),
    }
}

#[test]
fn a_late_start_keeps_the_next_departure_on_the_daily_schedule() {
    use goccha_residents::{Turn, plan};
    let mut checked = 0;
    for (first, day) in [(10, 100), (1, 7), (250, 1000), (63, 64)] {
        let starts = [
            first,
            first + 1,
            first + day / 2,
            first + day - 1,
            first + day,
            first + day + 1,
            first + 2 * day + day / 3,
            first + 10_000 * day - 1,
        ];
        for tick in starts {
            let routine = waiting((0, 0), first, day);
            let change = plan(Turn {
                routine: &routine,
                tick,
                position: (0, 0),
            })
            .unwrap();
            // The earliest slot of the original schedule after this start: a
            // late start neither shifts the schedule nor replays missed days.
            let next = (0..)
                .map(|k| first + k * day)
                .find(|&slot| slot > tick)
                .unwrap();
            let case = format!("first {first}, day {day}, started at {tick}");
            let daily = change.routine.round.unwrap().daily.unwrap();
            assert_eq!(daily.departure_tick, next, "{case}");
            assert_eq!(change.destination, Some((10, 0)), "{case}");
            checked += 1;
        }
    }
    assert_eq!(checked, 32);
}

#[test]
fn someone_moved_from_home_goes_back_until_it_is_time_to_leave() {
    use goccha_residents::{Turn, plan};
    let routine = waiting((0, 0), 10, 100);
    let turn = |tick, position| {
        plan(Turn {
            routine: &routine,
            tick,
            position,
        })
    };
    assert!(turn(9, (0, 0)).is_none());
    assert_eq!(turn(9, (3, 0)).unwrap().destination, Some((0, 0)));
    for position in [(0, 0), (3, 0)] {
        let change = turn(10, position).unwrap();
        assert_eq!(change.destination, Some((10, 0)));
        assert_eq!(change.routine.round.unwrap().end, (0, 0));
    }
}

#[test]
fn unseen_commute_is_private_and_one_without_a_commute_stays() {
    let area = fixture::frontier();
    let start = area.start().center();
    // Behind the houses.
    let far = Cell::new(4, 28).center();
    let store = Pos {
        x: far.x - UNITS_PER_TILE,
        y: far.y,
    };
    let rows = [commuter(far, store, [1, 1, 8, 1])];
    let mut moving = World::from_definitions(area.clone(), 7, "", &rows).unwrap();
    let mut empty = World::new(area.clone(), 7);
    let standing = fixture::resident(1, (start.x, start.y), "人");
    let mut still = World::from_definitions(area, 7, "", &[standing]).unwrap();
    for _ in 0..6 * TICKS_PER_SECOND {
        assert_eq!(moving.advance(TICK_MICROS), empty.advance(TICK_MICROS));
        assert_eq!(moving.observe(), empty.observe());
        assert_eq!(moving.objects(), empty.objects());
        assert!(moving.objects().residents.is_empty());
        still.advance(TICK_MICROS);
        assert_eq!(visible(&still).position, start);
    }
}

#[test]
fn commutes_reject_a_store_outside_the_addressable_range_on_either_axis_alone() {
    let area = fixture::frontier();
    let home = area.start().center();
    let size = World::new(area.clone(), 7).area_size();
    let world = |x: i32, y: i32| {
        let row = commuter(home, Pos { x, y }, [1, 1, 8, 1]);
        World::from_definitions(area.clone(), 7, "", &[row])
    };
    // Twin: both far corners of this land are accepted, walkable or not.
    let corner = (size.x * UNITS_PER_TILE - 1, size.y * UNITS_PER_TILE - 1);
    for (x, y) in [(0, 0), corner] {
        assert!(world(x, y).is_ok(), "store {x},{y}");
    }
    // Positions address at most MAX_AREA_SIDE tiles on each axis, and one
    // axis in range never excuses the other.
    let past = MAX_AREA_SIDE * UNITS_PER_TILE;
    for (x, y) in [
        (past, home.y),
        (home.x, past),
        (-1, home.y),
        (home.x, -1),
        (past, past),
        (-1, -1),
    ] {
        let Some(DefinitionError::Resident(0, fault)) = world(x, y).err() else {
            panic!("store {x},{y}");
        };
        assert_eq!(fault.field, "commute.store");
    }
}
