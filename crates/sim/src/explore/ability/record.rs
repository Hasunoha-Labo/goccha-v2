//! What a journey keeps of somebody's abilities: what they were born with. What a point is worth
//! travels once in the header, with the other definitions.
use super::{Abilities, Able};
use goccha_definitions::ability::{Ability, Effects};

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(in crate::explore) struct AbilitiesRecord {
    born: Able,
    // Attached from memory or from the checked header before reconstruction.
    #[serde(skip)]
    effects: Option<Effects>,
}

impl From<Abilities> for AbilitiesRecord {
    fn from(own: Abilities) -> Self {
        Self {
            born: own.born,
            effects: Some(own.effects),
        }
    }
}

impl AbilitiesRecord {
    pub(in crate::explore) fn attach(&mut self, effects: &Effects) {
        self.effects = Some(*effects);
    }

    pub(in crate::explore) fn restore(self) -> Option<Abilities> {
        let Able {
            strength,
            dexterity,
            vitality,
            perception,
            intellect,
        } = self.born;
        let all = [strength, dexterity, vitality, perception, intellect];
        all.iter()
            .all(|&points| Ability::try_from(u32::from(points)).is_ok())
            .then_some(Abilities {
                born: self.born,
                effects: self.effects?,
            })
    }
}
