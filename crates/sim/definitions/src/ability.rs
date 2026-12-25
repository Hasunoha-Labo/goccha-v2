//! What people are born able to do, and what a point of it is worth. What equipment or a passing
//! condition adds is not in here: only the ability itself is.
use crate::{Bounded, Definition, Fault, Key, Record, Version, unique};
#[cfg(feature = "schema")]
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

/// The record of the traveller, who has none among the people.
pub const TRAVELLER: &str = "player";

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Abilities {
    #[serde(rename = "$schema")]
    pub schema: Link,
    pub version: Version<1>,
    pub effects: Effects,
    pub records: Vec<Born>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum Link {
    #[serde(rename = "../schemas/abilities.schema.json")]
    Abilities,
}

pub type Ability = Bounded<1, 100>;

/// The same for everybody. What they do to an appraisal is with its rules.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Effects {
    /// The strength that carries `ordinary_load_g`, and the vitality that recovers as fast as
    /// `content/vitals/metabolism.tsv` says. Twice the vitality recovers twice as fast.
    pub ordinary_points: Ability,
    pub ordinary_load_g: Bounded<1, 1_000_000>,
    pub load_per_strength_g: Bounded<1, 100_000>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Born {
    /// A record in `content/people/people.json`, or `player` for the traveller.
    pub id: Key,
    pub strength_points: Ability,
    pub dexterity_points: Ability,
    pub vitality_points: Ability,
    pub perception_points: Ability,
    pub intellect_points: Ability,
}

impl Record for Born {
    fn id(&self) -> &Key {
        &self.id
    }
}

impl Definition for Abilities {
    fn check(&self) -> Result<(), Fault> {
        unique(&self.records)?;
        let Effects {
            ordinary_points,
            ordinary_load_g: load,
            load_per_strength_g: step,
        } = self.effects;
        // The weakest there can be still carries something.
        let most = (ordinary_points.get() - 1) * step.get();
        if most >= load.get() {
            return Err(Fault::new(
                "effects.load_per_strength_g",
                format!(
                    "a strength of 1 would carry nothing: {most} g less than {}",
                    load.get()
                ),
            ));
        }
        Ok(())
    }
}
