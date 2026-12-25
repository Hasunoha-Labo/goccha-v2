//! Hand-computed destinations on small maps, through the command and observation API.

use super::super::*;
use super::support::*;

fn order(world: &mut World, click: Pos, goal: Pos) {
    let before = world.observe();
    assert_eq!(world.apply(Command::MoveTo(click)), Ok(()), "{click:?}");
    let after = world.observe();
    assert_eq!(after.tick, before.tick);
    assert_eq!(after.player.position, before.player.position);
    assert_eq!(after.player.requested_destination, Some(click));
    assert_eq!(after.player.intent, MoveIntent::STOP);
    assert_eq!(after.player.destination, Some(goal), "{click:?}");
}

fn arrive(world: &mut World, goal: Pos) {
    let trip = Trip::run(world, 1024);
    let end = world.observe();
    assert_eq!(end.player.position, goal);
    assert_eq!(end.player.requested_destination, None);
    assert_eq!(end.player.destination, None);
    assert_eq!(
        trip.events,
        [(
            trip.frames.len() - 1,
            Event::Reached {
                position: goal,
                tick: end.tick
            }
        )]
    );
    assert!(advance_ticks(world, 32).is_empty());
    assert_eq!(world.observe().player.position, goal);
}

#[test]
fn blocked_ground_features_cliffs_and_edges_use_reachable_centres() {
    let click = Cell::new(3, 0).center();
    for obstacle in ["~", "R", "q", "T", "H", "F", "L", "!!"] {
        let mut world = World::new(build(&[&format!("S..{obstacle}")]), SEED);
        let goal = Cell::new(2, 0).center();
        order(&mut world, click, goal);
        arrive(&mut world, goal);
    }
    for row in ["S..o", "S...", "S..,"] {
        let mut world = World::new(build(&[row]), SEED);
        order(&mut world, click, click);
        arrive(&mut world, click);
    }
    for (x, y) in [
        (i32::MIN, i32::MIN),
        (i32::MAX, i32::MAX),
        (-1, 512),
        (4096, 512),
    ] {
        let mut world = World::new(build(&[".S.."]), SEED);
        let goal = Cell::new(if x < 0 { 0 } else { 3 }, 0).center();
        order(&mut world, Pos { x, y }, goal);
        arrive(&mut world, goal);
    }
}

#[test]
fn nearest_uses_the_click_then_north_then_west_and_requires_a_route() {
    // A fence is transparent. All four neighbours are known, equally
    // distant at the centre, but the east one wins one unit farther east.
    let mut world = World::new(build(&[".....", "..F..", "....S"]), SEED);
    let click = Cell::new(2, 1).center();
    order(&mut world, click, Cell::new(2, 0).center());
    order(
        &mut world,
        Pos {
            x: click.x + 1,
            ..click
        },
        Cell::new(3, 1).center(),
    );
    let mut world = World::new(build(&["..F..", "....S"]), SEED);
    order(
        &mut world,
        Cell::new(2, 0).center(),
        Cell::new(1, 0).center(),
    );

    // The nearer bank across two water tiles is known but disconnected.
    let mut world = World::new(build(&["S..~~."]), SEED);
    let bank = Cell::new(2, 0).center();
    order(&mut world, Cell::new(4, 0).center(), bank);
    arrive(&mut world, bank);

    // Only the current cell can be reached. Arrival still belongs to a tick.
    let mut world = World::new(build(&["SFF."]), SEED);
    let start = world.observe().player.position;
    order(&mut world, Cell::new(2, 0).center(), start);
    assert_eq!(
        world.advance(TICK_MICROS),
        [Event::Reached {
            position: start,
            tick: 1
        }]
    );
    assert!(world.advance(TICK_MICROS).is_empty());
}

#[test]
fn an_unseen_click_changes_the_target_only_on_the_first_sighting() {
    // Neither is told of from further off than everything is seen.
    for ground in [Ground::Rock, Ground::Water] {
        let click = Cell::new(12, 0).center();
        let bank = Cell::new(11, 0).center();
        let mut open = World::new(build(&["S............"]), SEED);
        let mut blocked = open.clone();
        blocked.area_mut().set_tile(
            click.cell(),
            Tile {
                ground,
                feature: None,
            },
        );
        for w in [&mut open, &mut blocked] {
            order(w, click, click);
        }
        let mut blind = 0;
        while blind < 300 {
            assert_eq!(frame(&open, 0), frame(&blocked, 0));
            assert_eq!(blocked.observe().player.destination, Some(click));
            let prev = blocked.observe().player.position;
            assert!(open.advance(TICK_MICROS).is_empty());
            assert!(blocked.advance(TICK_MICROS).is_empty());
            let at = blocked.observe().player.position;
            assert_ne!(at, prev);
            assert_eq!(open.observe().player.position, at);
            if blocked.land_since(0).iter().any(|l| l.cell == click.cell()) {
                assert_ne!(open.land_since(0), blocked.land_since(0));
                assert_eq!(open.observe().player.destination, Some(click));
                assert_eq!(blocked.observe().player.destination, Some(bank));
                break;
            }
            blind += 1;
        }
        assert!((1..300).contains(&blind));
        let prev = blocked.observe().player.position;
        assert!(blocked.advance(TICK_MICROS).is_empty());
        assert!(blocked.observe().player.position.x > prev.x);
        arrive(&mut blocked, bank);
        arrive(&mut open, click);
    }
}

#[test]
fn a_replacement_uses_only_known_stops_and_can_improve_as_land_is_seen() {
    // A distant landmark is visible, its approaches are not. The first
    // available stop is on the sight boundary, even on a clear road.
    let mut a = World::new(build(&["S...........L"]), SEED);
    let mut b = World::new(build(&["S.........R.L"]), SEED);
    let click = Cell::new(12, 0).center();
    let first = Cell::new(SIGHT_RADIUS, 0).center();
    for w in [&mut a, &mut b] {
        order(w, click, first);
    }
    let mut saw_better = false;
    for _ in 0..300 {
        assert_eq!(frame(&a, 0), frame(&b, 0));
        assert!(a.advance(TICK_MICROS).is_empty());
        assert!(b.advance(TICK_MICROS).is_empty());
        if a.land_since(0).iter().any(|l| l.cell == Cell::new(10, 0)) {
            break;
        }
        saw_better |= a.observe().player.destination == Some(Cell::new(9, 0).center());
    }
    assert!(saw_better);
    assert_ne!(a.land_since(0), b.land_since(0));
    assert_eq!(
        a.observe().player.destination,
        Some(Cell::new(10, 0).center())
    );
    assert_eq!(
        b.observe().player.destination,
        Some(Cell::new(9, 0).center())
    );
    arrive(&mut a, Cell::new(11, 0).center());
    arrive(&mut b, Cell::new(9, 0).center());
}

#[test]
fn seeing_a_tree_removed_restores_the_original_point_even_on_arrival() {
    // Travel review 5b. The tree overlaps the body at the clicked point.
    for wait in [0, ticks_to_walk(2 * i64::from(UNITS_PER_TILE)) as u64 - 1] {
        let mut w = World::new(build(&[".....", "S..T.", "....."]), SEED);
        let click = Pos { x: 3000, y: 1536 };
        order(&mut w, click, Cell::new(2, 1).center());
        assert!(advance_ticks(&mut w, wait).is_empty());
        w.area_mut().set_tile(
            Cell::new(3, 1),
            Tile {
                ground: Ground::Grass,
                feature: None,
            },
        );
        assert!(w.advance(TICK_MICROS).is_empty());
        assert_eq!(w.observe().player.destination, Some(click));
        arrive(&mut w, click);
    }
}

#[test]
fn replacing_and_stopping_orders_discards_both_old_targets() {
    for x in [1, 0] {
        let mut w = World::new(build(&["F...S...T"]), SEED).at_once();
        order(&mut w, Cell::new(8, 0).center(), Cell::new(7, 0).center());
        assert!(advance_ticks(&mut w, 10).is_empty());
        let goal = Cell::new(1, 0).center();
        order(&mut w, Cell::new(x, 0).center(), goal);
        assert!(advance_ticks(&mut w, 5).is_empty());
        let mut moving = w.clone();
        let at = w.observe().player.position;
        w.apply(Command::Stop).unwrap();
        assert!(advance_ticks(&mut w, 256).is_empty());
        assert_eq!(w.observe().player.position, at);
        assert_eq!(w.observe().player.destination, None);
        assert_eq!(w.observe().player.requested_destination, None);
        arrive(&mut moving, goal);
    }
}

#[test]
fn unknown_edge_clicks_stay_exact_until_seen() {
    for row in ["S...........", "S..........~"] {
        let mut w = World::new(build(&[row]), SEED);
        let click = Pos {
            x: 11 * UNITS_PER_TILE + 10,
            y: 1,
        };
        order(&mut w, click, click);
        let expected = if row.ends_with('~') { 10 } else { 11 };
        arrive(&mut w, Cell::new(expected, 0).center());
    }
}

#[test]
fn a_world_with_no_standable_cell_cannot_offer_a_substitute() {
    // Only the test terrain editor can remove the ground under the player.
    let mut w = World::new(build(&["S"]), SEED);
    let here = w.observe().player.position;
    w.area_mut().set_tile(
        here.cell(),
        Tile {
            ground: Ground::Rock,
            feature: None,
        },
    );
    w.advance(TICK_MICROS);
    let before = frame(&w, 0);
    assert_eq!(w.apply(Command::MoveTo(here)), Err(Rejected::Unreachable));
    assert_eq!(frame(&w, 0), before);
}

#[test]
fn a_nearer_diagonal_beats_a_shorter_walk_and_manhattan_distance() {
    // From the fence at (3, 0), (1, 2) is sqrt(8) away, (0, 0) is 3 away.
    // All other reachable centres are farther.
    let mut w = World::new(build(&["SFFF", ".FFF", "..FF"]), SEED);
    let goal = Cell::new(1, 2).center();
    order(&mut w, Cell::new(3, 0).center(), goal);
    arrive(&mut w, goal);
}

#[test]
fn a_known_stop_can_require_an_unknown_detour() {
    // Water splits the banks. The only possible gap is
    // beyond sight. Until then the nearer east bank must win in both.
    let make = |last: &str| {
        let mut rows = vec!["..~.."; 9];
        rows[0] = "S.~.~";
        rows[8] = last;
        World::new(build(&rows), SEED)
    };
    let (mut open, mut shut) = (make("....."), make("..~.."));
    let click = Cell::new(4, 0).center();
    let east = Cell::new(3, 0).center();
    let west = Cell::new(1, 0).center();
    let gap = Cell::new(2, 8);
    for w in [&mut open, &mut shut] {
        let land = w.land_since(0);
        assert!(land.iter().any(|l| l.cell == east.cell()));
        assert!(!land.iter().any(|l| l.cell == gap));
        order(w, click, east);
    }
    for _ in 0..300 {
        assert_eq!(frame(&open, 0), frame(&shut, 0));
        assert!(open.advance(TICK_MICROS).is_empty());
        assert!(shut.advance(TICK_MICROS).is_empty());
        if open.land_since(0).iter().any(|l| l.cell == gap) {
            break;
        }
    }
    assert_ne!(open.land_since(0), shut.land_since(0));
    assert_eq!(
        open.observe().player.position,
        shut.observe().player.position
    );
    assert_eq!(open.observe().player.destination, Some(east));
    assert_eq!(shut.observe().player.destination, Some(west));
    arrive(&mut open, east);
    arrive(&mut shut, west);
}

#[test]
fn an_unseen_removal_does_not_change_a_remembered_stop() {
    let mut tree = World::new(build(&["T.S.........."]), SEED);
    let click = Cell::new(0, 0).center();
    let near = Cell::new(1, 0).center();
    let far = Cell::new(12, 0).center();
    order(&mut tree, far, far);
    arrive(&mut tree, far);
    let visible = |w: &World| {
        w.land_since(0)
            .into_iter()
            .find(|l| l.cell == click.cell())
            .expect("remembered tree")
            .visible
    };
    assert!(!visible(&tree));
    let mut cleared = tree.clone();
    cleared.area_mut().set_tile(
        click.cell(),
        Tile {
            ground: Ground::Grass,
            feature: None,
        },
    );
    for w in [&mut tree, &mut cleared] {
        order(w, click, near);
    }
    for _ in 0..300 {
        assert_eq!(frame(&tree, 0), frame(&cleared, 0));
        assert!(tree.advance(TICK_MICROS).is_empty());
        assert!(cleared.advance(TICK_MICROS).is_empty());
        if visible(&tree) {
            break;
        }
    }
    assert!(visible(&tree) && visible(&cleared));
    assert_eq!(tree.observe().player.destination, Some(near));
    assert_eq!(cleared.observe().player.destination, Some(click));
    arrive(&mut tree, near);
    arrive(&mut cleared, click);
}

// Performance instrumentation is separate from the rules above.
pub(super) fn assert_one_search(area: Area) {
    let count = (area.width() * area.height()) as usize;
    let mut world = World::new(area, SEED);
    let click = Pos {
        x: i32::MAX,
        y: i32::MIN,
    };
    let before = travel::VISITS.get();
    world.apply(Command::MoveTo(click)).unwrap();
    let visits = travel::VISITS.get() - before;
    assert!(
        (1..=count).contains(&visits),
        "{visits} visits for {count} tiles"
    );
}

#[test]
fn one_search_suffices_on_a_large_open_area() {
    let mut rows = vec![".".repeat(256); 192];
    rows[0].replace_range(0..1, "S");
    assert_one_search(build_owned(&rows));
}

#[test]
fn an_outside_click_can_stop_on_the_last_cell_of_a_block() {
    let row = format!("L{}S", ".".repeat(62));
    let mut w = World::new(build(&[&row]), SEED);
    assert!(w.land_since(0).iter().any(|v| v.cell == Cell::new(0, 0)));
    order(&mut w, Cell::new(64, 0).center(), Cell::new(63, 0).center());
}
