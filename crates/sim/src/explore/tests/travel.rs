//! Travel to a point. Every test runs on each of `worlds()`; expectations
//! come from the land a client was sent, searched by the client's own flood
//! fill, never from the planner.

use std::collections::{BTreeMap, BTreeSet};

use super::super::*;
use super::support::*;

/// Ten minutes of game time; every trip here ends long before.
const MAX_TRIP_TICKS: usize = 64 * 600;

fn each_world(test: impl Fn(&str, &Area)) {
    for (name, area) in worlds() {
        test(name, &area);
    }
}

/// A point in every `step`-th cell, at offsets that include spots too close
/// to an edge for the body.
fn sample(cells: impl IntoIterator<Item = Cell>, step: usize) -> Vec<Pos> {
    const OFFSETS: [(i32, i32); 4] = [(512, 512), (100, 100), (923, 300), (330, 1000)];
    cells
        .into_iter()
        .step_by(step.max(1))
        .enumerate()
        .map(|(i, c)| {
            let (dx, dy) = OFFSETS[i % OFFSETS.len()];
            Pos {
                x: c.x * UNITS_PER_TILE + dx,
                y: c.y * UNITS_PER_TILE + dy,
            }
        })
        .collect()
}

fn trip_to(area: &Area, destination: Pos) -> (World, Trip) {
    let mut world = World::new(area.clone(), SEED);
    world
        .apply(Command::MoveTo(destination))
        .unwrap_or_else(|why| panic!("{destination:?} refused: {why:?}"));
    let trip = Trip::run(&mut world, MAX_TRIP_TICKS);
    (world, trip)
}

fn known_at_start(area: &Area) -> BTreeSet<Cell> {
    World::new(area.clone(), SEED)
        .land_since(0)
        .iter()
        .map(|l| l.cell)
        .collect()
}

/// Cells no route reaches from the start that the character has not seen,
/// so travel there is accepted and has to find out.
fn unreachable_unknown(area: &Area) -> Vec<Cell> {
    let reach = reachable(area, area.start());
    let known = known_at_start(area);
    all_cells(area)
        .filter(|c| !reach.contains(c) && !known.contains(c))
        .collect()
}

fn distance(a: Pos, b: Pos) -> i64 {
    let (dx, dy) = (i64::from(b.x - a.x), i64::from(b.y - a.y));
    (dx * dx + dy * dy).isqrt()
}

#[test]
fn travel_reaches_every_reachable_point_it_is_sent_to() {
    each_world(|name, area| {
        let reach = reachable(area, area.start());
        let known = known_at_start(area);
        let destinations = sample(reach.iter().copied(), reach.len() / 10);
        assert!(
            destinations.iter().any(|p| !known.contains(&p.cell())),
            "{name}: no trip into unknown land"
        );
        for p in destinations {
            let (_, trip) = trip_to(area, p);
            let (end, event) = trip
                .end()
                .unwrap_or_else(|| panic!("{name}: {p:?} never ended"));
            let last = &trip.frames[end].observation;
            let stop = trip
                .known_at(end)
                .stop_point(area, last.player.cell, p)
                .unwrap();
            assert_eq!(
                event,
                Event::Reached {
                    position: stop,
                    tick: last.tick
                },
                "{name} {p:?}"
            );
            assert_eq!(last.player.position, stop, "{name} {p:?}");
            assert_eq!(last.player.destination, None, "{name} {p:?}");
            // The marker follows from the land the client holds.
            trip.each_known(|i, f, known| {
                if i < end && (i == 0 || !f.land.is_empty()) {
                    let shown = f.observation.player.destination;
                    assert_eq!(
                        shown,
                        known.stop_point(area, f.observation.player.cell, p),
                        "{name} {p:?}"
                    );
                }
            });
            let positions = trip.positions();
            let what = format!("{name} {p:?}");
            assert_walking_speed(&positions, 64, &what);
            assert_swept_clear(area, &positions, &what);
            for &at in &positions {
                assert!(body_fits(|c| area.walkable(c), at), "{name} {at:?}");
            }
            let straight = distance(positions[0], stop);
            assert!(end as i64 >= ticks_to_walk(straight), "{name} {p:?}");
        }
    });
}

#[test]
fn unreachable_is_reported_exactly_when_known_land_shows_no_way() {
    let mut walled_in = 0;
    for (name, area) in worlds() {
        let (open, blocked): (Vec<Cell>, Vec<Cell>) = unreachable_unknown(&area)
            .into_iter()
            .partition(|&c| area.walkable(c));
        let mut destinations = sample(blocked.iter().copied(), blocked.len() / 4);
        destinations.extend(sample(open.iter().copied(), open.len() / 2));
        for p in destinations {
            let (_, trip) = trip_to(&area, p);
            let (end, event) = trip
                .end()
                .unwrap_or_else(|| panic!("{name}: {p:?} never ended"));
            let last = &trip.frames[end].observation;
            let expected = trip.known_at(end).stop_point(&area, last.player.cell, p);
            let terminal = match expected {
                Some(position) => {
                    assert_eq!(last.player.position, position);
                    Event::Reached {
                        position,
                        tick: last.tick,
                    }
                }
                None => Event::Unreachable { tick: last.tick },
            };
            assert_eq!(event, terminal, "{name} {p:?}");
            assert_eq!(last.player.destination, None, "{name} {p:?}");
            let mut last = None;
            trip.each_known(|i, f, known| {
                let from = f.observation.player.cell;
                if i < end && (i == 0 || !f.land.is_empty() || last != Some(from)) {
                    let goal = known
                        .stop_point(&area, from, p)
                        .expect("a route until the last tick");
                    assert_eq!(
                        f.observation.player.destination,
                        Some(goal),
                        "{name} {p:?} frame {i}"
                    );
                }
                last = Some(from);
            });
            walled_in += usize::from(area.walkable(p.cell()));
        }
    }
    assert!(
        walled_in > 0,
        "no walkable but walled-in destination was tried"
    );
}

#[test]
fn impossible_destinations_are_rejected_and_change_nothing() {
    each_world(|name, area| {
        // A walkable pocket behind rocks is still unreachable. A blocked
        // point itself or one outside the map now takes a replacement.
        let target = unreachable_unknown(area)
            .into_iter()
            .find(|&c| area.walkable(c))
            .expect("a walkable pocket")
            .center();
        let (mut world, trip) = trip_to(area, target);
        assert!(matches!(trip.end(), Some((_, Event::Unreachable { .. }))));
        // A trip under way, which refusals must leave alone.
        world.apply(Command::MoveTo(area.start().center())).unwrap();
        advance_ticks(&mut world, 5);
        let before = world.clone();
        assert_eq!(
            world.apply(Command::MoveTo(target)),
            Err(Rejected::Unreachable),
            "{name}"
        );
        assert_eq!(world, before, "{name}: a refused order changed the world");
        // Nor do they touch a held direction.
        let mut holding = before.clone();
        apply(
            &mut holding,
            Input::Command(Command::SetMove(MoveIntent::new(0, FULL))),
        );
        let held = holding.clone();
        assert_eq!(
            holding.apply(Command::MoveTo(target)),
            Err(Rejected::Unreachable)
        );
        assert_eq!(
            holding, held,
            "{name}: a refused order dropped the held direction"
        );
        // Time runs on as it would have: the earlier trip continues.
        let mut twin = before.clone();
        assert_eq!(
            world.advance(TICK_MICROS * 7),
            twin.advance(TICK_MICROS * 7)
        );
        assert_eq!(world, twin, "{name}");
        // Twin: an order the character can carry out is taken.
        let home = before.observe().player.position;
        assert_eq!(world.apply(Command::MoveTo(home)), Ok(()));
        assert_eq!(world.observe().player.destination, Some(home), "{name}");
    });
}

#[test]
fn a_held_direction_and_a_destination_never_steer_together() {
    each_world(|name, area| {
        let spot = open_spot(area);
        let area = restart(area, spot);
        let start = spot.center();
        let east = Pos {
            x: start.x + 2 * UNITS_PER_TILE,
            y: start.y,
        };
        let fresh = || World::new(area.clone(), SEED);
        let position = |w: &World| w.observe().player.position;

        // MoveTo drops a held direction.
        let mut world = fresh();
        apply(
            &mut world,
            Input::Command(Command::SetMove(MoveIntent::new(0, FULL))),
        );
        apply(&mut world, Input::Command(Command::MoveTo(east)));
        assert_eq!(world.observe().player.intent, MoveIntent::STOP, "{name}");
        advance_ticks(&mut world, 10);
        assert_eq!(position(&world).y, start.y, "{name}");
        assert!(position(&world).x > start.x, "{name}");

        // A zero SetMove, which a client sends when keys are released,
        // leaves the destination alone.
        apply(
            &mut world,
            Input::Command(Command::SetMove(MoveIntent::STOP)),
        );
        assert_eq!(world.observe().player.destination, Some(east), "{name}");
        let trip = Trip::run(&mut world, MAX_TRIP_TICKS);
        assert!(
            matches!(trip.end(), Some((_, Event::Reached { position, .. })) if position == east)
        );

        // A non-zero SetMove takes over and drops the destination.
        let mut world = fresh();
        apply(&mut world, Input::Command(Command::MoveTo(east)));
        advance_ticks(&mut world, 10);
        let x = position(&world).x;
        apply(
            &mut world,
            Input::Command(Command::SetMove(MoveIntent::new(0, FULL))),
        );
        assert_eq!(world.observe().player.destination, None, "{name}");
        advance_ticks(&mut world, 10);
        assert_eq!(position(&world).x, x, "{name}");
        assert!(position(&world).y > start.y, "{name}");

        // Stop drops both, and the body stays; without it the body moves.
        for order in [
            Command::MoveTo(east),
            Command::SetMove(MoveIntent::new(FULL, 0)),
        ] {
            let mut world = fresh();
            apply(&mut world, Input::Command(order));
            advance_ticks(&mut world, 5);
            let mut twin = world.clone();
            apply(&mut world, Input::Command(Command::Stop));
            let player = world.observe().player;
            assert_eq!(
                (player.intent, player.destination),
                (MoveIntent::STOP, None),
                "{name}"
            );
            let here = player.position;
            advance_ticks(&mut world, 64);
            advance_ticks(&mut twin, 64);
            assert_eq!(position(&world), here, "{name} {order:?}");
            assert_ne!(position(&twin), here, "{name} {order:?}");
        }

        // Sent to where it stands, it reports arrival on the next tick.
        let mut world = fresh();
        apply(&mut world, Input::Command(Command::MoveTo(start)));
        assert_eq!(
            advance_ticks(&mut world, 1),
            vec![Event::Reached {
                position: start,
                tick: 1
            }]
        );
    });
}

#[test]
fn travel_orders_wait_out_a_pause() {
    each_world(|name, area| {
        let spot = open_spot(area);
        let area = restart(area, spot);
        let east = Pos {
            x: spot.center().x + 2 * UNITS_PER_TILE,
            y: spot.center().y,
        };
        let mut world = World::new(area.clone(), SEED);
        apply(&mut world, Input::Command(Command::SetPaused(true)));
        apply(&mut world, Input::Command(Command::MoveTo(east)));
        let frozen = world.clone();
        assert_eq!(frozen.observe().player.destination, Some(east));
        for _ in 0..3 {
            assert!(world.advance(1_000_000).is_empty());
        }
        assert_eq!(world, frozen, "{name}: moved while paused");

        // Stopped while paused, nothing moves after resuming.
        let mut stopped = world.clone();
        apply(&mut stopped, Input::Command(Command::Stop));
        apply(&mut stopped, Input::Command(Command::SetPaused(false)));
        advance_ticks(&mut stopped, 64);
        assert_eq!(stopped.observe().player.position, spot.center(), "{name}");
        assert_eq!(stopped.observe().player.destination, None, "{name}");

        // Otherwise resuming starts the trip and it arrives.
        apply(&mut world, Input::Command(Command::SetPaused(false)));
        let trip = Trip::run(&mut world, MAX_TRIP_TICKS);
        assert!(
            matches!(trip.end(), Some((_, Event::Reached { position, .. })) if position == east),
            "{name}"
        );
    });
}

#[test]
fn travel_in_the_open_goes_straight_at_walking_speed() {
    each_world(|name, area| {
        let spot = open_spot(area);
        let area = restart(area, spot);
        let a = spot.center();
        // Along an axis every tick is exact: 38.4 units per tick, carried.
        let east = Pos {
            x: a.x + 2 * UNITS_PER_TILE,
            y: a.y,
        };
        let (_, trip) = trip_to(&area, east);
        let (end, _) = trip.end().unwrap();
        assert_eq!(
            end as i64,
            ticks_to_walk(2 * i64::from(UNITS_PER_TILE)),
            "{name}"
        );
        for (t, p) in trip.positions().iter().enumerate().take(end) {
            let walked = t as i32 * 384 / 10;
            assert_eq!(
                *p,
                Pos {
                    x: a.x + walked,
                    y: a.y
                },
                "{name} tick {t}"
            );
        }
        // At any other angle it is shown under sqrt 2 units off the straight
        // line: the exact position rounded down.
        let b = Pos {
            x: a.x + 2 * UNITS_PER_TILE - 100,
            y: a.y - 2 * UNITS_PER_TILE + 300,
        };
        let (_, trip) = trip_to(&area, b);
        let (end, event) = trip.end().unwrap();
        assert!(matches!(event, Event::Reached { position, .. } if position == b));
        assert!(end as i64 >= ticks_to_walk(distance(a, b)), "{name}");
        let (dx, dy) = (i64::from(b.x - a.x), i64::from(b.y - a.y));
        for p in trip.positions() {
            let (px, py) = (i64::from(p.x - a.x), i64::from(p.y - a.y));
            let cross = px * dy - py * dx;
            assert!(
                cross * cross < 2 * (dx * dx + dy * dy),
                "{name} {p:?} left the line"
            );
        }
    });
}

/// Replaces every tile not in `keep` and holding no place with another of
/// the same opacity, chosen by `seed`. Heights stay: corners are shared
/// with neighbouring tiles.
fn perturb(area: &Area, keep: &BTreeSet<Cell>, seed: u64) -> Area {
    const CLEAR: [Tile; 7] = [
        Tile {
            ground: Ground::Grass,
            feature: None,
        },
        Tile {
            ground: Ground::Road,
            feature: None,
        },
        Tile {
            ground: Ground::Dirt,
            feature: None,
        },
        Tile {
            ground: Ground::Water,
            feature: None,
        },
        Tile {
            ground: Ground::Stone,
            feature: None,
        },
        Tile {
            ground: Ground::Grass,
            feature: Some(Feature::Fence),
        },
        Tile {
            ground: Ground::Water,
            feature: Some(Feature::Stones),
        },
    ];
    const OPAQUE: [Tile; 3] = [
        Tile {
            ground: Ground::Rock,
            feature: None,
        },
        Tile {
            ground: Ground::Grass,
            feature: Some(Feature::Tree),
        },
        Tile {
            ground: Ground::Road,
            feature: Some(Feature::House),
        },
    ];
    let places: BTreeSet<Cell> = area.places().iter().map(|p| p.position.cell()).collect();
    let mut state = seed;
    let mut next = || {
        state = state
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        (state >> 33) as usize
    };
    let mut out = area.clone();
    for cell in all_cells(area) {
        if keep.contains(&cell) || places.contains(&cell) {
            continue;
        }
        let tile = if area.opaque(cell) {
            OPAQUE[next() % OPAQUE.len()]
        } else {
            CLEAR[next() % CLEAR.len()]
        };
        out.set_tile(cell, tile);
    }
    out
}

#[test]
fn land_never_perceived_never_steers_travel() {
    each_world(|name, area| {
        let reach = reachable(area, area.start());
        let known = known_at_start(area);
        let far: Vec<Cell> = reach
            .iter()
            .copied()
            .filter(|c| !known.contains(c))
            .collect();
        let mut destinations = sample(far.iter().copied(), far.len() / 3);
        destinations.push(unreachable_unknown(area)[0].center());
        let mut twins = 0;
        for p in destinations {
            let (_, a) = trip_to(area, p);
            let ever_known: BTreeSet<Cell> = a
                .known_at(a.frames.len() - 1)
                .land
                .keys()
                .copied()
                .collect();
            for seed in 1..=2 {
                let (_, b) = trip_to(&perturb(area, &ever_known, seed), p);
                assert_eq!(b.frames, a.frames, "{name} {p:?} seed {seed}");
                assert_eq!(b.events, a.events, "{name} {p:?} seed {seed}");
            }

            // Twin: block a tile the body later walked through, one it had
            // not seen at the start, and the trip changes once it is seen.
            let mut first_seen = BTreeMap::new();
            for (i, f) in a.frames.iter().enumerate() {
                for l in &f.land {
                    first_seen.entry(l.cell).or_insert(i);
                }
            }
            let first_known = |cell: Cell| first_seen.get(&cell).copied();
            let Some((seen_at, cell)) = a
                .positions()
                .iter()
                .map(|q| q.cell())
                .filter(|&c| c != p.cell())
                .find_map(|c| first_known(c).filter(|&i| i > 0).map(|i| (i, c)))
            else {
                continue;
            };
            let mut changed = area.clone();
            changed.set_tile(
                cell,
                Tile {
                    ground: Ground::Water,
                    feature: None,
                },
            );
            let (_, b) = trip_to(&changed, p);
            assert_eq!(
                b.frames[..seen_at],
                a.frames[..seen_at],
                "{name} {p:?} {cell:?}"
            );
            assert_ne!(
                b.frames[seen_at], a.frames[seen_at],
                "{name} {p:?} {cell:?}"
            );
            assert_ne!(b.positions(), a.positions(), "{name} {p:?} {cell:?}");
            twins += 1;
        }
        assert!(twins >= 3, "{name}: only {twins} positive twins ran");
    });
}

#[test]
fn plans_are_bounded_by_discoveries_that_can_change_the_route() {
    each_world(|name, area| {
        let reach = reachable(area, area.start());
        let known = known_at_start(area);
        let far: Vec<Cell> = reach
            .iter()
            .copied()
            .filter(|c| !known.contains(c))
            .collect();
        let mut destinations = sample(far.iter().copied(), far.len() / 4);
        destinations.push(unreachable_unknown(area)[0].center());
        for p in destinations {
            let (world, trip) = trip_to(area, p);
            // A new open tile can also become a better stop or reveal
            // that a requested point near the edge needs clearance.
            let mut known = Known::default();
            known.merge(&trip.frames[0].land);
            let mut changes = 0u64;
            for f in &trip.frames[1..] {
                let blocks = f
                    .land
                    .iter()
                    .any(|l| !l.tile.walkable(l.corners) && known.walkable(area, l.cell));
                let new_tile = f.land.iter().any(|l| !known.land.contains_key(&l.cell));
                known.merge(&f.land);
                let needs_stop = known.land.contains_key(&p.cell())
                    && !disc_fits(|c| known.walkable(area, c), BODY_RADIUS_UNITS + 4, p);
                changes += u64::from(blocks || (new_tile && needs_stop));
            }
            assert!(
                world.plans <= 1 + changes,
                "{name} {p:?}: {} plans for {changes} relevant ticks",
                world.plans
            );
        }
    });
}

#[test]
fn legs_cut_straight_past_corners_instead_of_through_every_tile_centre() {
    // Hand-made scenes where the straight line is blocked: a rock wall and a
    // pond. Going from tile centre to tile centre takes as long as the
    // shortest 4-connected route; cutting corners must be quicker.
    let scenes: [(&[&str], Cell); 2] = [
        (
            &[
                "...........",
                "S....#.....",
                ".....#.....",
                ".....#.....",
                "...........",
            ],
            Cell::new(9, 1),
        ),
        (
            &[
                ".........",
                "...~~~...",
                "S..~~~...",
                "...~~~...",
                ".........",
            ],
            Cell::new(8, 2),
        ),
    ];
    for (rows, goal) in scenes {
        let area = build(rows);
        let route = path(&area, area.start(), goal).unwrap();
        let through_centres = (route.len() as i64 - 1) * i64::from(UNITS_PER_TILE);
        let (_, trip) = trip_to(&area, goal.center());
        let (end, event) = trip.end().unwrap();
        assert!(matches!(event, Event::Reached { position, .. } if position == goal.center()));
        let straight = distance(area.start().center(), goal.center());
        assert!(
            end as i64 > ticks_to_walk(straight),
            "{rows:?}: walked through the obstacle"
        );
        assert!(
            (end as i64) < ticks_to_walk(through_centres),
            "{rows:?}: {end} ticks, no quicker than {} through tile centres",
            ticks_to_walk(through_centres)
        );
    }
}

#[test]
fn a_tile_changing_in_front_of_the_character_makes_it_plan_anew() {
    each_world(|name, area| {
        let spot = open_spot(area);
        let area = restart(area, spot);
        let start = spot.center();
        let goal = Pos {
            x: start.x + 2 * UNITS_PER_TILE,
            y: start.y,
        };
        let mut world = World::new(area.clone(), SEED);
        world.apply(Command::MoveTo(goal)).unwrap();
        // Four ticks bring the body within one step of the next tile.
        advance_ticks(&mut world, 4);
        let waiting = world.observe().player.position;
        let ahead = Cell::new(spot.x + 1, spot.y);
        assert!(body_fits(|c| c != ahead, waiting), "{name}");
        world.area_mut().set_tile(
            ahead,
            Tile {
                ground: Ground::Rock,
                feature: None,
            },
        );
        // The step into it no longer fits: the body waits, sees the rock
        // and goes round.
        let plans = world.plans;
        advance_ticks(&mut world, 1);
        assert_eq!(world.observe().player.position, waiting, "{name}");
        assert_eq!(world.plans, plans + 1, "{name}");
        let trip = Trip::run(&mut world, MAX_TRIP_TICKS);
        assert!(
            matches!(trip.end(), Some((_, Event::Reached { position, .. })) if position == goal),
            "{name}"
        );
        for at in trip.positions() {
            let walkable = |c: Cell| c != ahead && area.walkable(c);
            assert!(body_fits(walkable, at), "{name} {at:?}");
        }
    });
}

#[test]
fn rock_under_stepping_stones_walls_off_what_it_hides() {
    // Review of the travel commits, finding 2: rock under stepping stones at
    // (1,0) and (0,1) was walkable yet hid a rock at (1,1), and the order
    // there neither moved nor ended. Rock is never walked, so the way is
    // known to be shut whatever (1,1) holds.
    for hidden in ['.', 'R'] {
        let rows = ["Sq".to_string(), format!("q{hidden}")];
        let area = build(&rows.iter().map(String::as_str).collect::<Vec<_>>());
        let mut world = World::new(area, SEED);
        assert_eq!(
            world.apply(Command::MoveTo(Pos { x: 1536, y: 1536 })),
            Err(Rejected::Unreachable),
            "hidden {hidden:?}"
        );
    }
}

/// One tick's displacement, squared.
fn step_squared(a: Pos, b: Pos) -> i64 {
    let (dx, dy) = (i64::from(b.x - a.x), i64::from(b.y - a.y));
    dx * dx + dy * dy
}

#[test]
fn a_step_that_no_longer_fits_costs_no_distance_and_the_order_still_ends() {
    // Review of the travel commits, finding 5: a rock put under the body
    // made it wait while its leg went on, then jump 230 units back.
    let area = build(&[".....", "S....", "....."]);
    let mut world = World::new(area, SEED);
    world
        .apply(Command::MoveTo(Cell::new(4, 1).center()))
        .unwrap();
    advance_ticks(&mut world, 10);
    world.area_mut().set_tile(
        Cell::new(1, 1),
        Tile {
            ground: Ground::Rock,
            feature: None,
        },
    );
    let trip = Trip::run(&mut world, 600);
    assert!(trip.ended(), "the order never ended");
    for pair in trip.positions().windows(2) {
        assert!(step_squared(pair[0], pair[1]) <= 40 * 40, "{pair:?}");
    }
}

/// Every accepted order ends with `reached` or `unreachable`. On land that
/// does not change the body moves on every tick until then, and a route is
/// planned anew only when a discovery can change the path or stop, at most once
/// per tile, so with n tiles an order takes at most (n + 1) routes of at
/// most n + 1 diagonal tile lengths each.
fn order_bound(area: &Area) -> usize {
    let n = (area.width() * area.height()) as usize + 1;
    let diagonal = 1449; // > 1024 * sqrt(2)
    let per_tick = 38; // < 38.4 units, walking speed per tick
    n * (n * diagonal).div_ceil(per_tick)
}

#[test]
fn every_accepted_order_ends_and_the_body_never_stands_still() {
    let mut rng = Lcg(0x9e37_79b9_7f4a_7c15);
    let (mut accepted, mut ticks, mut reached) = (0, 0, 0);
    for _ in 0..30 {
        let rows = random_rows(&mut rng, 8, 7);
        let area = build_owned(&rows);
        for _ in 0..6 {
            let goal = Pos {
                x: rng.below(8 * UNITS_PER_TILE as u64) as i32,
                y: rng.below(7 * UNITS_PER_TILE as u64) as i32,
            };
            let mut world = World::new(area.clone(), SEED);
            if world.apply(Command::MoveTo(goal)).is_err() {
                continue;
            }
            accepted += 1;
            let bound = order_bound(&area);
            let mut ended = None;
            let mut positions = vec![world.observe().player.position];
            for _ in 0..bound {
                let before = world.observe().player.position;
                let events = world.advance(TICK_MICROS);
                positions.push(world.observe().player.position);
                ticks += 1;
                if !events.is_empty() || world.observe().player.destination.is_none() {
                    ended = events
                        .iter()
                        .find(|e| matches!(e, Event::Reached { .. } | Event::Unreachable { .. }))
                        .copied();
                    assert!(
                        ended.is_some(),
                        "{rows:?} to {goal:?}: ended without saying so"
                    );
                    break;
                }
                assert_ne!(
                    world.observe().player.position,
                    before,
                    "{rows:?} to {goal:?}: stood still"
                );
            }
            let what = format!("{rows:?} to {goal:?}");
            assert_walking_speed(&positions, 64, &what);
            assert_swept_clear(&area, &positions, &what);
            // Land that does not change never turns a reachable goal away.
            if reachable(&area, area.start()).contains(&goal.cell()) {
                reached += 1;
                assert!(
                    matches!(ended, Some(Event::Reached { .. })),
                    "{what}: reachable yet {ended:?}"
                );
            }
            let ended = ended.is_some();
            assert!(ended, "{rows:?} to {goal:?}: not over in {bound} ticks");
        }
    }
    assert!(accepted > 100, "only {accepted} orders accepted");
    assert!(reached > 50, "only {reached} reachable goals");
    assert!(ticks > 10_000, "only {ticks} ticks run");
}

#[test]
fn orders_given_every_tick_do_not_outrun_walking() {
    // Review of the travel commits, finding 3: an order 27 east and 28
    // south of the body every tick was reached every tick, 2431 mm in a
    // second, because each leg's length was rounded down.
    let mut world = World::new(build(&["S...", "....", "....", "...."]), SEED);
    let mut positions = vec![world.observe().player.position];
    for _ in 0..64 {
        let p = world.observe().player.position;
        world
            .apply(Command::MoveTo(Pos {
                x: p.x + 27,
                y: p.y + 28,
            }))
            .unwrap();
        world.advance(TICK_MICROS);
        positions.push(world.observe().player.position);
    }
    assert_walking_speed(&positions, 64, "re-ordered");
}

#[test]
fn steps_never_cut_a_corner_between_positions() {
    // Review of the travel commits, finding 4: on 5x5 with a rock at (4,2),
    // ticks 114-115 passed within the radius of the rock's corner although
    // both positions fitted.
    let area = build(&["S....", ".....", "....R", ".....", "....."]);
    let mut world = World::new(area.clone(), SEED);
    world
        .apply(Command::MoveTo(Pos { x: 4715, y: 4015 }))
        .unwrap();
    let trip = Trip::run(&mut world, MAX_TRIP_TICKS);
    assert!(
        matches!(trip.end(), Some((_, Event::Reached { .. }))),
        "{:?}",
        trip.end()
    );
    assert_swept_clear(&area, &trip.positions(), "around the rock");
}

#[test]
fn legs_that_graze_a_corner_are_walked_clear_or_not_taken() {
    // Straight lines from each corner of a field that pass a rock's corner
    // within a few units of the body's radius, on every side of it: shown
    // positions are rounded, so such a line is either walked without
    // touching the rock or not taken.
    let field = build(&[
        "S.......", "........", "........", "....R...", "........", "........", "........",
        "........",
    ]);
    let rock = Cell::new(4, 3);
    let (r, r4) = (
        i128::from(BODY_RADIUS_UNITS).pow(2),
        i128::from(BODY_RADIUS_UNITS + 4).pow(2),
    );
    let mut grazing = 0;
    for corner in [
        Cell::new(1, 1),
        Cell::new(6, 1),
        Cell::new(1, 6),
        Cell::new(6, 6),
    ] {
        let area = restart(&field, corner);
        let start = corner.center();
        for y in (300..8000).step_by(29) {
            for x in (300..8000).step_by(23) {
                let goal = Pos { x, y };
                let (num, den) = segment_to_cell_squared(start, goal, rock);
                let fits = disc_fits(|c| area.walkable(c), BODY_RADIUS_UNITS + 4, goal);
                if !(r * den <= num && num < r4 * den && fits) {
                    continue;
                }
                grazing += 1;
                let (_, trip) = trip_to(&area, goal);
                let what = format!("from {corner:?} to {goal:?}");
                assert!(
                    matches!(trip.end(), Some((_, Event::Reached { position, .. })) if position == goal),
                    "{what}: {:?}",
                    trip.end()
                );
                assert_swept_clear(&area, &trip.positions(), &what);
            }
        }
    }
    assert!(grazing > 100, "only {grazing} grazing lines");
}

#[test]
fn travel_faces_the_way_it_goes() {
    each_world(|name, area| {
        let spot = open_spot(area);
        let area = restart(area, spot);
        let a = spot.center();
        for (dx, dy) in [(2, 0), (0, -2), (-2, 1), (1, 2)] {
            let goal = Pos {
                x: a.x + dx * UNITS_PER_TILE / 2,
                y: a.y + dy * UNITS_PER_TILE / 2,
            };
            let mut world = World::new(area.clone(), SEED);
            world.apply(Command::MoveTo(goal)).unwrap();
            world.advance(TICK_MICROS);
            let facing = world.observe().player.facing;
            // These slopes remain exact after quantization: the oblique
            // components truncate to 894 and 447, still in a 2:1 ratio.
            let (fx, fy) = (i64::from(facing.x()), i64::from(facing.y()));
            let (gx, gy) = (i64::from(dx), i64::from(dy));
            assert!(fx * gx + fy * gy > 0, "{name} {facing:?} toward {goal:?}");
            assert_eq!(fx * gy, fy * gx, "{name} {facing:?} toward {goal:?}");
        }
    });
}
