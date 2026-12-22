//! Things a traveller can carry.
use crate::{Bounded, Definition, Fault, Key, Name, Record, Version, unique};
#[cfg(feature = "schema")]
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

/// At most what a piece of the heaviest possible material can still be weighed in.
pub type Grams = Bounded<1, 65_536_999>;
/// Points of a number that is there: at least one.
pub type Points = Bounded<1, 65_535>;
/// Points that may be none at all.
pub type AnyPoints = Bounded<0, 65_535>;
/// The world's length unit, 1024 to a metre.
pub type Units = Bounded<1, 65_535>;
/// The world's time unit, 64 to a second.
pub type Ticks = Bounded<1, 65_535>;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Items {
    #[serde(rename = "$schema")]
    pub schema: Link,
    pub version: Version<2>,
    pub records: Vec<Item>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum Link {
    #[serde(rename = "../schemas/items.schema.json")]
    Items,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Item {
    /// Also names its picture.
    pub id: Key,
    pub name: Name,
    /// Of one piece. What a weapon or an armor weighs is this times its material's
    /// `multipliers_permille.weight`; anything else weighs exactly this.
    pub base_weight_grams: Grams,
    pub kind: Kind,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(rename_all = "snake_case")]
pub enum Kind {
    Weapon(Weapon),
    Armor(Armor),
    Supply(Supply),
    Resource(Resource),
}

/// Held in the hand and made of a material, which changes its weight and attack.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Weapon {
    pub bag_size: BagSize,
    pub durability_points: Points,
    /// Lost each time a blow with it reaches a body.
    pub wear_points_per_blow: AnyPoints,
    /// Added to the wielder's own.
    pub attack_points: Points,
    /// From the middle of one body to the middle of the other, struck as 328 wide to each side; a
    /// wider or narrower one by the difference farther or nearer. 1024 to a metre.
    pub reach_units: Units,
    /// 64 to a second.
    pub windup_ticks: Ticks,
    pub recovery_ticks: Ticks,
}

/// Worn and made of a material, which changes its weight and protection.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Armor {
    pub slot: Slot,
    pub bag_size: BagSize,
    pub durability_points: Points,
    /// Lost each time a blow reaches the wearer, whether or not it hurts.
    pub wear_points_per_blow: AnyPoints,
    pub protection_points: AnyPoints,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(rename_all = "snake_case")]
pub enum Slot {
    Body,
    Head,
}

/// The cells of the bag a piece lies on before it is turned.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct BagSize {
    pub width_cells: Bounded<1, 8>,
    pub height_cells: Bounded<1, 4>,
}

/// Used up, and stacked in one cell of the bag.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Supply {
    pub stack_limit: Count,
    pub effect: Effect,
}

/// What other things are made of. Stacked like a supply, but it does nothing by itself.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Resource {
    pub stack_limit: Count,
}

pub type Count = Bounded<1, 20>;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(rename_all = "snake_case")]
pub enum Effect {
    Heal(Heal),
    /// Repairs the weapon in the hand.
    Mend(Mend),
    /// Repairs one chosen piece of gear, worn or in the bag.
    Repair(Repair),
    /// Reveals one carried piece.
    Identify,
    Eat(Eat),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Heal {
    pub hp_points: Points,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Mend {
    pub durability_points: Points,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Repair {
    /// The share of a whole piece's durability it brings one up to.
    pub up_to_permille: Bounded<1, 1000>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Eat {
    pub satiety_points: Points,
    pub hp_points: AnyPoints,
    pub sp_points: AnyPoints,
}

impl Record for Item {
    fn id(&self) -> &Key {
        &self.id
    }
}

impl Definition for Items {
    fn check(&self) -> Result<(), Fault> {
        unique(&self.records)
    }
}
