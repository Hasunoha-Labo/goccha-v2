//! What the descriptions of the places refuse, by file, field and reason. Each case is one edit to
//! the shipped files, which are accepted as they are.
use goccha_definitions::content::{Change, Content, Kind as File};
use goccha_definitions::place::{Dig, FILES, Kind, Place, Places};
use goccha_definitions::{Refusal, Value, json, read, to_value};
use std::{fs, path::Path, sync::LazyLock};

fn root() -> std::path::PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../..")
}

static SHIPPED: LazyLock<Places> = LazyLock::new(|| Places::open(&root()).unwrap());

/// The shipped description of `kind` with an edit to it, read as a file is.
fn edited(kind: Kind, edit: impl Fn(&mut Value)) -> Result<Place, Refusal> {
    let mut value = to_value(SHIPPED.get(kind)).unwrap();
    let before = value.clone();
    edit(&mut value);
    assert_ne!(value, before);
    read(FILES[kind as usize], &value.to_string())
}

#[track_caller]
fn refused(kind: Kind, field: &str, reason: &str, edit: impl Fn(&mut Value)) {
    let refusal = edited(kind, edit).unwrap_err();
    assert_eq!(refusal.file, FILES[kind as usize]);
    assert_eq!(refusal.field, field, "{refusal}");
    assert!(refusal.reason.contains(reason), "{refusal}");
}

/// The record of `list` with this id, and its place in the list.
fn at(value: &Value, list: &str, id: &str) -> usize {
    let mut records = value[list].as_array().unwrap().iter();
    let at = records.position(|record| record["id"] == json!(id));
    at.unwrap_or_else(|| panic!("{list} has no {id}"))
}

fn place_of(kind: Kind, list: &str, id: &str) -> usize {
    at(&to_value(SHIPPED.get(kind)).unwrap(), list, id)
}

/// Sets one field of a room, and expects it, or `field` of the same room, to be refused.
#[track_caller]
fn room_refused(kind: Kind, id: &str, (set, to): (&str, Value), field: &str, reason: &str) {
    let i = place_of(kind, "rooms", id);
    refused(kind, &format!("rooms[{i}].{field}"), reason, |place| {
        place["rooms"][i][set] = to.clone();
    });
}

fn push(list: &mut Value, more: Value) {
    list.as_array_mut().unwrap().push(more);
}

#[test]
fn a_field_no_one_reads_and_a_missing_one_are_refused() {
    refused(Kind::Crypt, "colour", "unknown field", |place| {
        place["colour"] = json!("grey");
    });
    let i = place_of(Kind::Crypt, "rooms", "tomb");
    let field = format!("rooms[{i}].light");
    refused(Kind::Crypt, &field, "unknown field", |place| {
        place["rooms"][i]["light"] = json!(true);
    });
    refused(
        Kind::Crypt,
        &format!("rooms[{i}]"),
        "missing field `gate`",
        |place| {
            place["rooms"][i].as_object_mut().unwrap().remove("gate");
        },
    );
    refused(Kind::Crypt, "version", "2 is not 1", |place| {
        place["version"] = json!(2);
    });
}

#[test]
fn nothing_stands_without_a_reason() {
    for blank in ["", " ", "　"] {
        room_refused(Kind::Crypt, "tomb", ("why", json!(blank)), "why", "blank");
        room_refused(
            Kind::Crypt,
            "tomb",
            ("keeps", json!(blank)),
            "keeps",
            "blank",
        );
        refused(Kind::Crypt, "ways[0].by[0].why", "blank", |place| {
            place["ways"][0]["by"][0]["why"] = json!(blank);
        });
        let i = place_of(Kind::Crypt, "floors", "first");
        refused(
            Kind::Crypt,
            &format!("floors[{i}].over.why"),
            "blank",
            |place| {
                place["floors"][i]["over"]["why"] = json!(blank);
            },
        );
        let i = place_of(Kind::Crypt, "rooms", "sealed_mouth");
        refused(
            Kind::Crypt,
            &format!("rooms[{i}].gate.why"),
            "blank",
            |place| {
                place["rooms"][i]["gate"]["why"] = json!(blank);
            },
        );
    }
}

#[test]
fn every_id_leads_somewhere_and_nothing_is_left_over() {
    room_refused(
        Kind::Crypt,
        "tomb",
        ("beside", json!("nave")),
        "beside",
        "no room has the id nave",
    );
    room_refused(
        Kind::Crypt,
        "tomb",
        ("beside", json!("tomb")),
        "beside",
        "ring",
    );
    let inner = ("beside", json!("tomb"));
    room_refused(Kind::Crypt, "round_walk", inner, "beside", "ring");
    let town = place_of(Kind::Crypt, "floors", "town");
    let rooms = format!("floors[{town}].rooms");
    refused(Kind::Crypt, &rooms, "it has no room", |place| {
        place["floors"][town]["rooms"] = json!([]);
    });
    for (id, reason) in [
        ("nave", "no room has the id nave"),
        ("shrine", "given twice"),
    ] {
        let at = SHIPPED.get(Kind::Crypt).floors[town].rooms.len();
        refused(Kind::Crypt, &format!("{rooms}[{at}]"), reason, |place| {
            push(&mut place["floors"][town]["rooms"], json!(id));
        });
    }
    for (id, reason) in [
        ("loft", "no floor has the id loft"),
        ("first", "given twice"),
    ] {
        refused(Kind::Crypt, "plans[1].below[0][1]", reason, |place| {
            push(&mut place["plans"][1]["below"][0], json!(id));
            // Named again below, where it is no longer the first.
            if id == "first" {
                place["plans"][1]["below"][0] = json!(["first", "first"]);
            }
        });
    }
    refused(
        Kind::Crypt,
        "plans[1].below[1][0]",
        "given twice",
        |place| {
            place["plans"][1]["below"][1] = json!(["town"]);
        },
    );
    refused(
        Kind::Crypt,
        "ways[0].from",
        "no floor has the id loft",
        |place| {
            place["ways"][0]["from"] = json!("loft");
        },
    );
    refused(
        Kind::Ruins,
        "ways[0].to",
        "no floor has the id loft",
        |place| {
            place["ways"][0]["to"] = json!("loft");
        },
    );
    for list in ["rooms", "floors"] {
        let more = SHIPPED.get(Kind::Crypt);
        let more = [more.rooms.len(), more.floors.len()][usize::from(list == "floors")];
        let unused = format!("{list}[{more}].id");
        refused(Kind::Crypt, &unused, "given twice", |place| {
            let again = place[list][0].clone();
            push(&mut place[list], again);
        });
        refused(Kind::Crypt, &unused, "has it", |place| {
            let mut spare = place[list][0].clone();
            spare["id"] = json!("spare");
            push(&mut place[list], spare);
        });
    }
}

#[test]
fn a_room_cannot_be_two_things_at_once() {
    use Kind::*;
    let den = || ("den", json!(true));
    // The seal of the crypt never closes, and so may have creatures behind it.
    room_refused(
        AbandonedMine,
        "boarded_last_face",
        den(),
        "den",
        "gate that may close",
    );
    room_refused(Ruins, "closed_room", den(), "den", "gate that may close");
    let sealed = place_of(Crypt, "rooms", "sealed_mouth");
    let open = |place: &mut Value| place["rooms"][sealed]["den"] = json!(true);
    assert!(edited(Crypt, open).is_ok());
    // A room behind such a room is as shut.
    let i = place_of(Ruins, "rooms", "watch_room");
    refused(
        Ruins,
        &format!("rooms[{i}].den"),
        "gate that may close",
        |place| {
            place["rooms"][i]["beside"] = json!("closed_room");
        },
    );
    let kept = ("keeps", json!("だれかの物"));
    room_refused(
        Ruins,
        "closed_room",
        kept.clone(),
        "empty",
        "it keeps something",
    );
    for set in [
        den(),
        kept,
        ("goal", json!(true)),
        ("gate", json!({"why": "戸", "way_on": true})),
    ] {
        room_refused(
            Ruins,
            "fallen_roof",
            set.clone(),
            "entered",
            "has to be reached",
        );
        // Nor has a room behind it any way in.
        let i = place_of(Ruins, "rooms", "mess");
        let field = format!("rooms[{i}].beside");
        refused(Ruins, &field, "a room nobody enters", |place| {
            place["rooms"][i][set.0] = set.1.clone();
            place["rooms"][i]["beside"] = json!("fallen_roof");
        });
    }
    // The way on never leads through what may close, however far before it that stands.
    let i = place_of(Ruins, "rooms", "watch_room");
    let behind = |beside: &'static str| {
        move |place: &mut Value| {
            place["rooms"][i]["den"] = json!(false);
            place["rooms"][i]["gate"] = json!({"why": "戸", "way_on": true});
            place["rooms"][i]["beside"] = json!(beside);
        }
    };
    let gate = format!("rooms[{i}].gate");
    refused(Ruins, &gate, "gate that may close", behind("closed_room"));
    assert!(edited(Ruins, behind("before_the_door")).is_ok());
}

#[test]
fn a_plan_that_could_never_be_dug_is_refused() {
    use Kind::*;
    refused(Crypt, "plans", "nothing to draw from", |place| {
        place["plans"] = json!([])
    });
    refused(Crypt, "plans[1].storeys", "given twice", |place| {
        place["plans"][1]["storeys"] = json!(2);
    });
    refused(
        Crypt,
        "plans[1].storeys",
        "3 of its floors are counted",
        |place| {
            place["plans"][1]["storeys"] = json!(4);
        },
    );
    refused(Crypt, "plans[1].below[0]", "it has no floor", |place| {
        place["plans"][1]["below"][0] = json!([]);
    });
    refused(Crypt, "plans[1].below", "it has no floor", |place| {
        place["plans"][1]["below"] = json!([]);
    });
    refused(Crypt, "plans[1].above", "only a tower", |place| {
        place["plans"][1]["above"] = json!([["town"]]);
        place["plans"][1]["below"] = json!([["old"], ["first"]]);
    });
    refused(
        Watchtower,
        "plans[0].above",
        "a tower has floors",
        |place| {
            place["plans"][0]["above"] = json!([]);
        },
    );
    // The last floor is the one gone down or up to for.
    refused(
        Crypt,
        "plans[1]",
        "one goal, and on its last floor",
        |place| {
            place["plans"][1]["below"] = json!([["town"], ["first"], ["old"]]);
        },
    );
    refused(
        Watchtower,
        "plans[0]",
        "one goal, and on its last floor",
        |place| {
            place["plans"][0]["above"] = json!([["gate"], ["guard"], ["roof"], ["gaol"]]);
        },
    );
    let shrine = place_of(Crypt, "rooms", "shrine");
    refused(
        Crypt,
        "plans[0]",
        "one goal, and on its last floor",
        |place| {
            place["rooms"][shrine]["goal"] = json!(true);
        },
    );
    // The kitchen of the ruins is off the mess: not on a floor without one.
    let desk = place_of(Ruins, "floors", "desk");
    refused(
        Ruins,
        "plans[2].below[3]",
        "kitchen opens off mess",
        |place| {
            push(&mut place["floors"][desk]["rooms"], json!("kitchen"));
        },
    );
    // Half of the floors have a den, and three of five are more than two.
    refused(
        Ruins,
        "plans[2]",
        "2 counted floors have room for a den, of 3",
        |place| {
            for room in place["rooms"].as_array_mut().unwrap() {
                let id = room["id"].as_str().unwrap();
                room["den"] = json!(["house_store", "kitchen"].contains(&id));
            }
        },
    );
    // One in the cellar, which is not counted, is no part of that half.
    refused(
        Watchtower,
        "plans[0]",
        "1 counted floors have room for a den, of 2",
        |place| {
            for room in place["rooms"].as_array_mut().unwrap() {
                let id = room["id"].as_str().unwrap();
                room["den"] = json!(["guard_room", "winter_store"].contains(&id));
            }
        },
    );
    let keep_only = |place: &mut Value, ids: &[&str]| {
        for room in place["rooms"].as_array_mut().unwrap() {
            if !ids.contains(&room["id"].as_str().unwrap()) {
                room["keeps"] = Value::Null;
            }
        }
    };
    let two = "two floors keep something";
    refused(Crypt, "plans[0]", two, |place| {
        keep_only(place, &["shrine", "grave_goods"])
    });
    assert!(edited(Crypt, |place| keep_only(place, &["shrine", "tomb"])).is_ok());
    // Neither is a chest of theirs where a gate can close off both.
    let desks = ["foremans_desk", "boarded_last_face", "last_face"];
    assert!(edited(AbandonedMine, |place| keep_only(place, &desks)).is_ok());
    let i = place_of(AbandonedMine, "rooms", "foremans_desk");
    refused(
        AbandonedMine,
        "plans[0]",
        "one of them behind no gate",
        |place| {
            keep_only(place, &desks);
            place["rooms"][i]["gate"] = json!({"why": "鍵を掛けた", "way_on": false});
        },
    );
}

#[test]
fn a_way_leads_from_the_place_to_somewhere_else() {
    use Kind::*;
    refused(Crypt, "ways", "at least", |place| place["ways"] = json!([]));
    refused(Crypt, "ways[0].by", "nothing to draw from", |place| {
        place["ways"][0]["by"] = json!([]);
    });
    refused(Crypt, "ways[0].by[1].form", "given twice", |place| {
        place["ways"][0]["by"][1]["form"] = json!("level");
    });
    refused(Ruins, "ways[0].by[0].form", "only a shaft", |place| {
        place["ways"][0]["by"][0]["form"] = json!("ramp");
    });
    refused(Ruins, "plans[0]", "ways[0] leads nowhere in it", |place| {
        place["ways"][0]["to"] = json!("home");
    });
    // The mine of four storeys has no boarded face.
    refused(
        AbandonedMine,
        "plans[2]",
        "ways[0] leads nowhere in it",
        |place| {
            place["ways"][0]["from"] = json!("boarded_face");
        },
    );
}

#[test]
fn heights_and_sizes_fit_how_the_place_is_dug() {
    use Kind::*;
    refused(Crypt, "drop_voxels", "39 is not from 40", |place| {
        place["drop_voxels"] = json!(39);
    });
    let first = place_of(Crypt, "floors", "first");
    refused(
        Crypt,
        &format!("floors[{first}].over"),
        "no more than drop_voxels",
        |place| {
            place["floors"][first]["over"]["drop_voxels"] = json!(40);
        },
    );
    refused(Crypt, "mouth", "gone down to", |place| {
        place["mouth"] = json!("level")
    });
    refused(Watchtower, "mouth", "on the level", |place| {
        place["mouth"] = json!({"ramp": {"most_voxels": 64}});
    });
    // The worked-out vein lies right below the ground where the mine has two storeys.
    refused(AbandonedMine, "mouth", "plans[0] needs 64", |place| {
        place["mouth"]["ramp"]["most_voxels"] = json!(63);
    });
    let size = json!({"width_cells": 7, "depth_cells": 7});
    for (sizes, field, reason) in [
        (json!([]), "", "nothing to draw from"),
        (json!([size, size]), "[1].width_cells", "given twice"),
    ] {
        let field = format!("dig.tower.sizes{field}");
        refused(Watchtower, &field, reason, |place| {
            place["dig"]["tower"]["sizes"] = sizes.clone();
        });
    }
}

#[test]
fn only_the_tower_is_dug_as_one() {
    for kind in Kind::ALL {
        let tower = matches!(SHIPPED.get(kind).dig, Dig::Tower(_));
        assert_eq!(tower, kind == Kind::Watchtower);
    }
}

#[test]
fn each_file_is_read_for_its_own_kind() {
    let swapped = Places::read(|file| {
        let file = file.replace("crypt", "ruins");
        fs::read_to_string(root().join(file))
    });
    let refusal = swapped.unwrap_err().to_string();
    assert_eq!(
        refusal,
        "content/places/crypt.json: kind: this file is for crypt"
    );
    let absent = Places::read(|file| match file {
        "content/places/ruins.json" => Err(std::io::ErrorKind::NotFound.into()),
        _ => fs::read_to_string(root().join(file)),
    });
    assert_eq!(absent.unwrap_err().file, "content/places/ruins.json");
}

/// Whoever is to live in a place is counted over all its entries and measured by the farthest
/// sight, and the file that asks for too much is the one named.
#[test]
fn a_place_has_room_for_so_many_and_no_more() {
    let shipped = Content::open(&root()).unwrap();
    assert_eq!(SHIPPED.check_against(&shipped), Ok(()));
    let asked = |place: &str, entries: Value, sight: u32| {
        let field = format!("/places/{place}");
        let changes = [
            Change::new(File::Dwellers, None, &field, entries),
            Change::new(File::Enemy, Some("cave_bat"), "/pursuit/sight_units", sight),
        ];
        let checked = SHIPPED.check_against(&shipped.with(&changes).unwrap());
        checked.map_err(|refusal| refusal.to_string())
    };
    let bats = |count: u32| json!([{"enemy": "cave_bat", "count": count}]);
    let both = |bats: u32, beetles: u32| json!([{"enemy": "cave_bat", "count": bats}, {"enemy": "iron_beetle", "count": beetles}]);
    for kind in Kind::ALL {
        let (name, most) = (kind.name(), SHIPPED.get(kind).den);
        let (most, sight) = (most.most_creatures.get(), most.most_sight_units.get());
        assert_eq!(asked(name, bats(most), sight), Ok(()));
        assert_eq!(asked(name, both(1, most - 1), sight), Ok(()));
        let file = "content/dungeons/dwellers.json";
        let told = Err(format!(
            "{file}: places.{name}: {} creatures, more than the {most} it has room for",
            most + 1
        ));
        assert_eq!(asked(name, bats(most + 1), sight), told);
        assert_eq!(asked(name, both(1, most), sight), told);
        let (seen, field) = (sight + 1, format!("places.{name}[0].enemy"));
        let told = format!("{file}: {field}: cave_bat sees {seen} units, more than {sight}");
        assert_eq!(
            // Only the one place asks for a bat.
            SHIPPED
                .check_against(
                    &shipped
                        .with(&[Change::new(
                            File::Dwellers,
                            None,
                            "/places",
                            json!({
                                "abandoned_mine": [], "crypt": [], "rock_cave": [], "ruins": [], "watchtower": [],
                            })
                        ),])
                        .unwrap()
                        .with(&[
                            Change::new(File::Dwellers, None, &format!("/places/{name}"), bats(1)),
                            Change::new(
                                File::Enemy,
                                Some("cave_bat"),
                                "/pursuit/sight_units",
                                seen
                            ),
                        ])
                        .unwrap()
                )
                .map_err(|refusal| refusal.to_string()),
            Err(told)
        );
    }
}
