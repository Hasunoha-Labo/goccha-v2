//! Pins for the hand-authored frontier area. These describe the scene the
//! view was reviewed against; the rules are tested separately in `rules`.

use super::super::fixture::{DUNGEON_ENTRANCE, LANDMARK, frontier};
use super::super::*;
use super::support::{SEED, all_cells, path, route_to_entrance};

#[test]
fn the_start_is_on_the_town_road_with_the_landmark_in_view() {
    let area = frontier();
    let world = World::new(area.clone(), SEED);
    assert_eq!(area.tile(area.start()).unwrap().ground, Ground::Road);
    let land = world.land_since(0);
    let with = |feature| {
        land.iter()
            .filter(move |l| l.tile.feature == Some(feature))
            .collect::<Vec<_>>()
    };
    assert!(!with(Feature::House).is_empty(), "starts in town");
    let tower = with(Feature::Landmark);
    assert_eq!(tower.len(), 4);
    assert!(tower.iter().all(|l| l.visible));
    let entities = world.observe().entities;
    assert_eq!(entities.len(), 1);
    assert_eq!((entities[0].id, entities[0].visible), (LANDMARK, true));
}

#[test]
fn the_entrance_and_the_land_between_start_unknown() {
    let area = frontier();
    let world = World::new(area.clone(), SEED);
    let land = world.land_since(0);
    let entrance = area
        .places()
        .iter()
        .find(|p| p.id == DUNGEON_ENTRANCE)
        .unwrap();
    assert!(
        land.iter()
            .all(|l| l.tile.feature != Some(Feature::Entrance))
    );
    assert!(land.iter().all(|l| l.cell != entrance.position.cell()));
    assert!(land.iter().all(|l| l.cell != Cell::new(20, 20)));
    assert!(land.len() < (area.width() * area.height()) as usize / 4);
}

#[test]
fn only_a_detour_over_the_stepping_stones_reaches_the_entrance() {
    let area = frontier();
    let start = area.start();
    let entrance = area
        .places()
        .iter()
        .find(|p| p.id == DUNGEON_ENTRANCE)
        .unwrap()
        .position;
    let samples = 512;
    let a = start.center();
    let blocked = (0..=samples).any(|i| {
        let p = Pos {
            x: a.x + (entrance.x - a.x) * i / samples,
            y: a.y + (entrance.y - a.y) * i / samples,
        };
        !area.walkable(p.cell())
    });
    assert!(blocked, "the straight line is open");
    let route = route_to_entrance(&area);
    assert!(route.len() > 60, "{}", route.len());
    assert!(
        route
            .iter()
            .any(|c| area.tile(*c).unwrap().feature == Some(Feature::Stones))
    );
}

#[test]
fn the_hill_has_slopes_and_the_mesa_has_cliffs() {
    let area = frontier();
    let start = area.start();
    let hill_top = Cell::new(17, 4);
    assert_eq!(area.corners(hill_top).unwrap().nw, 3);
    assert!(path(&area, start, hill_top).is_some());
    let mesa_top = Cell::new(29, 12);
    assert_eq!(area.corners(mesa_top).unwrap().nw, 6);
    assert!(path(&area, start, mesa_top).is_none());
    let rim = all_cells(&area)
        .filter(|c| {
            area.corners(*c).unwrap().cliff() && area.tile(*c).unwrap().ground == Ground::Grass
        })
        .count();
    assert!(rim >= 10, "{rim}");
}

#[test]
fn one_search_suffices_on_the_frontier() {
    let area = frontier();
    assert_eq!((area.width(), area.height()), (48, 40));
    super::destination::assert_one_search(area);
}

#[test]
fn south_fence_stops_the_body_but_preserves_tangential_motion() {
    let mut contacts = 0;
    for x in [0, 3] {
        let mut w = World::new(frontier(), SEED).at_once();
        let intent = MoveIntent::new(x, if x == 0 { 1000 } else { 999 });
        w.apply(Command::SetMove(intent)).unwrap();
        w.advance(TICK_MICROS);
        let free = w.observe().player.velocity;
        assert_eq!(free.x > 0, x != 0);
        assert!(free.y > 0);
        for tick in 2..=160 {
            w.advance(TICK_MICROS);
            let p = w.observe().player;
            assert_eq!(p.intent, intent);
            assert_eq!(p.velocity.x, free.x);
            match tick {
                2..=84 => assert_eq!(p.velocity.y, free.y),
                85 => assert!(p.velocity.y > 0 && p.velocity.y < free.y),
                _ => {
                    contacts += 1;
                    assert_eq!(p.velocity.y, 0);
                }
            }
        }
    }
    assert_eq!(contacts, 150);
    println!("velocity: {contacts} ticks against the fence");
}
