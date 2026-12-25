//! How many chests a dungeon has, how many of its shelves can be opened, and what lies in both.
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
    pub shelves: Shelves,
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

/// Places in a wall whose lid came loose, among the things that open. That one can be opened does
/// not tell whether anything is in it.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Shelves {
    /// How many a dungeon has, one of these drawn for each entrance.
    pub per_dungeon: Vec<Loose>,
    /// One of these drawn for each.
    pub holds: Vec<Held>,
}

/// Weights only compare within the list. No two are close together, so a dungeon without enough
/// things that open has fewer than were drawn.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Loose {
    pub shelves: Bounded<0, 8>,
    pub weight: Positive,
}

/// Weights only compare within the list.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Held {
    pub weight: Positive,
    /// `null` for nothing anybody would take.
    pub contents: Option<Contents>,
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
        let own = &self.shelves;
        let numbers: Vec<_> = own.per_dungeon.iter().map(|own| own.shelves).collect();
        drawable("shelves.per_dungeon", "shelves", 1, &numbers)?;
        let holds: Vec<_> = own.holds.iter().map(|held| &held.contents).collect();
        drawable("shelves.holds", "contents", 1, &holds)?;
        for (at, contents) in self.stocks() {
            contents.check(&at)?;
        }
        Ok(())
    }
}

impl Chests {
    /// Everything there is to draw goods from, each with where it is written.
    pub(crate) fn stocks(&self) -> impl Iterator<Item = (String, &Contents)> {
        let holds = self.shelves.holds.iter().enumerate();
        let holds = holds.filter_map(|(i, held)| {
            Some((
                format!("shelves.holds[{i}].contents"),
                held.contents.as_ref()?,
            ))
        });
        std::iter::once(("contents".into(), &self.contents)).chain(holds)
    }
}

impl Contents {
    fn check(&self, at: &str) -> Result<(), Fault> {
        let Self { gear, supplies } = self;
        let kinds: Vec<_> = gear.kinds.iter().map(|kind| &kind.item).collect();
        let times = gear.count.get();
        drawable(&format!("{at}.gear.kinds"), "item", times, &kinds)?;
        let kinds: Vec<_> = supplies.kinds.iter().map(|kind| &kind.item).collect();
        let times = supplies.count.get();
        drawable(&format!("{at}.supplies.kinds"), "item", times, &kinds)?;
        for (i, kind) in supplies.kinds.iter().enumerate() {
            in_order(
                &format!("{at}.supplies.kinds[{i}]"),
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
