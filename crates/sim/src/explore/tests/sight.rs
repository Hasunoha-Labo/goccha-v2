//! Sight. Expectations come from an exact ray oracle in `support` with its
//! own table of what blocks sight, not from the rules under test.

use super::super::*;
use super::support::*;

mod below;
mod houses;

fn seen_at_start(rows: &[&str]) -> Vec<Cell> {
    World::new(build(rows), SEED)
        .land_since(0)
        .iter()
        .map(|l| l.cell)
        .collect()
}

#[test]
fn a_cell_no_clear_line_reaches_stays_unseen() {
    // Issue #20, finding 1: rocks at (0,1), (2,1) and (3,3) leave no clear
    // straight line from (0,0) to the entrance at (4,3).
    let rows = ["S....", "#.#..", ".....", "...#E"];
    let world = World::new(build(&rows), SEED);
    let seen: Vec<Cell> = world.land_since(0).iter().map(|l| l.cell).collect();
    assert!(
        !seen.contains(&Cell::new(4, 3)),
        "the hidden entrance tile was seen"
    );
    assert!(
        world.observe().entities.is_empty(),
        "the hidden entrance was noticed"
    );
    // Twin: the segment to (4, 3) crosses (2, 1) and (3, 3); with neither
    // in the way the entrance is in plain sight.
    let open = seen_at_start(&["S....", "#....", ".....", "....E"]);
    assert!(open.contains(&Cell::new(4, 3)));
}

#[test]
fn a_cell_seen_past_only_through_unseen_land_stays_unseen() {
    // From (0,0) the segment to (4,1) passes (1,0), (2,0), (2,1) and
    // (3,1). (2,1) is itself hidden by the tree at (1,1), so (4,1) is not
    // seen either, whatever (2,1) holds.
    let seen = |rows: &[&str]| {
        let world = World::new(build(rows), SEED);
        (world.observe(), world.land_since(0))
    };
    let (_, land) = seen(&["S....", ".T..."]);
    let cells: Vec<Cell> = land.iter().map(|l| l.cell).collect();
    assert!(!cells.contains(&Cell::new(2, 1)));
    assert!(!cells.contains(&Cell::new(4, 1)));
    assert_eq!(seen(&["S....", ".T..."]), seen(&["S....", ".T#.."]));
    // Twin: without the tree both are seen.
    let (_, land) = seen(&["S....", "....."]);
    assert!(land.iter().any(|l| l.cell == Cell::new(4, 1)));
}

/// Everything a client can learn after each step of a script.
#[derive(Debug, PartialEq, Eq)]
struct Step {
    answer: Option<Result<(), Rejected>>,
    events: Vec<Event>,
    observation: Observation,
    land: Vec<LandView>,
}

/// Runs the same orders in two worlds and requires every step to match for
/// as long as neither has seen a tile that differs between them. A tile
/// differs if its ground, feature or any corner height does: a corner is
/// part of the surface of every tile around it, so it may be perceived
/// through any of them, but nothing else about an unseen tile may. Returns
/// how many steps were compared that way, and whether the worlds differed
/// once such a tile was seen.
fn compare_blind(a: &[String], b: &[String], orders: &[Pos]) -> (usize, bool) {
    let (x, y) = (build_owned(a), build_owned(b));
    let differing: Vec<Cell> = all_cells(&x)
        .filter(|&c| (x.tile(c), x.corners(c)) != (y.tile(c), y.corners(c)))
        .collect();
    let mut worlds = [World::new(x, SEED), World::new(y, SEED)];
    let knows = |w: &World| w.land_since(0).iter().any(|l| differing.contains(&l.cell));
    let mut blind = 0;
    let mut step = |worlds: &mut [World; 2], act: &dyn Fn(&mut World) -> Step| {
        let steps = [act(&mut worlds[0]), act(&mut worlds[1])];
        if knows(&worlds[0]) || knows(&worlds[1]) {
            return Some(steps[0] != steps[1]);
        }
        assert_eq!(
            steps[0], steps[1],
            "{a:?} vs {b:?}: differ while {differing:?} are unseen"
        );
        blind += 1;
        None
    };
    let look = |w: &World, answer, events| Step {
        answer,
        events,
        observation: w.observe(),
        land: w.land_since(0),
    };
    for &order in orders {
        if let Some(differ) = step(&mut worlds, &|w| {
            let answer = w.apply(Command::MoveTo(order));
            look(w, Some(answer), Vec::new())
        }) {
            return (blind, differ);
        }
        for _ in 0..160 {
            let mut ended = false;
            if let Some(differ) = step(&mut worlds, &|w| {
                let events = w.advance(TICK_MICROS);
                look(w, None, events)
            }) {
                return (blind, differ);
            }
            for w in &worlds {
                ended |= w.observe().player.destination.is_none();
            }
            if ended {
                break;
            }
        }
    }
    (blind, false)
}

#[test]
fn land_never_seen_changes_nothing_the_character_learns() {
    // Issue #20 review of the travel commits, finding 1: on 2x5, (1,3)
    // as fence or rock changed when `unreachable` was reported.
    let scene = |x: char| -> Vec<String> {
        ["S.", "..", ".R", format!(".{x}").as_str(), ".R"]
            .iter()
            .map(|r| r.to_string())
            .collect()
    };
    let order = [Pos { x: 1536, y: 4608 }];
    let (blind, _) = compare_blind(&scene('F'), &scene('R'), &order);
    assert!(blind > 0);

    // Random hilly worlds: every cell unseen at the start, as other ground,
    // feature and height, against the original, under a few travel orders.
    let mut rng = Lcg(0x2545_f491_4f6c_dd1d);
    let (mut compared, mut blind_steps, mut differed) = (0, 0, 0);
    for _ in 0..12 {
        let (w, h) = (7, 6);
        let rows: Vec<Vec<char>> = random_rows(&mut rng, w, h)
            .iter()
            .map(|r| r.chars().collect())
            .collect();
        let text = |rows: &Vec<Vec<char>>| -> Vec<String> {
            rows.iter().map(|r| r.iter().collect()).collect()
        };
        let base = text(&rows);
        let world = World::new(build_owned(&base), SEED);
        let start_seen: Vec<Cell> = world.land_since(0).iter().map(|l| l.cell).collect();
        let orders: Vec<Pos> = (0..3)
            .map(|_| Cell::new(rng.below(w as u64) as i32, rng.below(h as u64) as i32).center())
            .collect();
        for y in 0..h {
            for x in 0..w {
                let cell = Cell::new(x as i32, y as i32);
                if start_seen.contains(&cell) {
                    continue;
                }
                for other in ['.', 'F', 'R', '#', ':', '~'] {
                    if rows[y][x] == other {
                        continue;
                    }
                    let mut changed = rows.clone();
                    changed[y][x] = other;
                    let (blind, differ) = compare_blind(&base, &text(&changed), &orders);
                    compared += 1;
                    blind_steps += blind;
                    differed += usize::from(differ);
                }
            }
        }
    }
    assert!(compared > 1500, "only {compared} pairs");
    assert!(blind_steps > 100_000, "only {blind_steps} blind steps");
    // Positive twin: once seen, the change does show.
    assert!(differed > 600, "only {differed} pairs differed once seen");
}

#[test]
fn a_landmark_seen_from_afar_shows_nothing_else_on_its_cell() {
    // Issue #20, finding 2: an entrance sharing the landmark's cell behind
    // a rock was noticed through the landmark's silhouette.
    let noticed = |rows: &[&str]| {
        let area = build(rows);
        let at = Cell::new(6, 0);
        let mut places = area.places().to_vec();
        places.push(Place {
            id: EntityId(30),
            kind: EntityKind::DungeonEntrance,
            position: at.center(),
        });
        let world = World::new(rebuild(&area, area.start(), places), SEED);
        let shown: Vec<(EntityKind, bool)> = world
            .observe()
            .entities
            .iter()
            .map(|e| (e.kind, e.visible))
            .collect();
        let tile = world.land_since(0).into_iter().find(|l| l.cell == at);
        (shown, tile.map(|l| l.visible))
    };
    let (shown, tile) = noticed(&["S.R...L", "......."]);
    assert_eq!(shown, [(EntityKind::Landmark, true)]);
    assert_eq!(tile, Some(true), "the silhouette itself shows");
    // Twin: in clear sight both are noticed.
    let (shown, _) = noticed(&["S.....L", "......."]);
    assert_eq!(
        shown,
        [
            (EntityKind::Landmark, true),
            (EntityKind::DungeonEntrance, true)
        ]
    );
}

#[test]
fn every_opaque_tile_hides_what_lies_behind_it() {
    // Straight behind each kind of tile, two cells on: hidden exactly when
    // this test's own table says the tile hides.
    for symbol in ['#', 'R', 'T', 'H', 'L', 'F', '~', 'o', 'E', ',', '.'] {
        let rows = [format!("S.{symbol}.."), ".....".to_string()];
        let area = build_owned(&rows);
        let hides_it = hides(area.tile(Cell::new(2, 0)).unwrap());
        assert_eq!(hides_it, "#RTHL".contains(symbol), "{symbol:?}");
        let seen = World::new(area, SEED)
            .land_since(0)
            .iter()
            .any(|l| l.cell == Cell::new(4, 0));
        assert_eq!(seen, !hides_it, "{symbol:?}");
    }
}

#[test]
fn moving_without_a_land_change_preserves_the_last_delta() {
    let mut w = World::new(build(&["S."]), SEED).at_once();
    let initial = w.land_since(0);
    assert_eq!(initial.len(), 2);
    w.apply(Command::SetMove(MoveIntent::new(FULL, 0))).unwrap();
    w.advance(14 * TICK_MICROS);
    assert_eq!(w.observe().player.cell, Cell::new(1, 0));
    assert_eq!(w.observe().land_revision, 1);
    assert_eq!(w.land_since(0), initial);
}

#[test]
fn unseen_house_cannot_change_object_discovery_or_pickup_answers() {
    let first = ObservedId(1.try_into().unwrap());
    let make = |rows: &[&str], items: &str| {
        World::from_definitions(build(rows), SEED, items, &[]).unwrap()
    };
    let item = "1\t4608\t1536\t鉄\t1";
    let mut open = make(&["S....", ".T..."], item);
    let mut house = make(&["S....", ".TH.."], item);
    for _ in 0..2 {
        assert_eq!(open.observe(), house.observe());
        assert_eq!(open.land_since(0), house.land_since(0));
        assert!(!open.land_since(0).iter().any(|v| v.cell == Cell::new(2, 1)));
        assert_eq!(open.objects(), house.objects());
        for w in [&mut open, &mut house] {
            assert_eq!(w.objects(), Objects::default());
            let unavailable = Err(Rejected::Pickup(PickupRefusal::Unavailable));
            assert_eq!(w.query(Query::PickUp(first)), unavailable);
            assert_eq!(w.apply(Command::PickUp(first)), unavailable);
            w.advance(TICK_MICROS);
        }
    }
    // Without the tree, the intervening tile is visible and can block sight.
    let clear = make(&["S....", "....."], item);
    let blocked = make(&["S....", "..H.."], item);
    assert_ne!(clear.land_since(0), blocked.land_since(0));
    assert_eq!(clear.objects().items[0].observed_id, first);
    assert_eq!(
        clear.query(Query::PickUp(first)),
        Err(Rejected::Pickup(PickupRefusal::OutOfReach))
    );
    assert_eq!(blocked.objects(), Objects::default());

    // Even a visible destination cell can have a subcell ray that passes
    // through (4,1). The ray to the centre avoids that unseen cell.
    let pair = "1\t4992\t2176\t陰\t1\n2\t4608\t2560\t中央\t1";
    let a = make(&["S.T..", ".....", "....."], pair);
    let b = make(&["S.T..", "....H", "....."], pair);
    assert_eq!(a.land_since(0), b.land_since(0));
    assert!(!a.land_since(0).iter().any(|v| v.cell == Cell::new(4, 1)));
    assert!(a.land_since(0).iter().any(|v| v.cell == Cell::new(4, 2)));
    assert_eq!(a.objects(), b.objects());
    let items = a.objects().items;
    assert_eq!(items.len(), 1);
    assert_eq!(
        (items[0].name.as_str(), items[0].observed_id),
        ("中央", first)
    );
}
