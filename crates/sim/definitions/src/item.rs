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
    pub version: Version<5>,
    pub bag_cell: BagCell,
    pub records: Vec<Item>,
}

/// The bag is this many cells wide and high.
pub const BAG_CELLS: (u8, u8) = (8, 4);

/// What one cell of a bag takes. The cells of every piece and how many share a stack follow from
/// this and from the piece's own size and weight.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct BagCell {
    /// Of a cube.
    pub side_units: Units,
    /// How far a piece may stick out of its cells, both ends together.
    pub overhang_units: Bounded<0, 65_535>,
    /// At most what a stack weighs in it. One piece may weigh more.
    pub most_grams: Grams,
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
    pub size: Size,
    pub kind: Kind,
}

/// The box a piece fills as it lies in the bag, beside a person of the world. The picture of a
/// small thing may be drawn larger.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Size {
    pub width_units: Units,
    pub height_units: Units,
    /// Up from the bottom of the bag.
    pub thickness_units: Units,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(rename_all = "snake_case")]
pub enum Kind {
    Weapon(Weapon),
    Armor(Armor),
    Supply(Supply),
    Resource(Resource),
    Find(Find),
}

/// About a millimetre of what strikes.
pub type Millimetres = Bounded<1, 1000>;

/// The part of a weapon, a body or a fist that touches in a blow. A thin one cuts, a thick one
/// breaks, and a small one carries little.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Form {
    /// Of an edge, how much of it lands at once.
    pub width_mm: Millimetres,
    /// At the very edge, tip or head, and not of the blade behind it.
    pub thickness_mm: Millimetres,
}

/// Held in the hand and made of a material, which changes its weight, times and force and says how
/// hard and how brittle it is.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Weapon {
    /// What is left of it once it is broken.
    pub broken_size: Size,
    /// How much it loses by a blow comes from its material and what it strikes, and is counted in
    /// hundredths of these.
    pub durability_points: Points,
    pub form: Form,
    /// What of `base_weight_grams` is behind the blow. Every 150 g of it add a point to the arm's
    /// 18, times the material's `multipliers_permille.attack`.
    pub striking_grams: Grams,
    /// From the middle of one body to the middle of the other, struck as 328 wide to each side; a
    /// wider or narrower one by the difference farther or nearer. 1024 to a metre.
    pub reach_units: Units,
    /// 64 to a second, at `base_weight_grams`. A lighter one of the same form takes less.
    pub windup_ticks: Ticks,
    pub recovery_ticks: Ticks,
}

/// Worn and made of a material, which changes its weight and says how hard and how brittle it is.
/// How thick it is follows from `base_weight_grams` and `size`.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Armor {
    pub slot: Slot,
    /// What is left of it once it is broken.
    pub broken_size: Size,
    /// How much it loses by a blow, whether or not that hurts, comes from its material and what
    /// strikes it, and is counted in hundredths of these.
    pub durability_points: Points,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(rename_all = "snake_case")]
pub enum Slot {
    Body,
    Head,
}

/// Used up, and stacked in the bag.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Supply {
    pub effect: Effect,
}

/// What other things are made of. Stacked like a supply, but it does nothing by itself.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Resource {}

/// Worth something to a shop and of no use so far. Stacked like a supply.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Find {}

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

impl Size {
    fn sides(&self) -> [u32; 3] {
        [self.width_units, self.height_units, self.thickness_units].map(|side| side.get())
    }

    pub fn longest(&self) -> u32 {
        self.sides().into_iter().max().expect("three sides")
    }
}

impl BagCell {
    /// The cells of the bag a piece of this size lies on before it is turned: width, then height.
    pub fn cells(&self, size: &Size) -> (u32, u32) {
        let [width, height, _] = size.sides().map(|side| {
            let inside = side.saturating_sub(self.overhang_units.get());
            inside.div_ceil(self.side_units.get()).max(1)
        });
        (width, height)
    }

    /// How many alike share the cells of one: as many as their boxes have room for and as the
    /// cells carry, and always one.
    pub fn stack(&self, item: &Item) -> u32 {
        let (width, height) = self.cells(&item.size);
        let cells = u64::from(width * height);
        let room = cells * u64::from(self.side_units.get()).pow(3);
        let each: u64 = item.size.sides().map(u64::from).iter().product();
        let carried = cells * u64::from(self.most_grams.get());
        let limit = (room / each).min(carried / u64::from(item.base_weight_grams.get()));
        limit.clamp(1, u32::MAX.into()) as u32
    }

    /// Whether a piece of this size goes into an empty bag, one way round or the other.
    fn holds(&self, size: &Size) -> bool {
        let (width, height) = self.cells(size);
        let (columns, rows) = (u32::from(BAG_CELLS.0), u32::from(BAG_CELLS.1));
        width.max(height) <= columns.max(rows) && width.min(height) <= columns.min(rows)
    }
}

impl Definition for Items {
    fn check(&self) -> Result<(), Fault> {
        unique(&self.records)?;
        for (i, item) in self.records.iter().enumerate() {
            if !self.bag_cell.holds(&item.size) {
                let (width, height) = self.bag_cell.cells(&item.size);
                let reason = format!("{width} by {height} cells go into no bag");
                return Err(Fault::new(format!("records[{i}].size"), reason));
            }
            let (kind, broken) = match item.kind {
                Kind::Weapon(weapon) => {
                    let (part, whole) = (weapon.striking_grams, item.base_weight_grams);
                    if part > whole {
                        let at = format!("records[{i}].kind.weapon.striking_grams");
                        let reason = format!("{} of {}", part.get(), whole.get());
                        return Err(Fault::new(at, reason));
                    }
                    ("weapon", weapon.broken_size)
                }
                Kind::Armor(armor) => ("armor", armor.broken_size),
                Kind::Supply(_) | Kind::Resource(_) | Kind::Find(_) => continue,
            };
            let mut sides = broken.sides().into_iter().zip(item.size.sides());
            if sides.any(|(broken, whole)| broken > whole) {
                let at = format!("records[{i}].kind.{kind}.broken_size");
                return Err(Fault::new(at, "larger than the whole piece"));
            }
        }
        Ok(())
    }
}
