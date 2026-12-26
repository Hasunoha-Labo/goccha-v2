//! Wild animals that live on the land, each driven by its own properties.
use crate::enemy::{Layer, MOST_LONGEST_UNITS, Remains, TRAVELLER_RADIUS_UNITS};
use crate::item::{Form, Points, Units};
use crate::{Bounded, Definition, Fault, Key, Name, Record, Seconds, Version, unique};
#[cfg(feature = "schema")]
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Animals {
    #[serde(rename = "$schema")]
    pub schema: Link,
    pub version: Version<1>,
    pub records: Vec<Animal>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum Link {
    #[serde(rename = "../schemas/animals.schema.json")]
    Animals,
}

/// What a species eats: decides who threatens whom without naming any kind.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(rename_all = "snake_case")]
pub enum Diet {
    Grass,
    Meat,
    Both,
}

impl Diet {
    /// Whether this species eats other kinds of animals.
    pub const fn eats_meat(self) -> bool {
        matches!(self, Self::Meat | Self::Both)
    }

    /// Whether this species grazes with its head down.
    pub const fn grazes(self) -> bool {
        matches!(self, Self::Grass | Self::Both)
    }
}

/// How large an animal's body is, in Pos units (1024 to a metre).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Body {
    /// Half the width it moves with between walls and bodies.
    pub walk_radius_units: Bounded<1, TRAVELLER_RADIUS_UNITS>,
    /// Half the width a blow finds.
    pub struck_radius_units: Bounded<1, 1024>,
    /// Standing height, by which other animals notice it from afar.
    pub height_units: Bounded<1, MOST_LONGEST_UNITS>,
    /// The longest side of the drawn body, by which the traveller notices it.
    pub longest_units: Bounded<1, MOST_LONGEST_UNITS>,
    /// Whether it and other solid bodies stand in each other's way.
    pub solid: bool,
}

/// What an animal strikes with bare-bodied, used to judge danger across species.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Attack {
    pub power_points: Points,
    pub form: Form,
    /// The id of the material or substance that strikes.
    pub of: Key,
}

/// Lengths are in units (1024 to a metre), speeds in mm/s and grip in mm/s².
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Animal {
    /// Also names its body in `client/wildlife/catalog.json`. `player` is taken.
    pub id: Key,
    pub name: Name,
    pub body: Body,
    pub hp_points: Points,
    /// What a blow has to go through, from the outside in. At least one.
    pub layers: Vec<Layer>,
    pub attack: Attack,
    pub diet: Diet,
    /// Danger threshold above which this animal flees from threats.
    pub nerve_points: Bounded<0, 4000>,
    /// How far it sees an upright person of standard height.
    pub sight_units: Units,
    /// Top running speed while breath lasts.
    pub run_mm_per_second: Bounded<1, 43_500>,
    /// Seconds of full-speed running before tiring.
    pub breath_seconds: Seconds,
    /// Maximum velocity change as a single vector (acceleration and turning).
    pub grip_mm_per_second_squared: Bounded<1, 100_000>,
    /// `null` for a body that leaves nothing to take.
    pub remains: Option<Remains>,
}

impl Record for Animal {
    fn id(&self) -> &Key {
        &self.id
    }
}

impl Definition for Animals {
    fn check(&self) -> Result<(), Fault> {
        unique(&self.records)?;
        for (i, animal) in self.records.iter().enumerate() {
            animal.check(&format!("records[{i}]"))?;
        }
        Ok(())
    }
}

impl Animal {
    fn check(&self, at: &str) -> Result<(), Fault> {
        if self.layers.is_empty() {
            return Err(Fault::new(format!("{at}.layers"), "a body of nothing"));
        }
        if self.id.as_str() == "player" {
            return Err(Fault::new(format!("{at}.id"), "player is the traveller"));
        }
        if let Some(remains) = &self.remains {
            let (least, most) = (remains.least_count.get(), remains.most_count.get());
            if least > most {
                return Err(Fault::new(
                    format!("{at}.remains.least_count"),
                    format!("{least} is more than most_count, {most}"),
                ));
            }
        }
        Ok(())
    }
}
