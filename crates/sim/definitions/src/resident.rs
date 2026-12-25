//! People of a settlement.
use crate::{Definition, Fault, Id, Key, Name, Seconds, Version};
#[cfg(feature = "schema")]
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

/// Someone who lives in a town and what they do with a day.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Resident {
    #[serde(rename = "$schema")]
    pub schema: Link,
    pub version: Version<2>,
    /// Tells residents apart, here and in the world made from them.
    pub id: Id,
    pub name: Name,
    /// The record in `content/people/people.json` that says what their body is.
    pub person: Key,
    pub schedule: Schedule,
    /// What they tend to choose in a given situation. Undecided (#211), so the list is empty:
    /// its place is beside the schedule because both say how this person behaves.
    pub tendencies: Vec<Tendency>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum Link {
    #[serde(rename = "../schemas/resident.schema.json")]
    Resident,
}

/// The daily round between home and work, in seconds of play at normal speed. The calendar's day
/// is 8640 of them.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Schedule {
    /// From the start of the day until they leave home. Less than a day.
    pub departure_seconds: Seconds,
    /// How long they stay at work. Less than a day.
    pub dwell_seconds: Seconds,
    /// From one departure to the next.
    pub day_seconds: Seconds,
    /// How long they wait before they try a blocked way again. Less than a day.
    pub retry_seconds: Seconds,
}

/// Empty until the owner decides what a tendency is.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
pub enum Tendency {}

impl Definition for Resident {
    fn check(&self) -> Result<(), Fault> {
        self.schedule.check("schedule")
    }
}

impl Schedule {
    fn check(&self, at: &str) -> Result<(), Fault> {
        let day = self.day_seconds;
        for (name, part) in [
            ("departure_seconds", self.departure_seconds),
            ("dwell_seconds", self.dwell_seconds),
            ("retry_seconds", self.retry_seconds),
        ] {
            if part >= day {
                let (part, day) = (part.get(), day.get());
                return Err(Fault::new(
                    format!("{at}.{name}"),
                    format!("{part} is not less than day_seconds, {day}"),
                ));
            }
        }
        Ok(())
    }
}

/// Someone a hand-made world or a scenario puts at a place, instead of the town's own.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Placement {
    pub id: Id,
    pub name: Name,
    pub position: Point,
    /// `null` for someone who stays where they are.
    pub commute: Option<Commute>,
}

/// A place on the surface, in the world's position units.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Point {
    pub x: i32,
    pub y: i32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Commute {
    pub store: Point,
    pub schedule: Schedule,
}

impl Definition for Placement {
    fn check(&self) -> Result<(), Fault> {
        match &self.commute {
            Some(commute) => commute.schedule.check("commute.schedule"),
            None => Ok(()),
        }
    }
}
