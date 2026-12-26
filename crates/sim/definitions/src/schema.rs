//! What is written from the types: the schema of each kind and the layout of its files.
use crate::ability::Abilities;
use crate::animal::Animals;
use crate::caravan::{Caravan, TradingHouse};
use crate::chest::Chests;
use crate::content::{
    ABILITIES, ANIMALS, CARAVAN, CHESTS, Content, DEPARTURE, DWELLERS, ENEMIES, ITEMS, LOOT,
    MATERIALS, PEOPLE, PRICES, RESCUE, SHOP, SHOPKEEPER, SUBSTANCES, THINGS, TRADING_HOUSE,
};
use crate::departure::Departure;
use crate::dweller::Dwellers;
use crate::house::{self, Houses};
use crate::journey::{self, JourneyStart};
use crate::look::{self, Looks};
use crate::manner::{self, Manners};
use crate::person::People;
use crate::place::{self, Place, Places};
use crate::thing::Things;
use crate::trade::{Prices, Shop};
use crate::{Bounded, Colour, Definition, Key, Name, read, rescue::Rescue, resident::Resident};
use crate::{
    enemy::Enemies,
    item::Items,
    loot::Loot,
    material::{Materials, Substances},
    taking::Taking,
};
use schemars::{JsonSchema, Schema, SchemaGenerator, generate::SchemaSettings, json_schema};
use std::borrow::Cow;
use std::path::{Path, PathBuf};
use std::{fs, io};

impl<const MIN: u32, const MAX: u32> JsonSchema for Bounded<MIN, MAX> {
    fn inline_schema() -> bool {
        true
    }

    fn schema_name() -> Cow<'static, str> {
        format!("Integer_{MIN}_{MAX}").into()
    }

    fn json_schema(_: &mut SchemaGenerator) -> Schema {
        json_schema!({"type": "integer", "minimum": MIN, "maximum": MAX})
    }
}

impl JsonSchema for Name {
    fn inline_schema() -> bool {
        true
    }

    fn schema_name() -> Cow<'static, str> {
        "Name".into()
    }

    fn json_schema(_: &mut SchemaGenerator) -> Schema {
        json_schema!({"type": "string", "pattern": r"^\S(.*\S)?$"})
    }
}

impl JsonSchema for Key {
    fn inline_schema() -> bool {
        true
    }

    fn schema_name() -> Cow<'static, str> {
        "Key".into()
    }

    fn json_schema(_: &mut SchemaGenerator) -> Schema {
        json_schema!({"type": "string", "pattern": "^[a-z0-9_]+$"})
    }
}

impl JsonSchema for Colour {
    fn inline_schema() -> bool {
        true
    }

    fn schema_name() -> Cow<'static, str> {
        "Colour".into()
    }

    // The format has an editor show the colour beside its value.
    fn json_schema(_: &mut SchemaGenerator) -> Schema {
        json_schema!({"type": "string", "format": "color-hex", "pattern": "^#[0-9a-f]{6}$"})
    }
}

struct Kind {
    /// The one file the game reads it from.
    file: &'static str,
    /// The name of its schema under `content/schemas/`.
    schema: &'static str,
    write_schema: fn() -> Schema,
    /// Lays out one file as its type declares it, or says why it cannot be read.
    layout: fn(&str, &str) -> Result<String, String>,
}

const KINDS: &[Kind] = &[
    kind::<JourneyStart>(journey::FILE, "journey_start.schema.json"),
    kind::<Resident>(SHOPKEEPER, "resident.schema.json"),
    kind::<Materials>(MATERIALS, "materials.schema.json"),
    kind::<Substances>(SUBSTANCES, "substances.schema.json"),
    kind::<Looks>(look::FILE, "looks.schema.json"),
    kind::<Items>(ITEMS, "items.schema.json"),
    kind::<Enemies>(ENEMIES, "enemies.schema.json"),
    kind::<Animals>(ANIMALS, "animals.schema.json"),
    kind::<People>(PEOPLE, "people.schema.json"),
    kind::<Abilities>(ABILITIES, "abilities.schema.json"),
    kind::<Dwellers>(DWELLERS, "dwellers.schema.json"),
    kind::<Chests>(CHESTS, "chests.schema.json"),
    kind::<Things>(THINGS, "things.schema.json"),
    kind::<Loot>(LOOT, "loot.schema.json"),
    kind::<Departure>(DEPARTURE, "departure.schema.json"),
    kind::<Prices>(PRICES, "prices.schema.json"),
    kind::<Shop>(SHOP, "shop.schema.json"),
    kind::<Caravan>(CARAVAN, "caravan.schema.json"),
    kind::<TradingHouse>(TRADING_HOUSE, "trading_house.schema.json"),
    kind::<Rescue>(RESCUE, "rescue.schema.json"),
    kind::<Taking>("content/ui/taking.json", "taking.schema.json"),
    kind::<Manners>(manner::FILE, "manners.schema.json"),
    kind::<Houses>(house::FILE, "houses.schema.json"),
    kind::<Place>(place::FILES[0], "place.schema.json"),
    kind::<Place>(place::FILES[1], "place.schema.json"),
    kind::<Place>(place::FILES[2], "place.schema.json"),
    kind::<Place>(place::FILES[3], "place.schema.json"),
];

const fn kind<T: Definition + JsonSchema>(file: &'static str, schema: &'static str) -> Kind {
    Kind {
        file,
        schema,
        write_schema: || {
            // As the types are written: a field that may be `null` is written out all the same.
            let settings = SchemaSettings::draft2020_12().for_serialize();
            settings.into_generator().into_root_schema_for::<T>()
        },
        layout: |file, text| {
            let value: T = read(file, text).map_err(|e| e.to_string())?;
            Ok(pretty(&value))
        },
    }
}

// One field on a line, in the order the type declares: a change in review names its field.
fn pretty(value: &impl serde::Serialize) -> String {
    serde_json::to_string_pretty(value).expect("plain data") + "\n"
}

/// The files under `content` that are not what the types say, and what they should hold. A JSON
/// file no kind reads is an error, as is one that cannot be read.
pub fn stale(content: &Path) -> Result<Vec<(PathBuf, String)>, String> {
    let mut stale = Vec::new();
    let mut expect = |path: PathBuf, text: String| {
        // Git may check text out with CRLF.
        let as_written = fs::read_to_string(&path).map(|t| t.replace('\r', "")).ok();
        // Several files may share a schema.
        if as_written.as_ref() != Some(&text) && !stale.contains(&(path.clone(), text.clone())) {
            stale.push((path, text));
        }
    };
    for kind in KINDS {
        let path = content.join("schemas").join(kind.schema);
        expect(path, pretty(&(kind.write_schema)()));
    }
    let mut files = Vec::new();
    json_files(content, &mut files).map_err(|e| format!("{}: {e}", content.display()))?;
    files.sort();
    for path in files {
        let relative = path.strip_prefix(content).expect("found under it");
        let name = relative.display().to_string();
        let folder = relative.parent().expect("a file");
        if folder == Path::new("schemas") && KINDS.iter().any(|k| relative.ends_with(k.schema)) {
            continue;
        }
        let kind = KINDS
            .iter()
            .find(|k| from_root(relative) == Path::new(k.file));
        let kind = kind.ok_or(format!("{name}: the game does not read this file"))?;
        let text = fs::read_to_string(&path).map_err(|e| format!("{name}: {e}"))?;
        let laid_out = (kind.layout)(&name, &text)?;
        // What the file says its schema is, against where the schema is written.
        if !laid_out.contains(&format!("\"$schema\": \"../schemas/{}\"", kind.schema)) {
            return Err(format!("{name}: $schema is not ../schemas/{}", kind.schema));
        }
        expect(path, laid_out);
    }
    // What only shows with all of them together.
    let text = |file: &str| {
        let file = Path::new(file).strip_prefix("content").expect("all are");
        fs::read_to_string(content.join(file))
    };
    let set = Content::read(text).map_err(|e| e.to_string())?;
    let places = Places::read(text).map_err(|e| e.to_string())?;
    places.check_against(&set).map_err(|e| e.to_string())?;
    let looks = text(look::FILE).map_err(|e| format!("{}: {e}", look::FILE))?;
    let looks: Looks = read(look::FILE, &looks).map_err(|e| e.to_string())?;
    let matched = looks.check_against(set.materials());
    matched.map_err(|fault| fault.in_file(look::FILE).to_string())?;
    Ok(stale)
}

fn from_root(file: &Path) -> PathBuf {
    Path::new("content").join(file)
}

fn json_files(folder: &Path, found: &mut Vec<PathBuf>) -> io::Result<()> {
    for entry in fs::read_dir(folder)? {
        let path = entry?.path();
        if path.is_dir() {
            json_files(&path, found)?;
        } else if path.extension().is_some_and(|e| e == "json") {
            found.push(path);
        }
    }
    Ok(())
}
