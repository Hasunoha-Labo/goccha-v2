//! One piece over the counter, and its price back in money, in goods or in both. Everything is
//! worked out on copies first: the money, the pieces, and where they go in the bag.
use super::inventory::{Change, Means, Placement, Stack};
use crate::explore::{
    Calling, ObservedId,
    ecs::Individuals,
    identity::PersistentId,
    spatial::within,
    step::{Known, Seen},
    trade::{Prices, TRADE_REACH, Terms, TradeAction, TradeRefusal, TradeRow, TradeView},
};
use TradeRefusal::{
    Equipped, GoodsNeeded, InsufficientMoney, NotTraded, OutOfReach, ShopCannotPay, Unavailable,
};
use std::{cmp::Reverse, sync::Arc};

/// The price of one piece, and why it would not change hands now.
struct Quote {
    money: Option<u64>,
    refusal: Option<TradeRefusal>,
}

impl Quote {
    fn new(money: Option<u64>, refuse: impl FnOnce(u64) -> Option<TradeRefusal>) -> Self {
        Self {
            money,
            refusal: money.map_or(Some(NotTraded), refuse),
        }
    }

    fn accept(self) -> Result<u64, TradeRefusal> {
        match self.refusal {
            Some(refusal) => Err(refusal),
            None => Ok(self.money.expect("refused without a price")),
        }
    }

    fn row(self, stack: &Stack, means: Means) -> TradeRow {
        let mut item = stack.row(means);
        item.actions.clear();
        TradeRow {
            item,
            price_money: self.money,
            refusal: self.refusal,
        }
    }
}

/// What a sale can be paid with: the shop's money, and what it asks for each piece it shows.
struct Till {
    mine: u64,
    theirs: u64,
    asks: Vec<u64>,
}

impl Till {
    /// How much of `price` is left once `goods` and all the shop's money are given for it.
    fn short(&self, price: u64, goods: u64) -> u64 {
        price.saturating_sub(goods).saturating_sub(self.theirs)
    }

    /// Why `goods` and the shop's money do not make up `price`.
    fn refuse(&self, price: u64, goods: u64) -> Option<TradeRefusal> {
        // A piece dearer than the one sold and the traveller's purse together is out of reach.
        let most = price + self.mine;
        let all = self.asks.iter().filter(|&&ask| ask <= most).sum();
        match self.short(price, goods) {
            0 => None,
            _ if self.short(price, all) == 0 => Some(GoodsNeeded),
            _ => Some(ShopCannotPay),
        }
    }
}

/// One piece of the bag for some goods, planned to the last cell.
struct Bargain {
    keeper: PersistentId,
    shop: PersistentId,
    terms: Terms,
    /// The piece sold, and what the traveller calls it.
    sold: (PersistentId, String),
    goods: Vec<(ObservedId, PersistentId)>,
    change: Change,
}

impl Individuals {
    fn trader(
        &self,
        observer: PersistentId,
        partner: ObservedId,
    ) -> Result<(PersistentId, PersistentId, Arc<Prices>), TradeRefusal> {
        let known = self
            .read_observer(observer, |seen, _| seen?.records.get(&partner).cloned())
            .ok_or(Unavailable)?;
        let Seen::Resident(person) = known.state else {
            return Err(Unavailable);
        };
        if !person.visible || person.plane != self.plane(observer) {
            return Err(Unavailable);
        }
        let (at, near) = self.read_character(observer, |at, _, k| (at, k.sight_units()));
        // From too far to tell who it is, nothing tells a shopkeeper from anybody else.
        if !within(at, person.position, near) {
            return Err(Unavailable);
        }
        let shop = self.kept_shop(known.target).ok_or(Unavailable)?;
        let prices = self.shop(shop).ok_or(Unavailable)?;
        if self.fighter(known.target).is_some_and(|f| !f.alive())
            || self.calling(known.target) != Some(Calling::Shopkeeper)
        {
            return Err(Unavailable);
        }
        if !within(at, person.position, TRADE_REACH) {
            return Err(OutOfReach);
        }
        Ok((known.target, shop, prices))
    }

    /// Only through `observer`'s current sightings, in its own handle order. Every piece has a
    /// row of its own, supplies too: whoever sold one finds that same one to buy back, and no
    /// row tells two unidentified pieces alike.
    fn shelf(&self, observer: PersistentId, shop: PersistentId) -> Vec<Stack> {
        self.read_observer(observer, |seen, _| {
            let records = seen.into_iter().flat_map(|s| &s.records);
            let piece = |(&id, known): (&ObservedId, &Known)| {
                let target = known.target;
                let on_show = matches!(&known.state, Seen::Held(s) if s.visible);
                let item = self.stocked(shop, target).filter(|_| on_show)?;
                Some(Stack {
                    known: self.recognizes(observer, target, &item),
                    members: vec![(id, target)],
                    item,
                    place: Placement::CORNER,
                })
            };
            records.filter_map(piece).collect()
        })
    }

    fn purchase(&self, owner: PersistentId, prices: &Prices, stack: &Stack) -> Quote {
        Quote::new(prices.ask(&stack.item, stack.known), |money| {
            if self.purse(owner)? < money {
                return Some(InsufficientMoney);
            }
            self.load(owner).fits(stack).err().map(Into::into)
        })
    }

    fn sale(&self, till: &Till, prices: &Prices, stack: &Stack) -> Quote {
        Quote::new(prices.pay(&stack.item, stack.known), |money| {
            match stack.place {
                Placement::Worn(_) => Some(Equipped),
                Placement::Grid { .. } => till.refuse(money, 0),
            }
        })
    }

    fn till(
        &self,
        (owner, shop): (PersistentId, PersistentId),
        prices: &Prices,
        shelf: &[Stack],
    ) -> Result<Till, TradeRefusal> {
        let ask = |stack: &Stack| prices.ask(&stack.item, stack.known);
        Ok(Till {
            mine: self.purse(owner).ok_or(Unavailable)?,
            theirs: self.purse(shop).ok_or(Unavailable)?,
            asks: shelf.iter().filter_map(ask).collect(),
        })
    }

    /// Refused outright only for what has no price to tell.
    fn bargain(
        &self,
        owner: PersistentId,
        partner: ObservedId,
        piece: ObservedId,
        goods: &[ObservedId],
    ) -> Result<Bargain, TradeRefusal> {
        let (keeper, shop, prices) = self.trader(owner, partner)?;
        let shelf = self.shelf(owner, shop);
        let till = self.till((owner, shop), &prices, &shelf)?;
        let mut change = self.load(owner);
        let row = change.stacks().iter().position(|s| s.id() == piece);
        let row = row.ok_or(Unavailable)?;
        let stack = &change.stacks()[row];
        let sale = self.sale(&till, &prices, stack);
        let price = sale.money.ok_or(NotTraded)?;
        if sale.refusal == Some(Equipped) {
            return Err(Equipped);
        }
        let name = if stack.known {
            stack.item.identified_name()
        } else {
            stack.item.unidentified_name()
        };

        let mut chosen: Vec<&Stack> = Vec::with_capacity(goods.len());
        let mut worth = 0;
        for &id in goods {
            let stack = shelf.iter().find(|s| s.id() == id).ok_or(Unavailable)?;
            if chosen.iter().any(|s| s.id() == id) {
                return Err(Unavailable);
            }
            worth += prices.ask(&stack.item, stack.known).ok_or(NotTraded)?;
            chosen.push(stack);
        }
        // The largest first, so that the order of choosing does not decide what fits.
        chosen.sort_by_key(|s| {
            let (width, height) = s.cells();
            (Reverse(width * height), s.id())
        });
        let (_, target) = change.part_with(row);
        let packed = chosen
            .iter()
            .try_for_each(|s| change.store(s.members[0], &s.item, s.known, None));

        let short = till.refuse(price, worth);
        let refusal = short
            .filter(|&why| why == ShopCannotPay)
            .or(packed.err().map(Into::into))
            .or((worth > price + till.mine).then_some(InsufficientMoney))
            .or(short);
        Ok(Bargain {
            keeper,
            shop,
            terms: Terms {
                price_money: price,
                goods_money: worth,
                short_money: till.short(price, worth),
                refusal,
            },
            sold: (target, name),
            goods: chosen.iter().map(|s| s.members[0]).collect(),
            change,
        })
    }

    pub(in crate::explore) fn terms(
        &self,
        owner: PersistentId,
        partner: ObservedId,
        piece: ObservedId,
        goods: &[ObservedId],
    ) -> Result<Terms, TradeRefusal> {
        Ok(self.bargain(owner, partner, piece, goods)?.terms)
    }

    pub(in crate::explore) fn exchange(
        &mut self,
        owner: PersistentId,
        partner: ObservedId,
        piece: ObservedId,
        goods: &[ObservedId],
        tick: u64,
    ) -> Result<(), TradeRefusal> {
        let Bargain {
            keeper,
            shop,
            terms,
            sold: (target, name),
            goods,
            change,
        } = self.bargain(owner, partner, piece, goods)?;
        if let Some(refusal) = terms.refusal {
            return Err(refusal);
        }
        self.shelve(owner, keeper, shop, target, name, tick);
        for (id, target) in goods {
            // `settle` writes the planned cells.
            self.take(owner, id, target, Placement::CORNER);
        }
        match terms.price_money.checked_sub(terms.goods_money) {
            Some(rest) => self.hand_over(shop, owner, rest),
            None => self.hand_over(owner, shop, terms.goods_money - terms.price_money),
        }
        self.settle(owner, change);
        Ok(())
    }

    pub(in crate::explore) fn offers(
        &self,
        observer: PersistentId,
        partner: ObservedId,
    ) -> Result<TradeView, TradeRefusal> {
        let (_, shop, prices) = self.trader(observer, partner)?;
        let shelf = self.shelf(observer, shop);
        let till = self.till((observer, shop), &prices, &shelf)?;
        let means = self.hands(observer);
        let buying = |stack: &Stack| {
            let mut row = self.purchase(observer, &prices, stack).row(stack, means);
            (row.item.x, row.item.y) = (-1, -1);
            row
        };
        let selling = |stack: &Stack| self.sale(&till, &prices, stack).row(stack, means);
        Ok(TradeView {
            money: till.mine,
            shop_money: till.theirs,
            shop: shelf.iter().map(buying).collect(),
            bag: self.load(observer).stacks().iter().map(selling).collect(),
        })
    }

    pub(in crate::explore) fn trade(
        &mut self,
        owner: PersistentId,
        partner: ObservedId,
        action: TradeAction,
        tick: u64,
    ) -> Result<(), TradeRefusal> {
        let (id, at) = match action {
            TradeAction::Sell(id) => return self.exchange(owner, partner, id, &[], tick),
            TradeAction::Buy(id) => (id, None),
            TradeAction::BuyTo(id, x, y) => (id, Some((x, y))),
        };
        let (_, shop, prices) = self.trader(owner, partner)?;
        self.purse(owner).ok_or(Unavailable)?;
        let shelf = self.shelf(owner, shop);
        let stack = shelf.iter().find(|s| s.id() == id).ok_or(Unavailable)?;
        let money = self.purchase(owner, &prices, stack).accept()?;
        let member = stack.members[0];
        let mut change = self.load(owner);
        change.store(member, &stack.item, stack.known, at)?;
        // `settle` writes the planned cell.
        self.take(owner, member.0, member.1, Placement::CORNER);
        self.hand_over(owner, shop, money);
        self.settle(owner, change);
        Ok(())
    }
}
