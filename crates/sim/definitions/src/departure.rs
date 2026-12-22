//! What lies ready where a journey begins.
use crate::item::{AnyPoints, Count};
use crate::{Definition, Fault, Key, Version};
#[cfg(feature = "schema")]
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

/// The order decides the numbers the pieces are known by, so it is part of what is defined.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Departure {
    #[serde(rename = "$schema")]
    pub schema: Link,
    pub version: Version<1>,
    pub goods: Vec<Good>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum Link {
    #[serde(rename = "../schemas/departure.schema.json")]
    Departure,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(rename_all = "snake_case")]
pub enum Good {
    Gear(Gear),
    Supply(Supply),
}

/// One weapon or armor.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Gear {
    pub item: Key,
    pub material: Key,
    /// Durability already lost. Less than all of it.
    pub worn_points: AnyPoints,
    /// Whether everyone knows what it is. Without a label it has to be appraised.
    pub labelled: bool,
}

/// Several of one supply, always labelled.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Supply {
    pub item: Key,
    pub count: Count,
}

impl Definition for Departure {
    fn check(&self) -> Result<(), Fault> {
        match self.goods.is_empty() {
            true => Err(Fault::new("goods", "nothing to begin with")),
            false => Ok(()),
        }
    }
}
