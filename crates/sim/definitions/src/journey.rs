//! How a journey opens.
use crate::{Bounded, Definition, Version};
#[cfg(feature = "schema")]
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

pub const FILE: &str = "content/journey/start.json";

/// The time of day at which a new journey begins, on day 1 of month 1 of year 1. Only journeys
/// begun after an edit follow it: a saved one keeps its own time.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct JourneyStart {
    #[serde(rename = "$schema")]
    pub schema: Link,
    pub version: Version<1>,
    pub start_hour: Bounded<0, 23>,
    pub start_minute: Bounded<0, 59>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum Link {
    #[serde(rename = "../schemas/journey_start.schema.json")]
    JourneyStart,
}

impl Definition for JourneyStart {}
