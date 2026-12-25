use super::{SEEDS, compact, play};
use goccha_sim::explore::*;

// A road past a house towards a tower. In the blocked twin a transparent
// fence spans the map so the entrance can be discovered but never entered.
fn road(t: SurfaceTuning, barrier: Option<Feature>) -> Area {
    let start = Cell::new(0, 1);
    let entrance = Cell::new(t.sight_radius * 2, start.y);
    // The tower stays visible over the trees even at close range.
    let tower = Cell::new(entrance.x + 1, start.y);
    let (w, h) = (tower.x + 1, start.y + 2);
    let mut tiles = vec![
        Tile {
            ground: Ground::Grass,
            feature: None
        };
        (w * h) as usize
    ];
    let index = |c: Cell| (c.y * w + c.x) as usize;
    for x in 0..w {
        tiles[index(Cell::new(x, start.y))].ground = Ground::Road;
    }
    tiles[index(Cell::new(start.x, start.y - 1))].feature = Some(Feature::House);
    if let Some(feature) = barrier {
        for y in 0..h {
            tiles[index(Cell::new(entrance.x - 1, y))].feature = Some(feature);
        }
    }
    tiles[index(entrance)].feature = Some(Feature::Entrance);
    tiles[index(tower)].feature = Some(Feature::Landmark);
    let places = vec![
        Place {
            id: EntityId(1),
            kind: EntityKind::Landmark,
            position: tower.center(),
        },
        Place {
            id: EntityId(2),
            kind: EntityKind::DungeonEntrance,
            position: entrance.center(),
        },
    ];
    Area::new(
        w,
        h,
        tiles,
        vec![0; ((w + 1) * (h + 1)) as usize],
        places,
        start,
    )
    .unwrap()
}

#[test]
fn same_driver_reaches_only_the_open_entrance() {
    let mut cases = 0;
    for t in [SurfaceTuning::default(), compact().tuning] {
        for barrier in [None, Some(Feature::Fence), Some(Feature::Tree)] {
            let seed = SEEDS[0];
            println!("control seed={seed} barrier={barrier:?} tuning={t:?}");
            let walk = play(|| World::with_tuning(road(t, barrier), seed, t).unwrap(), t);
            assert!(walk.left_town && walk.distant_landmark);
            assert!(walk.saw_nearby_landmark, "tower disappeared on approach");
            assert_eq!(walk.discovered, barrier != Some(Feature::Tree));
            assert_eq!(walk.arrived, barrier.is_none());
            assert_eq!(walk.reached(), barrier.is_none());
            cases += 1;
        }
    }
    assert!(cases > 0);
    println!(
        "---> M1 Stage 1 controls: {cases} cases, open reached, fenced discovered but not reached, tree screen hidden"
    );
}

#[test]
fn tuning_controls_both_sight_ranges_and_walking_speed() {
    let seed = SEEDS[0];
    let mut cases = 0;
    for t in [SurfaceTuning::default(), compact().tuning] {
        println!("seed={seed} tuning={t:?}");
        let area = road(t, None);
        let mut world = World::with_tuning(area.clone(), seed, t).unwrap();
        let o = world.observe();
        let start = o.player.cell;
        let edge = Cell::new(start.x + t.sight_radius, start.y);
        let beyond = Cell::new(edge.x + 1, edge.y);
        let land = world.land_since(0);
        assert!(land.iter().any(|l| l.cell == edge && l.visible));
        assert!(!land.iter().any(|l| l.cell == beyond));
        let tower = o
            .entities
            .iter()
            .find(|e| e.kind == EntityKind::Landmark)
            .unwrap();
        let limited = SurfaceTuning {
            far_sight_radius: tower.cell.x - start.x - 1,
            ..t
        };
        let nearer = World::with_tuning(area, seed, limited).unwrap();
        let mut noticed = nearer.observe().entities.into_iter();
        assert!(noticed.all(|e| e.kind != EntityKind::Landmark));
        assert!(!nearer.land_since(0).iter().any(|l| l.cell == tower.cell));
        world.apply(Command::MoveTo(edge.center())).unwrap();
        // Past the ramp.
        for _ in 0..TICKS_PER_SECOND / 2 {
            world.advance(TICK_MICROS);
        }
        let velocity = world.observe().player.velocity;
        assert_eq!(velocity.y, 0);
        assert_eq!(
            velocity.x * TICKS_PER_SECOND as i64 * i64::from(MILLIMETRES_PER_TILE),
            t.walk_mm_per_second * i64::from(UNITS_PER_TILE) * Velocity::SUBUNITS_PER_UNIT
        );
        cases += 1;
    }
    assert!(cases > 0);
    println!("walking and sight: {cases} cases");
}

#[test]
fn the_only_tower_must_be_in_range_at_departure() {
    let seed = SEEDS[0];
    let t = SurfaceTuning::default();
    let area = road(t, None);
    let initial = World::new(area.clone(), seed).observe();
    let [tower, _entrance] = initial.entities.as_slice() else {
        panic!("seed={seed}: expected a landmark and the entrance before it");
    };
    assert_eq!(tower.kind, EntityKind::Landmark);
    assert_eq!(tower.cell.y, initial.player.cell.y);
    let distance = tower.cell.x - initial.player.cell.x;
    for far_sight_radius in [distance - 1, distance] {
        println!("seed={seed} tower={distance} range={far_sight_radius}");
        let tuning = SurfaceTuning {
            far_sight_radius,
            ..t
        };
        let walk = play(
            || World::with_tuning(area.clone(), seed, tuning).unwrap(),
            tuning,
        );
        assert_eq!(walk.distant_landmark, far_sight_radius == distance);
        assert_eq!(walk.reached(), far_sight_radius == distance);
    }
    println!("tower boundary: 2 cases");
}

#[test]
fn a_seen_tower_can_be_remembered_after_walking_out_of_range() {
    let seed = SEEDS[0];
    let t = SurfaceTuning::default();
    println!("seed={seed} range={}", t.far_sight_radius);
    // The tower starts exactly in range. The only step is away from it.
    let start = Cell::new(t.far_sight_radius, 0);
    let tower = Cell::new(0, 0);
    let width = start.x + 2;
    let mut tiles = vec![
        Tile {
            ground: Ground::Water,
            feature: None
        };
        width as usize
    ];
    tiles[0] = Tile {
        ground: Ground::Stone,
        feature: Some(Feature::Landmark),
    };
    for tile in &mut tiles[start.x as usize..] {
        tile.ground = Ground::Road;
    }
    let place = Place {
        id: EntityId(1),
        kind: EntityKind::Landmark,
        position: tower.center(),
    };
    let area = Area::new(
        width,
        1,
        tiles,
        vec![0; 2 * (width as usize + 1)],
        vec![place],
        start,
    )
    .unwrap();
    let walk = play(|| World::new(area.clone(), seed), t);
    assert!(walk.distant_landmark);
    assert!(!walk.land[&tower].visible);
    assert_eq!(walk.land[&tower].tile.feature, Some(Feature::Landmark));
    println!("remembered tower: 1 case");
}
