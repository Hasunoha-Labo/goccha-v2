//! Every piece and material there is, and new pieces made of them. The caller reads and checks
//! the definitions; nothing here depends on how they are written.
use super::harm::{force, swung};
use super::loot::{Dice, Grading, Loot, Origin};
use super::{Form, Gear, GearKey, Item, Material, Slot, Strike, Swing, Wear};
use std::collections::BTreeMap;
use std::num::{NonZeroU16, NonZeroU32};

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum CatalogError {
    WeightOverflow,
    RevisionMismatch,
    UnknownEquipment,
    UnknownMaterial,
}

/// How a weapon strikes before it is made of anything. Times are in ticks, for the plain weight.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Weapon {
    pub form: Form,
    /// What of it is behind the blow.
    pub grams: u32,
    pub reach: i32,
    pub windup: u32,
    pub recovery: u32,
}

impl Weapon {
    /// One that strikes with this form at this reach and is swung like that.
    pub fn new(form: Form, reach: i32, swing: Swing) -> Self {
        Self {
            form,
            grams: swing.behind(),
            reach,
            windup: swing.windup(),
            recovery: swing.recovery(),
        }
    }
}

/// A weapon or an armor before it is made of anything.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Equipment {
    pub name: String,
    pub slot: Slot,
    pub grams: NonZeroU32,
    /// How thick an armor is, in hundredths of a millimetre.
    pub depth: u32,
    /// In hundredths of a point.
    pub durability: NonZeroU32,
    /// Cells of the bag it lies on: width, then height.
    pub cells: (u8, u8),
    /// The same once it is broken. No wider and no higher.
    pub broken_cells: (u8, u8),
    /// The longest side of the whole piece, as a position length.
    pub longest: i32,
    /// None for an armor.
    pub weapon: Option<Weapon>,
}

#[derive(Debug)]
pub struct Catalog {
    revision: NonZeroU32,
    circulation: u8,
    grading: Grading,
    materials: BTreeMap<String, Material>,
    equipment: BTreeMap<String, Equipment>,
    supplies: BTreeMap<String, Item>,
}

// Use integer thousandths, rounding down once. A positive mass below one
// gram is represented by one gram. Legacy plain weights may still be zero.
fn grams(base: NonZeroU32, ratio: NonZeroU16) -> Result<u32, CatalogError> {
    let scaled = u64::from(base.get()) * u64::from(ratio.get()) / 1000;
    u32::try_from(scaled.max(1)).map_err(|_| CatalogError::WeightOverflow)
}

impl Catalog {
    /// `revision` tells the pieces of these definitions from those of others, and `circulation`
    /// is the highest tier the world hands out.
    pub fn new(
        revision: NonZeroU32,
        circulation: u8,
        materials: BTreeMap<String, Material>,
        equipment: BTreeMap<String, Equipment>,
        supplies: impl IntoIterator<Item = Item>,
        loot: Loot,
    ) -> Self {
        let handed_out = |id: &str| materials.get(id).is_some_and(|m| m.tier <= circulation);
        Self {
            grading: Grading::new(loot, handed_out),
            revision,
            circulation,
            materials,
            equipment,
            supplies: supplies
                .into_iter()
                .filter_map(|item| Some((item.supply_id()?.to_owned(), item)))
                .collect(),
        }
    }

    /// A fresh, unlabelled supply or resource of this definition.
    pub fn supply(&self, id: &str) -> Option<Item> {
        self.supplies.get(id).cloned()
    }

    /// The same as whoever finds it lying about sees at once what it is.
    pub fn find(&self, id: &str) -> Option<Item> {
        Some(self.supply(id)?.with_label(true))
    }

    pub fn material(&self, id: &str) -> Option<&Material> {
        self.materials.get(id)
    }

    /// Every defined material by id, whether or not the world hands it out.
    pub fn materials(&self) -> impl Iterator<Item = (&str, &Material)> {
        self.materials.iter().map(|(id, m)| (id.as_str(), m))
    }

    /// Whether the world hands out pieces of this material now.
    pub fn circulates(&self, material: &str) -> bool {
        self.material(material)
            .is_some_and(|m| m.tier <= self.circulation)
    }

    /// How dangerous a place this many metres from the start is.
    pub fn danger(&self, metres: u32) -> u32 {
        self.grading.danger(metres)
    }

    /// `gear` made of what this place gives, which may be what it is defined
    /// with. Never of a material above the circulating tier.
    pub fn graded(&self, gear: &GearKey, origin: Origin, dice: &mut impl Dice) -> GearKey {
        let material = self
            .grading
            .draw(&self.materials, &gear.material, origin, dice);
        GearKey {
            material: material.into(),
            ..gear.clone()
        }
    }

    /// What this catalog knows a piece by.
    pub fn key(&self, equipment: &str, material: &str) -> GearKey {
        GearKey {
            revision: self.revision,
            equipment: equipment.into(),
            material: material.into(),
        }
    }

    pub fn equipment(&self, equipment: &str, material: &str) -> Result<Item, CatalogError> {
        self.resolve(&self.key(equipment, material))
    }

    /// Build a new piece at its initial durability. Never silently upgrade an old reference.
    pub fn resolve(&self, key: &GearKey) -> Result<Item, CatalogError> {
        if self.revision != key.revision {
            return Err(CatalogError::RevisionMismatch);
        }
        let base = self
            .equipment
            .get(&key.equipment)
            .ok_or(CatalogError::UnknownEquipment)?;
        let material = self
            .materials
            .get(&key.material)
            .ok_or(CatalogError::UnknownMaterial)?;
        Ok(Item {
            name: base.name.clone(),
            weight_g: grams(base.grams, material.weight)?,
            supply: None,
            labelled: false,
            gear: Some(Gear {
                material_name: material.name.clone(),
                cells: base.cells,
                broken_cells: base.broken_cells,
                longest: base.longest,
                strike: base.weapon.map(|w| {
                    let swung = |ticks| swung(ticks, w.grams, material.weight.get());
                    Strike {
                        form: w.form,
                        stuff: material.stuff,
                        force: force(w.grams, material.attack.get()),
                        reach: w.reach,
                        windup: swung(w.windup),
                        recovery: swung(w.recovery),
                    }
                }),
                stuff: material.stuff,
                depth: base.depth,
                source: key.clone(),
                slot: base.slot,
                durability: base.durability.get(),
                wear: Wear::default(),
            }),
        })
    }
}
