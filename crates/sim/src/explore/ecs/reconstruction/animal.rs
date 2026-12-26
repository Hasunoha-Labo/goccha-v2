//! Wire form of one wild animal component.
use super::*;
use crate::explore::world::animal::{Animal, AnimalAct, AnimalLaw, Threat};
use crate::explore::world::combat::Laws;
use serde::{Deserialize, Serialize};
use std::sync::Arc;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub(in crate::explore) struct AnimalRecord {
    species: String,
    #[serde(skip)]
    law: Option<Arc<AnimalLaw>>,
    number: u32,
    home: Pos,
    act: AnimalAct,
    act_end_tick: u64,
    breath: u32,
    fleeing: bool,
    jink_dir: i8,
    jink_end_tick: u64,
    last_seen_tick: u64,
    last_threat: Option<Threat>,
    next_think_tick: u64,
}

impl From<Animal> for AnimalRecord {
    fn from(animal: Animal) -> Self {
        let Animal {
            law,
            number,
            home,
            act,
            act_end_tick,
            breath,
            fleeing,
            jink_dir,
            jink_end_tick,
            last_seen_tick,
            last_threat,
            next_think_tick,
        } = animal;
        Self {
            species: law.id().into(),
            law: Some(law),
            number,
            home,
            act,
            act_end_tick,
            breath,
            fleeing,
            jink_dir,
            jink_end_tick,
            last_seen_tick,
            last_threat,
            next_think_tick,
        }
    }
}

impl AnimalRecord {
    pub(super) fn resolve(&mut self, laws: &Laws) -> Option<()> {
        self.law = Some(laws.animal_law(&self.species)?);
        Some(())
    }

    pub(super) fn restore(self, area: &Area, tick: u64, alive: bool) -> Option<Animal> {
        let Self {
            species: _,
            law,
            number,
            home,
            act,
            act_end_tick,
            breath,
            fleeing,
            jink_dir,
            jink_end_tick,
            last_seen_tick,
            last_threat,
            next_think_tick,
        } = self;
        let animal = Animal {
            law: law?,
            number,
            home,
            act,
            act_end_tick,
            breath,
            fleeing,
            jink_dir,
            jink_end_tick,
            last_seen_tick,
            last_threat,
            next_think_tick,
        };
        animal.valid(area, tick, alive).then_some(animal)
    }
}
