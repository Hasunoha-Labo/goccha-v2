//! What the definition of a house may say. The numbers are of these tests alone, so that the
//! shipped ones can be tuned.
use goccha_definitions::house::{FILE, House, Houses, Kind};
use goccha_definitions::{Value, json, read};
use std::path::Path;

fn house(size: (u32, u32), storeys: u32, annex: Value) -> Value {
    json!({
        "kind": "house", "visitors_per_day": 0, "exteriors": ["house"],
        "sizes": [{ "width_cells": 5, "depth_cells": 5 }, { "width_cells": size.0, "depth_cells": size.1 }],
        "storeys": storeys, "back_room_cells": null, "annex": annex, "fire": null,
    })
}

fn told(house: &Value) -> Option<String> {
    let read = read::<House>("h", &house.to_string());
    read.err().map(|refusal| refusal.to_string())
}

fn wing(wide: u32, deep: u32) -> Value {
    json!({ "wing": { "width_cells": wide, "depth_cells": deep } })
}

fn tower(wide: u32, deep: u32, storeys: u32) -> Value {
    json!({ "tower": { "width_cells": wide, "depth_cells": deep, "storeys": storeys } })
}

#[test]
fn an_annex_fits_every_size() {
    for fits in [
        house((7, 12), 2, wing(4, 4)),
        house((7, 6), 2, tower(3, 10, 2)),
        house((16, 16), 3, Value::Null),
    ] {
        assert_eq!(told(&fits), None);
    }
    for (wrong, why) in [
        (
            house((7, 13), 1, wing(3, 4)),
            "sizes[1]: 17 deep with its annex, more than 16",
        ),
        (
            house((4, 5), 1, wing(4, 3)),
            "sizes[1]: its annex is 4 wide, not less than 4",
        ),
        (
            house((6, 5), 1, tower(3, 3, 1)),
            "sizes[1]: a tower 3 wide has no middle on 6",
        ),
        (
            house((7, 5), 2, tower(3, 3, 1)),
            "sizes[0]: its tower is lower than the rest",
        ),
        (
            house((5, 5), 1, Value::Null),
            "sizes[1].width_cells: given twice",
        ),
        (
            house((3, 5), 1, Value::Null),
            "sizes[1].width_cells: 3 is not from 4 to 16",
        ),
        (
            house((5, 17), 1, Value::Null),
            "sizes[1].depth_cells: 17 is not from 4 to 16",
        ),
    ] {
        let told = told(&wrong).expect(why);
        assert!(told.starts_with(&format!("h: {why}")), "{told}");
    }
}

/// The chimney of a fire needs a ridge above it: a wing's own, or one no tower stands on.
#[test]
fn a_fire_has_room_for_its_chimney() {
    let warm = |mut house: Value, sizes: Value| {
        house["fire"] = json!("hearth");
        house["sizes"] = sizes;
        told(&house)
    };
    let wide = |wide: u32| json!([{ "width_cells": wide, "depth_cells": 5 }]);
    for width in 4..=16 {
        for part in 3..width {
            let told = warm(house((6, 6), 1, wing(part, 4)), wide(width));
            let fits = part >= 4 && 2 * part <= width;
            assert_eq!(told.is_none(), fits, "{part} on {width}: {told:?}");
        }
    }
    let told = warm(house((6, 6), 1, tower(3, 3, 2)), wide(7)).unwrap();
    assert!(told.contains("no chimney rises beside a tower"), "{told}");
    assert_eq!(warm(house((6, 6), 1, Value::Null), wide(7)), None);
}

#[test]
fn every_kind_has_one_record() {
    let shipped = Houses::open(&Path::new(env!("CARGO_MANIFEST_DIR")).join("../../..")).unwrap();
    assert!(
        Kind::ALL
            .into_iter()
            .all(|kind| shipped.get(kind).kind == kind)
    );
    let refused = |records: &[House]| {
        let houses = Houses {
            records: records.to_vec(),
            ..shipped.clone()
        };
        let text = goccha_definitions::to_value(houses).unwrap().to_string();
        read::<Houses>(FILE, &text).unwrap_err().to_string()
    };
    let (last, rest) = shipped.records.split_last().unwrap();
    assert_eq!(
        refused(rest),
        format!("{FILE}: records: {:?} is missing", last.kind)
    );
    let twice = [&shipped.records[..], std::slice::from_ref(last)].concat();
    let told = format!("{FILE}: records[{}].kind: given twice", rest.len() + 1);
    assert_eq!(refused(&twice), told);
    let mut bare = shipped.records.clone();
    bare[1].exteriors = vec![last.exteriors[0].clone(); 2];
    let told = format!("{FILE}: records[1].exteriors[1]: given twice");
    assert_eq!(refused(&bare), told);
    bare[1].exteriors.clear();
    assert_eq!(
        refused(&bare),
        format!("{FILE}: records[1].exteriors: nothing to draw from")
    );
}
