//! What each material looks like. Only the screen uses it: neither the rules nor a save depend
//! on it, so a colour can be tuned without stranding a journey.
use crate::material::{Material, Percent};
use crate::{Colour, Definition, Fault, Key, Record, Refusal, Version, read, unique};
#[cfg(feature = "schema")]
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

pub const FILE: &str = "content/materials/looks.json";

/// One for each material of `materials.json`, and no other.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Looks {
    #[serde(rename = "$schema")]
    pub schema: Link,
    pub version: Version<1>,
    pub records: Vec<Look>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum Link {
    #[serde(rename = "../schemas/looks.schema.json")]
    Looks,
}

/// The picture of a piece, its model and its name all take their colours from here. One its holder
/// has not identified is drawn alike whatever it is made of.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Look {
    /// The `id` of the material.
    pub id: Key,
    /// The colour of what a model marks in dark grey. A grey between two of the three takes a
    /// colour between theirs.
    pub shadow: Colour,
    /// The colour of what a model marks in middle grey, most of the piece.
    pub base: Colour,
    /// The colour of what a model marks in light grey.
    pub light: Colour,
    /// The colour the name of a piece is written in, light enough to read on a dark window.
    pub name: Colour,
    pub metallic_percent: Percent,
    pub roughness_percent: Percent,
    /// How much of its own colour it gives off in the dark.
    pub glow_percent: Percent,
}

impl Record for Look {
    fn id(&self) -> &Key {
        &self.id
    }
}

impl Definition for Looks {
    fn check(&self) -> Result<(), Fault> {
        unique(&self.records)
    }
}

impl Looks {
    pub fn read(text: &str) -> Result<Self, Refusal> {
        read(FILE, text)
    }

    /// Whether every one of `materials` has its look here and nothing else has.
    pub fn check_against(&self, materials: &[Material]) -> Result<(), Fault> {
        let stray = |look: &Look| materials.iter().all(|m| m.id != look.id);
        if let Some(i) = self.records.iter().position(stray) {
            let reason = format!("no material has the id {}", self.records[i].id);
            return Err(Fault::new(format!("records[{i}].id"), reason));
        }
        let bare = |m: &&Material| self.records.iter().all(|look| look.id != m.id);
        match materials.iter().find(bare) {
            Some(m) => Err(Fault::new("records", format!("{} has no look", m.id))),
            None => Ok(()),
        }
    }
}
