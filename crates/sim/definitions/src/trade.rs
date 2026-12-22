//! What a shop asks and pays, and what one begins with.
use crate::departure::Good;
use crate::{Bounded, Definition, Fault, Key, Permille, Version};
#[cfg(feature = "schema")]
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;

/// Money, counted in the smallest unit there is. One piece's worth.
pub type Money = Bounded<1, 1_000_000>;
/// Money that may be none at all.
pub type Funds = Bounded<0, 1_000_000_000>;

/// The one place that says what a thing is worth. Prices hold for a whole journey, so a save
/// names all of this.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Prices {
    #[serde(rename = "$schema")]
    pub schema: PricesLink,
    pub version: Version<3>,
    /// Of a piece's worth, what the shop asks for it. No less than it pays, or buying and
    /// selling back would earn money.
    pub shop_asks_permille: Permille,
    /// Of a piece's worth, what the shop pays for it.
    pub shop_pays_permille: Permille,
    /// Of its worth when whole, what identified gear is still worth at no durability. In between
    /// it is worth more in proportion to the durability left. No less than the shop pays of what
    /// it asks, or buying a worn piece, mending it and selling it back would earn money.
    pub worn_out_permille: Bounded<1, 1000>,
    /// Of the worth of its type, what gear counts for while its buyer or seller has not
    /// identified it. Its material then has no part in the price.
    pub unidentified_permille: Permille,
    /// Every item of `items.json`, once.
    pub items: Vec<ItemWorth>,
    /// Every material in circulation, once. A tier for which the pricing rule of #124 has no
    /// number, 4 and 5 so far, is left out on purpose: no shop deals in an identified piece of
    /// it, and a trade of one is refused as `not_traded`.
    pub materials: Vec<MaterialWorth>,
    /// Every loose find the world makes without a record in `items.json`, once.
    pub finds: Vec<FindWorth>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum PricesLink {
    #[serde(rename = "../schemas/prices.schema.json")]
    Prices,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct ItemWorth {
    pub item: Key,
    /// Of one piece, and of iron if it is a weapon or armor: what an identified one is worth then
    /// follows from `materials`. `null` for what no shop deals in.
    pub worth_money: Option<Money>,
}

/// What a weapon and an armor are worth for their material, in thousandths of the same piece of
/// iron. Two numbers, as a material can be good for the one and poor for the other.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct MaterialWorth {
    pub material: Key,
    pub weapon_permille: Permille,
    pub armor_permille: Permille,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct FindWorth {
    /// The key of its picture.
    pub find: Key,
    /// Of one piece, whatever it is made of. `null` for what no shop deals in.
    pub worth_money: Option<Money>,
}

/// The shop as a journey begins. The journey then carries what became of it.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Shop {
    #[serde(rename = "$schema")]
    pub schema: ShopLink,
    pub version: Version<1>,
    /// All the shop can pay with, until someone buys.
    pub money: Funds,
    /// In the order that numbers the pieces. Everything here is labelled: a piece nobody has
    /// identified would be a gamble at a fixed price.
    pub stock: Vec<Good>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum ShopLink {
    #[serde(rename = "../schemas/shop.schema.json")]
    Shop,
}

impl Definition for Prices {
    fn check(&self) -> Result<(), Fault> {
        let (asks, pays) = (self.shop_asks_permille, self.shop_pays_permille);
        if pays > asks {
            let reason = format!(
                "{} is more than shop_asks_permille, {}",
                pays.get(),
                asks.get()
            );
            return Err(Fault::new("shop_pays_permille", reason));
        }
        let worn_out = self.worn_out_permille;
        if u64::from(worn_out.get()) * u64::from(asks.get()) < u64::from(pays.get()) * 1000 {
            let reason = format!(
                "at {} permille of its worth a worn piece costs less than the shop pays for it once mended",
                worn_out.get()
            );
            return Err(Fault::new("worn_out_permille", reason));
        }
        once("items", "item", self.items.iter().map(|w| &w.item))?;
        let materials = self.materials.iter().map(|w| &w.material);
        once("materials", "material", materials)?;
        once("finds", "find", self.finds.iter().map(|w| &w.find))
    }
}

fn once<'a>(list: &str, field: &str, mut keys: impl Iterator<Item = &'a Key>) -> Result<(), Fault> {
    let mut known = BTreeSet::new();
    match keys.position(|key| !known.insert(key)) {
        Some(i) => Err(Fault::new(format!("{list}[{i}].{field}"), "given twice")),
        None => Ok(()),
    }
}

impl Prices {
    /// The values alone, in an order that does not depend on the file's.
    pub(crate) fn named(&self) -> impl Serialize + '_ {
        let mut items: Vec<_> = self.items.iter().collect();
        let mut materials: Vec<_> = self.materials.iter().collect();
        let mut finds: Vec<_> = self.finds.iter().collect();
        items.sort_by_key(|w| &w.item);
        materials.sort_by_key(|w| &w.material);
        finds.sort_by_key(|w| &w.find);
        let ratios = (
            self.shop_asks_permille,
            self.shop_pays_permille,
            self.worn_out_permille,
            self.unidentified_permille,
        );
        (ratios, items, materials, finds)
    }
}

impl Definition for Shop {
    fn check(&self) -> Result<(), Fault> {
        let unread = |good: &Good| matches!(good, Good::Gear(gear) if !gear.labelled);
        match self.stock.iter().position(unread) {
            Some(i) => Err(Fault::new(
                format!("stock[{i}].gear.labelled"),
                "a shop begins with labelled pieces alone",
            )),
            None => Ok(()),
        }
    }
}
