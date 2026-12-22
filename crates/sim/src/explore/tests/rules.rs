//! Rules that hold on any area. Every test runs on each of `worlds()` and
//! derives places and routes from the area it is given, never from the
//! fixture's layout.

use std::collections::{BTreeMap, BTreeSet};

use super::super::*;
use super::support::*;

fn each_world(test: impl Fn(&str, &Area)) {
    for (name, area) in worlds() {
        test(name, &area);
    }
}

#[test]
fn rejected_commands_change_neither_state_nor_time() {
    each_world(|name, area| {
        let mut world = World::new(area.clone(), SEED);
        world
            .apply(Command::SetMove(MoveIntent::new(FULL, 0)))
            .unwrap();
        world
            .apply(Command::SetTimeScale { num: 1, den: 2 })
            .unwrap();
        world.advance(TICK_MICROS * 6 + 5);
        world.apply(Command::SetPaused(true)).unwrap();
        let before = world.clone();
        for (num, den) in [(0, 1), (2, 1), (1, 0), (1, 1_000_001), (u32::MAX, u32::MAX)] {
            assert_eq!(
                world.apply(Command::SetTimeScale { num, den }),
                Err(Rejected::TimeScaleOutOfRange),
                "{name} {num}/{den}"
            );
            assert_eq!(
                world, before,
                "{name}: a rejected command changed the world"
            );
        }
        // Time still runs as before the rejections: paused, then half speed.
        world.advance(TICK_MICROS * 4);
        assert_eq!(world, before, "{name}: still paused");
        world.apply(Command::SetPaused(false)).unwrap();
        world.advance(TICK_MICROS * 2);
        assert_eq!(
            world.observe().tick,
            before.observe().tick + 1,
            "{name}: half speed"
        );
        // The accepted twin takes effect.
        assert_eq!(
            world.apply(Command::SetTimeScale { num: 1, den: 4 }),
            Ok(())
        );
        assert_eq!(world.observe().time_scale, TimeScale::new(1, 4).unwrap());
    });
}

#[test]
fn a_move_given_while_paused_runs_after_resuming() {
    each_world(|name, area| {
        let mut world = World::new(area.clone(), SEED);
        world.apply(Command::SetPaused(true)).unwrap();
        world
            .apply(Command::SetMove(MoveIntent::new(0, -FULL)))
            .unwrap();
        let paused = world.clone();
        let seen = world.observe();
        assert_eq!(
            seen.player.intent,
            MoveIntent::new(0, -FULL),
            "{name}: kept"
        );
        for delta in frame_deltas(144, 2) {
            assert!(world.advance(delta).is_empty());
            assert_eq!(world.observe(), seen);
            assert!(world.land_since(seen.land_revision).is_empty());
        }
        world.advance(u64::MAX);
        assert_eq!(world, paused, "{name}: time passed while paused");

        world.apply(Command::SetPaused(false)).unwrap();
        world.advance(TICK_MICROS * 8);
        let resumed = world.observe();
        assert_eq!(resumed.tick, seen.tick + 8, "{name}");
        assert!(
            resumed.player.position.y < seen.player.position.y,
            "{name}: moved north"
        );
    });
}

#[test]
fn same_inputs_give_the_same_frames() {
    each_world(|name, area| {
        for inputs in [record(area, &route_to_entrance(area)), wander(3, 50)] {
            let first = replay(&mut World::new(area.clone(), SEED), &inputs);
            let second = replay(&mut World::new(area.clone(), SEED), &inputs);
            assert!(first == second, "{name}: replay diverged");
        }
    });
}

#[test]
fn slicing_time_differently_gives_the_same_result() {
    each_world(|name, area| {
        let route = route_to_entrance(area);
        for base in [record(area, &route[..route.len().min(25)]), wander(11, 30)] {
            let expected = at_commands(area, &base);
            for pieces in [
                &[1_u64, 7, 9_999][..],
                &[TICK_MICROS * MAX_TICKS_PER_ADVANCE],
                &[15_624, 15_626, 3],
            ] {
                assert!(
                    at_commands(area, &reslice(&base, pieces)) == expected,
                    "{name} {pieces:?}"
                );
            }
        }
    });
}

#[test]
fn slowed_time_is_exact_and_slice_independent() {
    each_world(|name, area| {
        let mut base = vec![Input::Command(Command::SetTimeScale { num: 1, den: 3 })];
        base.extend(wander(5, 25).into_iter().map(|input| match input {
            Input::Advance(micros) => Input::Advance(micros * 3),
            other => other,
        }));
        let normal = at_commands(area, &wander(5, 25));
        let slowed = at_commands(area, &base);
        // A third of the speed over three times the real time: same walk.
        let (n, s) = (&normal.last().unwrap().0, &slowed.last().unwrap().0);
        assert_eq!((n.tick, &n.player), (s.tick, &s.player), "{name}");
        for pieces in [&[1_u64, 2, 99_999][..], &[46_874, 46_876]] {
            assert!(
                at_commands(area, &reslice(&base, pieces)) == slowed,
                "{name}"
            );
        }
        let mut world = World::new(area.clone(), SEED);
        world
            .apply(Command::SetTimeScale { num: 1, den: 3 })
            .unwrap();
        for _ in 0..4 {
            world.advance(250_000);
        }
        // 1/3 s simulated is 21 whole ticks of 1/64 s (21.33...).
        assert_eq!(world.observe().tick, 21, "{name}");
    });
}

#[test]
fn rendering_frame_rate_does_not_change_the_world() {
    each_world(|name, area| {
        let run = |fps| {
            let mut world = World::new(area.clone(), SEED);
            world
                .apply(Command::SetMove(MoveIntent::new(700, -300)))
                .unwrap();
            let mut seen = Vec::new();
            for delta in frame_deltas(fps, 3) {
                world.advance(delta);
                seen.push(world.observe());
            }
            seen.dedup_by_key(|o| o.tick);
            (seen, world.land_since(0))
        };
        let (reference, land) = run(60);
        assert_eq!(reference.last().unwrap().tick, 3 * TICKS_PER_SECOND);
        for fps in [24, 30, 144, 240] {
            let (other, other_land) = run(fps);
            for o in &other {
                if let Some(r) = reference.iter().find(|r| r.tick == o.tick) {
                    assert_eq!(r, o, "{name} fps {fps}");
                }
            }
            assert_eq!(other.last(), reference.last(), "{name} fps {fps}");
            assert_eq!(other_land, land, "{name} fps {fps}");
        }
    });
}

#[test]
fn advance_runs_a_bounded_number_of_ticks() {
    each_world(|name, area| {
        let mut world = World::new(area.clone(), SEED);
        let tick = |w: &World| w.observe().tick;
        world.advance(u64::MAX);
        assert_eq!(tick(&world), MAX_TICKS_PER_ADVANCE, "{name}");
        // Time beyond the bound is dropped, not owed.
        world.advance(TICK_MICROS);
        assert_eq!(tick(&world), MAX_TICKS_PER_ADVANCE + 1);
        world.advance(TICK_MICROS * (MAX_TICKS_PER_ADVANCE + 5) + 7);
        assert_eq!(tick(&world), 2 * MAX_TICKS_PER_ADVANCE + 1);
        world.advance(TICK_MICROS - 1);
        assert_eq!(tick(&world), 2 * MAX_TICKS_PER_ADVANCE + 1);
        // Up to the bound, nothing is dropped.
        world.advance(1);
        world.advance(TICK_MICROS * MAX_TICKS_PER_ADVANCE - 1);
        assert_eq!(tick(&world), 3 * MAX_TICKS_PER_ADVANCE + 1);

        world
            .apply(Command::SetTimeScale {
                num: 1,
                den: 1_000_000,
            })
            .unwrap();
        world.advance(u64::MAX);
        assert_eq!(tick(&world), 4 * MAX_TICKS_PER_ADVANCE + 1);
    });
}

#[test]
fn movement_goes_at_any_angle_and_diagonals_are_not_faster() {
    each_world(|name, area| {
        let spot = open_spot(area);
        let origin = spot.center();
        // 2.4 m/s for 25 ticks of 1/64 s is 937.5 mm = 960 units exactly,
        // and 0.6 and 0.8 of it are whole units too.
        let ticks = 25;
        for (x, y, dx, dy) in [
            (FULL, 0, 960, 0),
            (0, -FULL, 0, -960),
            (-FULL, 0, -960, 0),
            (600, 800, 576, 768),
            (-800, 600, -768, 576),
            (3000, -4000, 576, -768),
            (300, 400, 288, 384),
        ] {
            let mut world = World::new(restart(area, spot), SEED);
            world
                .apply(Command::SetMove(MoveIntent::new(x, y)))
                .unwrap();
            advance_ticks(&mut world, ticks);
            let player = world.observe().player;
            let moved = (player.position.x - origin.x, player.position.y - origin.y);
            assert_eq!(moved, (dx, dy), "{name} intent {x},{y}");
            assert_eq!(player.facing, MoveIntent::new(x, y));
        }
        // Tiny inputs still move: the remainder is carried, not dropped.
        let mut world = World::new(restart(area, spot), SEED);
        world
            .apply(Command::SetMove(MoveIntent::new(1, 0)))
            .unwrap();
        advance_ticks(&mut world, 1000);
        // 1000 ticks * 0.001 * 2.4 m/s / 64 = 37.5 mm = 38.4 units.
        assert_eq!(world.observe().player.position.x - origin.x, 38, "{name}");
    });
    let length = |m: MoveIntent| (i64::from(m.x()).pow(2) + i64::from(m.y()).pow(2)).isqrt();
    assert_eq!(length(MoveIntent::new(30_000, 40_000)), FULL);
    assert_eq!(MoveIntent::new(30_000, 40_000), MoveIntent::new(600, 800));
    assert_eq!(MoveIntent::new(i64::MAX, 0), MoveIntent::new(FULL, 0));
}

/// A walkable cell with blocked ground directly north and north-east and
/// two walkable cells to the east, as a wall to slide along.
fn wall_spot(area: &Area) -> Cell {
    all_cells(area)
        .find(|c| {
            let at = |dx, dy| area.walkable(Cell::new(c.x + dx, c.y + dy));
            at(0, 0)
                && at(1, 0)
                && at(2, 0)
                && at(-1, 0)
                && at(0, 1)
                && at(1, 1)
                && at(2, 1)
                && !at(0, -1)
                && !at(1, -1)
                && !at(2, -1)
        })
        .expect("every test world has a straight wall")
}

#[test]
fn blocked_movement_stops_flush_and_slides_along_the_obstacle() {
    each_world(|name, area| {
        let spot = wall_spot(area);
        // The body touches the wall when its centre is one radius away.
        let flush = spot.y * UNITS_PER_TILE + BODY_RADIUS_UNITS;
        let push = |x, y| {
            let mut world = World::new(restart(area, spot), SEED);
            world
                .apply(Command::SetMove(MoveIntent::new(x, y)))
                .unwrap();
            advance_ticks(&mut world, 20);
            world.observe().player.position
        };
        let straight = push(0, -FULL);
        assert_eq!(
            straight,
            Pos {
                x: spot.center().x,
                y: flush
            },
            "{name}"
        );
        let slanted = push(600, -800);
        assert_eq!(slanted.y, flush, "{name}");
        // 20 ticks at 0.6 of full speed east: 20 * 0.6 * 38.4 = 460.8 units.
        assert_eq!(slanted.x - spot.center().x, 460, "{name}: slides east");
    });
}

/// Points around the body's rim and its centre.
fn body_points(p: Pos) -> Vec<Pos> {
    let r = BODY_RADIUS_UNITS - 1;
    let d = r * 7 / 10;
    [
        (0, 0),
        (r, 0),
        (-r, 0),
        (0, r),
        (0, -r),
        (d, d),
        (d, -d),
        (-d, d),
        (-d, -d),
    ]
    .iter()
    .map(|&(dx, dy)| Pos {
        x: p.x + dx,
        y: p.y + dy,
    })
    .collect()
}

#[test]
fn the_body_never_stands_on_blocked_ground_or_cliffs() {
    each_world(|name, area| {
        let mut frames_checked = 0;
        for inputs in [
            wander(1, 60),
            wander(2, 60),
            record(area, &route_to_entrance(area)),
        ] {
            // One tick per frame, so the body moves straight between them.
            let (frames, _) = replay(&mut World::new(area.clone(), SEED), &one_tick_each(&inputs));
            let positions: Vec<Pos> = frames
                .iter()
                .map(|f| f.observation.player.position)
                .collect();
            for &at in &positions {
                for point in body_points(at) {
                    assert!(standable(area, point.cell()), "{name} at {point:?}");
                }
            }
            assert_swept_clear(area, &positions, name);
            frames_checked += frames.len();
        }
        assert!(frames_checked > 1000, "{name}: {frames_checked} frames");
    });
}

#[test]
fn slopes_are_climbed_and_cliffs_are_not() {
    each_world(|name, area| {
        // Positive: the highest ground reachable on foot is reached, and the
        // reported elevation at a tile centre is the mean of its NW and SE
        // corners (the centre lies on the dividing diagonal).
        let start = area.start();
        let reachable = reachable(area, start);
        let top = *reachable
            .iter()
            .max_by_key(|c| {
                let k = area.corners(**c).unwrap();
                (u32::from(k.nw) + u32::from(k.se), -c.y, -c.x)
            })
            .unwrap();
        let mut world = World::new(area.clone(), SEED);
        let start_elevation = world.observe().player.elevation;
        walk(&mut world, &path(area, start, top).unwrap(), 20_000);
        let player = world.observe().player;
        let k = area.corners(top).unwrap();
        assert_eq!(player.cell, top, "{name}");
        assert_eq!(
            player.elevation,
            (i32::from(k.nw) + i32::from(k.se)) * ELEVATION_UNITS_PER_STEP / 2,
            "{name}"
        );
        assert!(player.elevation > start_elevation, "{name}: climbed");

        // Negative: walkable ground over a cliff edge is never entered.
        let cliffs: BTreeSet<Cell> = all_cells(area)
            .filter(|c| {
                let tile = area.tile(*c).unwrap();
                let blocked_otherwise =
                    !tile.ground.walkable() || tile.feature.is_some_and(Feature::blocks_walking);
                area.corners(*c).unwrap().cliff() && !blocked_otherwise
            })
            .collect();
        assert!(!cliffs.is_empty(), "{name} has a grass cliff to test");
        for &cliff in cliffs.iter().take(4) {
            let Some(beside) = reachable
                .iter()
                .copied()
                .find(|c| c.distance_squared(cliff) == 1)
            else {
                continue;
            };
            let mut world = World::new(restart(area, beside), SEED);
            let toward = (
                i64::from(cliff.x - beside.x) * FULL,
                i64::from(cliff.y - beside.y) * FULL,
            );
            world
                .apply(Command::SetMove(MoveIntent::new(toward.0, toward.1)))
                .unwrap();
            advance_ticks(&mut world, 64);
            assert_eq!(
                world.observe().player.cell,
                beside,
                "{name}: crossed into cliff {cliff:?}"
            );
        }
    });
}

#[test]
fn elevation_follows_the_two_triangles_of_each_tile() {
    each_world(|name, area| {
        for cell in all_cells(area) {
            let k = area.corners(cell).unwrap();
            let [nw, ne, sw, se] =
                [k.nw, k.ne, k.sw, k.se].map(|h| i32::from(h) * ELEVATION_UNITS_PER_STEP);
            let origin = Pos {
                x: cell.x * UNITS_PER_TILE,
                y: cell.y * UNITS_PER_TILE,
            };
            let at = |u: i32, v: i32| {
                area.elevation(Pos {
                    x: origin.x + u,
                    y: origin.y + v,
                })
                .unwrap()
            };
            let t = UNITS_PER_TILE;
            assert_eq!(at(0, 0), nw, "{name} {cell:?}");
            // Along the north and west edges the height runs straight.
            assert_eq!(at(t / 2, 0), (nw + ne) / 2, "{name} {cell:?}");
            assert_eq!(at(0, t / 2), (nw + sw) / 2, "{name} {cell:?}");
            // Inside, each triangle is the plane through its three corners:
            // barycentric weights (1/4, 1/2, 1/4) at these points.
            assert_eq!(
                at(3 * t / 4, t / 4),
                (nw + 2 * ne + se) / 4,
                "{name} {cell:?}"
            );
            assert_eq!(
                at(t / 4, 3 * t / 4),
                (nw + 2 * sw + se) / 4,
                "{name} {cell:?}"
            );
            assert_eq!(at(t / 2, t / 2), (nw + se) / 2, "{name} {cell:?}");
        }
    });
}

#[test]
fn walking_to_a_noticed_entrance_reports_arrival() {
    each_world(|name, area| {
        let target = entrance(area);
        let inputs = record(area, &route_to_entrance(area));
        let (frames, events) = replay(&mut World::new(area.clone(), SEED), &inputs);
        let last = &frames.last().unwrap().observation;
        let seen = last.entities.iter().find(|e| e.id == target.id).unwrap();
        assert!(seen.visible, "{name}");
        assert_eq!(last.player.cell, target.position.cell(), "{name}");
        let arrivals: Vec<_> = events
            .iter()
            .filter(|e| matches!(e, Event::Arrived { entity, .. } if *entity == target.id))
            .collect();
        assert_eq!(arrivals.len(), 1, "{name}");
        // Reported in the tick that entered the cell, with that tick.
        let inputs = one_tick_each(&inputs);
        let mut world = World::new(area.clone(), SEED);
        for input in inputs {
            let events = apply(&mut world, input);
            let o = world.observe();
            if o.player.cell == target.position.cell() {
                assert_eq!(
                    events,
                    [Event::Arrived {
                        entity: target.id,
                        tick: o.tick
                    }],
                    "{name}"
                );
                return;
            }
            assert!(events.is_empty(), "{name}: {events:?} at tick {}", o.tick);
        }
        panic!("{name}: never entered the entrance's cell");
    });
}

#[test]
fn stop_halts_where_the_body_is_and_keeps_its_facing() {
    each_world(|name, area| {
        let spot = open_spot(area);
        let area = restart(area, spot);
        let goal = Pos {
            x: spot.center().x + UNITS_PER_TILE,
            y: spot.center().y + UNITS_PER_TILE,
        };
        let mut world = World::new(area.clone(), SEED);
        world.apply(Command::MoveTo(goal)).unwrap();
        advance_ticks(&mut world, 5);
        let before = world.observe().player;
        world.apply(Command::Stop).unwrap();
        advance_ticks(&mut world, 10);
        let after = world.observe().player;
        assert_eq!(after.position, before.position, "{name}: kept going");
        assert_eq!(after.facing, before.facing, "{name}: facing lost");
        assert_ne!(after.facing, MoveIntent::new(0, -1000), "{name}");
        assert_eq!(after.destination, None, "{name}");
        // A held move after it goes on from there at walking speed.
        world
            .apply(Command::SetMove(MoveIntent::new(0, 1000)))
            .unwrap();
        let mut positions = vec![after.position];
        for _ in 0..10 {
            world.advance(TICK_MICROS);
            positions.push(world.observe().player.position);
        }
        assert_walking_speed(&positions, 10, name);
        let (dx, dy) = (
            positions[10].x - after.position.x,
            positions[10].y - after.position.y,
        );
        assert!(dx.abs() <= 1, "{name}: {dx}");
        assert!((383..=385).contains(&dy), "{name}: {dy}");
    });
}

#[test]
fn land_revision_lets_a_client_skip_unchanged_land() {
    each_world(|name, area| {
        let mut world = World::new(area.clone(), SEED);
        let start = world.observe().land_revision;
        assert!(start > 0 && !world.land_since(0).is_empty(), "{name}");
        advance_ticks(&mut world, 100);
        assert_eq!(
            world.observe().land_revision,
            start,
            "{name}: standing still"
        );
        assert!(world.land_since(start).is_empty());
        // Positive twin: entering a new cell reports only the change.
        let route = route_to_entrance(area);
        walk(&mut world, &route[..2], 1_000);
        let changed = world.land_since(start);
        assert!(world.observe().land_revision > start, "{name}");
        assert!(
            !changed.is_empty() && changed.len() < world.land_since(0).len(),
            "{name}"
        );
        // A client that skipped revisions gets every change since the one
        // it holds, as the latest entry for each tile.
        let mut held: BTreeMap<Cell, LandView> = world
            .land_since(0)
            .into_iter()
            .map(|l| (l.cell, l))
            .collect();
        let first = world.observe().land_revision;
        let mut revisions = vec![first];
        for step in route.windows(2).skip(1).take(6) {
            walk(&mut world, step, 1_000);
            revisions.push(world.observe().land_revision);
        }
        assert!(
            revisions.windows(2).filter(|w| w[0] < w[1]).count() >= 3,
            "{name}"
        );
        let skipped: BTreeMap<Cell, LandView> = world
            .land_since(first)
            .into_iter()
            .map(|l| (l.cell, l))
            .collect();
        let everything: BTreeMap<Cell, LandView> = world
            .land_since(0)
            .into_iter()
            .map(|l| (l.cell, l))
            .collect();
        for (cell, entry) in &skipped {
            assert_eq!(everything.get(cell), Some(entry), "{name}");
        }
        held.extend(skipped);
        assert_eq!(held, everything, "{name}: skipping revisions lost changes");
    });
}

/// Checks every frame of a whole walk against the sight oracle for the
/// cell the character stands on: exactly what it sees is visible, nothing
/// it never saw is known, remembered entries hold what was last visible,
/// land deltas merge into the known land, and the noticed places are
/// exactly those the oracle saw, with when and where.
fn assert_perception(area: &Area, inputs: &[Input]) -> usize {
    // At most one tick per input, so every tick is checked.
    let inputs = one_tick_each(inputs);
    let inputs = &inputs[..];
    let (frames, _) = replay(&mut World::new(area.clone(), SEED), inputs);
    let mut world = World::new(area.clone(), SEED);
    let mut possible: BTreeSet<Cell> = BTreeSet::new();
    let mut known: BTreeMap<Cell, LandView> = BTreeMap::new();
    let mut last_visible: BTreeMap<Cell, (Tile, Corners)> = BTreeMap::new();
    let mut revision = 0;
    let mut previous = None;
    let mut must_seen = 0;
    let mut noticed: BTreeMap<EntityId, (EntityKind, Pos, u64)> = BTreeMap::new();
    let mut seen_now: BTreeMap<EntityId, bool> = BTreeMap::new();
    let mut cache: BTreeMap<Cell, (BTreeSet<Cell>, BTreeSet<Cell>)> = BTreeMap::new();
    let mut sight_from = |here: Cell| {
        cache
            .entry(here)
            .or_insert_with(|| (seen_in_detail(area, here), silhouettes(area, here)))
            .clone()
    };
    for (i, f) in frames.iter().enumerate() {
        if i > 0 {
            apply(&mut world, inputs[i - 1]);
        }
        let o = &f.observation;
        let here = o.player.cell;
        let moved = previous != Some(here);
        previous = Some(here);
        // Every place seen in detail is noticed; a landmark also by its
        // silhouette. Listed by id with where and when it was last seen.
        let (detail, far) = sight_from(here);
        for place in area.places() {
            let cell = place.position.cell();
            let now = detail.contains(&cell)
                || (place.kind == EntityKind::Landmark && far.contains(&cell));
            if now {
                noticed.insert(place.id, (place.kind, place.position, o.tick));
            }
            if let Some(memory) = noticed.get_mut(&place.id) {
                memory.2 = if now { o.tick } else { memory.2 };
            }
            seen_now.insert(place.id, now);
        }
        let expected: Vec<EntityView> = noticed
            .iter()
            .map(|(&id, &(kind, position, last_seen_tick))| EntityView {
                detail: None,
                id,
                kind,
                position,
                cell: position.cell(),
                visible: seen_now[&id],
                last_seen_tick,
            })
            .collect();
        assert_eq!(o.entities, expected, "tick {}", o.tick);
        assert_eq!(
            f.land.is_empty(),
            o.land_revision == revision,
            "tick {}",
            o.tick
        );
        revision = o.land_revision;
        for l in &f.land {
            known.insert(l.cell, *l);
        }
        if !f.land.is_empty() || i + 1 == frames.len() {
            let reported: BTreeMap<_, _> = world
                .land_since(0)
                .into_iter()
                .map(|l| (l.cell, l))
                .collect();
            assert!(reported == known, "tick {}: deltas do not merge", o.tick);
        }
        if !moved && f.land.is_empty() {
            continue;
        }
        let (detail, far) = sight_from(here);
        let expected: BTreeSet<Cell> = detail.union(&far).copied().collect();
        possible.extend(expected.iter().copied());
        must_seen += expected.len();
        for cell in all_cells(area) {
            assert_eq!(
                known.get(&cell).is_some_and(|l| l.visible),
                expected.contains(&cell),
                "tick {} sight of {cell:?}",
                o.tick
            );
        }
        for l in known.values() {
            assert!(
                possible.contains(&l.cell),
                "tick {} leaked {:?}",
                o.tick,
                l.cell
            );
            if l.visible {
                assert_eq!(Some(l.tile), area.tile(l.cell));
                assert_eq!(Some(l.corners), area.corners(l.cell));
                last_visible.insert(l.cell, (l.tile, l.corners));
            } else {
                assert_eq!(last_visible.get(&l.cell), Some(&(l.tile, l.corners)));
            }
        }
    }
    must_seen
}

#[test]
fn walks_reveal_exactly_what_the_character_could_see() {
    each_world(|name, area| {
        let mut checked = 0;
        checked += assert_perception(area, &record(area, &route_to_entrance(area)));
        for seed in [1, 2] {
            checked += assert_perception(area, &wander(seed, 30));
        }
        assert!(checked > 1000, "{name}: only {checked} must-see checks ran");
    });
}

#[test]
fn remembered_land_keeps_what_was_seen_until_seen_again() {
    each_world(|name, area| {
        let mut world = World::new(area.clone(), SEED);
        let start = area.start();
        let route = route_to_entrance(area);
        let far = route
            .iter()
            .copied()
            .find(|c| c.distance_squared(start) > i64::from(SIGHT_RADIUS + 1).pow(2))
            .expect("the route leaves the start's sight");
        let watched = start;
        let entry = |w: &World| {
            w.land_since(0)
                .into_iter()
                .find(|l| l.cell == watched)
                .unwrap()
        };
        let original = entry(&world);
        assert!(original.visible);

        let there: Vec<_> = route
            .iter()
            .copied()
            .take_while(|c| *c != far)
            .chain([far])
            .collect();
        walk(&mut world, &there, 20_000);
        let changed = Tile {
            ground: Ground::Stone,
            feature: Some(Feature::Entrance),
        };
        world.area_mut().set_tile(watched, changed);
        // Ticks pass while the change is out of sight.
        world.apply(Command::SetPaused(false)).unwrap();
        advance_ticks(&mut world, 3);
        assert!(
            world.observe().player.cell.distance_squared(watched) > i64::from(SIGHT_RADIUS).pow(2),
            "{name}: the watched tile came into sight"
        );
        let remembered = entry(&world);
        assert!(!remembered.visible, "{name}");
        assert_eq!(
            remembered.tile, original.tile,
            "{name}: refreshed from truth"
        );

        let back: Vec<_> = there.iter().rev().copied().collect();
        walk(&mut world, &back, 20_000);
        let refreshed = entry(&world);
        assert!(refreshed.visible, "{name}");
        assert_eq!(refreshed.tile, changed, "{name}: seen again");
    });
}

#[test]
fn remembered_entities_keep_their_last_seen_position() {
    each_world(|name, area| {
        let target = entrance(area);
        let route = route_to_entrance(area);
        let mut world = World::new(area.clone(), SEED);
        walk(&mut world, &route, 20_000);
        let find = |w: &World| {
            w.observe()
                .entities
                .into_iter()
                .find(|e| e.id == target.id)
                .unwrap()
        };
        let seen = find(&world);
        assert!(seen.visible, "{name}");
        let back: Vec<_> = route
            .iter()
            .rev()
            .copied()
            .take_while(|c| {
                c.distance_squared(target.position.cell()) <= i64::from(SIGHT_RADIUS + 1).pow(2)
            })
            .collect();
        let beyond = route[route.len() - back.len() - 1];
        walk(&mut world, &[back, vec![beyond]].concat(), 20_000);
        let remembered = find(&world);
        assert!(!remembered.visible, "{name}");
        assert_eq!(remembered.position, seen.position, "{name}");
        assert!(remembered.last_seen_tick < world.observe().tick, "{name}");
    });
}

#[test]
fn observing_or_editing_a_snapshot_never_touches_the_world() {
    each_world(|name, area| {
        let mut world = World::new(area.clone(), SEED);
        world.advance(TICK_MICROS * 3);
        let before = world.clone();
        let mut snapshot = world.observe();
        let mut land = world.land_since(0);
        snapshot.entities.clear();
        snapshot.player.position.x += 1;
        land.clear();
        for _ in 0..100 {
            world.observe();
            world.land_since(0);
        }
        assert_eq!(world, before, "{name}");
        // Positive twin: the world still reports what it knows.
        assert_ne!(world.observe(), snapshot, "{name}");
        assert!(!world.land_since(0).is_empty(), "{name}");
        assert!(
            !world.observe().entities.is_empty(),
            "{name}: the landmark is noticed"
        );
    });
}

#[test]
fn sight_passes_a_single_corner_but_not_a_diagonal_squeeze() {
    // Hand-worked scenes: from the start at the top-left corner, (1, 1) is
    // one diagonal step away. Two opaque side cells shut it; one does not.
    // An opaque cell is itself seen.
    let visible = |rows: &[&str], cell: Cell| {
        World::new(build(rows), SEED)
            .land_since(0)
            .iter()
            .any(|l| l.cell == cell && l.visible)
    };
    let squeezed = ["S#...", "#....", ".....", "....."];
    let corner = ["S#...", ".....", ".....", "....."];
    assert!(!visible(&squeezed, Cell::new(1, 1)));
    assert!(!visible(&squeezed, Cell::new(3, 3)));
    assert!(
        visible(&squeezed, Cell::new(1, 0)),
        "the blocker itself is seen"
    );
    assert!(visible(&corner, Cell::new(1, 1)));
    assert!(visible(&corner, Cell::new(3, 3)));
    // Straight behind a blocker is hidden, beside it is not.
    let wall = ["S.#..", ".....", "....."];
    assert!(!visible(&wall, Cell::new(3, 0)));
    assert!(visible(&wall, Cell::new(3, 1)));
}

/// A walkable cell whose north-east neighbour is blocked while everything
/// else from one cell west/south to two cells east/north is walkable.
fn corner_spot(area: &Area) -> Cell {
    all_cells(area)
        .find(|c| {
            (-2..=1).all(|dy| {
                (-1..=2)
                    .all(|dx| area.walkable(Cell::new(c.x + dx, c.y + dy)) != (dx == 1 && dy == -1))
            })
        })
        .expect("every test world has a lone blocked corner")
}

#[test]
fn the_round_body_keeps_its_radius_at_a_corner() {
    each_world(|name, area| {
        let spot = corner_spot(area);
        let blocked = Cell::new(spot.x + 1, spot.y - 1);
        let mut world = World::new(restart(area, spot), SEED);
        world
            .apply(Command::SetMove(MoveIntent::new(600, -800)))
            .unwrap();
        let (x0, y0) = (blocked.x * UNITS_PER_TILE, blocked.y * UNITS_PER_TILE);
        let (x1, y1) = (x0 + UNITS_PER_TILE, y0 + UNITS_PER_TILE);
        let r = i64::from(BODY_RADIUS_UNITS);
        let mut inside_square = false;
        for _ in 0..80 {
            world.advance(TICK_MICROS);
            let p = world.observe().player.position;
            // Distance from the centre to the blocked tile: never closer
            // than the radius...
            let nx = i64::from((x0 - p.x).max(0).max(p.x - x1));
            let ny = i64::from((y0 - p.y).max(0).max(p.y - y1));
            assert!(
                nx * nx + ny * ny >= r * r,
                "{name}: body overlaps {blocked:?} at {p:?}"
            );
            // ...yet closer on both axes than a square body could get.
            inside_square |= nx < r && ny < r;
        }
        assert!(inside_square, "{name}: never reached the corner");
    });
}

#[test]
fn stepping_stones_cross_water_only_and_what_hides_is_never_walked() {
    // Issue #20, finding 4: rock under stepping stones was walkable.
    use Feature::*;
    use Ground::*;
    let flat = Corners {
        nw: 1,
        ne: 1,
        sw: 1,
        se: 1,
    };
    let mut checked = 0;
    for ground in [Grass, Road, Dirt, Water, Rock, Stone] {
        for feature in [
            None,
            Some(Tree),
            Some(House),
            Some(Fence),
            Some(Stones),
            Some(Landmark),
            Some(Entrance),
        ] {
            let tile = Tile { ground, feature };
            let footing = match ground {
                Water => feature == Some(Stones),
                Rock => false,
                _ => true,
            };
            let expected = footing && !matches!(feature, Some(Tree | House | Fence | Landmark));
            assert_eq!(tile.walkable(flat), expected, "{tile:?}");
            assert!(
                !(hides(tile) && tile.walkable(flat)),
                "{tile:?} hides yet is walked"
            );
            checked += 1;
        }
    }
    assert_eq!(checked, 42);
}

fn flat_strip(width: i32) -> Result<Area, AreaError> {
    let grass = Tile {
        ground: Ground::Grass,
        feature: None,
    };
    Area::new(
        width,
        1,
        vec![grass; width as usize],
        vec![1; 2 * (width as usize + 1)],
        Vec::new(),
        Cell::new(width - 2, 0),
    )
}

/// Walks east into the strip's end, then travels to its last tile.
fn run_to_the_far_end(area: Area) -> Pos {
    let last = Pos {
        x: (i64::from(area.width()) * i64::from(UNITS_PER_TILE) - 1).min(i64::from(i32::MAX))
            as i32,
        y: UNITS_PER_TILE / 2,
    };
    let mut world = World::new(area, SEED);
    world
        .apply(Command::SetMove(MoveIntent::new(1000, 0)))
        .unwrap();
    world.advance(TICK_MICROS * 64);
    world.apply(Command::MoveTo(last)).unwrap();
    world.advance(TICK_MICROS * 64);
    world.observe().player.position
}

#[test]
fn areas_too_wide_for_positions_are_refused() {
    // Issue #20, finding 9, and the travel review's finding 7: a
    // 2,097,152 x 1 strip was built, then overflowed walking or planning
    // to its far end.
    if let Ok(area) = flat_strip(2_097_152) {
        run_to_the_far_end(area);
        panic!("built and ran an area wider than the limit");
    }
    assert_eq!(
        flat_strip(MAX_AREA_SIDE + 1).err(),
        Some(AreaError::TooLarge)
    );
    // Twin: the widest allowed strip runs to its far end.
    let end = run_to_the_far_end(flat_strip(MAX_AREA_SIDE).unwrap());
    assert_eq!(end.x, MAX_AREA_SIDE * UNITS_PER_TILE - 512);
}

#[test]
fn move_intents_are_at_most_full_length_for_any_input() {
    // Issue #20, findings 3 and 7: i64::MIN overflowed the length, and
    // (1000, 44) stayed longer than full because the length rounded down.
    let full = i64::from(MOVE_FULL);
    let mut inputs = vec![
        (i64::MIN, i64::MIN),
        (i64::MAX, i64::MIN),
        (i64::MIN, 0),
        (1000, 44),
        (44, -1000),
        (708, 708),
        (1, 0),
        (0, 0),
        (-3, 1000),
    ];
    let mut rng = Lcg(5);
    for _ in 0..2000 {
        let scale = [2_000, 1 << 20, 1 << 62][rng.below(3) as usize];
        let v = |rng: &mut Lcg| rng.below(2 * scale) as i64 - scale as i64;
        inputs.push((v(&mut rng), v(&mut rng)));
    }
    for (x, y) in inputs {
        let m = MoveIntent::new(x, y);
        let (mx, my) = (i128::from(m.x()), i128::from(m.y()));
        let (x, y) = (i128::from(x), i128::from(y));
        assert!(
            mx * mx + my * my <= i128::from(full * full),
            "{x},{y} -> {m:?}"
        );
        let squared = x.unsigned_abs().pow(2) + y.unsigned_abs().pow(2);
        if squared <= (full * full) as u128 {
            assert_eq!((mx, my), (x, y));
        } else {
            // Same direction: same signs, and nearly parallel (each part
            // was cut by less than one unit).
            assert!(mx.signum() == x.signum() || mx == 0, "{x},{y} -> {m:?}");
            assert!(my.signum() == y.signum() || my == 0, "{x},{y} -> {m:?}");
            assert!(
                mx * mx + my * my > i128::from((full - 2) * (full - 2)),
                "{x},{y} -> {m:?}"
            );
        }
    }
    // A full intent held for a second covers at most walking speed.
    let area = build(&["...........", "S..........", "..........."]);
    let mut world = World::new(area, SEED);
    let start = world.observe().player.position;
    world
        .apply(Command::SetMove(MoveIntent::new(1000, 44)))
        .unwrap();
    world.advance(TICK_MICROS * 25);
    let end = world.observe().player.position;
    let (dx, dy) = (i64::from(end.x - start.x), i64::from(end.y - start.y));
    // 25 ticks at 2400 mm/s: 25 * 2400 * 1024 / (1000 * 64) = 960 units.
    assert!(dx * dx + dy * dy <= 960 * 960, "{dx},{dy}");
}

#[test]
fn slicing_a_frame_near_the_bound_preserves_arrival() {
    each_world(|name, area| {
        let start = open_spot(area);
        let area = restart(area, start);
        // 16 ticks cover 614.4 units, 17 cover 652.8.
        let mut goal = start.center();
        goal.x += 652;
        let run = |frames: &[u64]| {
            let mut world = World::new(area.clone(), SEED);
            world.apply(Command::MoveTo(goal)).unwrap();
            let events: Vec<_> = frames.iter().flat_map(|&us| world.advance(us)).collect();
            let seen = world.observe();
            (seen.tick, seen.player.position, events)
        };
        let split = run(&[15_624, 120_000, 120_000, 10_001]);
        let reached = Event::Reached {
            position: goal,
            tick: 17,
        };
        assert_eq!(split, (17, goal, vec![reached]), "{name}");
        assert_eq!(run(&[15_624, 240_000, 10_001]), split, "{name}");
    });
}

#[test]
fn the_bound_drops_fractional_excess_but_keeps_prior_time() {
    each_world(|name, area| {
        let bound = 2 * TICK_MICROS * MAX_TICKS_PER_ADVANCE;
        // At half speed, 3 us carries both a whole and a half microsecond.
        for prior in [0, 3] {
            for frame in [bound, bound + 1, bound + 3, u64::MAX] {
                let mut world = World::new(area.clone(), SEED);
                world
                    .apply(Command::SetTimeScale { num: 1, den: 2 })
                    .unwrap();
                world.advance(prior);
                world.advance(frame);
                let case = format!("{name} prior={prior} frame={frame}");
                assert_eq!(world.observe().tick, MAX_TICKS_PER_ADVANCE, "{case}");
                world.advance(2 * TICK_MICROS - prior - 1);
                assert_eq!(world.observe().tick, MAX_TICKS_PER_ADVANCE, "{case}");
                world.advance(1);
                assert_eq!(world.observe().tick, MAX_TICKS_PER_ADVANCE + 1, "{case}");
            }
        }
    });
}

#[test]
fn time_past_the_bound_is_dropped_from_the_bound_on() {
    // Issue #20, finding 5: 265,624 us ran 16 ticks and kept 15,624 us,
    // so one more microsecond ran a 17th.
    let area = build(&["S.", ".."]);
    let tick = |w: &World| w.observe().tick;
    let bound = TICK_MICROS * MAX_TICKS_PER_ADVANCE;
    let mut world = World::new(area.clone(), SEED);
    world.advance(bound + TICK_MICROS - 1);
    assert_eq!(tick(&world), MAX_TICKS_PER_ADVANCE);
    world.advance(1);
    assert_eq!(tick(&world), MAX_TICKS_PER_ADVANCE, "the excess was owed");
    // Twin: exactly the bound keeps nothing to drop, and time goes on.
    let mut world = World::new(area, SEED);
    world.advance(bound);
    world.advance(TICK_MICROS - 1);
    assert_eq!(tick(&world), MAX_TICKS_PER_ADVANCE);
    world.advance(1);
    assert_eq!(tick(&world), MAX_TICKS_PER_ADVANCE + 1);
}

#[test]
fn an_equal_time_scale_written_differently_keeps_the_fraction() {
    // Issue #20, finding 6: 1/2 then 2/4 lost the half microsecond carried
    // between them.
    let run = |second: (u32, u32)| {
        let mut world = World::new(build(&["S.", ".."]), SEED);
        world
            .apply(Command::SetTimeScale { num: 1, den: 2 })
            .unwrap();
        world.advance(TICK_MICROS);
        assert_eq!(world.observe().tick, 0);
        world
            .apply(Command::SetTimeScale {
                num: second.0,
                den: second.1,
            })
            .unwrap();
        world.advance(TICK_MICROS);
        world.observe().tick
    };
    assert_eq!(run((1, 2)), 1);
    assert_eq!(run((2, 4)), 1);
    assert_eq!(run((500_000, 1_000_000)), 1);
    // Twin: a slower scale does not reach the tick.
    assert_eq!(run((1, 3)), 0);
}

#[test]
fn held_steps_never_cut_a_corner_between_positions() {
    // Diagonal held movement from many points around a lone rock: the body
    // moving straight between any two shown positions stays clear of it.
    let area = build(&["S.....", "......", "..R...", "......", "......", "......"]);
    let mut runs = 0;
    for intent in [
        (707, 707),
        (-707, 707),
        (707, -707),
        (-707, -707),
        (1000, 300),
        (-300, 1000),
    ] {
        for y in (700..5400).step_by(193) {
            for x in (700..5400).step_by(181) {
                let start = Pos { x, y };
                if !body_fits(|c| area.walkable(c), start) {
                    continue;
                }
                let mut world = World::new(restart(&area, start.cell()), SEED);
                // Walk from the tile centre to the chosen point, then hold.
                world.apply(Command::MoveTo(start)).unwrap();
                let trip = Trip::run(&mut world, 600);
                if !matches!(trip.end(), Some((_, Event::Reached { position, .. })) if position == start)
                {
                    continue;
                }
                world
                    .apply(Command::SetMove(MoveIntent::new(intent.0, intent.1)))
                    .unwrap();
                let mut positions = vec![start];
                for _ in 0..12 {
                    world.advance(TICK_MICROS);
                    positions.push(world.observe().player.position);
                }
                assert_swept_clear(&area, &positions, &format!("{intent:?} from {start:?}"));
                runs += 1;
            }
        }
    }
    assert!(runs > 300, "only {runs} runs");
}

#[test]
fn a_held_move_slides_round_a_lone_corner() {
    // Issue #20, finding 8: from (1,2), holding (600,-800) past the lone
    // rock at (2,1) stuck the body at (1789,2250) from tick 30 to 130.
    let area = build(&[".....", "..R..", ".S...", ".....", "....."]);
    let mirrored = build(&[".....", ".....", ".S...", "..R..", "....."]);
    for (field, dy) in [(&area, -800), (&mirrored, 800)] {
        for (x, dx) in [(1, 600), (3, -600)] {
            let mut world = World::new(restart(field, Cell::new(x, 2)), SEED);
            world
                .apply(Command::SetMove(MoveIntent::new(dx, dy)))
                .unwrap();
            let mut positions = vec![world.observe().player.position];
            for _ in 0..130 {
                world.advance(TICK_MICROS);
                positions.push(world.observe().player.position);
            }
            let case = format!("holding ({dx},{dy})");
            assert_swept_clear(field, &positions, &case);
            // Keep moving until past the far edge of the rock.
            let past = positions
                .iter()
                .position(|p| {
                    if dy < 0 {
                        p.y < UNITS_PER_TILE
                    } else {
                        p.y > 4 * UNITS_PER_TILE
                    }
                })
                .unwrap_or_else(|| panic!("{case}: never got past the rock"));
            for (t, pair) in positions[..=past].windows(2).enumerate() {
                assert_ne!(pair[0], pair[1], "{case}: stood still at tick {t}");
            }
        }
    }
    // Twin: straight into the rock's face it stops flush and stays.
    let mut world = World::new(restart(&area, Cell::new(1, 1)), SEED);
    world
        .apply(Command::SetMove(MoveIntent::new(1000, 0)))
        .unwrap();
    world.advance(TICK_MICROS * 64);
    let p = world.observe().player.position;
    assert_eq!(p.x, 2 * UNITS_PER_TILE - BODY_RADIUS_UNITS);
}
