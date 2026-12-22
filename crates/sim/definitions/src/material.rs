//! What a piece can be made of.
use crate::{Bounded, Definition, Fault, Key, Name, Permille, Record, Version, unique};
#[cfg(feature = "schema")]
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

/// How rare a material is, from 0.
pub type Tier = Bounded<0, 5>;

/// How strongly a material shows a property, from 0 (not at all) to 100.
pub type Percent = Bounded<0, 100>;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Materials {
    #[serde(rename = "$schema")]
    pub schema: Link,
    pub version: Version<1>,
    pub records: Vec<Material>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum Link {
    #[serde(rename = "../schemas/materials.schema.json")]
    Materials,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Material {
    pub id: Key,
    /// Goes before the name of a piece, as in 鉄製の剣.
    pub name: Name,
    /// A tier above `circulating_tier` of the loot is defined and never handed out.
    pub tier: Tier,
    pub multipliers_permille: Multipliers,
    pub properties_percent: Properties,
}

/// Thousandths of the same number of the plain piece. The game applies the first three so far.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Multipliers {
    pub weight: Permille,
    pub attack: Permille,
    pub protection: Permille,
    /// v1's PV, which took a part off each physical blow.
    pub pv: Permille,
    pub magic_power: Permille,
    /// v1's. What gear of the material is worth here is in `prices.json`.
    pub value: Permille,
}

/// No rule reads these yet.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Properties {
    /// Catches fire easily.
    pub flammable: Percent,
    /// Carries electricity, not heat.
    pub conductive: Percent,
    pub adhesive: Percent,
    pub brittle: Percent,
    /// Lets magic flow through.
    pub arcane_conduit: Percent,
    /// Soaks up liquid.
    pub absorbent: Percent,
    pub sanctified: Percent,
    pub cursed: Percent,
    pub hardness: Percent,
}

impl Record for Material {
    fn id(&self) -> &Key {
        &self.id
    }
}

impl Definition for Materials {
    fn check(&self) -> Result<(), Fault> {
        unique(&self.records)
    }
}
