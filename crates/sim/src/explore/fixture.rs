//! Hand-authored test area. A seeded generator will later return an
//! [`Area`] of its own; nothing in the rules refers to this layout.

use super::area::{
    Area, Cell, EntityId, EntityKind, Feature, Ground, Place, Pos, Tile, UNITS_PER_TILE,
};
use super::surface::{EntranceKind, SiteRole};

use goccha_definitions::resident::{Placement, Point};

/// The text of a start at this time of day, as `content/journey/start.json` spells it.
#[cfg(test)]
pub(crate) fn start_text(hour: u8, minute: u8) -> String {
    include_str!("../../../../content/journey/start.json")
        .replace("\"start_hour\": 8", &format!("\"start_hour\": {hour}"))
        .replace(
            "\"start_minute\": 0",
            &format!("\"start_minute\": {minute}"),
        )
}

/// Someone who stands at a place and goes nowhere.
pub fn resident(id: u32, (x, y): (i32, i32), name: &str) -> Placement {
    Placement {
        id: id.try_into().expect("any number"),
        name: name.to_string().try_into().expect("a readable name"),
        position: Point { x, y },
        commute: None,
    }
}

pub const LANDMARK: EntityId = EntityId(1);
pub const DUNGEON_ENTRANCE: EntityId = EntityId(2);

// One character per tile; x grows east (column), y grows south (row).
// . grass  , low hill  : high hill  ; mesa top (cliffs around it)  = road  d dirt path  ~ water  o stepping stones
// # rock  ^ high rock  H house  f fence  T tree  L landmark tower  E dungeon entrance  S start
const FRONTIER: [&str; 40] = [
    "................................................",
    "............T...................................",
    "..............,,,,,,,,,.........................",
    "..###.........,,:::::,,....................T....",
    "..###.........,,:::::,,....T....................",
    "..###...E.....,,:::::,,.............LL..........",
    "..###.#####...,,,,,,,,,.............LL..........",
    "..###.##^##..###..............dddddd......d.....",
    "..###.#####..###..........................d.....",
    "..##############..........................d..T..",
    "...##^^^^^^^####..........,,,,,,,,........d.....",
    "...#############..........,,;;;;,,........d.....",
    "..........................,,;;;;,,........d.....",
    "..........................,,;;;;,,........d.....",
    ".........T................,,,,,,,,........d.....",
    "........................................T.d.....",
    "......T.................T.................d.....",
    "...............................T..........dd....",
    "................................................",
    "~~~~~~~~~~~~...............~~~~~~~~~~~~~~~~o~~~~",
    "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~o~~~~",
    "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~o~~~~",
    "~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~o~~~~",
    "............~~~~~~~~~~~~~~~.....................",
    "...................................T.......=....",
    "...............T.............T.............=....",
    "....................T...................,,,=,,,.",
    "........................................,,,=,,,.",
    "........................................,,===,,.",
    "fffff==fffffff..........................===,,,,.",
    "f.HHHH=.HHHH..........T...............===,,,,,,.",
    "f.HHHH=.HHHH....T...................===.........",
    "f.HHHH=.HHHH......................===...........",
    "f.....=.........................===.............",
    "====S============================...............",
    "................................................",
    ".dddd.dddd.dddd....T............................",
    ".dddd.dddd.dddd..........T......................",
    "fffffffffffffff..................T..............",
    "................................................",
];

/// A tile and its target ground height in steps.
fn tile(symbol: char) -> (Tile, u8) {
    let (ground, height, feature) = match symbol {
        '~' => (Ground::Water, 0, None),
        'o' => (Ground::Water, 0, Some(Feature::Stones)),
        '.' => (Ground::Grass, 1, None),
        ',' => (Ground::Grass, 2, None),
        ':' => (Ground::Grass, 3, None),
        ';' => (Ground::Grass, 6, None),
        '=' | 'S' => (Ground::Road, 1, None),
        'd' => (Ground::Dirt, 1, None),
        '#' => (Ground::Rock, 6, None),
        '^' => (Ground::Rock, 8, None),
        'H' => (Ground::Road, 1, Some(Feature::House)),
        'f' => (Ground::Grass, 1, Some(Feature::Fence)),
        'T' => (Ground::Grass, 1, Some(Feature::Tree)),
        'L' => (Ground::Stone, 1, Some(Feature::Landmark)),
        'E' => (Ground::Stone, 1, Some(Feature::Entrance)),
        other => panic!("unknown fixture tile {other:?}"),
    };
    (Tile { ground, feature }, height)
}

/// Each corner takes the lowest target height of the tiles around it, so
/// neighbouring heights one apart become slopes and larger jumps cliffs.
fn corner_heights(width: usize, height: usize, targets: &[u8]) -> Vec<u8> {
    let mut corners = Vec::with_capacity((width + 1) * (height + 1));
    for y in 0..=height {
        for x in 0..=width {
            let around = [
                (x.wrapping_sub(1), y.wrapping_sub(1)),
                (x, y.wrapping_sub(1)),
                (x.wrapping_sub(1), y),
                (x, y),
            ];
            let lowest = around
                .iter()
                .filter(|&&(tx, ty)| tx < width && ty < height)
                .map(|&(tx, ty)| targets[ty * width + tx])
                .min()
                .expect("every corner touches a tile");
            corners.push(lowest);
        }
    }
    corners
}

/// Town in the south-west with houses, fences and roads, a river crossed
/// only by stepping stones, a hill with slopes, a mesa ringed by cliffs, a
/// landmark tower, and a
/// dungeon entrance under a rock outcrop in the north-west.
pub fn frontier() -> Area {
    let height = FRONTIER.len() as i32;
    let width = FRONTIER[0].len() as i32;
    let mut tiles = Vec::with_capacity((width * height) as usize);
    let mut targets = Vec::with_capacity(tiles.capacity());
    let mut start = None;
    let mut landmark = Vec::new();
    let mut entrance = None;
    for (y, row) in FRONTIER.iter().enumerate() {
        assert_eq!(row.len() as i32, width, "ragged fixture row {y}");
        for (x, symbol) in row.chars().enumerate() {
            let cell = Cell::new(x as i32, y as i32);
            match symbol {
                'S' => start = Some(cell),
                'L' => landmark.push(cell),
                'E' => entrance = Some(cell),
                _ => {}
            }
            let (tile, target) = tile(symbol);
            tiles.push(tile);
            targets.push(target);
        }
    }
    let heights = corner_heights(width as usize, height as usize, &targets);
    // The tower stands at the middle of its tiles.
    let n = landmark.len() as i32;
    let tower = Pos {
        x: landmark.iter().map(|c| c.x * UNITS_PER_TILE).sum::<i32>() / n + UNITS_PER_TILE / 2,
        y: landmark.iter().map(|c| c.y * UNITS_PER_TILE).sum::<i32>() / n + UNITS_PER_TILE / 2,
    };
    let places = vec![
        Place {
            id: LANDMARK,
            kind: EntityKind::Landmark,
            position: tower,
        },
        Place {
            id: DUNGEON_ENTRANCE,
            kind: EntityKind::DungeonEntrance,
            position: entrance.expect("fixture entrance").center(),
        },
    ];
    Area::new(
        width,
        height,
        tiles,
        heights,
        places,
        start.expect("fixture start"),
    )
    .expect("valid fixture")
}

/// The same land with a ruin of one floor under its entrance.
pub fn frontier_over_a_ruin() -> Area {
    frontier().with_roles([(DUNGEON_ENTRANCE, SiteRole::Entrance(EntranceKind::Ruins))].into())
}

/// Open grass with the entrance of a ruin at the start, so a character can go
/// down at once and return to the same cell.
#[cfg(test)]
pub(crate) fn gate() -> Area {
    let start = Cell::new(4, 12);
    let id = EntityId(42);
    let grass = Tile {
        ground: Ground::Grass,
        feature: None,
    };
    Area::new(
        20,
        20,
        vec![grass; 400],
        vec![0; 441],
        vec![Place {
            id,
            kind: EntityKind::DungeonEntrance,
            position: start.center(),
        }],
        start,
    )
    .expect("valid gate")
    .with_roles([(id, SiteRole::Entrance(EntranceKind::Ruins))].into())
}
