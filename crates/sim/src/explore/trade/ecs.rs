//! Purses and stock in the storage. Each change here is whole; whether it may happen is decided
//! before, in `items/trade.rs`.
use super::{
    Calling, Components, Fighter, Individuals, Item, PersistentId, Place, Placement, Rescuer,
    Routine, Seen, Sighting, Sightings, Ties,
};
use crate::explore::spatial::{Plane, within};
use crate::explore::trade::caravan::{self, Caravan, Shelved, Ware};
use crate::explore::trade::{
    KeepsShop, Prices, Purse, Shift, Shop, StockedBy, TRADE_REACH, TradingHouse, VACANCY_TICKS,
};
use crate::explore::{MoveIntent, Pos};
use goccha_residents::Phase;
use std::{collections::BTreeMap, sync::Arc};

impl Individuals {
    /// New games only. Money comes into the world here and nowhere else.
    pub(in crate::explore) fn fund(&mut self, id: PersistentId, amount: u64) {
        self.changes.alter();
        let entity = self.by_id[&id];
        self.storage.insert_one(entity, Purse(amount)).unwrap();
    }

    /// New games only: opens a shop of its own with `money` and `goods`.
    pub(in crate::explore) fn open_shop(
        &mut self,
        money: u64,
        prices: Prices,
        goods: Vec<Item>,
        shift: Option<Shift>,
        ties: Ties,
    ) -> PersistentId {
        let shop = self.spawn_one(Components {
            shop: Some(Shop {
                prices: Arc::new(prices),
                range: caravan::range(&goods),
                shift,
                ties,
                vacant_since: None,
            }),
            purse: Some(Purse(money)),
            ..Components::default()
        });
        self.stock(shop, goods);
        shop
    }

    /// Gives `keeper` the duty of `shop`. They wear its clothes and trade once they stand at it:
    /// see [`Self::dress_keepers`].
    pub(in crate::explore) fn assign_shop(&mut self, keeper: PersistentId, shop: PersistentId) {
        self.changes.alter();
        let entity = self.by_id[&keeper];
        self.storage.insert_one(entity, KeepsShop(shop)).unwrap();
        let home = self.ties(keeper).home;
        if self.fighter(keeper).is_none_or(|f| f.alive())
            && let Some(&e) = self.by_id.get(&shop)
            && let Ok(mut own) = self.storage.get::<&mut Shop>(e)
        {
            own.vacant_since = None;
            own.ties.home = home.or(own.ties.home);
        }
    }

    /// Whether somebody at `at` has come to `shop` for the day: they are in reach of its place and
    /// walk no further, also where somebody else stands on the very spot.
    fn at_post(&self, shop: PersistentId, at: Pos, routine: Option<&Routine>) -> bool {
        let Ok(own) = self.storage.get::<&Shop>(self.by_id[&shop]) else {
            return false;
        };
        let Some((shift, round)) = own.shift.zip(routine.and_then(|r| r.round.as_ref())) else {
            return true;
        };
        within(at, shift.place, TRADE_REACH)
            && round.at == 0
            && !matches!(round.phase, Phase::Walking { .. })
    }

    pub(in crate::explore) fn note_vacant(&mut self, shop: PersistentId, tick: u64) {
        if let Some(&e) = self.by_id.get(&shop)
            && let Ok(mut own) = self.storage.get::<&mut Shop>(e)
        {
            own.vacant_since.get_or_insert(tick);
        }
    }

    /// Takes `keeper` off their shop's duty, if they hold one.
    #[cfg(test)]
    pub(in crate::explore) fn relieve_shop(&mut self, keeper: PersistentId) {
        self.changes.alter();
        let entity = self.by_id[&keeper];
        self.storage.remove_one::<KeepsShop>(entity).ok();
        self.storage.remove_one::<Calling>(entity).ok();
    }

    /// Tracks vacancy and hands over any shop vacant for [`VACANCY_TICKS`] in a row (SHOP-2).
    pub(in crate::explore) fn advance_duties(&mut self, control: PersistentId, tick: u64) {
        let mut due = Vec::new();
        for (&shop, own) in self.storage.query::<(&PersistentId, &Shop)>().iter() {
            let holder = self
                .storage
                .query::<(&PersistentId, &KeepsShop, Option<&Fighter>)>()
                .iter()
                .find(|&(_, &KeepsShop(s), _)| s == shop)
                .map(|(&id, _, f)| (id, f.is_none_or(Fighter::alive)));
            if !holder.is_some_and(|(_, alive)| alive)
                && own
                    .vacant_since
                    .is_none_or(|s| tick.saturating_sub(s) >= VACANCY_TICKS)
            {
                due.push((shop, holder.map(|(id, _)| id), own.ties, own.shift));
            }
        }
        due.sort_unstable_by_key(|&(shop, ..)| shop);
        for (shop, former, ties, shift) in due {
            let since = *self
                .storage
                .get::<&mut Shop>(self.by_id[&shop])
                .unwrap()
                .vacant_since
                .get_or_insert(tick);
            let Some(next) = (tick.saturating_sub(since) >= VACANCY_TICKS)
                .then(|| self.pick_successor(control, ties))
                .flatten()
            else {
                continue;
            };
            if let Some(old) = former {
                // Remove duty only; leave the former holder's clothes untouched (SHOP-1).
                self.changes.alter();
                self.storage.remove_one::<KeepsShop>(self.by_id[&old]).ok();
            }
            if let Some(shift) = shift {
                let at = self.read_character(next, |at, _, _| at);
                self.character_mut(next).1.steer(MoveIntent::STOP);
                let (_, r) = self.resident_mut(next);
                let end = r.round.as_ref().map_or((at.x, at.y), |r| r.end);
                r.round = Some(shift.round_for(end, tick));
            }
            self.assign_shop(next, shop);
        }
    }

    /// Dresses any living keeper who stands at their shop and is not yet dressed for it.
    pub(in crate::explore) fn dress_keepers(&mut self) {
        let ready: Vec<_> = self
            .storage
            .query::<(
                &PersistentId,
                &KeepsShop,
                &Pos,
                Option<&Fighter>,
                Option<&Routine>,
            )>()
            .without::<&Calling>()
            .iter()
            .filter(|&(_, &KeepsShop(s), &at, f, r)| {
                f.is_none_or(Fighter::alive) && self.at_post(s, at, r)
            })
            .map(|(&id, ..)| id)
            .collect();
        for keeper in ready {
            self.dress(keeper, Calling::Shopkeeper);
        }
    }

    /// Same household first, else same settlement; living duty-less residents; smallest ID wins.
    fn pick_successor(&self, control: PersistentId, ties: Ties) -> Option<PersistentId> {
        let same = |a: Option<u64>, b| a.is_some() && a == b;
        self.storage
            .query::<(&PersistentId, &Routine, &Ties)>()
            .without::<&KeepsShop>()
            .iter()
            .filter(|&(&id, ..)| id != control && self.fighter(id).is_none_or(|f| f.alive()))
            .filter_map(|(&id, _, t)| {
                let rank = if same(ties.home, t.home) {
                    0u8
                } else if same(ties.settlement, t.settlement) {
                    1
                } else {
                    return None;
                };
                Some((rank, id))
            })
            .min()
            .map(|(_, id)| id)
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

    fn stock(&mut self, shop: PersistentId, goods: Vec<Item>) {
        for item in goods {
            self.spawn_one(Components {
                item: Some(item),
                stocked_by: Some(StockedBy { shop, since: 0 }),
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

    /// The shop `keeper` holds the duty of, if any.
    pub(in crate::explore) fn kept_shop(&self, keeper: PersistentId) -> Option<PersistentId> {
        let duty = self
            .storage
            .get::<&KeepsShop>(*self.by_id.get(&keeper)?)
            .ok()?;
        Some(duty.0)
    }

    /// The piece, if it is for sale at `shop`.
    pub(in crate::explore) fn stocked(
        &self,
        shop: PersistentId,
        target: PersistentId,
    ) -> Option<Item> {
        let entity = *self.by_id.get(&target)?;
        let link = self.storage.get::<&StockedBy>(entity).ok()?;
        (link.shop == shop).then(|| self.item(target).expect("stock is items"))
    }

    /// What each active living keeper's shop has for sale, keyed by keeper, in persistent ID order.
    pub(super) fn stocks(&self) -> BTreeMap<PersistentId, Vec<PersistentId>> {
        let mut keepers = BTreeMap::new();
        for (&keeper, &KeepsShop(shop)) in
            self.storage.query::<(&PersistentId, &KeepsShop)>().iter()
        {
            if self.fighter(keeper).is_none_or(|f| f.alive())
                && self.calling(keeper) == Some(Calling::Shopkeeper)
            {
                keepers.insert(shop, keeper);
            }
        }
        if keepers.is_empty() {
            return BTreeMap::new();
        }
        let mut stocks = BTreeMap::<_, Vec<_>>::new();
        for (&id, stocked) in self.storage.query::<(&PersistentId, &StockedBy)>().iter() {
            if let Some(&keeper) = keepers.get(&stocked.shop) {
                stocks.entry(keeper).or_default().push(id);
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

    /// What `shop` has, with the prices and the knowledge the traveller goes by.
    fn shelved(
        &self,
        traveller: PersistentId,
        shop: PersistentId,
        prices: &Prices,
    ) -> Vec<Shelved> {
        let mut pieces = self.storage.query::<(&PersistentId, &StockedBy, &Item)>();
        let own = pieces.iter().filter(|(_, by, _)| by.shop == shop);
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

    /// The caravan is at the shop, if this is an hour of its. It delivers to the shop itself,
    /// keeper or not, and goes by nothing that depends on where the traveller is or what they see.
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
        let (shop, Shop { prices, range, .. }) = {
            let mut shops = self.storage.query::<(&PersistentId, &Shop)>();
            let shop = shops.iter().min_by_key(|&(&id, _)| id);
            let (&shop, own) = shop.expect("a house has a shop to come to");
            (shop, own.clone())
        };
        let purse = |people: &Self, id| people.purse(id).expect("both have one");
        let shelf = self.shelved(traveller, shop, &prices);
        for (piece, money) in caravan.takes(&range, shelf, purse(self, house), tick) {
            self.hand_over(house, shop, money);
            self.relocate(
                piece,
                Place::Stocked {
                    shop: house,
                    since: tick,
                },
            );
        }
        let shelf = self.shelved(traveller, shop, &prices);
        let store = self.shelved(traveller, house, &prices);
        for (piece, money) in caravan.brings(&range, &shelf, store, purse(self, shop)) {
            self.hand_over(shop, house, money);
            self.relocate(piece, Place::Stocked { shop, since: tick });
        }
    }

    /// `owner` hands a piece from its grid over `keeper`'s counter into `shop`. It stays the same
    /// individual under the same handle; seeing it there is left to the next sampling, as with
    /// [`Individuals::lay_down`].
    pub(in crate::explore) fn shelve(
        &mut self,
        owner: PersistentId,
        keeper: PersistentId,
        shop: PersistentId,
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
        let from = self.relocate(target, Place::Stocked { shop, since: tick });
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
        self.storage
            .query::<&Purse>()
            .iter()
            .fold(0u64, |sum, p| sum.saturating_add(p.0))
    }
}
