//! What may be put down in the world to stand there: furniture, shelves in a wall, bones.
//!
//! The file is written with the pictures, by `just furniture build` from `tools/art/furniture`,
//! and never by hand: a thing covers the cells it is drawn over. `just furniture check` refuses it
//! when it is anything else.
use crate::{Definition, Fault, Key, Record, Version, unique};
#[cfg(feature = "schema")]
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};
use std::num::{NonZeroU16, NonZeroU32};

/// How far from its own cell a thing may reach.
pub const REACH: i8 = 8;

/// Read as something is put down, which then carries what is said here as state. So a save neither
/// names this file nor changes when a thing is drawn anew.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Things {
    #[serde(rename = "$schema")]
    pub schema: Link,
    pub version: Version<1>,
    pub records: Vec<Thing>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum Link {
    #[serde(rename = "../schemas/things.schema.json")]
    Things,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Thing {
    /// The piece of `client/furniture` it is drawn as.
    pub id: Key,
    /// The cells it takes as steps from its own, which is one of them, while its front looks
    /// along +y. For one on a wall, or in it, the cell before the wall.
    pub cells: Vec<Step>,
    /// Whether nobody can walk over those.
    pub blocks: bool,
    /// Whether its lid may come loose, for somebody to take it off and look in.
    pub opens: bool,
    /// What it is by itself, for one that a person can carry off, or `null`. No rule asks for it yet.
    pub body: Option<Body>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Body {
    /// One of `content/materials`.
    pub material: Key,
    pub weight_grams: NonZeroU32,
    pub size_mm: Size,
}

/// As it stands, seen from its front.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Size {
    pub width: NonZeroU16,
    pub height: NonZeroU16,
    pub depth: NonZeroU16,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Step {
    pub x: i8,
    pub y: i8,
}

impl Record for Thing {
    fn id(&self) -> &Key {
        &self.id
    }
}

impl Definition for Things {
    fn check(&self) -> Result<(), Fault> {
        for (i, thing) in self.records.iter().enumerate() {
            let at = format!("records[{i}].cells");
            let near = -REACH..=REACH;
            for (j, step) in thing.cells.iter().enumerate() {
                if !near.contains(&step.x) || !near.contains(&step.y) {
                    let reason = format!("more than {REACH} cells away");
                    return Err(Fault::new(format!("{at}[{j}]"), reason));
                }
                if thing.cells[..j].contains(step) {
                    return Err(Fault::new(format!("{at}[{j}]"), "given twice"));
                }
            }
            if !thing.cells.contains(&Step { x: 0, y: 0 }) {
                return Err(Fault::new(at, "without its own cell"));
            }
        }
        unique(&self.records)
    }
}
