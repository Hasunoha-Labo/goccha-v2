use super::region::*;
use crate::explore::*;

thread_local! {
    pub(crate) static OVERHEAD: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
    pub(crate) static WORK: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

fn measure<T>(field: Field, name: &str, limit: usize, f: impl FnOnce() -> T) -> T {
    WORK.set(0);
    OVERHEAD.set(0);
    let value = f();
    // Retain the original cap for cell probes, in addition to the
    // combined limit including initialization and sort comparisons.
    if matches!(name, "new" | "landmarks") {
        assert!(WORK.get() <= 2_000);
    }
    let count = WORK.get() + OVERHEAD.get();
    println!("{field:?} {name} {count} {} {}", WORK.get(), OVERHEAD.get());
    assert!(
        count <= limit,
        "{field:?} seed={SEED} {name}: {count} > {limit}"
    );
    value
}

#[test]
fn region_work() {
    use Command::*;
    for field in FIELDS {
        let area = region(field, false);
        let mut w = measure(field, "new", 9000, || World::new(area, SEED).at_once());
        let before = w.observe().land_revision;
        for (name, command) in [
            ("pause", SetPaused(true)),
            ("scale", SetTimeScale { num: 1, den: 2 }),
            ("held", SetMove(MoveIntent::new(1000, 0))),
        ] {
            measure(field, name, 0, || w.apply(command)).unwrap();
        }
        assert!(w.advance(TICK_MICROS).is_empty());
        assert_eq!(w.observe().tick, 0);
        w.apply(SetPaused(false)).unwrap();
        measure(field, "same", 4, || w.advance(2 * TICK_MICROS));
        for _ in 1..13 {
            w.advance(2 * TICK_MICROS);
        }
        let events = measure(field, "tick", 4100, || w.advance(2 * TICK_MICROS));
        assert_eq!(
            events,
            [Event::Arrived {
                entity: EntityId(1),
                tick: 14
            }]
        );
        let view = measure(field, "observe", 2, || w.observe());
        assert_eq!(view.entities.len(), 1);
        assert!(view.land_revision > before);
        let delta = measure(field, "delta", 34, || w.land_since(before));
        let all = measure(field, "all", 1000, || w.land_since(0));
        assert_eq!((delta.len(), all.len()), (34, 214));
        assert!(measure(field, "unchanged", 0, || w.land_since(view.land_revision)).is_empty());
        measure(field, "stop", 0, || w.apply(Stop)).unwrap();
        measure(field, "outside", 2000, || w.apply(MoveTo(OUTSIDE.center()))).unwrap();
        assert_ne!(w.observe().player.destination, Some(OUTSIDE.center()));
        measure(field, "near", 20, || w.apply(MoveTo(TARGET.center()))).unwrap();
        assert_eq!(w.observe().player.destination, Some(TARGET.center()));
        for _ in 0..25 {
            w.advance(2 * TICK_MICROS);
        }
        measure(field, "reveal", 6000, || w.advance(2 * TICK_MICROS));
        assert_eq!(
            w.observe().player.destination == Some(TARGET.center()),
            field == Field::Open
        );
        measure(field, "far", 4200, || w.apply(MoveTo(FAR.center()))).unwrap();
        assert_eq!(w.observe().player.destination, Some(FAR.center()));
        measure(
            field,
            "east",
            if field == Field::Open { 1800 } else { 5500 },
            || w.apply(MoveTo(Cell::new(FAR.x, START.y).center())),
        )
        .unwrap();
        for _ in 0..80 {
            measure(
                field,
                "travel",
                match field {
                    Field::Open => 4100,
                    Field::Scatter => 12000,
                    Field::Maze => 16000,
                    Field::River => 21000,
                },
                || w.advance(2 * TICK_MICROS),
            );
        }
        assert_ne!(w.observe().player.position, view.player.position);
    }
}

#[test]
fn region_twins_only_diverge_on_discovery() {
    use Command::*;
    for field in FIELDS {
        let mut a = World::new(region(field, false), SEED).at_once();
        let mut b = World::new(region(field, true), SEED).at_once();
        let compare = |a: &World, b: &World, rev| {
            assert_eq!(a.observe(), b.observe(), "{field:?}");
            assert_eq!(a.land_since(rev), b.land_since(rev), "{field:?}");
            assert_eq!(a.land_since(0), b.land_since(0), "{field:?}");
            assert!(a.land_since(0).iter().all(|l| l.cell != TARGET));
        };
        compare(&a, &b, 0);
        for command in [
            SetPaused(true),
            SetTimeScale { num: 1, den: 2 },
            SetMove(MoveIntent::new(1000, 0)),
            SetPaused(false),
            Stop,
            MoveTo(OUTSIDE.center()),
            MoveTo(FAR.center()),
            MoveTo(TARGET.center()),
        ] {
            assert_eq!(a.apply(command), Ok(()));
            assert_eq!(b.apply(command), Ok(()));
            compare(&a, &b, 1);
        }
        for _ in 1..40 {
            let rev = a.observe().land_revision;
            assert_eq!(a.advance(2 * TICK_MICROS), b.advance(2 * TICK_MICROS));
            compare(&a, &b, rev);
        }
        let rev = a.observe().land_revision;
        assert_eq!(a.advance(2 * TICK_MICROS), b.advance(2 * TICK_MICROS));
        let seen = |w: &World| {
            w.land_since(rev)
                .into_iter()
                .find(|l| l.cell == TARGET && l.visible)
                .unwrap()
        };
        assert_ne!(seen(&a).tile, seen(&b).tile);
        assert_eq!(a.observe().player.position, b.observe().player.position);
        assert_ne!(
            a.observe().player.destination,
            b.observe().player.destination
        );
    }
}

#[test]
fn distant_landmarks_do_not_expand_the_perception_budget() {
    let area = landmarks();
    let w = measure(Field::Open, "landmarks", 9000, || World::new(area, SEED));
    assert!(w.observe().entities.is_empty());
    assert_eq!(w.land_since(0).len(), 197);
}

#[test]
fn crossing_a_region_does_not_make_local_orders_search_the_interior() {
    let mut w = crossed();
    let rev = w.observe().land_revision;
    let delta = measure(Field::Open, "late_delta", 46, || w.land_since(rev - 1));
    let all = measure(Field::Open, "late_all", 115000, || w.land_since(0));
    let known = all.len();
    assert_eq!(all.capacity(), all.len());
    assert_snapshot(&all);
    assert_eq!(known, 35217);
    assert_eq!(delta.len(), 46);
    println!("crossed {known} entries");
    let click = Cell::new(1600, 1600).center();
    measure(Field::Open, "crossed", 90_000, || {
        w.apply(Command::MoveTo(click))
    })
    .unwrap();
    assert_eq!(
        w.observe().player.destination,
        Some(Cell::new(1506, 1505).center())
    );
    measure(Field::Open, "distant", 95_000, || {
        w.apply(Command::MoveTo(Cell::new(-1, -1).center()))
    })
    .unwrap();
    assert_eq!(
        w.observe().player.destination,
        Some(
            all.iter()
                .min_by_key(|l| l.cell.distance_squared(Cell::new(-1, -1)))
                .unwrap()
                .cell
                .center()
        )
    );
}

#[test]
fn repeated_element_allocations_are_metered() {
    WORK.set(0);
    let literal = vec![1, 2, 3];
    assert_eq!(WORK.get(), 0);
    let repeated = vec![literal; 37];
    assert_eq!(WORK.get(), repeated.len());
}

#[test]
fn dense_replacement_does_not_rank_every_stop_before_searching() {
    // The entire square is visible. The nearest known centre is on the
    // wrong side of the fence, so pre-ranking cannot shorten the flood.
    let mut rows = vec!["......F...."; 11];
    rows[5] = ".....SF....";
    let mut w = World::new(super::support::build(&rows), SEED);
    let size = 11 * 11;
    assert_eq!(w.land_since(0).len(), size);
    WORK.set(0);
    w.apply(Command::MoveTo(Cell::new(11, 5).center())).unwrap();
    // One field of predecessor slots and two fields of visits/probes
    // suffice when the flood reaches only six columns out of eleven.
    let work = WORK.get();
    println!("probe work {work}");
    assert!(work <= 3 * size, "dense replacement: {work} > {}", 3 * size);
    assert_eq!(
        w.observe().player.destination,
        Some(Cell::new(5, 5).center())
    );
}

#[test]
fn reaching_the_best_stop_in_the_first_row_does_not_allocate_other_rows() {
    let mut rows = vec![".".repeat(40); 40];
    rows[0].replace_range(0..1, "S");
    rows[39].replace_range(39..40, "L");
    let mut w = World::new(super::support::build_owned(&rows), SEED);
    let known = w.land_since(0);
    assert!(known.iter().any(|l| l.cell == Cell::new(39, 39)));
    // The remote silhouette expands both dimensions but the first
    // visited cell is optimal. Scan row headers and known stops,
    // allocate the predecessor directory and only one row of steps.
    let limit = known.len() + 3 * 40 + 12;
    WORK.set(0);
    w.apply(Command::MoveTo(Cell::new(-1, 0).center())).unwrap();
    let work = WORK.get();
    println!("probe work {work}");
    assert!(work <= limit, "first row: {work} > {limit}");
    assert_eq!(
        w.observe().player.destination,
        Some(Cell::new(0, 0).center())
    );
}

#[test]
fn travel_uses_the_last_observed_tile_across_visibility_changes() {
    use crate::explore::knowledge::Knowledge;
    let mut area = super::support::build(&["S..................."]);
    let near = area.start();
    let far = Cell::new(19, 0);
    let cell = Cell::new(1, 0);
    let mut memory = Knowledge::new(&area, SurfaceTuning::STANDARD);
    memory.perceive(&area, near, 0);
    for (tick, ground) in [Ground::Rock, Ground::Grass].into_iter().enumerate() {
        let open = ground == Ground::Grass;
        memory.perceive(&area, far, tick as u64 * 2 + 1);
        area.set_tile(
            cell,
            Tile {
                ground,
                feature: None,
            },
        );
        assert!(memory.known(&area, cell));
        assert_ne!(memory.walkable(&area, cell), open);
        memory.perceive(&area, near, tick as u64 * 2 + 2);
        assert_eq!(memory.walkable(&area, cell), open);
        assert_eq!(memory.stops().any(|c| c == cell), open);
    }
    area.set_tile(
        cell,
        Tile {
            ground: Ground::Water,
            feature: None,
        },
    );
    memory.invalidate_sight();
    memory.perceive(&area, near, 5);
    assert!(!memory.walkable(&area, cell));
    assert!(!memory.stops().any(|c| c == cell));
}

fn assert_snapshot(all: &[LandView]) {
    assert!(all.windows(2).all(|pair| {
        let [a, b] = [pair[0].cell, pair[1].cell];
        (a.y, a.x) < (b.y, b.x)
    }));
}

// Union of radius-eight discs along the benchmark's horizontal passes
// and alternating connectors. The last vertical leg follows x=0.
fn remembered_walk(end: i32) -> impl Iterator<Item = Cell> {
    (0..SIDE.min(end + 9)).flat_map(move |y| {
        let right = if y < 27 {
            8
        } else {
            let offset = (y - 35).rem_euclid(30);
            let dy = if y < 35 {
                35 - y
            } else if y > end {
                y - end
            } else if offset <= 15 {
                0
            } else {
                (offset - 15).min(30 - offset)
            };
            end + (64 - dy * dy).isqrt()
        };
        (0..=right.min(SIDE - 1)).map(move |x| Cell::new(x, y))
    })
}

#[test]
fn discovery_and_old_deltas_after_long_walks() {
    for (end, known, delta_limit, search_limit) in [
        (545, 291_645, 380_000, 1_100_000),
        (1535, 2_318_067, 2_600_000, 10_000_000),
    ] {
        let mut tiles = vec![
            Tile {
                ground: Ground::Grass,
                feature: None
            };
            (SIDE * SIDE) as usize
        ];
        let pond = Cell::new(9, 9);
        tiles[(9 * SIDE + 9) as usize].ground = Ground::Water;
        let area = Area::new(
            SIDE,
            SIDE,
            tiles,
            vec![0; ((SIDE + 1) * (SIDE + 1)) as usize],
            vec![],
            Cell::new(0, 0),
        )
        .unwrap();
        let mut w = World::new(area, SEED).at_once();
        w.seed_walk(remembered_walk(end));
        let old = measure(Field::Open, "since1", delta_limit, || w.land_since(1));
        assert_eq!(old.len(), known);
        assert_snapshot(&old);
        assert!(old.iter().all(|l| l.cell != pond));
        let goal = Cell::new(end, end).center();
        let click = if end == 545 {
            goal
        } else {
            Cell::new(1600, 1600).center()
        };
        w.apply(Command::MoveTo(click)).unwrap();
        for _ in 0..131 {
            w.advance(TICK_MICROS);
        }
        let before = w.observe();
        assert_eq!(before.player.cell, Cell::new(3, 3));
        let plans = w.plans;
        measure(Field::Open, "replan", search_limit, || {
            w.advance(TICK_MICROS)
        });
        assert_eq!(w.plans, plans + 1);
        assert_eq!(w.observe().player.destination, Some(goal));
        assert_eq!(w.observe().player.cell, Cell::new(4, 4));
        assert!(
            w.land_since(before.land_revision)
                .iter()
                .any(|l| l.cell == pond)
        );
    }
}

#[test]
fn a_clear_same_row_replacement_needs_only_the_direct_path() {
    let row = format!("L{}S", ".".repeat(62));
    let mut w = World::new(super::support::build(&[&row]), SEED);
    // Scan the sparse stops and walk west once, without a flood.
    measure(Field::Open, "same row", 45, || {
        w.apply(Command::MoveTo(Cell::new(-1, 0).center()))
    })
    .unwrap();
    assert_eq!(
        w.observe().player.destination,
        Some(Cell::new(63 - SIGHT_RADIUS, 0).center())
    );
}

#[test]
fn short_and_wide_detours_pay_for_different_predecessor_storage() {
    let side = 192;
    let mut rows = vec![".".repeat(side); side];
    // Both east and south fail at (1, 0). A route must start south.
    rows[0].replace_range(..3, "S.F");
    rows[1].replace_range(1..2, "F");
    let mut w = World::new(super::support::build_owned(&rows), SEED);
    let far = Cell::new(side as i32 - 1, side as i32 - 1);
    w.seed_walk([far].into_iter());
    // Even with the distant corner in memory, a local flood needs
    // only a directory and a few rows. The wide flood needs one byte
    // per cell, one visit and one passability probe, plus the route.
    for (name, goal, limit) in [
        ("short detour", Cell::new(3, 0), 16 * side),
        ("wide detour", far, 4 * side * side),
    ] {
        measure(Field::Open, name, limit, || {
            w.apply(Command::MoveTo(goal.center()))
        })
        .unwrap();
        assert_eq!(w.observe().player.destination, Some(goal.center()));
    }
}

#[test]
fn a_distant_exact_order_can_turn_at_a_blocked_horizontal_step() {
    let mut rows = vec![".".repeat(192); 192];
    rows[0].replace_range(..3, "S.F");
    // Leave the first turn open, but block the straight diagonal later.
    rows[4].replace_range(4..5, "F");
    let mut w = World::new(super::support::build_owned(&rows), SEED);
    let far = Cell::new(191, 191);
    w.seed_walk([far].into_iter());
    measure(Field::Open, "exact turn", 2_000, || {
        w.apply(Command::MoveTo(far.center()))
    })
    .unwrap();
    assert_eq!(w.observe().player.destination, Some(far.center()));
}

#[test]
fn cloning_shares_land_records_until_a_row_changes() {
    let mut rows = vec![".".repeat(192); 32];
    rows[8].replace_range(8..9, "S");
    let mut w = World::new(super::support::build_owned(&rows), SEED).at_once();
    w.seed_walk((0..32).flat_map(|y| (0..192).map(move |x| Cell::new(x, y))));
    let original = w.land_since(0);
    assert_eq!(original.len(), 32 * 192);
    // This counter covers the land payload, not Area or the mask directory.
    let mut copy = measure(Field::Open, "clone payload", 0, || w.clone());
    copy.apply(Command::SetMove(MoveIntent::new(1000, 0)))
        .unwrap();
    copy.advance(13 * TICK_MICROS);
    measure(Field::Open, "first write", 4100 + 17 * 192 * 2, || {
        copy.advance(TICK_MICROS)
    });
    assert!(OVERHEAD.get() >= 17 * 192 * 2);
    assert_ne!(copy.land_since(0), original);
    assert_eq!(w.land_since(0), original);
}

#[test]
fn a_near_sealed_goal_bounds_extra_work_over_a_flat_flood() {
    let side = 512;
    let mut rows = vec![".".repeat(side); side];
    rows[0].replace_range(..1, "S");
    for i in [4, side - 5] {
        rows[i - 1].replace_range(i..=i, "F");
        rows[i].replace_range(i - 1..=i + 1, "F.F");
        rows[i + 1].replace_range(i..=i, "F");
    }
    let mut w = World::new(super::support::build_owned(&rows), SEED);
    let end = side as i32 - 1;
    w.seed_walk((end - 5..=end).flat_map(|y| (end - 5..=end).map(move |x| Cell::new(x, y))));
    // Both exact orders exhaust the same component. The distant one
    // uses flat storage from the start. Allow 5% extra for a local start.
    let mut cost = |i| {
        WORK.set(0);
        OVERHEAD.set(0);
        travel::VISITS.set(0);
        let order = Command::MoveTo(Cell::new(i, i).center());
        assert_eq!(w.apply(order), Err(Rejected::Unreachable));
        assert_eq!(travel::VISITS.get(), side * side - 10);
        WORK.get() + OVERHEAD.get()
    };
    let flat = cost(end - 4);
    let near = cost(4);
    println!("near sealed {near} flat {flat}");
    assert!(near <= flat + flat / 20, "near sealed {near} flat {flat}");
}

// Two lanes joined only at their southern end. From the start, the cell
// `n` steps along the lane is the flood's visit `n + 1`.
fn one_lane() -> World {
    let mut rows = vec![".".repeat(3); 320];
    rows[0].replace_range(..1, "S");
    for row in &mut rows[..127] {
        row.replace_range(1..2, "F");
    }
    rows[128] = "FFF".into();
    let mut w = World::new(super::support::build_owned(&rows), SEED);
    w.seed_walk((0..=128).flat_map(|y| (0..3).map(move |x| Cell::new(x, y))));
    w
}

#[test]
fn a_one_lane_detour_changes_storage_only_past_the_local_allowance() {
    // Issue #20, S7 review: neither the hand-over at the 256th visit nor
    // the allowance itself was fixed by a test.
    let mut w = one_lane();
    let remembered = 3 * 129;
    let mut order = |goal: Cell| {
        WORK.set(0);
        OVERHEAD.set(0);
        travel::VISITS.set(0);
        assert_eq!(w.apply(Command::MoveTo(goal.center())), Ok(()), "{goal:?}");
        assert_eq!(w.observe().player.destination, Some(goal.center()));
        let cost = WORK.get() + OVERHEAD.get();
        println!(
            "one lane {goal:?} visits {} cost {cost}",
            travel::VISITS.get()
        );
        (travel::VISITS.get(), cost)
    };
    let (visits, earlier) = order(Cell::new(2, 2));
    assert_eq!(visits, 255);
    let (visits, last_local) = order(Cell::new(2, 1));
    assert_eq!(visits, 256);
    let (visits, first_flat) = order(Cell::new(2, 0));
    assert_eq!(visits, 257);
    // One more visit inside the allowance costs a few probes. The first
    // visit past it pays at least one byte for every remembered cell.
    assert!(last_local >= earlier && last_local - earlier < remembered / 8);
    assert!(first_flat >= last_local + remembered);
}

#[test]
fn a_detour_one_visit_past_the_local_allowance_is_still_walked_to_its_end() {
    let mut w = one_lane();
    let goal = Cell::new(2, 0).center();
    w.apply(Command::MoveTo(goal)).unwrap();
    // 256 tiles at walking speed, with room for the turns.
    let limit = 2 * 256 * i64::from(MILLIMETRES_PER_TILE) * TICKS_PER_SECOND as i64
        / WALK_MILLIMETRES_PER_SECOND;
    let mut reached = None;
    for _ in 0..limit {
        let events = w.advance(TICK_MICROS);
        if let Some(Event::Reached { position, .. }) = events.last() {
            reached = Some(*position);
            break;
        }
        assert!(events.is_empty(), "{events:?}");
    }
    assert_eq!(reached, Some(goal));
    assert_eq!(w.observe().player.position, goal);
}

#[test]
fn a_sealed_start_refuses_a_near_order_without_flat_storage() {
    // Issue #20, S7: dropping the early exit for an exhausted local queue
    // changed no result, only the work.
    let side = 192;
    let mut rows = vec![".".repeat(side); side];
    rows[0].replace_range(..2, "SF");
    rows[1].replace_range(..1, "F");
    let mut w = World::new(super::support::build_owned(&rows), SEED);
    w.seed_walk([Cell::new(side as i32 - 1, side as i32 - 1)].into_iter());
    // The remembered rectangle is the whole area, yet the flood ends at
    // the start. Twin: the open neighbour world accepts the same order.
    let order = Command::MoveTo(Cell::new(3, 0).center());
    let refused = measure(Field::Open, "sealed start", 4 * side, || w.apply(order));
    assert_eq!(refused, Err(Rejected::Unreachable));
    rows[1].replace_range(..1, ".");
    let mut open = World::new(super::support::build_owned(&rows), SEED);
    assert_eq!(open.apply(order), Ok(()));
}

#[test]
fn terrain_work_scales_with_clipped_cells_and_corners() {
    let w = World::new(region(Field::Open, false), SEED);
    for (width, height) in [(1, 1), (17, 9), (128, 128)] {
        let origin = Cell::new(SIDE - width, SIDE - height);
        let cells = (width * height) as usize;
        let corners = ((width + 1) * (height + 1)) as usize;
        // One tile probe and two output bytes per cell, plus one copy per corner.
        let t = measure(Field::Open, "terrain", 3 * cells + corners, || {
            w.terrain(origin, Cell::new(128, 128)).unwrap()
        });
        assert_eq!(t.size, Cell::new(width, height));
        assert!(WORK.get() >= cells);
        assert_eq!(t.ground.capacity(), cells);
        assert_eq!(t.natural.capacity(), cells);
        assert_eq!(t.heights.capacity(), corners);
    }
}
