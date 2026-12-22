//! How a caravan from another town keeps a shop able to buy: what it takes away and leaves
//! there, and the trading house it brings money and goods from.
//!
//! The owner chose a caravan twice a day that takes the spoils a shop has bought and leaves
//! money and supplies for them (#124: 「隊商が来る」). Nothing is made while a journey runs: all of
//! it comes from the house, which has so much and no more.
//!
//! | value | from |
//! | --- | --- |
//! | `visit_hours` 6, 18 | 「半日ごと（遊ぶ時間で約 72 分）」 in what the owner chose (#124); which hours is the supervisor's. |
//! | `least_stay_minutes` 180 | The owner (#124): 「18 分（遺跡 1 回ぶん）」 of play. |
//! | `visit_money` 5000 | The supervisor (#124): 3,000 left four kinds of gear on the shelf for good. |
//! | `pays_permille` 600, `asks_permille` 500 | The approved shape (#124). |
//! | the house's `money` 100000 and 120 supplies | The supervisor (#124). They are never made up for, so a very long journey uses them up. |
//! | how the 120 are divided | Provisional: twelve times the supplies a shop opens with. |
use crate::trade::{Funds, Money};
use crate::{Bounded, Definition, Fault, Key, Version};
#[cfg(feature = "schema")]
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

/// The rules every visit follows. They hold for a whole journey, so a save names all of this.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Caravan {
    #[serde(rename = "$schema")]
    pub schema: CaravanLink,
    pub version: Version<1>,
    /// The hours of the day, earliest first, at the first instant of which it is at the shop.
    pub visit_hours: Vec<Bounded<0, 23>>,
    /// For how many game minutes a piece stays on the shelf before it may be taken: as long as
    /// whoever sold it can count on buying it back.
    pub least_stay_minutes: Bounded<0, 1440>,
    /// The most that one visit pays the shop.
    pub visit_money: Money,
    /// Of what the shop asks for a piece, what the caravan pays the shop for it.
    pub pays_permille: Bounded<1, 1000>,
    /// Of what the shop asks for a supply, what the shop pays the caravan for it.
    pub asks_permille: Bounded<1, 1000>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum CaravanLink {
    #[serde(rename = "../schemas/caravan.schema.json")]
    Caravan,
}

/// The house of another town as a journey begins. The journey then carries what became of it.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct TradingHouse {
    #[serde(rename = "$schema")]
    pub schema: TradingHouseLink,
    pub version: Version<1>,
    pub money: Funds,
    /// In the order that numbers the pieces.
    pub supplies: Vec<Lot>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum TradingHouseLink {
    #[serde(rename = "../schemas/trading_house.schema.json")]
    TradingHouse,
}

/// Many of one supply, always labelled.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Lot {
    pub item: Key,
    pub count: Bounded<1, 1000>,
}

impl Definition for Caravan {
    fn check(&self) -> Result<(), Fault> {
        if self.visit_hours.is_empty() {
            return Err(Fault::new("visit_hours", "it never comes"));
        }
        let turned = |pair: &[Bounded<0, 23>]| pair[0] >= pair[1];
        match self.visit_hours.windows(2).position(turned) {
            Some(i) => Err(Fault::new(
                format!("visit_hours[{}]", i + 1),
                "no later than the one before",
            )),
            None => Ok(()),
        }
    }
}

impl Definition for TradingHouse {}
