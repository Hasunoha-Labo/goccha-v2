//! How things are taken from a fallen body or from the ground. Only the screen uses it: neither
//! the rules nor a save depend on it.
use crate::{Bounded, Definition, Fault, Refusal, Version, read};
#[cfg(feature = "schema")]
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

/// The window that shows what a fallen body holds or what lies at the feet, how far G reaches
/// for a thing, and from how near the character takes one.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Taking {
    #[serde(rename = "$schema")]
    pub schema: Link,
    pub version: Version<2>,
    /// Bag cells the window opens with, side by side.
    pub columns: Bounded<1, 32>,
    /// Bag cells the window opens with, one below another. More things than fit are scrolled to.
    pub rows: Bounded<1, 32>,
    /// On a screen too narrow beside the open bag the window has fewer columns, but never fewer
    /// than this.
    pub fewest_columns: Bounded<1, 32>,
    /// How far from the character G still walks up to a thing in sight before picking it up.
    pub walk_up_tiles: Bounded<1, 32>,
    /// How near the character stands before it picks a thing up, in hundredths of a tile: where
    /// its hand goes down to the thing. The rules give a thing from a whole tile away, so the
    /// character walks the rest, and takes it from farther only where it cannot get nearer.
    pub take_within_percent: Bounded<1, 100>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum Link {
    #[serde(rename = "../schemas/taking.schema.json")]
    Taking,
}

impl Taking {
    pub fn read(text: &str) -> Result<Self, Refusal> {
        read("content/ui/taking.json", text)
    }
}

impl Definition for Taking {
    fn check(&self) -> Result<(), Fault> {
        if self.fewest_columns > self.columns {
            return Err(Fault::new("fewest_columns", "more than columns"));
        }
        Ok(())
    }
}
