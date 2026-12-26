#![forbid(unsafe_code)]

mod catalog;
mod equipment;
mod harm;
mod loot;
mod material;
mod swing;
mod wear;
pub use catalog::{Catalog, CatalogError, Equipment, Weapon};
use equipment::Supply;
pub use equipment::{Effect, EquipmentProfile, GearStats, Stacked, Strike, Units};
pub use harm::{ARM, Form, Harm, Layer, Mark, POINT, Scar, Striker, Stuff, plate, points};
pub use loot::{Chances, Dice, Loot, Origin};
pub use material::{Material, Properties};
pub use swing::Swing;
pub use wear::{Condition, Durability, Wear};

use std::num::NonZeroU32;

/// The world and its models stand at half life size: twice a model length is the real thing.
pub const REAL_SCALE: u32 = 2;

/// The cells of a bag.
pub const COLUMNS: u8 = 8;
pub const ROWS: u8 = 4;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Slot {
    Body,
    Head,
    Hand,
}

impl Slot {
    /// Where a person can wear something, in the order a player is shown them.
    pub const WORN: [Self; 2] = [Self::Hand, Self::Body];

    pub fn code(self) -> &'static str {
        match self {
            Self::Body => "body",
            Self::Head => "head",
            Self::Hand => "hand",
        }
    }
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
    stuff: Stuff,
    /// How thick an armor is, in hundredths of a millimetre. None for a weapon.
    depth: u32,
    /// What a whole one can lose before it is broken, in hundredths of a point.
    durability: u32,
    /// What this one has lost of that. Never more.
    wear: Wear,
    cells: (u8, u8),
    broken_cells: (u8, u8),
    longest: i32,
    material_name: String,
    /// None for an armor.
    strike: Option<Strike>,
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
}

impl Item {
    pub fn plain(name: String, weight_g: u32) -> Self {
        Self {
            name,
            weight_g,
            gear: None,
            supply: None,
            labelled: false,
        }
    }

    /// One unlabelled piece of a supply.
    pub fn supply(
        id: String,
        name: String,
        weight_g: u32,
        effect: Effect,
        stacked: Stacked,
    ) -> Self {
        Self::stacked(id, name, weight_g, Some(effect), false, stacked)
    }

    /// The same of a resource, which does nothing by itself.
    pub fn resource(id: String, name: String, weight_g: u32, stacked: Stacked) -> Self {
        Self::stacked(id, name, weight_g, None, true, stacked)
    }

    /// The same of what is only worth something.
    pub fn find(id: String, name: String, weight_g: u32, stacked: Stacked) -> Self {
        Self::stacked(id, name, weight_g, None, false, stacked)
    }

    fn stacked(
        id: String,
        name: String,
        weight_g: u32,
        effect: Option<Effect>,
        material: bool,
        stacked: Stacked,
    ) -> Self {
        let supply = Supply {
            effect,
            material,
            stacked,
            key: id,
        };
        Self {
            supply: Some(supply),
            ..Self::plain(name, weight_g)
        }
    }

    pub fn labelled(&self) -> bool {
        self.labelled
    }

    /// Restores a label the piece already carried, for example from a save.
    pub fn with_label(mut self, labelled: bool) -> Self {
        self.labelled = labelled;
        self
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

    /// What is left of a whole piece's durability. This is the actual piece; the caller must not
    /// show it to an observer who has not identified it.
    pub fn gauge(&self) -> Option<Durability> {
        self.gear.as_ref().map(Gear::gauge)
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
        const SLOTS: u32 = COLUMNS as u32 * ROWS as u32;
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
