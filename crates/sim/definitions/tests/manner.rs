//! The table of how people talk. The numbers are of these tests alone, so that the shipped ones
//! can be tuned.
use goccha_definitions::manner::{FILE, Manners};
use goccha_definitions::{Value, json};

fn table() -> Value {
    let ways = json!({"strong_percent": 3, "middling_percent": 2, "weak_percent": 1});
    let faces = json!({"strong": "happy", "weak": "tired"});
    let feeling = json!({"ways": ways, "telling": faces, "asking": faces});
    json!({
        "$schema": "../schemas/manners.schema.json", "version": 1,
        "there": ways, "ask": ways,
        "anger": feeling, "fear": feeling, "loss": feeling, "care": feeling,
        "thanks": {"moved_from_pity": 0, "moved": "happy", "unmoved": "neutral"},
        "strong_from_percent": 50, "halting_below_percent": 50,
    })
}

#[test]
fn a_larger_movement_costs_more_in_every_row() {
    assert!(Manners::read(&table().to_string()).is_ok());
    for row in [
        "/there",
        "/ask",
        "/anger/ways",
        "/fear/ways",
        "/loss/ways",
        "/care/ways",
    ] {
        for (field, wrong) in [("middling_percent", 3), ("weak_percent", 2)] {
            let mut table = table();
            table.pointer_mut(row).unwrap()[field] = wrong.into();
            let refused = Manners::read(&table.to_string()).unwrap_err().to_string();
            let at = row[1..].replace('/', ".");
            let told = format!("{FILE}: {at}.{field}: not less than");
            assert!(refused.starts_with(&told), "{refused}");
        }
    }
}

#[test]
fn halting_speech_is_not_above_usual_speech() {
    let mut table = table();
    table["halting_below_percent"] = 51.into();
    let refused = Manners::read(&table.to_string()).unwrap_err().to_string();
    assert_eq!(
        refused,
        format!("{FILE}: halting_below_percent: more than strong_from_percent")
    );
}

/// The owner does not want the villain's red eyes on people.
#[test]
fn nobody_wears_the_face_of_a_villain() {
    let mut table = table();
    table["anger"]["telling"]["strong"] = "sinister".into();
    let refused = Manners::read(&table.to_string()).unwrap_err().to_string();
    assert!(
        refused.starts_with(&format!("{FILE}: anger.telling.strong: ")),
        "{refused}"
    );
}
