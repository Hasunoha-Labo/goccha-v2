//! The files under `content/` against the types they are read into.
use goccha_definitions::Value;
use goccha_definitions::schema::stale;
use std::fs;
use std::path::Path;

fn content() -> std::path::PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../content")
}

#[test]
fn the_schemas_and_files_are_what_the_types_write() {
    let stale: Vec<_> = stale(&content())
        .unwrap()
        .into_iter()
        .map(|(path, _)| path)
        .collect();
    assert!(stale.is_empty(), "run `just definitions`: {stale:?}");
}

/// The reader refuses a field left out, one that may be `null` too. An editor that goes by a
/// schema is told the same.
#[test]
fn every_schema_asks_for_every_field() {
    fn optional(schema: &Value) -> Vec<&str> {
        let own = schema["properties"].as_object().into_iter().flatten();
        let own = own.map(|(name, _)| name.as_str()).filter(|name| {
            let required = schema["required"].as_array();
            !required.is_some_and(|all| all.iter().any(|one| one == name))
        });
        let parts: Vec<&Value> = match schema {
            Value::Object(parts) => parts.values().collect(),
            Value::Array(parts) => parts.iter().collect(),
            _ => Vec::new(),
        };
        own.chain(parts.into_iter().flat_map(optional)).collect()
    }
    let mut seen = 0;
    for file in fs::read_dir(content().join("schemas")).unwrap() {
        let path = file.unwrap().path();
        let text = fs::read_to_string(&path).unwrap();
        seen += 1;
        let schema = serde_json::from_str(&text).unwrap();
        assert_eq!(optional(&schema), [""; 0], "{}", path.display());
    }
    assert!(seen > 0);
}

/// A copy of the shipped files with one of them edited.
fn edited(file: &str, from: &str, to: &str) -> Result<Vec<String>, String> {
    let dir = tempfile::tempdir().unwrap();
    for folder in fs::read_dir(content()).unwrap() {
        let folder = folder.unwrap();
        fs::create_dir(dir.path().join(folder.file_name())).unwrap();
        for entry in fs::read_dir(folder.path()).unwrap() {
            let entry = entry.unwrap();
            let to = dir.path().join(folder.file_name()).join(entry.file_name());
            fs::copy(entry.path(), to).unwrap();
        }
    }
    let path = dir.path().join(file);
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    let text = fs::read_to_string(&path).unwrap_or_default();
    assert!(
        from.is_empty() || text.contains(from),
        "{file} has no {from}"
    );
    fs::write(
        &path,
        if from.is_empty() {
            to.into()
        } else {
            text.replace(from, to)
        },
    )
    .unwrap();
    let stale = stale(dir.path())?.into_iter();
    Ok(stale
        .map(|(path, _)| path.strip_prefix(dir.path()).unwrap().display().to_string())
        .collect())
}

#[test]
fn a_deliberate_mismatch_is_found() {
    let schema = "schemas/resident.schema.json";
    // The type's range, a field and its unit, each changed on the schema's side alone.
    for (from, to) in [
        ("4294967295", "9999"),
        ("dwell_seconds", "dwell_ticks"),
        ("additionalProperties", "x"),
    ] {
        assert_eq!(
            edited(schema, from, to),
            Ok(vec![schema.to_string()]),
            "{from}"
        );
    }
    let mina = "residents/shopkeeper.json";
    assert_eq!(
        edited(mina, "  \"id\": 1,", "\"id\":1,"),
        Ok(vec![mina.to_string()])
    );
    let refused = edited(mina, "8640", "0").unwrap_err();
    assert!(
        refused.starts_with("residents/shopkeeper.json: schedule.day_seconds: 0 is not"),
        "{refused}"
    );
    // Two files that disagree, each as its type says.
    let looks = "materials/looks.json";
    let refused = edited(looks, "\"id\": \"iron\"", "\"id\": \"tin\"").unwrap_err();
    assert!(
        refused.starts_with("content/materials/looks.json: records[")
            && refused.ends_with("].id: no material has the id tin"),
        "{refused}"
    );
    // A schema or a file that no type stands behind.
    for stray in [
        "schemas/oldresident.schema.json",
        "stray.json",
        "residents/old/mina.json",
    ] {
        assert!(edited(stray, "", "{}").unwrap_err().starts_with(stray));
    }
}
