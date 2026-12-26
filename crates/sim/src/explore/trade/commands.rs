use super::*;
use crate::explore::trade::{
    Prices, Shift, Terms, TradeAction, TradeRefusal, TradeView, caravan::Caravan,
};
use crate::explore::{Calling, Content, ObservedId, content, residents};

impl World {
    /// New games only, after everyone else above ground is made. The traveller begins with an empty purse, as in v1. A
    /// land without a store has no shop, and no caravan comes there.
    ///
    /// v1 traded at any hour, so `content/residents/shopkeeper.json` keeps its shopkeeper at the
    /// store all day but for the walk home and back: provisional, the hours 027351c3 tried.
    pub(in crate::explore) fn with_shop(mut self, content: &Content) -> Self {
        self.individuals.fund(self.control.0, 0);
        let keeper = self.individuals.residents().into_iter().find(|&id| {
            let (_, routine) = self.individuals.resident_mut(id);
            residents::keeps_store(&self.area, routine)
        });
        if let Some(keeper) = keeper {
            let shift = Shift::from_routine(self.individuals.resident_mut(keeper).1);
            let ties = self.individuals.ties(keeper);
            let money = content.shop().money.get();
            let shop = self.individuals.open_shop(
                money.into(),
                Prices::new(content),
                content::stock(content),
                shift,
                ties,
            );
            self.individuals.assign_shop(keeper, shop);
            self.individuals.dress(keeper, Calling::Shopkeeper);
            let money = content.trading_house().money.get();
            self.individuals.open_house(
                Caravan::new(content),
                money.into(),
                content::house_stock(content),
            );
            self.refresh_objects();
        }
        self.individuals.appoint_rescuer();
        self
    }

    /// The traveller's own money, or `None` for one who never deals in it.
    pub fn money(&self) -> Option<u64> {
        self.individuals.purse(self.control.0)
    }

    /// What the shopkeeper seen as `partner` sells and would buy now. Looking changes nothing.
    pub fn query_trade(&self, partner: ObservedId) -> Result<TradeView, TradeRefusal> {
        if self.fallen() {
            return Err(TradeRefusal::Fallen);
        }
        self.individuals.offers(self.control.0, partner)
    }

    /// Every check of [`World::query_trade`] again, then the whole trade or none of it. No time
    /// passes, as with every handling of the bag.
    pub fn trade(&mut self, partner: ObservedId, action: TradeAction) -> Result<(), TradeRefusal> {
        if self.fallen() {
            return Err(TradeRefusal::Fallen);
        }
        self.individuals
            .trade(self.control.0, partner, action, self.tick)?;
        self.refresh_objects();
        Ok(())
    }

    /// What one piece of the bag's row `piece` would come to for `goods`, each a row of the shop
    /// named once. An error where there is no price to tell; else all three sums, whatever the
    /// refusal. Looking changes nothing, and is cheap enough to ask for every piece on the shelf
    /// whenever the choice changes.
    pub fn query_exchange(
        &self,
        partner: ObservedId,
        piece: ObservedId,
        goods: &[ObservedId],
    ) -> Result<Terms, TradeRefusal> {
        if self.fallen() {
            return Err(TradeRefusal::Fallen);
        }
        self.individuals
            .terms(self.control.0, partner, piece, goods)
    }

    /// Every check of [`World::query_exchange`] again, then the whole exchange or none of it.
    pub fn exchange(
        &mut self,
        partner: ObservedId,
        piece: ObservedId,
        goods: &[ObservedId],
    ) -> Result<(), TradeRefusal> {
        if self.fallen() {
            return Err(TradeRefusal::Fallen);
        }
        self.individuals
            .exchange(self.control.0, partner, piece, goods, self.tick)?;
        self.refresh_objects();
        Ok(())
    }
}

#[cfg(test)]
#[path = "tests.rs"]
mod tests;
