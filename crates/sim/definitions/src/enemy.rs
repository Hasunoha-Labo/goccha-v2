//! Creatures that fight the traveller, each with everything that is its own.
use crate::item::{Count, Form, Points, Ticks, Units};
use crate::{Bounded, Definition, Fault, Key, Name, Record, Version, unique};
#[cfg(feature = "schema")]
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Enemies {
    #[serde(rename = "$schema")]
    pub schema: Link,
    pub version: Version<6>,
    pub records: Vec<Enemy>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum Link {
    #[serde(rename = "../schemas/enemies.schema.json")]
    Enemies,
}

/// Lengths are in units, 1024 to a metre, and times in ticks, 64 to a second.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Enemy {
    /// Also names its figure. `player` is taken.
    pub id: Key,
    pub name: Name,
    pub body: Body,
    /// `null` for a body that points at once where it goes.
    pub turning: Option<Turning>,
    pub hp_points: Points,
    /// What a blow has to go through, from the outside in, and what it wears lies over all of it. The
    /// last one is the body itself. At least one.
    pub layers: Vec<Layer>,
    /// `null` for a body that wears nothing.
    pub gear: Option<Gear>,
    /// `null` for a body that is of no use to anyone.
    pub remains: Option<Remains>,
    pub attack: Attack,
    pub pursuit: Pursuit,
    /// `null` for one that never charges.
    pub ram: Option<Ram>,
}

/// Half the width of the traveller, whom every way through the land and the floors has room for.
pub const TRAVELLER_RADIUS_UNITS: u32 = 328;

/// Sixteen metres, longer than anything alive that stands on one place of the land.
pub const MOST_LONGEST_UNITS: u32 = 16 * 1024;

/// How large it is, asked for three things apart. A flyer may be small to a blow and still need
/// room for its wings.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Body {
    /// Half the width it walks with, between walls and up to whom it meets. At most the
    /// traveller's, 328: no way is planned or dug for anyone wider.
    pub walk_radius_units: Bounded<1, TRAVELLER_RADIUS_UNITS>,
    /// Half the width a blow finds. A weapon's reach is given for a body of 328, and is longer or
    /// shorter by the difference. At most a tile, for a blow asks whether the middle is in sight.
    pub struck_radius_units: Bounded<1, 1024>,
    /// The longest side of the body as it is drawn. From how far off it is noticed follows from
    /// this and from nothing else. A client test holds it to the drawn body.
    pub longest_units: Bounded<1, MOST_LONGEST_UNITS>,
    /// Whether it and other solid bodies stand in each other's way. If not, they pass through.
    pub solid: bool,
}

/// How a body comes round to another way.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Turning {
    /// How fast it turns at most.
    pub degrees_per_second: Bounded<45, 6000>,
    /// How fast it takes that up and gives it back.
    pub degrees_per_second_squared: Bounded<90, 60_000>,
}

/// One of the things a body is made of.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Layer {
    /// The id of a material or of a substance.
    pub of: Key,
    /// How deep a blow has to go in it: the thickness of a shell.
    pub depth_hundredths_mm: Bounded<1, 1_000_000>,
}

/// What it wears. Loot may draw another material by the place it lives in.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Gear {
    /// The id of an armor for the body.
    pub item: Key,
    pub material: Key,
}

/// What is found in the body once it has fallen: from `least_count` to `most_count` pieces, settled
/// for each one as the journey begins.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Remains {
    /// The id of a resource, of which one stack holds all the pieces.
    pub item: Key,
    pub least_count: Count,
    pub most_count: Count,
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
    pub contact: Contact,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Pursuit {
    /// How near anyone has to come for it to see them. Everything placed near its post, and every
    /// arrival, is kept this far away.
    pub sight_units: Units,
    /// How far from home it goes for anyone.
    pub territory_units: Units,
    /// How far off it hears what an ordinary ear hears at 1000. 0 for one without ears.
    pub hearing_permille: Bounded<0, 10_000>,
    /// Of the walking speed.
    pub speed_permille: Bounded<1, 1000>,
}

/// The charge at the end of its windup, on the heading it committed to.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Ram {
    /// The nearest and farthest it charges from. Beyond its reach and within its sight.
    pub near_units: Units,
    pub far_units: Units,
    /// At most what a walking body may move at.
    pub speed_mm_per_second: Bounded<1, 43_500>,
    /// The last part of the windup, and less than all of it.
    pub duration_ticks: Ticks,
}

/// What strikes, a horn or a pair of fangs, along the heading it committed to and within its reach.
/// Lengths and widths are to the middle of a body as wide as the traveller.
/// It is `near_half_width_units` to each side up to `near_units` ahead, then narrows to the far one.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Contact {
    pub near_units: Units,
    pub near_half_width_units: Units,
    pub far_units: Units,
    pub far_half_width_units: Units,
}

impl Record for Enemy {
    fn id(&self) -> &Key {
        &self.id
    }
}

impl Definition for Enemies {
    fn check(&self) -> Result<(), Fault> {
        unique(&self.records)?;
        for (i, enemy) in self.records.iter().enumerate() {
            enemy.check(&format!("records[{i}]"))?;
        }
        Ok(())
    }
}

impl Enemy {
    fn check(&self, at: &str) -> Result<(), Fault> {
        let (reach, windup) = (self.attack.reach_units, self.attack.windup_ticks);
        let (sight, contact) = (self.pursuit.sight_units.get(), self.attack.contact);
        let less = |field: &str, small: u32, than: &str, large: u32| match small < large {
            true => Ok(()),
            false => Err(Fault::new(
                format!("{at}.{field}"),
                format!("{small} is not less than {than}, {large}"),
            )),
        };
        let within = |field: &str, small: u32, than: &str, large: u32| match small <= large {
            true => Ok(()),
            false => Err(Fault::new(
                format!("{at}.{field}"),
                format!("{small} is more than {than}, {large}"),
            )),
        };
        if self.layers.is_empty() {
            return Err(Fault::new(format!("{at}.layers"), "a body of nothing"));
        }
        if self.id.as_str() == "player" {
            return Err(Fault::new(format!("{at}.id"), "player is the traveller"));
        }
        if let Some(remains) = &self.remains {
            let (least, most) = (remains.least_count.get(), remains.most_count.get());
            within("remains.least_count", least, "most_count", most)?;
        }
        within(
            "attack.reach_units",
            reach.get(),
            "pursuit.sight_units",
            sight,
        )?;
        // Held off at arm's length, it would never strike. The rest is what whole units may leave
        // between two bodies that touch.
        let held = self.body.walk_radius_units.get() + TRAVELLER_RADIUS_UNITS + 4;
        if self.body.solid && reach.get() < held {
            return Err(Fault::new(
                format!("{at}.attack.reach_units"),
                format!(
                    "{} does not reach the traveller, whom its body stops {held} away",
                    reach.get()
                ),
            ));
        }
        if let Some(ram) = self.ram {
            let (near, far) = (ram.near_units.get(), ram.far_units.get());
            less("attack.reach_units", reach.get(), "ram.near_units", near)?;
            less("ram.near_units", near, "far_units", far)?;
            within("ram.far_units", far, "pursuit.sight_units", sight)?;
            let ticks = ram.duration_ticks.get();
            less(
                "ram.duration_ticks",
                ticks,
                "attack.windup_ticks",
                windup.get(),
            )?;
        }
        let (near, far) = (contact.near_units.get(), contact.far_units.get());
        less("attack.contact.near_units", near, "far_units", far)?;
        within(
            "attack.contact.far_units",
            far,
            "attack.reach_units",
            reach.get(),
        )?;
        let (near, far) = (
            contact.near_half_width_units.get(),
            contact.far_half_width_units.get(),
        );
        within(
            "attack.contact.far_half_width_units",
            far,
            "near_half_width_units",
            near,
        )?;
        within(
            "attack.contact.near_half_width_units",
            near,
            "attack.reach_units",
            reach.get(),
        )
    }
}
