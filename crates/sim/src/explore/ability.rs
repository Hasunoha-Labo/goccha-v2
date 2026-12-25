//! What a person is able to do, and what that is worth. [`Individuals::able`] is the one place
//! that says how able somebody is now: every rule asks it, and none reads what they were born
//! with. A creature has no abilities, and is what its own definition says.
use super::ecs::Individuals;
use super::identity::PersistentId;
use goccha_definitions::ability::{Born, Effects};
use goccha_definitions::content::Rules;
use goccha_items::Bag;
use goccha_vitals::Pace;

mod record;
pub(super) use record::AbilitiesRecord;

/// Points of each, from 1 to 100.
#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct Able {
    pub strength: u8,
    pub dexterity: u8,
    pub vitality: u8,
    pub perception: u8,
    pub intellect: u8,
}

/// The ECS component: what somebody was born with, which nothing they wear or suffer changes.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) struct Abilities {
    pub(super) born: Able,
    pub(super) effects: Effects,
}

impl Abilities {
    /// None for whoever the content does not know.
    pub(super) fn of(id: &str, content: &Rules) -> Option<Self> {
        let Born {
            id: _,
            strength_points,
            dexterity_points,
            vitality_points,
            perception_points,
            intellect_points,
        } = content.born(id)?;
        let points = |own: &goccha_definitions::ability::Ability| own.get() as u8;
        Some(Self {
            born: Able {
                strength: points(strength_points),
                dexterity: points(dexterity_points),
                vitality: points(vitality_points),
                perception: points(perception_points),
                intellect: points(intellect_points),
            },
            effects: *content.ability_effects(),
        })
    }
}

/// The most somebody of that strength carries.
fn load_g(effects: &Effects, strength: u8) -> u32 {
    let step = effects.load_per_strength_g.get();
    // The definition keeps this above zero at a strength of 1.
    (effects.ordinary_load_g.get() + u32::from(strength) * step)
        - effects.ordinary_points.get() * step
}

impl Individuals {
    /// Gives somebody what the content says `kind` is born with.
    pub(super) fn able_as(&mut self, id: PersistentId, kind: &str, content: &Rules) {
        let own = Abilities::of(kind, content);
        self.give_abilities(id, own.expect("the content knows everybody"));
    }

    /// What somebody carries, or what they would carry it in.
    pub(super) fn bag(&self, id: PersistentId) -> Bag {
        let own = self.read_observer(id, |_, bag| bag.cloned());
        own.unwrap_or_else(|| Bag {
            max_weight_g: self.most_load_g(id),
            ..Bag::default()
        })
    }

    /// What a bag holds, for whoever has no strength of their own.
    pub(super) fn most_load_g(&self, id: PersistentId) -> u32 {
        let own = self.effects(id).zip(self.able(id));
        own.map_or(Bag::default().max_weight_g, |(effects, able)| {
            load_g(&effects, able.strength)
        })
    }

    /// How fast health comes back.
    pub(super) fn recovery(&self, id: PersistentId) -> Pace {
        let own = self.effects(id).zip(self.able(id));
        own.map_or(Pace::ORDINARY, |(effects, able)| Pace {
            points: able.vitality.into(),
            ordinary: effects.ordinary_points.get().try_into().expect("from 1 on"),
        })
    }
}

#[cfg(test)]
impl Individuals {
    /// Has somebody carry `most_g` and no more, with the strength they have.
    pub(super) fn carry_at_most(&mut self, id: PersistentId, most_g: u32) {
        if let Some((mut effects, born)) = self.effects(id).zip(self.able(id)) {
            effects.ordinary_points = u32::from(born.strength).try_into().unwrap();
            effects.ordinary_load_g = most_g.try_into().unwrap();
            self.give_abilities(id, Abilities { born, effects });
        }
        let bag = Bag {
            max_weight_g: most_g,
            ..self.bag(id)
        };
        self.store_bag(id, bag, std::iter::empty());
    }
}
