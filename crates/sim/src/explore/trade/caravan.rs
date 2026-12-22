//! A visit of the caravan, worked out from lists before anything moves. It takes what a shop has
//! bought beyond its own range and pays for it, then sells the shop the supplies its range is
//! short of. All its money and goods are its house's, so a visit makes nothing and loses nothing.
//!
//! It goes by what the traveller knows and by the prices the traveller is shown, as a trade does:
//! what is gone from the shelf then tells nothing about a piece the traveller cannot read.
use crate::explore::identity::PersistentId;
use crate::explore::time::TICKS_PER_GAME_MINUTE;
use goccha_definitions::content::Rules;
use goccha_items::Item;
use serde::{Deserialize, Serialize};
use std::{cmp::Reverse, collections::BTreeMap};

#[derive(Clone, Debug, PartialEq, Eq)]
pub(in crate::explore) struct Caravan {
    hours: Vec<u32>,
    least_stay_ticks: u64,
    visit_money: u64,
    pays: u64,
    asks: u64,
}

/// Pieces a shop counts as alike: of one type and, if gear, of one material.
#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
pub(in crate::explore) struct Ware {
    kind: String,
    material: Option<String>,
}

/// How many of each a shop opened with: the range a visit leaves it and brings it back to.
pub(in crate::explore) type Range = BTreeMap<Ware, u32>;

/// A piece for sale at the shop, or held by the house.
#[derive(Clone, Debug)]
pub(in crate::explore) struct Shelved {
    pub id: PersistentId,
    /// `None` while the traveller cannot tell what it is made of.
    pub ware: Option<Ware>,
    /// What the shop asks the traveller for it.
    pub ask: u64,
    pub since: u64,
}

/// Pieces to hand over in this order, each with its price.
pub(in crate::explore) type Deals = Vec<(PersistentId, u64)>;

impl Ware {
    pub(in crate::explore) fn of(item: &Item) -> Self {
        Self {
            kind: item.appearance().into(),
            material: item.source().map(|gear| gear.material.clone()),
        }
    }
}

pub(in crate::explore) fn range(goods: &[Item]) -> Range {
    let mut range = Range::new();
    for item in goods {
        *range.entry(Ware::of(item)).or_default() += 1;
    }
    range
}

impl Caravan {
    pub(in crate::explore) fn new(content: &Rules) -> Self {
        let rules = content.caravan();
        Self {
            hours: rules.visit_hours.iter().map(|hour| hour.get()).collect(),
            least_stay_ticks: u64::from(rules.least_stay_minutes.get()) * TICKS_PER_GAME_MINUTE,
            visit_money: rules.visit_money.get().into(),
            pays: rules.pays_permille.get().into(),
            asks: rules.asks_permille.get().into(),
        }
    }

    pub(in crate::explore) fn comes_at(&self, hour: u8) -> bool {
        self.hours.contains(&hour.into())
    }

    /// What it takes for money out of the house's `purse`. The dearest first, and what it cannot
    /// pay for is passed over. Of like pieces the shop keeps those that were there first, and of
    /// equally dear ones they go first.
    pub(in crate::explore) fn takes(
        &self,
        range: &Range,
        mut shelf: Vec<Shelved>,
        purse: u64,
        tick: u64,
    ) -> Deals {
        let mut kept = range.clone();
        shelf.sort_by_key(|piece| (piece.since, piece.id));
        shelf.retain(|piece| {
            let own = piece.ware.as_ref().and_then(|ware| kept.get_mut(ware));
            let own = own.filter(|left| **left > 0);
            own.map(|left| *left -= 1).is_none()
        });
        shelf.retain(|piece| tick - piece.since >= self.least_stay_ticks);
        shelf.sort_by_key(|piece| Reverse(piece.ask));
        let mut left = purse.min(self.visit_money);
        let pay = |piece: Shelved| {
            let money = piece.ask * self.pays / 1000;
            left = left.checked_sub(money)?;
            Some((piece.id, money))
        };
        shelf.into_iter().filter_map(pay).collect()
    }

    /// What of the house's `store` the shop buys with its `purse` for what its `shelf` is short
    /// of. The cheapest first, so that it is short of as few pieces as may be. Never gear.
    pub(in crate::explore) fn brings(
        &self,
        range: &Range,
        shelf: &[Shelved],
        mut store: Vec<Shelved>,
        purse: u64,
    ) -> Deals {
        let mut short = range.clone();
        short.retain(|ware, _| ware.material.is_none());
        for ware in shelf.iter().filter_map(|piece| piece.ware.as_ref()) {
            if let Some(left) = short.get_mut(ware) {
                *left = left.saturating_sub(1);
            }
        }
        store.sort_by(|a, b| (a.ask, &a.ware, a.id).cmp(&(b.ask, &b.ware, b.id)));
        let mut left = purse;
        let buy = |piece: Shelved| {
            let want = short.get_mut(piece.ware.as_ref()?)?;
            let money = piece.ask * self.asks / 1000;
            let rest = left.checked_sub(money)?;
            *want = want.checked_sub(1)?;
            left = rest;
            Some((piece.id, money))
        };
        store.into_iter().filter_map(buy).collect()
    }
}
