//! What a traveller whose strength ran out loses, and how it wakes.
//!
//! The owner decided that it wakes in the town and leaves some of what it carried where it fell
//! (#14, decision 16), and later that this is all of its bag (#120). v1 is 97d5acbc.
//!
//! | value | from |
//! | --- | --- |
//! | `left_permille` 1000 | The owner, 2026-12-22 (#120): 「鞄の品を全部残す」. v1 left half (`death_loot_drop_pct` 50), in dungeons alone, and never its two ways home. Here a fall on the surface leaves things as well and no item is spared. |
//! | `paid_permille` 50 | The owner, 2026-12-22 (#120): 「5%払うとかってどう？あとから変えられることは前提にね」. v1 took half (`death_gold_loss_pct` 50) and it was gone. |
//! | `waking.hp_permille` 500, `waking.sp_permille` 1000 | `travel_rules.gd` `wake_at_camp` |
//! | `waking.least_satiety_points` 350 | `playable_species.gd` `FED_MIN` |
//! | `asleep_minutes` 120 | The owner, 2026-12-22 (#120): 「2 時間（いまの仮の値）」, chosen over half a day and until the next morning. v1 took no time. |
use crate::{Bounded, Definition, Version};
#[cfg(feature = "schema")]
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

/// What being carried back to the town costs a traveller who has fallen.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Rescue {
    #[serde(rename = "$schema")]
    pub schema: Link,
    pub version: Version<2>,
    /// Game minutes from the fall to the waking.
    pub asleep_minutes: Bounded<1, 1440>,
    /// How much of the bag stays where the traveller fell, in thousandths of its entries and
    /// rounded down. A pile of one thing is one entry. What is worn is not in the bag.
    pub left_permille: Bounded<0, 1000>,
    /// How much of the traveller's money goes to whoever carried it to the town, in thousandths
    /// and rounded down.
    pub paid_permille: Bounded<0, 1000>,
    pub waking: Waking,
}

/// The body that wakes.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Waking {
    /// Of the most it can have, never less than one point.
    pub hp_permille: Bounded<1, 1000>,
    pub sp_permille: Bounded<0, 1000>,
    /// A hungrier body is fed up to this, so that hunger does not fell it again at once.
    pub least_satiety_points: Bounded<1, 65_535>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum Link {
    #[serde(rename = "../schemas/rescue.schema.json")]
    Rescue,
}

impl Definition for Rescue {}
