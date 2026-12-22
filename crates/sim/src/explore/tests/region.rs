//! Shared inputs for the simulation budgets and the headless bridge probe.
use super::explore::*;

pub const SIDE: i32 = 1536;
pub const SEED: u64 = 0x5eed;
pub const START: Cell = Cell::new(32, 48);
pub const TARGET: Cell = Cell::new(42, 48);
pub const FAR: Cell = Cell::new(1500, 768);
pub const OUTSIDE: Cell = Cell::new(1600, 48);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Field {
    Open,
    Maze,
    Scatter,
    River,
}

pub const FIELDS: [Field; 4] = [Field::Open, Field::Maze, Field::Scatter, Field::River];

pub fn region(field: Field, twin: bool) -> Area {
    let grass = Tile {
        ground: Ground::Grass,
        feature: None,
    };
    let water = Tile {
        ground: Ground::Water,
        feature: None,
    };
    let mut tiles = vec![grass; (SIDE * SIDE) as usize];
    let index = |c: Cell| (c.y * SIDE + c.x) as usize;
    match field {
        Field::Open => (),
        Field::Maze => {
            for (wall, x) in (TARGET.x..SIDE).step_by(24).enumerate() {
                let gap = if wall % 2 == 0 { SIDE - 8 } else { 7 };
                for y in 0..SIDE {
                    if y != gap {
                        tiles[index(Cell::new(x, y))].feature = Some(Feature::Fence);
                    }
                }
            }
        }
        Field::Scatter => {
            let mut seed = SEED;
            for _ in 0..tiles.len() / 8 {
                seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1);
                let i = (seed >> 32) as usize % tiles.len();
                if i as i32 % SIDE >= TARGET.x {
                    tiles[i].ground = Ground::Rock;
                }
            }
            tiles[index(TARGET)].ground = Ground::Rock;
        }
        Field::River => {
            for y in 0..SIDE {
                let i = index(Cell::new(TARGET.x, y));
                tiles[i..i + 64].fill(Tile {
                    feature: (y == SIDE - 17).then_some(Feature::Stones),
                    ..water
                });
            }
        }
    }
    if twin {
        tiles[index(TARGET)] = if field == Field::Open { water } else { grass };
    }
    let place = Place {
        id: EntityId(1),
        kind: EntityKind::DungeonEntrance,
        position: Cell::new(33, 48).center(),
    };
    Area::new(
        SIDE,
        SIDE,
        tiles,
        vec![0; ((SIDE + 1) * (SIDE + 1)) as usize],
        vec![place],
        START,
    )
    .unwrap()
}

pub fn landmarks() -> Area {
    let mut tiles = vec![
        Tile {
            ground: Ground::Grass,
            feature: None
        };
        (SIDE * SIDE) as usize
    ];
    let mut places = Vec::new();
    for i in 0..5000 {
        let c = Cell::new(500 + i % 100, START.y - 20 + i / 100);
        tiles[(c.y * SIDE + c.x) as usize].feature = Some(Feature::Landmark);
        places.push(Place {
            id: EntityId(i as u32),
            kind: EntityKind::Landmark,
            position: c.center(),
        });
    }
    Area::new(
        SIDE,
        SIDE,
        tiles,
        vec![0; ((SIDE + 1) * (SIDE + 1)) as usize],
        places,
        START,
    )
    .unwrap()
}

pub fn crossed() -> World {
    let mut w = World::new(region(Field::Open, false), SEED);
    let end = Cell::new(1500, 1500).center();
    w.apply(Command::MoveTo(end)).unwrap();
    for _ in 0..3600 {
        if w.advance(MAX_TICKS_PER_ADVANCE * TICK_MICROS)
            .iter()
            .any(|e| matches!(e, Event::Reached { .. }))
        {
            break;
        }
    }
    assert_eq!(w.observe().player.position, end);
    w
}
