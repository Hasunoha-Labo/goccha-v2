use super::SEEDS;
use goccha_sim::explore::*;

fn field(start: Cell, cells: &[(Cell, Ground)]) -> Area {
    let side = 5;
    let mut tiles = vec![
        Tile {
            ground: Ground::Grass,
            feature: None
        };
        (side * side) as usize
    ];
    for &(cell, ground) in cells {
        tiles[(cell.y * side + cell.x) as usize].ground = ground;
    }
    Area::new(
        side,
        side,
        tiles,
        vec![0; ((side + 1) * (side + 1)) as usize],
        vec![],
        start,
    )
    .unwrap()
}

#[test]
fn diagonal_contact_requires_sight_before_movement() {
    let seed = SEEDS[0];
    let start = Cell::new(1, 1);
    let corner = Cell::new(2, 2);
    let order = Command::MoveTo(Cell::new(3, 3).center());
    let min = SurfaceTuning::MIN_DETAIL_RADIUS;
    for radius in [min - 1, min] {
        println!("seed={seed} sight_radius={radius}");
        let t = SurfaceTuning {
            sight_radius: radius,
            ..SurfaceTuning::default()
        };
        let [a, b] = [Ground::Grass, Ground::Rock]
            .map(|g| World::with_tuning(field(start, &[(corner, g)]), seed, t));
        if radius < min {
            assert_eq!(a.err(), Some(RegionError::Tuning));
            assert_eq!(b.err(), Some(RegionError::Tuning));
            continue;
        }
        let (mut open, mut blocked) = (a.unwrap(), b.unwrap());
        for w in [&mut open, &mut blocked] {
            assert!(
                w.land_since(0)
                    .iter()
                    .any(|l| l.cell == corner && l.visible)
            );
            w.apply(order).unwrap();
        }
        assert_ne!(open.land_since(0), blocked.land_since(0));
        for _ in 0..TICKS_PER_SECOND {
            for w in [&mut open, &mut blocked] {
                assert!(
                    !w.advance(TICK_MICROS)
                        .iter()
                        .any(|e| matches!(e, Event::Unreachable { .. }))
                );
            }
            assert_ne!(blocked.observe().player.cell, corner);
            if open.observe().player.cell == corner {
                break;
            }
        }
        assert_eq!(open.observe().player.cell, corner);
    }
    println!("diagonal contact: 2 pairs");
}

// From a tile's north-west corner the western edge of the disc comes
// closest to the unseen tile two columns west and one row north.
#[test]
fn fastest_step_cannot_hit_an_unseen_second_column() {
    let seed = SEEDS[0];
    let start = Cell::new(2, 2);
    let hidden = Cell::new(0, 1);
    let corner = Pos {
        x: start.x * UNITS_PER_TILE,
        y: start.y * UNITS_PER_TILE,
    };
    let max = SurfaceTuning::MAX_WALK_MM_PER_SECOND;
    let t = SurfaceTuning {
        sight_radius: SurfaceTuning::MIN_DETAIL_RADIUS,
        walk_mm_per_second: max,
        ramp_milliseconds: 0,
        ..SurfaceTuning::default()
    };
    for order in [
        Command::SetMove(MoveIntent::new(-i64::from(MOVE_FULL), 0)),
        Command::MoveTo(Pos {
            x: corner.x - UNITS_PER_TILE,
            ..corner
        }),
    ] {
        println!("seed={seed} speed={max} order={order:?}");
        let [mut open, mut rock] = [Ground::Grass, Ground::Rock].map(|g| {
            let mut w = World::with_tuning(field(start, &[(hidden, g)]), seed, t).unwrap();
            w.apply(Command::MoveTo(corner)).unwrap();
            w.advance(TICK_MICROS * MAX_TICKS_PER_ADVANCE);
            assert_eq!(w.observe().player.position, corner);
            assert!(!w.land_since(0).iter().any(|l| l.cell == hidden));
            w.apply(order).unwrap();
            w
        });
        assert_eq!(open.observe(), rock.observe());
        assert_eq!(open.land_since(0), rock.land_since(0));
        assert_eq!(open.advance(TICK_MICROS), rock.advance(TICK_MICROS));
        assert_eq!(
            open.observe().player.position,
            rock.observe().player.position
        );
        assert_eq!(
            open.observe().player.position.x,
            UNITS_PER_TILE + BODY_RADIUS_UNITS
        );
        assert_ne!(open.land_since(0), rock.land_since(0));
    }
    let unsafe_speed = SurfaceTuning {
        walk_mm_per_second: max + 1,
        ..t
    };
    assert_eq!(
        World::with_tuning(field(start, &[(hidden, Ground::Rock)]), seed, unsafe_speed).err(),
        Some(RegionError::Tuning)
    );
    println!("fastest step: 2 pairs, 1 rejected speed");
}

// Both opaque sides hide the diagonal even at the minimum valid radius.
// Neither the direct sweep nor a slide may reveal which ground is behind them.
#[test]
fn a_screened_diagonal_does_not_change_contact() {
    let seed = SEEDS[0];
    let start = Cell::new(1, 1);
    let diagonal = Cell::new(2, 2);
    let t = SurfaceTuning {
        sight_radius: SurfaceTuning::MIN_DETAIL_RADIUS,
        walk_mm_per_second: SurfaceTuning::MAX_WALK_MM_PER_SECOND,
        ..SurfaceTuning::default()
    };
    let full = i64::from(MOVE_FULL);
    for order in [
        Command::SetMove(MoveIntent::new(full, full)),
        Command::MoveTo(diagonal.center()),
    ] {
        println!("seed={seed} order={order:?}");
        let [mut a, mut b] = [Ground::Grass, Ground::Rock].map(|g| {
            let area = field(
                start,
                &[
                    (Cell::new(1, 2), Ground::Rock),
                    (Cell::new(2, 1), Ground::Rock),
                    (diagonal, g),
                ],
            );
            let mut w = World::with_tuning(area, seed, t).unwrap();
            assert!(!w.land_since(0).iter().any(|l| l.cell == diagonal));
            w.apply(order).unwrap();
            w
        });
        assert_eq!(a.observe(), b.observe());
        assert_eq!(a.advance(TICK_MICROS), b.advance(TICK_MICROS));
        assert_eq!(a.observe(), b.observe());
        assert_eq!(a.land_since(0), b.land_since(0));
    }
    println!("screened diagonal: 2 pairs");
}
