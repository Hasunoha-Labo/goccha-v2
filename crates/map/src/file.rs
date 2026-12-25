//! The file a map is saved in. Everything is written by name:
//!
//! ```json
//! { "format": "goccha.map", "version": 1, "title": "…", "author": "…",
//!   "land": { "seed": 7, "fingerprint": "…" },
//!   "heights": [[768, 748, 5]],
//!   "ground": [[757, 750, "road"]],
//!   "standing": [[760, 747, "tree"], [761, 747, "none"]],
//!   "buildings": [] }
//! ```
//!
//! Each row starts with the cells east and south of the land's north-west corner; for a height it
//! is the corner of the tile with that number. A map holds only what differs from the land.
//! `standing` is what stands on a tile, `none` clears it. `buildings` are read by
//! [`crate::Building`]; a map that has any is refused until the game can show them.
use crate::tile::{PAINTED, PLACED};
use crate::{Cell, Feature, Ground, MAX_HEIGHT_STEPS, Reason, Refusal, studio};
use serde::de::value::MapAccessDeserializer;
use serde::de::{IgnoredAny, MapAccess, Visitor};
use serde::{Deserialize, Deserializer, Serialize};
use serde_json::Value;
use std::collections::BTreeSet;
use std::fmt;
use std::marker::PhantomData;

pub const FORMAT: &str = "goccha.map";
pub const VERSION: u64 = 1;
/// Largest file that is read, the studio's own limit.
pub const MAX_MAP_BYTES: usize = 500_000;
/// Most cells a map changes, whether their ground, what stands on them or both. Like the corners
/// they are counted on the land ([`crate::Land::draw`]), where it is known what is a change.
pub const MAX_CELLS: usize = 4_096;
pub const MAX_CORNERS: usize = 16_384;
/// Longest title and longest author's name.
pub const MAX_NAME_CHARS: usize = 60;

/// A map that holds together by itself. Whether it fits the land is for [`crate::Land::draw`].
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Map {
    pub(crate) title: String,
    pub(crate) author: String,
    pub(crate) seed: u64,
    pub(crate) fingerprint: String,
    pub(crate) heights: Vec<(Cell, u8)>,
    pub(crate) ground: Vec<(Cell, Ground)>,
    pub(crate) standing: Vec<(Cell, Option<Feature>)>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct File {
    #[serde(rename = "format")]
    _format: IgnoredAny,
    #[serde(rename = "version")]
    _version: IgnoredAny,
    #[serde(default)]
    title: String,
    #[serde(default)]
    author: String,
    land: Object<Drawn>,
    #[serde(default)]
    heights: Vec<(i32, i32, i64)>,
    #[serde(default)]
    ground: Vec<(i32, i32, String)>,
    #[serde(default)]
    standing: Vec<(i32, i32, String)>,
    #[serde(default)]
    buildings: Vec<IgnoredAny>,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Drawn {
    seed: u64,
    fingerprint: String,
}

/// A value with names. The reader derived for `T` by itself also takes a list of the values
/// without them. The file as a whole needs none of this: a list has no `version`.
pub(crate) struct Object<T>(pub T);

impl<'de, T: Deserialize<'de>> Deserialize<'de> for Object<T> {
    fn deserialize<D: Deserializer<'de>>(from: D) -> Result<Self, D::Error> {
        struct Named<T>(PhantomData<T>);
        impl<'de, T: Deserialize<'de>> Visitor<'de> for Named<T> {
            type Value = Object<T>;

            fn expecting(&self, f: &mut fmt::Formatter) -> fmt::Result {
                f.write_str("an object")
            }

            fn visit_map<A: MapAccess<'de>>(self, map: A) -> Result<Object<T>, A::Error> {
                T::deserialize(MapAccessDeserializer::new(map)).map(Object)
            }
        }
        from.deserialize_map(Named(PhantomData))
    }
}

impl Map {
    /// Reads a `goccha.map`, or a save of the studio from before the format (see [`studio`]).
    /// It takes the bytes of the file, so that nobody drops the damaged part on the way here.
    pub fn read(file: &[u8]) -> Result<Self, Refusal> {
        if file.len() > MAX_MAP_BYTES {
            return Err(Reason::TooLarge.into());
        }
        let text = std::str::from_utf8(file).map_err(|_| Reason::Unreadable)?;
        // Any JSON at all first, to tell a file of another version from a damaged one.
        let any: Value = serde_json::from_str(text).map_err(|_| Reason::Unreadable)?;
        let version = any.get("version").and_then(Value::as_u64);
        let version = version.ok_or(Reason::Unreadable)?;
        let map = match any.get("format") {
            Some(format) if format == FORMAT => {
                if version != VERSION {
                    return Err(Reason::Version.into());
                }
                let file: File = serde_json::from_str(text).map_err(|_| Reason::Unreadable)?;
                file.check()?
            }
            None => studio::convert(text, &any, version)?,
            Some(_) => return Err(Reason::Unreadable.into()),
        };
        map.bounded()
    }

    /// The map as a `goccha.map`, always the same text for the same map.
    pub fn write(&self) -> String {
        #[derive(Serialize)]
        struct Out<'a> {
            format: &'a str,
            version: u64,
            title: &'a str,
            author: &'a str,
            land: Drawn,
            heights: Vec<(i32, i32, u8)>,
            ground: Vec<(i32, i32, &'a str)>,
            standing: Vec<(i32, i32, &'a str)>,
            buildings: [(); 0],
        }
        let out = Out {
            format: FORMAT,
            version: VERSION,
            title: &self.title,
            author: &self.author,
            land: Drawn {
                seed: self.seed,
                fingerprint: self.fingerprint.clone(),
            },
            heights: self.heights.iter().map(|&(c, h)| (c.x, c.y, h)).collect(),
            ground: rows(&self.ground, &PAINTED),
            standing: rows(&self.standing, &PLACED),
            buildings: [],
        };
        serde_json::to_string(&out).expect("a map is plain data")
    }

    pub fn title(&self) -> &str {
        &self.title
    }

    pub fn author(&self) -> &str {
        &self.author
    }

    /// The cells it names.
    pub fn cells(&self) -> BTreeSet<Cell> {
        let ground = self.ground.iter().map(|(cell, _)| *cell);
        ground
            .chain(self.standing.iter().map(|(cell, _)| *cell))
            .collect()
    }

    /// What every map has to keep to, wherever it was read from.
    fn bounded(self) -> Result<Self, Refusal> {
        if !name(&self.title) || !name(&self.author) {
            return Err(Reason::Name.into());
        }
        once(&self.heights, Reason::Height)?;
        once(&self.ground, Reason::Invalid)?;
        once(&self.standing, Reason::Invalid)?;
        if let Some(&(corner, _)) = self.heights.iter().find(|(_, h)| *h > MAX_HEIGHT_STEPS) {
            return Err(Reason::Height.at(corner));
        }
        Ok(self)
    }
}

/// Whether this may stand where a title or an author's name is shown.
pub(crate) fn name(text: &str) -> bool {
    text.chars().count() <= MAX_NAME_CHARS && !text.chars().any(|c| c.is_control() || arranges(c))
}

/// Characters that turn, reorder or break the line of the text around them: Unicode's
/// `Bidi_Control`, and the line and paragraph separators in its midst.
fn arranges(c: char) -> bool {
    matches!(c, '\u{61c}' | '\u{200e}' | '\u{200f}' | '\u{2028}'..='\u{202e}' | '\u{2066}'..='\u{2069}')
}

fn once<T>(rows: &[(Cell, T)], reason: Reason) -> Result<(), Refusal> {
    let mut seen = BTreeSet::new();
    match rows.iter().find(|(cell, _)| !seen.insert(*cell)) {
        Some((cell, _)) => Err(reason.at(*cell)),
        None => Ok(()),
    }
}

fn rows<'a, T: Copy + PartialEq>(
    changes: &[(Cell, T)],
    names: &[(T, &'a str)],
) -> Vec<(i32, i32, &'a str)> {
    let name = |wanted| names.iter().find(|(known, _)| *known == wanted);
    let row = |&(cell, what): &(Cell, T)| (cell.x, cell.y, name(what).expect("a drawn name").1);
    changes.iter().map(row).collect()
}

fn named<T: Copy>(
    rows: Vec<(i32, i32, String)>,
    names: &[(T, &str)],
) -> Result<Vec<(Cell, T)>, Refusal> {
    let mut changes = Vec::with_capacity(rows.len());
    for (x, y, name) in rows {
        let cell = Cell::new(x, y);
        let known = names.iter().find(|(_, known)| *known == name);
        changes.push((cell, known.ok_or(Reason::Invalid.at(cell))?.0));
    }
    Ok(changes)
}

impl File {
    fn check(self) -> Result<Map, Refusal> {
        if !self.buildings.is_empty() {
            return Err(Reason::NotYet.into());
        }
        let mut heights = Vec::with_capacity(self.heights.len());
        for (x, y, height) in self.heights {
            let corner = Cell::new(x, y);
            let height = u8::try_from(height).map_err(|_| Reason::Height.at(corner))?;
            heights.push((corner, height));
        }
        Ok(Map {
            title: self.title,
            author: self.author,
            seed: self.land.0.seed,
            fingerprint: self.land.0.fingerprint,
            heights,
            ground: named(self.ground, &PAINTED)?,
            standing: named(self.standing, &PLACED)?,
        })
    }
}
