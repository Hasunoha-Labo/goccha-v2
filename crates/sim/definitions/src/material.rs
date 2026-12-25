//! What a piece can be made of.
use crate::{Bounded, Definition, Fault, Key, Name, Permille, Record, Version, unique};
#[cfg(feature = "schema")]
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

/// How rare a material is, from 0.
pub type Tier = Bounded<0, 5>;

/// How strongly a material shows a property, from 0 (not at all) to 100.
pub type Percent = Bounded<0, 100>;

/// Nothing is of no hardness at all.
pub type Hardness = Bounded<1, 100>;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Materials {
    #[serde(rename = "$schema")]
    pub schema: Link,
    pub version: Version<2>,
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

/// Thousandths of the same number of the plain piece. `pv` and `magic_power` are read by no rule yet.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Multipliers {
    pub weight: Permille,
    /// How well it strikes: how much of the same arm's work an edge, a point or a head of it hands
    /// on. Its weight changes how fast the arm is, not how hard it strikes.
    pub attack: Permille,
    /// v1's PV, which took a part off each physical blow.
    pub pv: Permille,
    pub magic_power: Permille,
    /// What a piece is worth for its substance alone. A shop goes by this or by what the piece is
    /// good for, whichever is more.
    pub value: Permille,
}

/// What a substance is like, whatever is made of it. Rules read `hardness`, `brittle` and `absorbent`
/// so far.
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
    pub hardness: Hardness,
}

/// What nothing carried is made of: skin and ground so far. It has properties like a material, but
/// no tier, no weight and no price, so that no loot and no shop can have it.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Substances {
    #[serde(rename = "$schema")]
    pub schema: SubstancesLink,
    pub version: Version<1>,
    pub records: Vec<Substance>,
    pub grounds: Grounds,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum SubstancesLink {
    #[serde(rename = "../schemas/substances.schema.json")]
    Substances,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Substance {
    /// No material has the same.
    pub id: Key,
    pub name: Name,
    pub properties_percent: Properties,
}

impl Record for Substance {
    fn id(&self) -> &Key {
        &self.id
    }
}

impl Definition for Substances {
    fn check(&self) -> Result<(), Fault> {
        unique(&self.records)
    }
}

/// What a foot meets on each kind of ground: the id of a substance or of a material.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Grounds {
    pub grass: Key,
    pub road: Key,
    pub dirt: Key,
    /// Nobody stands in water: they cross it on stones.
    pub water: Key,
    pub rock: Key,
    pub stone: Key,
    pub cartway: Key,
    pub footway: Key,
}

impl Grounds {
    pub fn by_name(&self) -> [(&'static str, &Key); 8] {
        let Self {
            grass,
            road,
            dirt,
            water,
            rock,
            stone,
            cartway,
            footway,
        } = self;
        [
            ("grass", grass),
            ("road", road),
            ("dirt", dirt),
            ("water", water),
            ("rock", rock),
            ("stone", stone),
            ("cartway", cartway),
            ("footway", footway),
        ]
    }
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
