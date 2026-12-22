//! Wire form of a shopkeeper, and of the house its caravan comes from. The prices and the rules of
//! a visit travel in the header with the definitions they are in.
use crate::explore::trade::caravan::{Caravan, Range};
use crate::explore::trade::{Prices, Shop, TradingHouse};
use serde::{Deserialize, Serialize};
use std::sync::Arc;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub(super) struct ShopRecord {
    // Attached from memory or from the checked header before reconstruction.
    #[serde(skip)]
    prices: Option<Arc<Prices>>,
    range: Range,
}

impl From<Shop> for ShopRecord {
    fn from(shop: Shop) -> Self {
        Self {
            prices: Some(shop.prices),
            range: shop.range,
        }
    }
}

impl ShopRecord {
    pub(super) fn attach(&mut self, prices: &Arc<Prices>) {
        self.prices = Some(Arc::clone(prices));
    }

    pub(super) fn restore(self) -> Option<Shop> {
        Some(Shop {
            prices: self.prices?,
            range: self.range,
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
