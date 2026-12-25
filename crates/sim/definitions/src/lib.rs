#![forbid(unsafe_code)]
//! Game definitions: the JSON under `content/`, one typed model for each kind.
//!
//! The conventions every kind follows:
//! * One file is one definition, or `records`, one array of them of one kind. It lies in the
//!   folder of its kind and is named after its content. Kinds are never mixed in a file.
//! * `$schema` names the kind and gives editors the generated schema. `version` is the shape of
//!   the file this build reads: it moves when fields change, never when a value is tuned.
//! * What a definition says is compared by value, never by its text or a hand-kept revision. A
//!   save names the definitions its contents still depend on that way: the whole of each as it
//!   was read, before anything is left out or worked out from it. The rest it carries as state.
//!   Materials, substances, items, enemies, people, what they are born able to do, prices, the caravan and the
//!   rescue are named, all nine whole
//!   ([`content::Rules::text`]). The dwellers, chests and things of the floors, loot, the
//!   departure goods, the shopkeeper's routine, what the shop and the caravan's house begin with
//!   and the start only begin a journey, so a save does not name them and outlives their tuning, and but
//!   for loot is resumed without them ([`content::Rules`]). Neither does it name
//!   `taking` and the looks of the materials, which only the screen uses, nor the kinds of place
//!   ([`place::Places`]), which only bound what a journey may begin with, nor the houses
//!   ([`house::Houses`]), which a town is built from once, nor how people talk
//!   ([`manner::Manners`]), which is chosen anew at every page.
//! * A field's name carries its unit. Numbers are integers and their range is in their type
//!   ([`Bounded`]), which the reader and the schema share. Nothing is packed into a string but a
//!   colour, which every editor and picker spells `#rrggbb` ([`Colour`]).
//! * Every field is written out by name, `null` included. An unknown, missing or repeated one is
//!   refused, and so is an array of values in place of named fields.
//! * Order that matters is an array. Records are named by `id`, and a rule the types cannot
//!   state, such as a reference or two fields that depend on each other, is in
//!   [`Definition::check`], or in [`content::Content`] when it reaches into another file.
//! * A kind that takes several shapes is a plain (externally tagged) enum. `flatten` and tagged
//!   or untagged enums lose the place of a mistake or let unknown fields through.
//!
//! This crate depends on no rule and no rule depends on it: the simulation turns a definition
//! into the values its rules take, and hands the reader on to whoever compares candidates. A
//! candidate replaces one field, named by kind, `id` and field path ([`content::Change`]), and
//! the result is checked as a whole. One thing passes there that no definition may do: a field
//! repeated inside the new value counts as its last writing.
//!
//! The schemas help whoever edits a file. They may allow what the reader refuses, such as a part
//! of a schedule longer than its day, and never the reverse.
//!
//! `just definitions` writes the schemas and lays the files out; `just check` refuses either
//! when stale.
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use std::{collections::BTreeSet, fmt};

pub mod ability;
pub mod caravan;
pub mod chest;
pub mod content;
pub mod departure;
pub mod dweller;
pub mod enemy;
pub mod house;
pub mod item;
pub mod journey;
pub mod look;
pub mod loot;
pub mod manner;
pub mod material;
pub mod person;
pub mod place;
pub mod rescue;
pub mod resident;
#[cfg(feature = "schema")]
pub mod schema;
pub mod taking;
pub mod thing;
pub mod trade;
pub use serde_json::{Value, json, to_value};

/// One kind of definition, as its file spells it.
pub trait Definition: DeserializeOwned + Serialize {
    /// The rules its types cannot state.
    fn check(&self) -> Result<(), Fault> {
        Ok(())
    }
}

/// A broken rule and the field that breaks it, as in `schedule.dwell_seconds`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Fault {
    pub field: String,
    pub reason: String,
}

impl Fault {
    pub fn new(field: impl Into<String>, reason: impl Into<String>) -> Self {
        Self {
            field: field.into(),
            reason: reason.into(),
        }
    }

    pub fn in_file(self, file: &str) -> Refusal {
        Refusal {
            file: file.into(),
            field: self.field,
            reason: self.reason,
        }
    }
}

/// Why a definition was not taken: the file, the field (`.` for the whole file) and the reason,
/// with its line and column when the text itself is at fault.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Refusal {
    pub file: String,
    pub field: String,
    pub reason: String,
}

impl fmt::Display for Refusal {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}: {}: {}", self.file, self.field, self.reason)
    }
}

impl std::error::Error for Refusal {}

/// The only way from text to a definition. `file` is what a refusal calls it.
pub fn read<T: Definition>(file: &str, text: &str) -> Result<T, Refusal> {
    let mut json = serde_json::Deserializer::from_str(text);
    let value: T = serde_path_to_error::deserialize(&mut json)
        .map_err(|e| Fault::new(e.path().to_string(), e.inner().to_string()).in_file(file))?;
    json.end()
        .map_err(|e| Fault::new(".", e.to_string()).in_file(file))?;
    let written = serde_json::from_str(text).expect("just read");
    as_meant(&written, &value).map_err(|fault| fault.in_file(file))?;
    value.check().map_err(|fault| fault.in_file(file))?;
    Ok(value)
}

/// The same for a value already read as JSON, without the rules of [`Definition::check`].
fn from_value<T: DeserializeOwned + Serialize>(written: &Value) -> Result<T, Fault> {
    let value = serde_path_to_error::deserialize(written)
        .map_err(|e| Fault::new(e.path().to_string(), e.inner().to_string()))?;
    as_meant(written, &value)?;
    Ok(value)
}

fn as_meant(written: &Value, value: &impl Serialize) -> Result<(), Fault> {
    by_name(
        ".",
        written,
        &serde_json::to_value(value).expect("plain data"),
    )
}

/// Serde also takes a struct as an array of its values in order, an absent field as `None` and a
/// plain choice as `{"choice": null}`. All show as a difference from what the type writes.
fn by_name(at: &str, written: &Value, meant: &Value) -> Result<(), Fault> {
    let inner = |part: String| match at {
        "." => part.trim_start_matches('.').to_string(),
        _ => format!("{at}{part}"),
    };
    match (written, meant) {
        (Value::Object(written), Value::Object(meant)) => {
            for (name, meant) in meant {
                let missing = || Fault::new(at, format!("missing field `{name}`"));
                let written = written.get(name).ok_or_else(missing)?;
                by_name(&inner(format!(".{name}")), written, meant)?;
            }
            Ok(())
        }
        (Value::Array(written), Value::Array(meant)) => {
            for (i, (written, meant)) in written.iter().zip(meant).enumerate() {
                by_name(&inner(format!("[{i}]")), written, meant)?;
            }
            Ok(())
        }
        (Value::Array(_), Value::Object(_)) => Err(Fault::new(
            at,
            "an array of values in place of named fields",
        )),
        _ if written == meant => Ok(()),
        _ => Err(Fault::new(at, format!("write it as {meant}"))),
    }
}

/// An integer from `MIN` to `MAX`, both allowed.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(try_from = "u32", into = "u32")]
pub struct Bounded<const MIN: u32, const MAX: u32>(u32);

/// The shape of the file, exactly the one this build reads.
pub type Version<const N: u32> = Bounded<N, N>;

/// Seconds of play at normal speed, at least one. A calendar day is 8640.
pub type Seconds = Bounded<1, { u32::MAX }>;

/// The number that tells one record of a kind from the others.
pub type Id = Bounded<0, { u32::MAX }>;

/// Thousandths, at least one.
pub type Permille = Bounded<1, 65_535>;

/// One of several of a kind, known by its key.
pub trait Record: DeserializeOwned + Serialize {
    fn id(&self) -> &Key;
}

/// For the kinds a file holds many of.
fn unique(records: &[impl Record]) -> Result<(), Fault> {
    let mut known = BTreeSet::new();
    match records.iter().position(|record| !known.insert(record.id())) {
        Some(i) => Err(Fault::new(format!("records[{i}].id"), "given twice")),
        None => Ok(()),
    }
}

/// Whether `times` draws can be made from the list at `at`, whose rows differ in `field`.
pub(crate) fn drawable<T: PartialEq>(
    at: &str,
    field: &str,
    times: u32,
    rows: &[T],
) -> Result<(), Fault> {
    if times > 0 && rows.is_empty() {
        return Err(Fault::new(at, "nothing to draw from"));
    }
    let again = (1..rows.len()).find(|&i| rows[..i].contains(&rows[i]));
    match again {
        Some(i) => Err(Fault::new(format!("{at}[{i}].{field}"), "given twice")),
        None => Ok(()),
    }
}

/// What a record is known by, here, in other definitions and in a save: `a-z`, `0-9` and `_`.
#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(try_from = "String", into = "String")]
pub struct Key(String);

impl Key {
    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl TryFrom<String> for Key {
    type Error = &'static str;

    fn try_from(key: String) -> Result<Self, Self::Error> {
        let plain = |c: u8| c.is_ascii_lowercase() || c.is_ascii_digit() || c == b'_';
        if key.is_empty() || !key.bytes().all(plain) {
            return Err("an id is written in a-z, 0-9 and _");
        }
        Ok(Self(key))
    }
}

impl From<Key> for String {
    fn from(key: Key) -> String {
        key.0
    }
}

impl fmt::Display for Key {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.0)
    }
}

impl<const MIN: u32, const MAX: u32> Bounded<MIN, MAX> {
    pub const fn get(self) -> u32 {
        self.0
    }
}

impl<const MIN: u32, const MAX: u32> TryFrom<u32> for Bounded<MIN, MAX> {
    type Error = String;

    fn try_from(value: u32) -> Result<Self, String> {
        match value {
            _ if (MIN..=MAX).contains(&value) => Ok(Self(value)),
            _ if MIN == MAX => Err(format!("{value} is not {MIN}")),
            _ => Err(format!("{value} is not from {MIN} to {MAX}")),
        }
    }
}

impl<const MIN: u32, const MAX: u32> From<Bounded<MIN, MAX>> for u32 {
    fn from(value: Bounded<MIN, MAX>) -> u32 {
        value.0
    }
}

/// Red, green and blue in sRGB, as `#rrggbb` in lower case.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(try_from = "String", into = "String")]
pub struct Colour(String);

impl Colour {
    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl TryFrom<String> for Colour {
    type Error = &'static str;

    fn try_from(colour: String) -> Result<Self, Self::Error> {
        let digit = |c: u8| matches!(c, b'0'..=b'9' | b'a'..=b'f');
        let digits = colour.strip_prefix('#').unwrap_or_default();
        if digits.len() != 6 || !digits.bytes().all(digit) {
            return Err("a colour is written #rrggbb in lower case");
        }
        Ok(Self(colour))
    }
}

impl From<Colour> for String {
    fn from(colour: Colour) -> String {
        colour.0
    }
}

/// A name a player reads, on one line: not blank, and without blanks around it.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(try_from = "String", into = "String")]
pub struct Name(String);

impl Name {
    pub fn as_str(&self) -> &str {
        &self.0
    }
}

// Blank and line-ending to the schema's pattern (ECMA-262), and not to Rust.
const BYTE_ORDER_MARK: char = '\u{feff}';
const LINE_ENDS: [char; 2] = ['\u{2028}', '\u{2029}'];

impl TryFrom<String> for Name {
    type Error = &'static str;

    fn try_from(name: String) -> Result<Self, Self::Error> {
        let blank = |c: Option<char>| c.is_none_or(|c| c.is_whitespace() || c == BYTE_ORDER_MARK);
        if blank(name.chars().next()) || blank(name.chars().next_back()) {
            return Err("a name is not blank and has no blanks around it");
        }
        if name.contains(|c: char| c.is_control() || LINE_ENDS.contains(&c)) {
            return Err("a name is one line without control characters");
        }
        Ok(Self(name))
    }
}

impl From<Name> for String {
    fn from(name: Name) -> String {
        name.0
    }
}
