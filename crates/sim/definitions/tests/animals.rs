//! Validation and rule-identity checks for `content/animals/animals.json`.
use goccha_definitions::content::{ANIMALS, Change, Content, Kind};
use goccha_definitions::{Value, json, to_value};
use std::{fs, path::Path, sync::LazyLock};

fn root() -> std::path::PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../..")
}

static SHIPPED: LazyLock<Content> = LazyLock::new(|| Content::open(&root()).unwrap());

fn change(kind: Kind, id: Option<&str>, field: &str, value: impl Into<Value>) -> Change {
    Change::new(kind, id, field, value)
}

fn refused(changes: &[Change]) -> (String, String, String) {
    let refusal = SHIPPED.with(changes).unwrap_err();
    (refusal.file, refusal.field, refusal.reason)
}

#[test]
fn animal_definitions_check_ranges_references_and_id_clashes() {
    let first = &SHIPPED.animals()[0];
    let id = first.id.as_str();
    let edit = |field: &str, value: Value| change(Kind::Animal, Some(id), field, value);
    let named = |new_id: &str| {
        let mut copy = to_value(first).unwrap();
        copy["id"] = json!(new_id);
        change(Kind::Animal, Some(new_id), "", copy)
    };
    for (c, file, field, reason) in [
        (
            named("player"),
            ANIMALS,
            "records[1].id",
            "player is the traveller",
        ),
        (
            named("iron_beetle"),
            ANIMALS,
            "records[1].id",
            "iron_beetle is an enemy",
        ),
        (
            named("grown"),
            ANIMALS,
            "records[1].id",
            "grown is a person",
        ),
        (
            edit("/layers", json!([])),
            ANIMALS,
            "records[0].layers",
            "a body of nothing",
        ),
        (
            edit("/layers/0/of", json!("absent")),
            ANIMALS,
            "records[0].layers[0].of",
            "no material or substance has the id absent",
        ),
        (
            edit("/attack/of", json!("absent")),
            ANIMALS,
            "records[0].attack.of",
            "no material or substance has the id absent",
        ),
        (
            edit(
                "/remains",
                json!({"item": "absent", "least_count": 1, "most_count": 1}),
            ),
            ANIMALS,
            "records[0].remains.item",
            "no item has the id absent",
        ),
        (
            edit(
                "/remains",
                json!({"item": "salve", "least_count": 1, "most_count": 1}),
            ),
            ANIMALS,
            "records[0].remains.item",
            "salve is neither a resource nor food",
        ),
        (
            edit(
                "/remains",
                json!({"item": "chitin_scrap", "least_count": 3, "most_count": 2}),
            ),
            ANIMALS,
            "records[0].remains.least_count",
            "3 is more than most_count, 2",
        ),
    ] {
        let found = refused(&[c]);
        assert_eq!(found, (file.into(), field.into(), reason.into()));
    }
    // Food (Supply(Eat)) and Resource are both allowed as animal remains.
    for valid_item in ["travel_ration", "chitin_scrap"] {
        let remains = json!({"item": valid_item, "least_count": 1, "most_count": 1});
        assert!(SHIPPED.with(&[edit("/remains", remains)]).is_ok());
    }
    // Out-of-range numbers are rejected at deserialization.
    for (field, value) in [
        ("/hp_points", 0),
        ("/nerve_points", 4001),
        ("/sight_units", 0),
        ("/run_mm_per_second", 0),
        ("/run_mm_per_second", 43_501),
        ("/breath_seconds", 0),
        ("/grip_mm_per_second_squared", 0),
        ("/grip_mm_per_second_squared", 100_001),
        ("/body/walk_radius_units", 329),
        ("/body/height_units", 0),
    ] {
        let (file, _, _) = refused(&[edit(field, json!(value))]);
        assert_eq!(file, "change 1", "{field}={value}");
    }
}

#[test]
fn animal_changes_affect_rules_text_and_missing_file_is_named() {
    let first = &SHIPPED.animals()[0];
    let id = first.id.as_str();
    let changed = SHIPPED
        .with(&[change(Kind::Animal, Some(id), "/hp_points", 7)])
        .unwrap();
    assert_ne!(changed.text(), SHIPPED.text());
    assert_eq!(changed.gear_text(), SHIPPED.gear_text());

    let refusal = Content::read(|file| match file {
        _ if file == ANIMALS => Err(std::io::ErrorKind::NotFound.into()),
        _ => fs::read_to_string(root().join(file)),
    })
    .unwrap_err();
    assert_eq!((&*refusal.file, &*refusal.field), (ANIMALS, "."));
}
