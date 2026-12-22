//! How many chests a dungeon has, and what lies in them.
use crate::item::Count;
use crate::loot::{Chance, Positive};
use crate::material::Tier;
use crate::{Bounded, Definition, Fault, Key, Version, drawable};
#[cfg(feature = "schema")]
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

/// Read once, as a journey begins and its floors are filled. The chests and all they hold are
/// state from then on, so a save neither names this file nor changes when it is tuned.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Chests {
    #[serde(rename = "$schema")]
    pub schema: Link,
    pub version: Version<1>,
    /// How many a dungeon has, one of these drawn for each entrance.
    pub per_dungeon: Vec<Number>,
    /// What each chest holds, wherever it stands.
    pub contents: Contents,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum Link {
    #[serde(rename = "../schemas/chests.schema.json")]
    Chests,
}

/// Weights only compare within the list. A chest stands only in a corner out of everybody's way,
/// one to a room, so a dungeon with too few of those has fewer than were drawn.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Number {
    pub chests: Bounded<0, 8>,
    pub weight: Positive,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Contents {
    pub gear: Gear,
    pub supplies: Supplies,
}

/// Weapons and armor, none of them labelled.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Gear {
    pub count: Bounded<0, 4>,
    pub scarce: Scarce,
    pub kinds: Vec<GearKind>,
}

/// Materials of `from_tier` and above are kept this often and drawn again otherwise, on top of
/// what the draw of loot gives them. The others keep their odds to each other.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Scarce {
    pub from_tier: Tier,
    pub kept_permille: Chance,
}

/// Weights only compare within a list.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct GearKind {
    pub item: Key,
    /// What the draw of loot starts from, and may replace. Never a scarce one.
    pub material: Key,
    pub weight: Positive,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Supplies {
    /// How many times a kind is drawn. The same one may come again.
    pub count: Bounded<0, 4>,
    pub kinds: Vec<SupplyKind>,
}

/// The pieces of one draw are from `at_least` to `at_most`, each number as likely, and never
/// more than a stack holds.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct SupplyKind {
    pub item: Key,
    pub weight: Positive,
    pub at_least: Count,
    pub at_most: Count,
}

impl Definition for Chests {
    fn check(&self) -> Result<(), Fault> {
        let numbers: Vec<_> = self.per_dungeon.iter().map(|own| own.chests).collect();
        drawable("per_dungeon", "chests", 1, &numbers)?;
        let Contents { gear, supplies } = &self.contents;
        let kinds: Vec<_> = gear.kinds.iter().map(|kind| &kind.item).collect();
        drawable("contents.gear.kinds", "item", gear.count.get(), &kinds)?;
        let kinds: Vec<_> = supplies.kinds.iter().map(|kind| &kind.item).collect();
        drawable(
            "contents.supplies.kinds",
            "item",
            supplies.count.get(),
            &kinds,
        )?;
        for (i, kind) in supplies.kinds.iter().enumerate() {
            in_order(
                &format!("contents.supplies.kinds[{i}]"),
                kind.at_least.get(),
                kind.at_most.get(),
            )?;
        }
        Ok(())
    }
}

fn in_order(at: &str, least: u32, most: u32) -> Result<(), Fault> {
    if least > most {
        let reason = format!("{most} is less than at_least, {least}");
        return Err(Fault::new(format!("{at}.at_most"), reason));
    }
    Ok(())
}
