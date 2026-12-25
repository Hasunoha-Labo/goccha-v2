//! Which creatures live on the floors below, besides the one posted in sight of the arrival.
use crate::{Bounded, Definition, Fault, Key, Version};
#[cfg(feature = "schema")]
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

/// Read once, as a journey begins. Its floors are filled then, and it keeps what is to live in the
/// places that are dug on entry. So a save neither names this file nor changes when it is tuned.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Dwellers {
    #[serde(rename = "$schema")]
    pub schema: Link,
    pub version: Version<1>,
    pub places: Places,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum Link {
    #[serde(rename = "../schemas/dwellers.schema.json")]
    Dwellers,
}

/// The creatures of each kind of place. None for a kind with none.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Places {
    pub abandoned_mine: Vec<Dweller>,
    pub crypt: Vec<Dweller>,
    pub ruins: Vec<Dweller>,
    pub rock_cave: Vec<Dweller>,
    pub watchtower: Vec<Dweller>,
}

/// All of one entry wait together, in a room that nobody sees from the arrival and that leaves a
/// way past to what the floor holds. A floor without such a room goes without.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Dweller {
    pub enemy: Key,
    /// How many wait together, at most.
    pub count: Bounded<1, 8>,
}

impl Places {
    /// Each by the name the file gives it.
    pub fn by_name(&self) -> [(&'static str, &[Dweller]); 5] {
        [
            ("abandoned_mine", &self.abandoned_mine),
            ("crypt", &self.crypt),
            ("ruins", &self.ruins),
            ("rock_cave", &self.rock_cave),
            ("watchtower", &self.watchtower),
        ]
    }
}

impl Definition for Dwellers {
    fn check(&self) -> Result<(), Fault> {
        for (place, dwellers) in self.places.by_name() {
            for (i, own) in dwellers.iter().enumerate() {
                if dwellers[..i].iter().any(|d| d.enemy == own.enemy) {
                    let at = format!("places.{place}[{i}].enemy");
                    return Err(Fault::new(at, "given twice"));
                }
            }
        }
        Ok(())
    }
}
