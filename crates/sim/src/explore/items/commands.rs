use super::*;
use crate::explore::appraisal::AppraisalRules;
use crate::explore::items::inventory::refusal;
use crate::explore::{
    BagAction, BagRefusal, LootAction, LootRefusal, LootView, ObservedId, RegionInput, SourceView,
    catalog, departure, step,
};
use goccha_definitions::ability::TRAVELLER;
use goccha_definitions::content::Content;

impl World {
    /// The departure alone, on the built-in floors, for tests and the lab: a journey of the game
    /// begins as an [`UnderWay`](super::under_way::UnderWay).
    pub fn prepared(
        seed: u64,
        region: &RegionInput,
        content: &Content,
        appraisal: &str,
    ) -> Option<Self> {
        let world = Self::seeded(seed, region, Some(content)).ok()?;
        world.supplied(content, appraisal)
    }

    /// New games only. Reloading a population never issues fresh supplies.
    /// None for unreadable appraisal rules.
    pub(in crate::explore) fn supplied(
        mut self,
        content: &Content,
        appraisal: &str,
    ) -> Option<Self> {
        let rules = AppraisalRules::parse(appraisal).ok()?;
        self.lay_out(content, self.area.start().center());
        self.individuals.able_as(self.control.0, TRAVELLER, content);
        self.refresh_objects();
        self.with_appraisal(rules).ok()
    }

    /// What the traveller of a new game sets out with, on the ground at `at`.
    pub(in crate::explore) fn lay_out(&mut self, content: &Content, at: Pos) {
        let goods = departure(content, &catalog(content))
            .into_iter()
            .enumerate()
            .map(|(i, item)| (i as u32, (at, item)))
            .collect();
        step::populate(
            &mut self.individuals,
            &self.area,
            self.tuning,
            goods,
            Default::default(),
        );
    }

    /// A failed self-appraisal is accepted: the row then shows its retry tick.
    /// Every bag action changes something, so a fallen traveller gets none of
    /// them, as [`World::apply`] refuses the fallen. Looking stays free.
    pub fn bag_action(&mut self, action: BagAction) -> Result<(), BagRefusal> {
        if self.fallen() {
            return Err(BagRefusal::Fallen);
        }
        if let BagAction::Identify(id) = action {
            return self.identify(id).map(drop).map_err(refusal);
        }
        if let BagAction::Drop(id) = action {
            self.individuals
                .set_down(self.control.0, id, None, self.tick)?;
            self.refresh_objects();
            return Ok(());
        }
        self.individuals.bag_action(self.control.0, action)
    }

    /// What the traveller can make out on a fallen body, in an open chest or in a sack
    /// within reach. Looking changes nothing; an emptied one answers with no rows.
    pub fn query_loot(&self, source: ObservedId) -> Result<LootView, LootRefusal> {
        if self.fallen() {
            return Err(LootRefusal::Fallen);
        }
        self.individuals.loot(self.control.0, source)
    }

    /// Everything in sight that can be looked into, near or far. None once the traveller has fallen.
    pub fn query_sources(&self) -> Vec<SourceView> {
        if self.fallen() {
            return Vec::new();
        }
        self.individuals.sources(self.control.0)
    }

    /// What lies within the traveller's reach, one row a piece, in the rows a
    /// fallen body shows. The pickup command takes one of them.
    pub fn query_ground(&self) -> Result<LootView, LootRefusal> {
        if self.fallen() {
            return Err(LootRefusal::Fallen);
        }
        Ok(self.individuals.ground(self.control.0))
    }

    /// Every check of [`World::query_loot`] again, then all of the action or
    /// none of it, except that `take_all` leaves behind what does not fit.
    pub fn loot_action(
        &mut self,
        source: ObservedId,
        action: LootAction,
    ) -> Result<(), LootRefusal> {
        if self.fallen() {
            return Err(LootRefusal::Fallen);
        }
        self.individuals
            .loot_action(self.control.0, source, action)?;
        self.refresh_objects();
        Ok(())
    }

    #[cfg(test)]
    pub(super) fn equipment(&self) -> goccha_items::EquipmentProfile {
        self.individuals.equipment(self.control.0)
    }
}
