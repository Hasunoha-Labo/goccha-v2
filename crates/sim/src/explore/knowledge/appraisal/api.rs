use super::World;
use crate::explore::ObservedId;
use crate::explore::appraisal::{AppraisalRefusal, AppraisalRules, AppraisalView, Learning};

impl World {
    /// Initialize the existing characters once. Reapplying an identical
    /// definition preserves progress, even on a reconstructed world.
    pub fn with_appraisal(mut self, rules: AppraisalRules) -> Result<Self, AppraisalRefusal> {
        self.individuals.init_appraisal(rules)?;
        Ok(self)
    }

    /// Only held items in this observer's namespace can be targeted.
    pub fn appraisal(&self, id: ObservedId) -> Result<AppraisalView, AppraisalRefusal> {
        let observer = self.control.0;
        let target = self.individuals.held_target(observer, id)?;
        self.individuals.appraisal(observer, target, self.tick)
    }

    /// A failed roll is an accepted action with a retry tick.
    pub fn identify(&mut self, id: ObservedId) -> Result<AppraisalView, AppraisalRefusal> {
        self.individuals
            .identify(self.control.0, id, self.seed, self.tick)
    }

    pub fn appraisal_learning(&self) -> Option<Learning> {
        self.individuals
            .read_appraiser(self.control.0, |a| a.learning())
    }

    pub fn learn_arcane_appraiser(&mut self) -> Result<Learning, AppraisalRefusal> {
        let own = self.control.0;
        let able = self.individuals.able(own);
        let able = able.ok_or(AppraisalRefusal::Unavailable)?;
        self.individuals.appraiser_mut(own)?.learn(able)
    }
}

#[cfg(test)]
#[path = "tests.rs"]
mod tests;
