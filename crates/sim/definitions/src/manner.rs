//! How people talk with the body: what each way of saying a thing costs, and which face goes with
//! a feeling. The same for everyone. Nothing stored depends on it.
use crate::material::Percent;
use crate::{Bounded, Definition, Fault, Refusal, Version, read};
#[cfg(feature = "schema")]
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

pub const FILE: &str = "content/people/manners.json";

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Manners {
    #[serde(rename = "$schema")]
    pub schema: Link,
    pub version: Version<1>,
    /// Showing where something is or went.
    pub there: Ways,
    /// Asking the listener for something.
    pub ask: Ways,
    /// Complaining of what happened, by the strongest feeling about it.
    pub anger: Feeling,
    pub fear: Feeling,
    pub loss: Feeling,
    /// Worry about the listener.
    pub care: Feeling,
    pub thanks: Thanks,
    /// From this much of the whole health on, faces are the strong ones and speech is as usual.
    pub strong_from_percent: Percent,
    /// Below this much of the whole health, speech halts.
    pub halting_below_percent: Percent,
}

/// The share of the whole health that each size of one movement takes. The largest one that the
/// health left pays for is made.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Ways {
    pub strong_percent: Bounded<1, 100>,
    pub middling_percent: Bounded<1, 100>,
    pub weak_percent: Bounded<1, 100>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Feeling {
    pub ways: Ways,
    /// While telling what happened.
    pub telling: Faces,
    /// While asking for something.
    pub asking: Faces,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Faces {
    pub strong: Face,
    pub weak: Face,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Thanks {
    /// Whoever has at least this much pity is moved.
    pub moved_from_pity: Bounded<0, 1000>,
    pub moved: Face,
    pub unmoved: Face,
}

/// The figure's own faces that someone awake and talking can wear. `sinister` is left out: the
/// owner does not want it on people.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(rename_all = "snake_case")]
pub enum Face {
    Neutral,
    Alert,
    Focused,
    Angry,
    Fear,
    Smile,
    Happy,
    Tired,
    Surprised,
    Pain,
    Proud,
    Confused,
    Annoyed,
    Sad,
    Relieved,
    Curious,
    Shy,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum Link {
    #[serde(rename = "../schemas/manners.schema.json")]
    Manners,
}

impl Manners {
    pub fn read(text: &str) -> Result<Self, Refusal> {
        read(FILE, text)
    }
}

impl Definition for Manners {
    fn check(&self) -> Result<(), Fault> {
        for (at, ways) in [
            ("there", self.there),
            ("ask", self.ask),
            ("anger.ways", self.anger.ways),
            ("fear.ways", self.fear.ways),
            ("loss.ways", self.loss.ways),
            ("care.ways", self.care.ways),
        ] {
            let not_less = |field: &str, than: &str| {
                Err(Fault::new(
                    format!("{at}.{field}"),
                    format!("not less than {than}"),
                ))
            };
            if ways.middling_percent >= ways.strong_percent {
                return not_less("middling_percent", "strong_percent");
            }
            if ways.weak_percent >= ways.middling_percent {
                return not_less("weak_percent", "middling_percent");
            }
        }
        if self.halting_below_percent > self.strong_from_percent {
            return Err(Fault::new(
                "halting_below_percent",
                "more than strong_from_percent",
            ));
        }
        Ok(())
    }
}
