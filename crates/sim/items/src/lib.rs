#![forbid(unsafe_code)]

mod catalog;
mod equipment;
mod loot;
mod material;
pub use catalog::{Catalog, CatalogError, Equipment};
use equipment::Supply;
pub use equipment::{Condition, Durability, Effect, EquipmentProfile, GearStats, Strike, Units};
pub use loot::{Chances, Dice, Loot, Origin};
pub use material::{Material, Properties};

use std::num::NonZeroU32;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Slot {
    Body,
    Head,
    Hand,
}

/// Stable definition references, independent of ECS identity and wearer.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct GearKey {
    pub revision: NonZeroU32,
    pub equipment: String,
    pub material: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
struct Gear {
    source: GearKey,
    slot: Slot,
    protection: u32,
    durability: u16,
    max_durability: u16,
    /// Durability lost to each blow it takes part in.
    wear: u16,
    shape: (u8, u8),
    material_name: String,
    strike: Strike,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Item {
    pub name: String,
    // Both plain and material-adjusted items store final grams. Moving or
    // displaying an individual never needs to consult the current catalog.
    weight_g: u32,
    gear: Option<Gear>,
    supply: Option<Supply>,
    labelled: bool,
    // Visual key of a plain item, the v1 data file id. Gear and supplies use
    // their definition id instead.
    key: String,
}

impl Item {
    pub fn plain(name: String, weight_g: u32) -> Self {
        Self {
            name,
            weight_g,
            gear: None,
            supply: None,
            labelled: false,
            key: String::new(),
        }
    }

    /// One unlabelled piece of a supply. `limit` of them share a stack.
    pub fn supply(id: String, name: String, weight_g: u32, effect: Effect, limit: u8) -> Self {
        Self::stacked(id, name, weight_g, Some(effect), limit)
    }

    /// The same of a resource, which does nothing by itself.
    pub fn resource(id: String, name: String, weight_g: u32, limit: u8) -> Self {
        Self::stacked(id, name, weight_g, None, limit)
    }

    fn stacked(id: String, name: String, weight_g: u32, effect: Option<Effect>, limit: u8) -> Self {
        let supply = Supply {
            effect,
            limit,
            key: id,
        };
        Self {
            supply: Some(supply),
            ..Self::plain(name, weight_g)
        }
    }

    pub fn keyed(mut self, key: &str) -> Self {
        key.clone_into(&mut self.key);
        self
    }

    pub fn labelled(&self) -> bool {
        self.labelled
    }

    /// Restores a label the piece already carried, for example from a save.
    pub fn with_label(mut self, labelled: bool) -> Self {
        self.labelled = labelled;
        self
    }

    /// The visual key of a plain piece. Gear and supplies use their definition id.
    pub fn plain_key(&self) -> Option<&str> {
        (self.gear.is_none() && self.supply.is_none()).then_some(self.key.as_str())
    }

    /// The supply or resource definition this piece was issued from.
    pub fn supply_id(&self) -> Option<&str> {
        self.supply.as_ref().map(|s| s.key.as_str())
    }

    /// Felt by whoever handles the piece, identified or not: the one weight
    /// that is both shown and counted.
    pub fn weight_g(&self) -> u32 {
        self.weight_g
    }

    pub fn source(&self) -> Option<&GearKey> {
        self.gear.as_ref().map(|g| &g.source)
    }

    pub fn durability(&self) -> Option<u16> {
        self.gear.as_ref().map(|g| g.durability)
    }

    /// What is left of a whole piece's durability. This is the actual piece; the caller must not
    /// show it to an observer who has not identified it.
    pub fn gauge(&self) -> Option<Durability> {
        self.gear.as_ref().map(|g| Durability {
            points: g.durability,
            max: g.max_durability,
        })
    }

    pub fn damage(&mut self, amount: u16) {
        if let Some(gear) = &mut self.gear {
            gear.durability = gear.durability.saturating_sub(amount);
        }
    }
}

/// Body contribution and one compatible slot for the first armor example.
/// The caller resolves the equipped individual, never all carried items.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Body {
    slot: Slot,
    innate: u16,
}

impl Body {
    pub fn new(slot: Slot, innate: u16) -> Self {
        Self { slot, innate }
    }

    pub fn slot(self) -> Slot {
        self.slot
    }

    pub fn innate(self) -> u16 {
        self.innate
    }

    pub fn protection(self, equipped: Option<&Item>) -> u32 {
        let armor = equipped
            .and_then(|item| item.gear.as_ref())
            .filter(|gear| gear.slot == self.slot && gear.durability > 0)
            .map_or(0, |gear| gear.protection);
        u32::from(self.innate) + armor
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Bag {
    pub used_slots: u32,
    pub weight_g: u32,
    pub max_slots: u32,
    pub max_weight_g: u32,
}

impl Default for Bag {
    fn default() -> Self {
        // F1: one individual per cell of v1 bag_grid.gd's tier-0 bag.
        const SLOTS: u32 = 8 * 4;
        // Provisional hard cap from v1 actor_rules.gd BASE_CARRY_S10,
        // before strength or equipment. Same 100 g per s10 as #76.
        const WEIGHT_G: u32 = 290 * 100;
        Self {
            used_slots: 0,
            weight_g: 0,
            max_slots: SLOTS,
            max_weight_g: WEIGHT_G,
        }
    }
}

pub struct Pickup<'a> {
    pub item: &'a Item,
    pub bag: &'a Bag,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    Unavailable,
    OutOfReach,
    TooHeavy,
    NoSpace,
}

/// The ECS commit moves the original individual into custody. A pickup
/// updates the carrier's load without assigning or changing ownership.
pub struct Transfer {
    pub bag: Bag,
}

pub fn plan(Pickup { bag, item }: Pickup<'_>) -> Result<Transfer, Refusal> {
    if bag.used_slots >= bag.max_slots {
        return Err(Refusal::NoSpace);
    }
    let weight_g = bag
        .weight_g
        .checked_add(item.weight_g())
        .filter(|&total| total <= bag.max_weight_g)
        .ok_or(Refusal::TooHeavy)?;
    Ok(Transfer {
        bag: Bag {
            used_slots: bag.used_slots + 1,
            weight_g,
            ..*bag
        },
    })
}
