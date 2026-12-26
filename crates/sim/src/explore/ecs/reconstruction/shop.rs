//! Wire form of a shop, and of the house its caravan comes from. The prices and the rules of
//! a visit travel in the header with the definitions they are in.
use super::records::TiesRecord;
use crate::explore::Area;
use crate::explore::trade::caravan::{Caravan, Range};
use crate::explore::trade::{Prices, Shift, Shop, TradingHouse};
use goccha_deeds::Ties;
use serde::{Deserialize, Serialize};
use std::sync::Arc;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub(super) struct ShopRecord {
    // Attached from memory or from the checked header before reconstruction.
    #[serde(skip)]
    prices: Option<Arc<Prices>>,
    range: Range,
    shift: Option<Shift>,
    #[serde(with = "TiesRecord")]
    ties: Ties,
    vacant_since: Option<u64>,
}

impl From<Shop> for ShopRecord {
    fn from(shop: Shop) -> Self {
        Self {
            prices: Some(shop.prices),
            range: shop.range,
            shift: shop.shift,
            ties: shop.ties,
            vacant_since: shop.vacant_since,
        }
    }
}

impl ShopRecord {
    pub(super) fn attach(&mut self, prices: &Arc<Prices>) {
        self.prices = Some(Arc::clone(prices));
    }

    pub(super) fn restore(self, surface: &Area, tick: u64) -> Option<Shop> {
        let ok = self.vacant_since.is_none_or(|s| s <= tick)
            && self.shift.is_none_or(|sh| sh.valid(surface));
        ok.then_some(Shop {
            prices: self.prices?,
            range: self.range,
            shift: self.shift,
            ties: self.ties,
            vacant_since: self.vacant_since,
        })
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub(super) struct HouseRecord {
    // Attached as the prices are.
    #[serde(skip)]
    caravan: Option<Arc<Caravan>>,
}

impl From<TradingHouse> for HouseRecord {
    fn from(house: TradingHouse) -> Self {
        Self {
            caravan: Some(house.0),
        }
    }
}

impl HouseRecord {
    pub(super) fn attach(&mut self, caravan: &Arc<Caravan>) {
        self.caravan = Some(Arc::clone(caravan));
    }

    pub(super) fn restore(self) -> Option<TradingHouse> {
        self.caravan.map(TradingHouse)
    }
}
