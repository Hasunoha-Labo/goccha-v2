//! What the controlled person knows of themselves: how able they are, and what that and their
//! gear come to now. Each number is what the rule that uses it would take.
use super::World;
use crate::explore::ability::Able;
use crate::explore::time::TICKS_PER_HOUR;
use goccha_items::{GearStats, Slot};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PersonView {
    pub able: Able,
    /// The most they carry, by their strength.
    pub most_load_g: u32,
    /// The health that comes back in an hour, by their vitality. None for a body of no laws.
    pub recovery_per_hour: Option<u32>,
    /// What intellect and perception add to the chance of an appraisal, in percentage points.
    /// None for somebody who appraises nothing.
    pub appraisal: Option<(u32, u32)>,
    /// The blow they would strike and what covers them, as far as they know the pieces.
    pub blow: Option<GearStats>,
    pub cover: Option<GearStats>,
}

impl World {
    /// None for a controlled body that has no abilities.
    pub fn person(&self) -> Option<PersonView> {
        let id = self.control.0;
        let people = &self.individuals;
        let able = people.able(id)?;
        Some(PersonView {
            able,
            most_load_g: people.most_load_g(id),
            recovery_per_hour: people.metabolism(id).map(|body| {
                let pace = people.recovery(id);
                body.laws().recovered_in(TICKS_PER_HOUR, pace)
            }),
            appraisal: people.read_appraiser(id, |own| own.own_points(able)),
            blow: people.counts(id, Slot::Hand),
            cover: people.counts(id, Slot::Body),
        })
    }
}
