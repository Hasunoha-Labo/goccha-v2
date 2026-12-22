//! Which materials the world hands out, and how one is drawn for a piece a creature wears.
use crate::material::Tier;
use crate::{Bounded, Definition, Fault, Key, Version};
#[cfg(feature = "schema")]
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

/// A small whole number: no sum of a few can overflow.
pub type Small = Bounded<0, 65_535>;
/// The same, and at least one.
pub type Positive = Bounded<1, 65_535>;
pub type Chance = Bounded<0, 1000>;

/// A roll plus the danger of the place and its depth is a quality. The quality gives a rank, and
/// the rank decides how likely the piece leaves the material its own record names and which rungs
/// of the ladder it is then drawn from. With both rank chances at 0 nothing is drawn.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Loot {
    #[serde(rename = "$schema")]
    pub schema: Link,
    pub version: Version<1>,
    /// The highest tier handed out. Higher materials are defined and skipped everywhere below.
    pub circulating_tier: Tier,
    /// Materials from the lowest rung up.
    pub ladder: Vec<Key>,
    pub quality: Quality,
    /// The least quality of each rank above 0, rising. At least one.
    pub rank_cutoffs: Vec<Small>,
    /// The first rank that takes `chances_permille.high_rank`.
    pub first_high_rank: Small,
    /// How many rungs below its own a rank may still reach.
    pub rungs_below_rank: Small,
    pub chances_permille: Chances,
    /// How many tiers a material of the place may lie from the one it replaces.
    pub local_tier_distance: Tier,
    pub danger: Danger,
    /// The materials of each kind of place.
    pub places: Places,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum Link {
    #[serde(rename = "../schemas/loot.schema.json")]
    Loot,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Quality {
    /// The roll is from 0 to one less than this.
    pub roll_sides: Positive,
    pub points_per_danger: Small,
    pub points_per_floor: Small,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Chances {
    /// Of leaving the defined material in a low rank, and in a high one.
    pub low_rank: Chance,
    pub high_rank: Chance,
    /// Of another material of the same tier.
    pub same_tier: Chance,
    /// Of a material of the place.
    pub local: Chance,
}

/// 1 at the start of the journey and one more for each step away from it.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Danger {
    pub metres_per_step: Positive,
    pub highest: Positive,
}

/// None for a kind with none of its own. Weights only compare within a list.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Places {
    pub abandoned_mine: Vec<Weighted>,
    pub crypt: Vec<Weighted>,
    pub ruins: Vec<Weighted>,
    pub watchtower: Vec<Weighted>,
}

impl Places {
    /// Each by the name the file gives it.
    pub fn by_name(&self) -> [(&'static str, &[Weighted]); 4] {
        [
            ("abandoned_mine", &self.abandoned_mine),
            ("crypt", &self.crypt),
            ("ruins", &self.ruins),
            ("watchtower", &self.watchtower),
        ]
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Weighted {
    pub material: Key,
    pub weight: Positive,
}

impl Definition for Loot {
    fn check(&self) -> Result<(), Fault> {
        if self.rank_cutoffs.is_empty() {
            return Err(Fault::new("rank_cutoffs", "no rank but 0 is left"));
        }
        let mut cutoffs = self.rank_cutoffs.windows(2);
        if let Some(i) = cutoffs.position(|pair| pair[0] >= pair[1]) {
            let (low, high) = (self.rank_cutoffs[i], self.rank_cutoffs[i + 1]);
            return Err(Fault::new(
                format!("rank_cutoffs[{}]", i + 1),
                format!(
                    "{} is not more than the one before, {}",
                    high.get(),
                    low.get()
                ),
            ));
        }
        for (place, materials) in self.places.by_name() {
            for (i, own) in materials.iter().enumerate() {
                let mut before = materials[..i].iter();
                if before.any(|m| m.material == own.material) {
                    let at = format!("places.{place}[{i}].material");
                    return Err(Fault::new(at, "given twice"));
                }
            }
        }
        Ok(())
    }
}
