//! What the bodies of people are and what they can do, whoever they are and whatever they do for a
//! living. A record says nothing of a role, so that one person can differ from the next.
use crate::enemy::{Layer, MOST_LONGEST_UNITS, TRAVELLER_RADIUS_UNITS, Turning};
use crate::item::{Form, Points, Ticks, Units};
use crate::{Bounded, Definition, Fault, Key, Record, Version, unique};
#[cfg(feature = "schema")]
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct People {
    #[serde(rename = "$schema")]
    pub schema: Link,
    pub version: Version<2>,
    pub records: Vec<Person>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum Link {
    #[serde(rename = "../schemas/people.schema.json")]
    People,
}

/// Lengths are in units, 1024 to a metre, and times in ticks, 64 to a second.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Person {
    /// `player` is taken, and so is the id of every enemy: a record names both alike.
    pub id: Key,
    pub body: Body,
    /// `null` for a body that points at once where it goes.
    pub turning: Option<Turning>,
    pub hp_points: Points,
    /// What the body is made of, from the outside in. The last is the body itself.
    pub layers: Vec<Layer>,
    /// The blow without a weapon.
    pub attack: Attack,
    /// How near anyone is noticed who is to be gone for.
    pub sight_units: Units,
    /// Of the walking speed, when after someone.
    pub speed_permille: Bounded<1, 1000>,
}

/// How large it is.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Body {
    /// Half the width it walks with. At most the traveller's, 328: no way is planned or dug for
    /// anyone wider.
    pub walk_radius_units: Bounded<1, TRAVELLER_RADIUS_UNITS>,
    /// Half the width a blow finds. At most a tile, for a blow asks whether the middle is in sight.
    pub struck_radius_units: Bounded<1, 1024>,
    /// The longest side of the body as it is drawn. From how far off it is noticed follows from
    /// this and from nothing else. A client test holds it to the drawn body.
    pub longest_units: Bounded<1, MOST_LONGEST_UNITS>,
    /// Whether they and other solid bodies stand in each other's way. If not, they pass through.
    pub solid: bool,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Attack {
    /// All the force of the blow, of whatever it is made.
    pub power_points: Points,
    pub form: Form,
    /// The id of the material or substance that strikes.
    pub of: Key,
    pub reach_units: Units,
    pub windup_ticks: Ticks,
    pub recovery_ticks: Ticks,
}

impl Record for Person {
    fn id(&self) -> &Key {
        &self.id
    }
}

impl Definition for People {
    fn check(&self) -> Result<(), Fault> {
        unique(&self.records)?;
        for (i, person) in self.records.iter().enumerate() {
            if person.id.as_str() == "player" {
                let at = format!("records[{i}].id");
                return Err(Fault::new(at, "player is the traveller"));
            }
            if person.layers.is_empty() {
                return Err(Fault::new(
                    format!("records[{i}].layers"),
                    "a body of nothing",
                ));
            }
            let (reach, sight) = (person.attack.reach_units.get(), person.sight_units.get());
            if reach > sight {
                return Err(Fault::new(
                    format!("records[{i}].attack.reach_units"),
                    format!("{reach} is more than sight_units, {sight}"),
                ));
            }
            // Held off at arm's length, they would never strike. The rest is what whole units may
            // leave between two bodies that touch.
            let held = person.body.walk_radius_units.get() + TRAVELLER_RADIUS_UNITS + 4;
            if person.body.solid && reach < held {
                return Err(Fault::new(
                    format!("records[{i}].attack.reach_units"),
                    format!("{reach} does not reach whoever their body stops {held} away"),
                ));
            }
        }
        Ok(())
    }
}
