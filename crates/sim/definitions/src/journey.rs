//! How a journey opens.
use crate::{Bounded, Definition, Version};
#[cfg(feature = "schema")]
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

pub const FILE: &str = "content/journey/start.json";

/// The longest a world runs before its traveller comes: a day.
pub const LONGEST_RUN_MINUTES: u32 = 1440;

/// The time of day at which the traveller of a new journey arrives, on day 1 of month 1 of year 1,
/// for how long the world has run by then, and how many small caves its land has. Only journeys
/// begun after an edit follow it: a saved one keeps its own time and its own caves.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct JourneyStart {
    #[serde(rename = "$schema")]
    pub schema: Link,
    pub version: Version<1>,
    pub start_hour: Bounded<0, 23>,
    pub start_minute: Bounded<0, 59>,
    pub minutes_before: Bounded<0, LONGEST_RUN_MINUTES>,
    /// How far apart the small caves are at least. The nearer, the more there are: about 106 at 78
    /// and about 28 at 150. `null` for none.
    pub cave_spacing_m: Option<Bounded<40, 1000>>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum Link {
    #[serde(rename = "../schemas/journey_start.schema.json")]
    JourneyStart,
}

impl Definition for JourneyStart {}
