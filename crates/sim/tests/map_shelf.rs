//! What a map is known by before a journey begins on it: whether a file is a map at all, what it
//! is called, and the piece of land shown for it.
use goccha_definitions::json;
use goccha_sim::explore::map::{Cell, Feature, Ground, Land, MAX_MAP_BYTES, Map, Tile};

const SAVED: &str = include_str!("../../../client/explore/tests/maps/studio-land.json");
const TODAY: &str = include_str!("../../../client/explore/tests/maps/land.json");

fn meadow(width: i32, height: i32) -> Land {
    let grass = Tile {
        ground: Ground::Grass,
        feature: None,
    };
    Land {
        seed: 7,
        width,
        height,
        tiles: vec![grass; (width * height) as usize],
        heights: vec![5; ((width + 1) * (height + 1)) as usize],
        start: Cell::new(100, 100),
        facing: (0, -1),
        sites: vec![],
        goods: vec![],
    }
}

fn map(land: &Land, ground: &[(i32, i32, &str)]) -> Vec<u8> {
    json!({
        "format": "goccha.map", "version": 1, "title": "湖のほとり", "author": "だれか",
        "land": { "seed": land.seed, "fingerprint": land.fingerprint() }, "ground": ground,
    })
    .to_string()
    .into_bytes()
}

#[test]
fn only_maps_are_spoken_of_and_a_damaged_one_still_is() {
    let cut = &TODAY.as_bytes()[..300];
    let large = format!("{TODAY}{}", " ".repeat(MAX_MAP_BYTES));
    let later = TODAY.replace("\"version\":1", "\"version\":9");
    for file in [
        TODAY.as_bytes(),
        SAVED.as_bytes(),
        cut,
        large.as_bytes(),
        later.as_bytes(),
    ] {
        assert!(
            Map::claims(file),
            "{:?}",
            String::from_utf8_lossy(&file[..60])
        );
    }
    let others: [&[u8]; 6] = [
        b"",
        b"{}",
        b"[1,2]",
        b"{\"name\":\"diary\",\"text\":\"goccha.map\"}",
        b"{\"format\":\"something else\"}",
        b"\xff\xfe\x00",
    ];
    for file in others {
        assert!(!Map::claims(file), "{:?}", String::from_utf8_lossy(file));
    }
}

#[test]
fn a_map_is_called_by_its_name_unless_that_may_not_be_shown() {
    let land = meadow(200, 200);
    let good = String::from_utf8(map(&land, &[])).unwrap();
    let both = ("湖のほとり".to_string(), "だれか".to_string());
    assert_eq!(Map::called(good.as_bytes()), both);
    // Refused for another land, and still called by its name.
    let other = good.replace("\"seed\":7", "\"seed\":8");
    assert_eq!(Map::called(other.as_bytes()), both);
    let long = good.replace("湖のほとり", &"あ".repeat(61));
    assert_eq!(
        Map::called(long.as_bytes()),
        (String::new(), "だれか".into())
    );
    let lines = good.replace("湖のほとり", "一行目\\n二行目");
    assert_eq!(Map::called(lines.as_bytes()).0, "");
    assert_eq!(
        Map::called(&good.as_bytes()[..60]),
        (String::new(), String::new())
    );
}

#[test]
fn the_picture_holds_every_change_and_the_cell_at_fault() {
    let land = meadow(300, 300);
    let drawn = Map::read(&map(&land, &[(150, 90, "water"), (210, 95, "road")])).unwrap();
    let shown = land.picture(Some(&drawn), None);
    assert_eq!(
        (shown.corner, shown.width, shown.height),
        (Cell::new(144, 73), 73, 40)
    );
    let corners = ((shown.width + 1) * (shown.height + 1)) as usize;
    let cells = (shown.width * shown.height) as usize;
    assert_eq!(shown.bytes.len(), corners + 2 * cells);
    let wet: Vec<usize> = (0..cells)
        .filter(|i| shown.bytes[corners + i] == 3)
        .collect();
    assert_eq!(wet, [((90 - 73) * shown.width + 150 - 144) as usize]);
    // At the edge of the land the picture stays on it.
    let fault = land.picture(Some(&drawn), Some(Cell::new(299, 0)));
    assert_eq!(
        (fault.corner, fault.width, fault.height),
        (Cell::new(260, 0), 40, 40)
    );
    // Nothing changed: where the journey begins.
    let plain = land.picture(None, None);
    assert_eq!(plain.corner, Cell::new(80, 80));
}

#[test]
fn what_the_game_built_is_not_given_away() {
    let mut land = meadow(200, 200);
    let at = |x: i32, y: i32| (y * 200 + x) as usize;
    land.tiles[at(120, 100)].feature = Some(Feature::House);
    land.tiles[at(121, 100)].feature = Some(Feature::Tree);
    let shown = land.picture(None, Some(Cell::new(120, 100)));
    let ground = ((shown.width + 1) * (shown.height + 1)) as usize;
    let standing = &shown.bytes[ground + (shown.width * shown.height) as usize..];
    let here = |x: i32, y: i32| {
        standing[((y - shown.corner.y) * shown.width + x - shown.corner.x) as usize]
    };
    assert_eq!((here(120, 100), here(121, 100)), (0, 1));
}
