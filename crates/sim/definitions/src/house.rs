//! What each kind of building in a settlement is as a whole: how large it may be, how it is
//! divided, how many storeys it has and which fire it needs. A house is composed from these, so
//! no finished plan is written anywhere.
//!
//! Like the kinds of place ([`Places`](crate::place::Places)) these are not among
//! [`Rules`](crate::content::Rules) or [`Content`](crate::content::Content): a save neither names
//! nor holds them.
use crate::content::{one, under};
use crate::{Bounded, Definition, Fault, Key, Refusal, Version, drawable};
#[cfg(feature = "schema")]
use schemars::JsonSchema;
use serde::{Deserialize, Serialize};
use std::path::Path;

pub const FILE: &str = "content/houses/houses.json";

/// A map writes no building longer than this.
const MOST_CELLS: u32 = 16;
/// The least depth of a room between two walls: a partition is written in cells of its own, and
/// floor has to part them from those of the outer wall.
pub const ROOM_CELLS: u32 = 3;

/// A side of a building, from outer face to outer face.
pub type Side = Bounded<4, MOST_CELLS>;
/// A side of what is parted from the main room.
pub type Part = Bounded<ROOM_CELLS, 12>;
pub type Storeys = Bounded<1, 3>;
pub type Visitors = Bounded<0, 1000>;

/// One for each kind, and no other.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Houses {
    #[serde(rename = "$schema")]
    pub schema: Link,
    pub version: Version<1>,
    pub records: Vec<House>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema), schemars(inline))]
pub enum Link {
    #[serde(rename = "../schemas/houses.schema.json")]
    Houses,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(rename_all = "snake_case")]
pub enum Kind {
    House,
    GeneralStore,
    TavernInn,
    TownHall,
    Chapel,
    Smithy,
    Storehouse,
}

impl Kind {
    pub const ALL: [Self; 7] = [
        Self::House,
        Self::GeneralStore,
        Self::TavernInn,
        Self::TownHall,
        Self::Chapel,
        Self::Smithy,
        Self::Storehouse,
    ];
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct House {
    pub kind: Kind,
    /// How many people who do not live or work there come on a day. The more, the nearer to the
    /// square of its town it stands.
    pub visitors_per_day: Visitors,
    /// The uses of `client/exterior/catalog.json` it may look like. One is drawn for each.
    pub exteriors: Vec<Key>,
    /// The main part. One of these is drawn for each.
    pub sizes: Vec<Size>,
    pub storeys: Storeys,
    /// How deep the room at the back is. A house too shallow to keep a room in front of it has
    /// none.
    pub back_room_cells: Option<Part>,
    pub annex: Option<Annex>,
    /// The piece of `client/furniture/catalog.json` that burns under its chimney.
    pub fire: Option<Key>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Size {
    /// Along the street.
    pub width_cells: Side,
    pub depth_cells: Side,
}

/// A part of its own with a wall between.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(rename_all = "snake_case")]
pub enum Annex {
    /// In the middle of the front, with the door.
    Tower(Tower),
    /// Behind one end, as high as the rest.
    Wing(Wing),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Tower {
    pub width_cells: Part,
    pub depth_cells: Part,
    pub storeys: Storeys,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[cfg_attr(feature = "schema", derive(JsonSchema))]
#[serde(deny_unknown_fields)]
pub struct Wing {
    pub width_cells: Part,
    pub depth_cells: Part,
}

impl Houses {
    /// The file under the folder that holds `content/`, read now.
    pub fn open(root: &Path) -> Result<Self, Refusal> {
        one(FILE, &under(root))
    }

    pub fn get(&self, kind: Kind) -> &House {
        let mut records = self.records.iter();
        records.find(|house| house.kind == kind).expect("checked")
    }
}

impl Definition for Houses {
    fn check(&self) -> Result<(), Fault> {
        let kinds: Vec<_> = self.records.iter().map(|house| house.kind).collect();
        drawable("records", "kind", 1, &kinds)?;
        if let Some(kind) = Kind::ALL.iter().find(|kind| !kinds.contains(kind)) {
            return Err(Fault::new("records", format!("{kind:?} is missing")));
        }
        for (i, house) in self.records.iter().enumerate() {
            let within =
                |fault: Fault| Fault::new(format!("records[{i}].{}", fault.field), fault.reason);
            house.check().map_err(within)?;
        }
        Ok(())
    }
}

impl Definition for House {
    /// Whether every size can be built.
    fn check(&self) -> Result<(), Fault> {
        drawable("sizes", "width_cells", 1, &self.sizes)?;
        if self.exteriors.is_empty() {
            return Err(Fault::new("exteriors", "nothing to draw from"));
        }
        let again = |&i: &usize| self.exteriors[..i].contains(&self.exteriors[i]);
        if let Some(i) = (1..self.exteriors.len()).find(again) {
            return Err(Fault::new(format!("exteriors[{i}]"), "given twice"));
        }
        for (i, size) in self.sizes.iter().enumerate() {
            let refused = |reason: String| Err(Fault::new(format!("sizes[{i}]"), reason));
            let (wide, deep) = (size.width_cells.get(), size.depth_cells.get());
            let (part, behind) = match self.annex {
                None => continue,
                Some(Annex::Tower(tower)) => (tower.width_cells.get(), tower.depth_cells.get()),
                Some(Annex::Wing(wing)) => (wing.width_cells.get(), wing.depth_cells.get()),
            };
            // The chimney stands on the ridge above the fire, and with a wing the fire is against the
            // wall towards it: beside the door there, and under a ridge of the wing's own.
            match self.annex {
                Some(Annex::Tower(_)) if self.fire.is_some() => {
                    return refused("no chimney rises beside a tower".into());
                }
                Some(Annex::Wing(_)) if self.fire.is_some() && (part < 4 || 2 * part > wide) => {
                    return refused(format!(
                        "no fire has room before a wing {part} wide on {wide}"
                    ));
                }
                _ => {}
            }
            if deep + behind > MOST_CELLS {
                return refused(format!(
                    "{} deep with its annex, more than {MOST_CELLS}",
                    deep + behind
                ));
            }
            if part >= wide {
                return refused(format!("its annex is {part} wide, not less than {wide}"));
            }
            if let Some(Annex::Tower(tower)) = self.annex {
                if (wide - part) % 2 != 0 {
                    return refused(format!("a tower {part} wide has no middle on {wide}"));
                }
                if tower.storeys < self.storeys {
                    return refused("its tower is lower than the rest".into());
                }
            }
        }
        Ok(())
    }
}
