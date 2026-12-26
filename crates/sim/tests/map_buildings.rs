//! What a map may say about a building (issue #235, 形式), by the two catalogues the game and the
//! World Studio share.
use goccha_definitions::{Value, json};
use goccha_sim::explore::map::{Building, Catalogue, Cell, Facing, MAX_MAP_BYTES, Map, Reason};

const EXTERIOR: &str = include_str!("../../../client/exterior/catalog.json");
const FURNITURE: &str = include_str!("../../../client/furniture/catalog.json");
/// Buildings and why each is refused or not, written by tools/art/exterior/plan.py. The client's
/// exterior.gd is held to the same list.
const OUTSIDES: &str = include_str!("../../../client/exterior/tests/plans.json");

fn known() -> Catalogue {
    Catalogue::read(EXTERIOR, FURNITURE).unwrap()
}

/// The inn of the issue.
fn inn() -> Value {
    json!({
        "at": [756, 753], "use": "inn",
        "storeys": [
            { "rows": ["#w##w##w#", "w.......w", "#w##d##w#"],
              "things": [
                { "piece": "bed", "at": [1, 1], "facing": "south" },
                { "piece": "tavern_table", "at": [4, 1], "facing": "west",
                  "on": [{ "piece": "clutter_candle", "top": 0, "facing": "south" }] }] },
            { "rows": ["#w##w##w#", "w.......w", "#w##w##w#"], "things": [] }],
        "stairs": [{ "piece": "stairs_wood", "storey": 0, "at": [6, 1], "facing": "south" }],
        "look": { "form": "hip", "walls": ["laps"], "sign": null, "stacks": 1,
                  "own": [{ "storey": 0, "at": [4, 2], "side": "south", "door": "fanlight" },
                          { "chimney": 0, "stack": "fieldstone" }] }
    })
}

type Told = (Reason, Option<(i32, i32)>);

fn read(building: Value) -> Result<Building, Told> {
    let told = |no: goccha_sim::explore::map::Refusal| (no.reason, no.at.map(|at| (at.x, at.y)));
    Building::read(building, &known()).map_err(told)
}

#[test]
fn a_building_is_read_as_it_is_written() {
    let inn = read(inn()).unwrap();
    assert_eq!((inn.at, inn.purpose.as_str()), (Cell::new(756, 753), "inn"));
    assert_eq!(inn.storeys.len(), 2);
    let [bed, table] = &inn.storeys[0].things[..] else {
        panic!("{:?}", inn.storeys[0].things);
    };
    assert_eq!((bed.piece.as_str(), bed.at), ("bed", Cell::new(1, 1)));
    assert_eq!((bed.facing, table.facing), (Facing::South, Facing::West));
    assert_eq!(table.on[0].piece, "clutter_candle");
    assert!(inn.storeys[1].things.is_empty());
    assert_eq!(
        (inn.stairs[0].storey, inn.stairs[0].at),
        (0, Cell::new(6, 1))
    );
    assert_eq!(inn.look["form"], "hip");
}

#[test]
fn a_building_is_written_as_it_is_read() {
    let narrow = json!({ "at": [0, 0], "use": "house", "storeys": [{ "rows": ["_#d#_", "_#.#", "_###", "____"] }] });
    for building in [inn(), narrow] {
        let read = read(building).unwrap();
        assert_eq!(self::read(read.write()).unwrap(), read);
    }
}

#[test]
fn a_use_and_rows_are_all_a_building_needs() {
    let hut =
        json!({ "at": [0, 0], "use": "house", "storeys": [{ "rows": ["###", "#.d", "###"] }] });
    let hut = read(hut).unwrap();
    assert!(hut.look.is_empty() && hut.stairs.is_empty());
}

#[test]
fn a_building_is_refused_with_its_reason_and_the_cell_of_the_land() {
    use Reason::*;
    let corner = Some((756, 753));
    for (path, to, reason, at) in [
        ("/use", json!("castle"), UnknownPart, corner),
        ("/look/form", json!("dome"), UnknownPart, corner),
        ("/look/height", json!("tall"), UnknownPart, corner),
        // One for each storey, one for the whole building, and nothing twice for one place.
        ("/look/walls", json!("laps"), UnknownPart, corner),
        ("/look/form", json!(["hip"]), UnknownPart, corner),
        (
            "/look/own/1",
            json!({ "storey": 0, "at": [4, 2], "side": "south", "door": "fanlight" }),
            UnknownPart,
            corner,
        ),
        (
            "/storeys/0/things/0/piece",
            json!("throne"),
            UnknownPart,
            Some((757, 754)),
        ),
        (
            "/storeys/0/things/1/on/0/piece",
            json!("lava"),
            UnknownPart,
            Some((760, 754)),
        ),
        (
            "/stairs/0/piece",
            json!("ladder"),
            UnknownPart,
            Some((762, 754)),
        ),
        // Known, and in the wrong place.
        (
            "/storeys/0/things/0/piece",
            json!("clutter_candle"),
            PartPlace,
            Some((757, 754)),
        ),
        (
            "/storeys/0/things/0/piece",
            json!("stairs_wood"),
            PartPlace,
            Some((757, 754)),
        ),
        (
            "/storeys/0/things/0/piece",
            json!("stair_rail_stone_end"),
            PartPlace,
            Some((757, 754)),
        ),
        (
            "/storeys/0/things/0/at",
            json!([9, 1]),
            PartPlace,
            Some((765, 754)),
        ),
        (
            "/storeys/0/things/0/at",
            json!([-1, 1]),
            PartPlace,
            Some((755, 754)),
        ),
        (
            "/storeys/0/things/1/on/0/piece",
            json!("bed"),
            PartPlace,
            Some((760, 754)),
        ),
        (
            "/storeys/0/things/1/on/0/top",
            json!(9),
            PartPlace,
            Some((760, 754)),
        ),
        ("/stairs/0/piece", json!("bed"), PartPlace, Some((762, 754))),
        ("/stairs/0/at", json!([6, 7]), PartPlace, Some((762, 760))),
        // There is no storey above the upper one.
        ("/stairs/0/storey", json!(1), PartPlace, Some((762, 754))),
        (
            "/storeys/0/rows/1",
            json!("w.g.....w"),
            PlanMark,
            Some((758, 754)),
        ),
        ("/storeys/1/rows/3", json!("#"), Overhang, Some((756, 756))),
        ("/storeys/1/rows", json!([]), BuildingEmpty, corner),
        ("/storeys", json!([]), BuildingEmpty, corner),
    ] {
        let mut wrong = inn();
        match wrong.pointer_mut(path) {
            Some(place) => *place = to,
            None => {
                let (list, name) = path.rsplit_once('/').unwrap();
                match wrong.pointer_mut(list).unwrap() {
                    Value::Array(list) => list.push(to),
                    names => names[name] = to,
                }
            }
        }
        assert_eq!(read(wrong).err(), Some((reason, at)), "{path}");
    }
    // A post is solid, and so is the inside of a thick wall.
    let mut hall = json!({ "at": [10, 20], "use": "shop", "storeys": [{
        "rows": ["#####", "#...#", "#.#.#", "#...#", "#####"],
        "things": [{ "piece": "bed", "at": [2, 2], "facing": "south" }] }] });
    assert_eq!(read(hall.clone()).err(), Some((PartPlace, Some((12, 22)))));
    hall["storeys"][0]["things"][0]["at"] = json!([0, 0]);
    assert!(
        read(hall).is_ok(),
        "a cell with a wall on its side is floor"
    );
}

/// Every value replaced by one of another kind, left out, and every set of names given one more.
#[test]
fn a_damaged_building_is_unreadable_and_nothing_in_it_is_passed_over() {
    fn walk(value: &Value, path: String, all: &mut Vec<String>) {
        match value {
            Value::Array(each) => {
                for (i, value) in each.iter().enumerate() {
                    walk(value, format!("{path}/{i}"), all);
                }
            }
            Value::Object(names) => {
                for (name, value) in names.iter().filter(|(name, _)| *name != "look") {
                    walk(value, format!("{path}/{name}"), all);
                }
            }
            _ => {}
        }
        all.push(path);
    }
    let whole = inn();
    let mut paths = vec![];
    walk(&whole, String::new(), &mut paths);
    let unreadable = |value: Value, what: &str| {
        let told = read(value).err().map(|(reason, _)| reason);
        assert_eq!(told, Some(Reason::Unreadable), "{what}");
    };
    for path in paths {
        let was = whole.pointer(&path).unwrap();
        for to in [
            json!(null),
            json!(true),
            json!(1.5),
            json!("?"),
            json!([[]]),
            json!({}),
        ] {
            // An unknown word is told as such, not as damage.
            if std::mem::discriminant(was) == std::mem::discriminant(&to) && !was.is_number() {
                continue;
            }
            let mut damaged = whole.clone();
            *damaged.pointer_mut(&path).unwrap() = to.clone();
            unreadable(damaged, &format!("{path} is {to}"));
        }
        if was.is_object() {
            let mut damaged = whole.clone();
            damaged.pointer_mut(&path).unwrap()["note"] = json!("");
            unreadable(damaged, &format!("{path} has a note"));
        }
    }
    for path in [
        "/at",
        "/use",
        "/storeys",
        "/storeys/0/rows",
        "/storeys/0/things/0/facing",
    ] {
        let (names, name) = path.rsplit_once('/').unwrap();
        let mut damaged = whole.clone();
        let names = damaged.pointer_mut(names).unwrap().as_object_mut().unwrap();
        names.remove(name).unwrap();
        unreadable(damaged, &format!("{path} left out"));
    }
}

/// The outsides the client can draw are those a map may ask for.
#[test]
fn a_look_is_taken_exactly_where_the_client_draws_it() {
    let lists: Value = OUTSIDES.parse().unwrap();
    let known = known();
    let taken = |outside: &Value| {
        let mut building = outside.clone();
        let names = building.as_object_mut().unwrap();
        // What stands beside a house is asked of the world, not of the map, and a fire is a thing in it.
        names.remove("beside");
        names.remove("fires");
        names.insert("at".into(), json!([0, 0]));
        names.insert("use".into(), json!("house"));
        Building::read(building, &known).is_ok()
    };
    let plans = lists["plans"].as_array().unwrap();
    assert!(plans.len() > 50);
    for plan in plans {
        assert!(taken(&plan[0]), "{}", plan[0]);
    }
    let (mut refused, mut drawn) = (0, 0);
    for case in lists["damaged"].as_array().unwrap() {
        let why = case[1].as_array().unwrap();
        let not_in_a_map = |why: &Value| {
            let why = why.as_str().unwrap();
            why.starts_with("beside") || why.starts_with("fires")
        };
        if why.iter().any(not_in_a_map) {
            continue;
        }
        assert_eq!(taken(&case[0]), why.is_empty(), "{why:?} {}", case[0]);
        if why.is_empty() {
            drawn += 1
        } else {
            refused += 1
        }
    }
    assert!(refused > 100 && drawn > 10, "{refused} {drawn}");
}

#[test]
fn a_map_with_a_building_is_read_whole_and_still_refused_by_the_game() {
    let map = |buildings: Value| {
        let land = json!({ "seed": 7, "fingerprint": "" });
        json!({ "format": "goccha.map", "version": 1, "land": land, "buildings": buildings })
            .to_string()
    };
    let known = known();
    let all = |file: &str| Building::all(file.as_bytes(), &known).map_err(|no| no.reason);
    let two = map(json!([inn(), inn()]));
    assert_eq!(all(&two).unwrap().len(), 2);
    let refused = |file: &str| Map::read(file.as_bytes()).map_err(|no| no.reason).err();
    assert_eq!(refused(&two), Some(Reason::NotYet));
    let none = map(json!([]));
    assert_eq!(all(&none), Ok(vec![]));
    assert_eq!(refused(&none), None);
    assert_eq!(all("{"), Err(Reason::Unreadable));
    assert_eq!(
        all(&(none + &" ".repeat(MAX_MAP_BYTES))),
        Err(Reason::TooLarge)
    );
}
