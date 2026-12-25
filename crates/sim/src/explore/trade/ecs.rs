//! Purses and stock in the storage. Each change here is whole; whether it may happen is decided
//! before, in `items/trade.rs`.
use super::{
    Components, Individuals, Item, PersistentId, Place, Placement, Rescuer, Seen, Sighting,
    Sightings,
};
use crate::explore::Pos;
use crate::explore::spatial::Plane;
use crate::explore::trade::caravan::{self, Caravan, Shelved, Ware};
use crate::explore::trade::{Prices, Purse, Shop, StockedBy, TradingHouse};
use std::{collections::BTreeMap, sync::Arc};

impl Individuals {
    /// New games only. Money comes into the world here and nowhere else.
    pub(in crate::explore) fn fund(&mut self, id: PersistentId, amount: u64) {
        let entity = self.by_id[&id];
        self.storage.insert_one(entity, Purse(amount)).unwrap();
    }

    /// New games only: `keeper` trades from now on, with these goods.
    pub(in crate::explore) fn open_shop(
        &mut self,
        keeper: PersistentId,
        prices: Prices,
        goods: Vec<Item>,
    ) {
        let entity = self.by_id[&keeper];
        let shop = Shop {
            prices: Arc::new(prices),
            range: caravan::range(&goods),
        };
        self.storage.insert_one(entity, shop).unwrap();
        self.stock(keeper, goods);
    }

    /// New games only: a caravan comes to the shop from now on, from a house that has this.
    pub(in crate::explore) fn open_house(
        &mut self,
        caravan: Caravan,
        money: u64,
        goods: Vec<Item>,
    ) {
        let house = self.spawn_one(Components {
            trading_house: Some(TradingHouse(Arc::new(caravan))),
            purse: Some(Purse(money)),
            ..Components::default()
        });
        self.stock(house, goods);
    }

    /// New games only: from now on somebody takes the thanks of the rescued.
    pub(in crate::explore) fn appoint_rescuer(&mut self) {
        self.spawn_one(Components {
            rescuer: Some(Rescuer),
            purse: Some(Purse(0)),
            ..Components::default()
        });
    }

    /// Whom the traveller thanks for a rescue. The one place that chooses.
    ///
    /// The owner (#120): 「本当なら直近で寄った街の礼拝堂かな」. There is one town, so it is that
    /// town's chapel. A second town needs that rule here, and a record of the last one visited.
    pub(in crate::explore) fn rescuer(&self) -> Option<PersistentId> {
        let mut found = self.storage.query::<(&PersistentId, &Rescuer)>();
        found.iter().next().map(|(&id, _)| id)
    }

    fn stock(&mut self, keeper: PersistentId, goods: Vec<Item>) {
        for item in goods {
            self.spawn_one(Components {
                item: Some(item),
                stocked_by: Some(StockedBy { keeper, since: 0 }),
                ..Components::default()
            });
        }
    }

    pub(in crate::explore) fn purse(&self, id: PersistentId) -> Option<u64> {
        let purse = self.storage.get::<&Purse>(*self.by_id.get(&id)?).ok()?;
        Some(purse.0)
    }

    pub(in crate::explore) fn shop(&self, id: PersistentId) -> Option<Arc<Prices>> {
        let shop = self.storage.get::<&Shop>(*self.by_id.get(&id)?).ok()?;
        Some(Arc::clone(&shop.prices))
    }

    /// The piece, if it is for sale at `keeper`'s.
    pub(in crate::explore) fn stocked(
        &self,
        keeper: PersistentId,
        target: PersistentId,
    ) -> Option<Item> {
        let entity = *self.by_id.get(&target)?;
        let link = self.storage.get::<&StockedBy>(entity).ok()?;
        (link.keeper == keeper).then(|| self.item(target).expect("stock is items"))
    }

    /// What every shopkeeper has for sale, in persistent ID order.
    pub(super) fn stocks(&self) -> BTreeMap<PersistentId, Vec<PersistentId>> {
        let mut stocks = BTreeMap::<_, Vec<_>>::new();
        // Nobody ever stands before the house, and this runs once a tick.
        let house = self.trading_house().map(|(house, _)| house);
        for (&id, stocked) in self.storage.query::<(&PersistentId, &StockedBy)>().iter() {
            if Some(stocked.keeper) != house {
                stocks.entry(stocked.keeper).or_default().push(id);
            }
        }
        stocks.values_mut().for_each(|ids| ids.sort_unstable());
        stocks
    }

    pub(super) fn trading_house(&self) -> Option<(PersistentId, Arc<Caravan>)> {
        let mut found = self.storage.query::<(&PersistentId, &TradingHouse)>();
        let (&id, house) = found.iter().next()?;
        Some((id, Arc::clone(&house.0)))
    }

    /// What `keeper` has, with the prices and the knowledge the traveller goes by.
    fn shelved(
        &self,
        traveller: PersistentId,
        keeper: PersistentId,
        prices: &Prices,
    ) -> Vec<Shelved> {
        let mut pieces = self.storage.query::<(&PersistentId, &StockedBy, &Item)>();
        let own = pieces.iter().filter(|(_, by, _)| by.keeper == keeper);
        let piece = |(&id, by, item): (&PersistentId, &StockedBy, &Item)| {
            let known = self.recognizes(traveller, id, item);
            Some(Shelved {
                id,
                ware: known.then(|| Ware::of(item)),
                ask: prices.ask(item, known)?,
                since: by.since,
            })
        };
        own.filter_map(piece).collect()
    }

    /// The caravan is at the shop, if this is an hour of its. It goes by nothing that depends on
    /// where the traveller is or what they see now.
    pub(in crate::explore) fn receive_caravan(
        &mut self,
        traveller: PersistentId,
        hour: u8,
        tick: u64,
    ) {
        let Some((house, caravan)) = self.trading_house() else {
            return;
        };
        if !caravan.comes_at(hour) {
            return;
        }
        let (keeper, Shop { prices, range }) = {
            let mut shops = self.storage.query::<(&PersistentId, &Shop)>();
            let shop = shops.iter().min_by_key(|&(&id, _)| id);
            let (&keeper, shop) = shop.expect("a house has a shop to come to");
            (keeper, shop.clone())
        };
        // Nobody is there to take or give anything.
        if self.fighter(keeper).is_some_and(|f| !f.alive()) {
            return;
        }
        let purse = |people: &Self, id| people.purse(id).expect("both have one");
        let shelf = self.shelved(traveller, keeper, &prices);
        for (piece, money) in caravan.takes(&range, shelf, purse(self, house), tick) {
            self.hand_over(house, keeper, money);
            self.relocate(
                piece,
                Place::Stocked {
                    keeper: house,
                    since: tick,
                },
            );
        }
        let shelf = self.shelved(traveller, keeper, &prices);
        let store = self.shelved(traveller, house, &prices);
        for (piece, money) in caravan.brings(&range, &shelf, store, purse(self, keeper)) {
            self.hand_over(keeper, house, money);
            self.relocate(
                piece,
                Place::Stocked {
                    keeper,
                    since: tick,
                },
            );
        }
    }

    /// `owner` hands a piece from its grid over the counter. It stays the same individual under
    /// the same handle; seeing it there is left to the next sampling, as with
    /// [`Individuals::lay_down`].
    pub(in crate::explore) fn shelve(
        &mut self,
        owner: PersistentId,
        keeper: PersistentId,
        target: PersistentId,
        name: String,
        tick: u64,
    ) {
        let (position, plane) = {
            let row = self.storage.entity(self.by_id[&keeper]).unwrap();
            (*row.get::<&Pos>().unwrap(), *row.get::<&Plane>().unwrap())
        };
        let entity = self.by_id[&target];
        let appearance = {
            let item = self.storage.get::<&Item>(entity).unwrap();
            item.appearance().into()
        };
        let from = self.relocate(
            target,
            Place::Stocked {
                keeper,
                since: tick,
            },
        );
        assert!(matches!(from, Place::Carried(id, Placement::Grid { .. }) if id == owner));
        let held = Seen::Held(Sighting {
            name,
            appearance,
            plane,
            position,
            velocity: Default::default(),
            visible: false,
            moves: false,
            last_seen_tick: tick,
            in_reach: false,
        });
        let mut seen = self.storage.get::<&mut Sightings>(self.by_id[&owner]);
        seen.as_mut().unwrap().set_down(target, held);
    }

    /// The caller has checked that `from` has as much.
    pub(in crate::explore) fn hand_over(
        &mut self,
        from: PersistentId,
        to: PersistentId,
        amount: u64,
    ) {
        let purse = |id| self.storage.get::<&mut Purse>(self.by_id[&id]).unwrap();
        purse(from).0 -= amount;
        // All purses together are within `Purse::LIMIT`, and this leaves their sum alone.
        purse(to).0 += amount;
    }

    /// All the money there is.
    #[cfg(any(test, feature = "audit"))]
    pub(in crate::explore) fn money(&self) -> u64 {
        self.storage.query::<&Purse>().iter().map(|p| p.0).sum()
    }
}
