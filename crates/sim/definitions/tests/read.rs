//! What the reader refuses, and that it says where and why.
use goccha_definitions::{
    journey::JourneyStart, read, resident::Placement, resident::Resident, taking::Taking,
};

const MINA: &str = include_str!("../../../../content/residents/shopkeeper.json");

fn refused(from: &str, to: &str) -> (String, String) {
    assert_eq!(MINA.matches(from).count(), 1, "{from}");
    let refusal = read::<Resident>("mina.json", &MINA.replace(from, to)).unwrap_err();
    assert_eq!(refusal.file, "mina.json");
    (refusal.field, refusal.reason)
}

#[test]
fn each_mistake_is_named_by_field_and_reason() {
    let dwell = "    \"dwell_seconds\": 8520,\n";
    for (from, to, field, reason) in [
        (
            "resident.schema",
            "item.schema",
            "$schema",
            "unknown variant",
        ),
        (
            "\"version\": 2",
            "\"version\": 1",
            "version",
            "1 is not 2 at line 3 column 14",
        ),
        (
            "\"id\": 1",
            "\"id\": -1",
            "id",
            "invalid value: integer `-1`",
        ),
        ("\"id\": 1", "\"id\": 1.0", "id", "floating point"),
        ("ミナ", " ", "name", "not blank"),
        ("ミナ", "ミナ ", "name", "no blanks around it"),
        ("\"ミナ\"", "3", "name", "invalid type"),
        ("ミナ", "ミ\\nナ", "name", "one line"),
        (
            "\"../schemas/resident.schema.json\"",
            "{\"../schemas/resident.schema.json\": null}",
            "$schema",
            "write it as \"../schemas/resident.schema.json\"",
        ),
        (
            ": 8520,",
            ": 0,",
            "schedule.dwell_seconds",
            "0 is not from 1 to 4294967295",
        ),
        (
            ": 8520,",
            ": 4294967296,",
            "schedule.dwell_seconds",
            "integer `4294967296`, expected u32",
        ),
        (
            ": 8520,",
            ": 18446744073709551616,",
            "schedule.dwell_seconds",
            "invalid type",
        ),
        (
            ": 8520,",
            ": \"3\",",
            "schedule.dwell_seconds",
            "invalid type: string",
        ),
        (
            ": 8520,",
            ": 8640,",
            "schedule.dwell_seconds",
            "8640 is not less than day_seconds, 8640",
        ),
        (
            "dwell_",
            "dwell_time_",
            "schedule.dwell_time_seconds",
            "unknown field",
        ),
        (dwell, "", "schedule", "missing field `dwell_seconds`"),
        (dwell, &dwell.repeat(2), "schedule", "duplicate field"),
        ("[]", "[\"hides\"]", "tendencies[0]", "unknown variant"),
        (
            ",\n  \"tendencies\": []",
            "",
            ".",
            "missing field `tendencies`",
        ),
        ("[]\n}", "[]\n}\n{}", ".", "trailing characters at line 15"),
        (MINA, "", ".", "EOF"),
    ] {
        let (at, why) = refused(from, to);
        assert!(
            at == field && why.contains(reason),
            "{field}: {reason}\n{at}: {why}"
        );
    }
}

#[test]
fn every_part_of_a_schedule_is_less_than_the_day() {
    for (from, field) in [
        ("departure_seconds\": 1", "departure"),
        ("retry_seconds\": 1", "retry"),
    ] {
        let to = from.replace(": 1", ": 8640");
        assert_eq!(refused(from, &to).0, format!("schedule.{field}_seconds"));
    }
}

#[test]
fn the_taking_window_never_shrinks_to_more_columns_than_it_opens_with() {
    let shipped = include_str!("../../../../content/ui/taking.json");
    let columns = Taking::read(shipped).unwrap().columns.get();
    let from = "\"fewest_columns\": 4";
    assert_eq!(shipped.matches(from).count(), 1);
    let fewest = |count: i64| {
        Taking::read(&shipped.replace(from, &format!("\"fewest_columns\": {count}")))
            .map(|taking| taking.fewest_columns.get())
            .map_err(|refusal| refusal.to_string())
    };
    assert_eq!(fewest(columns.into()), Ok(columns));
    let told = "content/ui/taking.json: fewest_columns: more than columns";
    assert_eq!(fewest(i64::from(columns) + 1), Err(told.into()));
}

#[test]
fn a_taking_file_from_before_the_hand_went_down_to_things_is_refused_by_its_version() {
    let shipped = include_str!("../../../../content/ui/taking.json");
    assert_eq!(Taking::read(shipped).unwrap().take_within_percent.get(), 25);
    let before = shipped
        .replace("\"version\": 2", "\"version\": 1")
        .replace(",\n  \"take_within_percent\": 25", "");
    assert_ne!(before, shipped);
    assert!(!before.contains("take_within_percent") && before.contains("\"version\": 1"));
    let told = "content/ui/taking.json: version: 1 is not 2 at line 3 column 14";
    assert_eq!(Taking::read(&before).unwrap_err().to_string(), told);
    for percent in [0, 101] {
        let text = shipped.replace("percent\": 25", &format!("percent\": {percent}"));
        let refusal = Taking::read(&text).unwrap_err();
        assert_eq!(refusal.field, "take_within_percent");
        let told = format!("{percent} is not from 1 to 100");
        assert!(refusal.reason.starts_with(&told), "{}", refusal.reason);
    }
}

#[test]
fn a_refusal_reads_as_file_field_and_reason() {
    let refusal = read::<Placement>("line 4", r#"{"id": 4, "name": "x", "position": {"x": 1}}"#);
    let told = "line 4: position: missing field `y` at line 1 column 43";
    assert_eq!(refusal.unwrap_err().to_string(), told);
}

#[test]
fn values_without_their_names_and_absent_fields_are_refused() {
    let from = MINA.find("{\n    \"dep").unwrap();
    let to = MINA.find("\n  },").unwrap() + 4;
    assert_eq!(
        refused(&MINA[from..to], "[1, 3, 8640, 1]"),
        (
            "schedule".into(),
            "an array of values in place of named fields".into()
        )
    );
    for (text, told) in [
        (
            r#"{"id": 4, "name": "x", "position": [5, 6], "commute": null}"#,
            "position: an array",
        ),
        (r#"[4, "x", {"x": 5, "y": 6}, null]"#, ".: an array"),
        (
            r#"{"id": 4, "name": "x", "position": {"x": 5, "y": 6}}"#,
            ".: missing field `commute`",
        ),
    ] {
        let refusal = read::<Placement>("line 4", text).unwrap_err().to_string();
        assert!(refusal.starts_with(&format!("line 4: {told}")), "{refusal}");
    }
}

#[test]
fn a_start_is_an_hour_and_a_minute_of_a_day() {
    let shipped = include_str!("../../../../content/journey/start.json");
    let start = |from: &str, to: &str| {
        assert!(shipped.contains(from), "{from}");
        read::<JourneyStart>("start.json", &shipped.replace(from, to))
    };
    let taken = start("8", "23").unwrap();
    assert_eq!((taken.start_hour.get(), taken.start_minute.get()), (23, 0));
    for (from, to, told) in [
        (": 8", ": 24", "start_hour: 24 is not from 0 to 23"),
        (": 8", ": \"08\"", "start_hour: invalid type: string"),
        (
            "minute\": 0",
            "minute\": 60",
            "start_minute: 60 is not from 0 to 59",
        ),
        (
            "minute\": 0",
            "minute\": -1",
            "start_minute: invalid value: integer `-1`",
        ),
        (
            "before\": 0",
            "before\": 1441",
            "minutes_before: 1441 is not from 0 to 1440",
        ),
        (
            "journey_start.schema",
            "resident.schema",
            "$schema: unknown variant",
        ),
        ("\"version\": 1", "\"version\": 0", "version: 0 is not 1"),
    ] {
        let refusal = start(from, to).unwrap_err().to_string();
        assert!(
            refusal.starts_with(&format!("start.json: {told}")),
            "{refusal}"
        );
    }
}

/// What the schema's `^\S(.*\S)?$` refuses under ECMA-262, where `.` ends at four line ends and
/// `\s` includes the byte order mark, the reader refuses too.
#[test]
fn a_name_the_schema_refuses_is_refused_by_the_reader() {
    use goccha_definitions::Name;
    let taken = |name: String| Name::try_from(name).is_ok();
    for c in ['\n', '\r', '\u{2028}', '\u{2029}'] {
        for name in [format!("{c}ab"), format!("a{c}b"), format!("ab{c}")] {
            assert!(!taken(name.clone()), "{name:?}");
        }
    }
    for c in [
        ' ', '\t', '\u{b}', '\u{c}', '\u{a0}', '\u{3000}', '\u{feff}',
    ] {
        for name in [format!("{c}ab"), format!("ab{c}"), c.to_string()] {
            assert!(!taken(name.clone()), "{name:?}");
        }
    }
    for name in ["ミ", "鑑定の 巻物", "ミ\u{3000}ナ"] {
        assert!(taken(name.into()), "{name:?}");
    }
}
