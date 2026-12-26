//! Wire adapters for leaf crates. Neither rules crate depends on storage.
use crate::explore::items::inventory::Placement;
use goccha_deeds::Ties;
use goccha_items::{Bag, Catalog, GearKey, Item, Slot, Wear};
use goccha_residents::{Daily, Phase, Round, Routine, Stop};
use serde::{Deserialize, Deserializer, Serialize, Serializer};
use std::num::{NonZeroU32, NonZeroU64};

// In memory a row keeps the original component. On disk gear and supplies
// travel as a definition reference plus their own state: what they have lost and
// the label. Resolve once against the checked runtime catalog before the
// normal reconstruction. Plain pieces, which only a
// hand-made world has, carry everything they are.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub(super) enum ItemRecord {
    Plain {
        name: String,
        grams: u32,
        labelled: bool,
    },
    Equipment {
        revision: NonZeroU32,
        equipment: String,
        material: String,
        wear: WearRecord,
        labelled: bool,
        #[serde(skip)]
        resolved: Option<Item>,
    },
    Supply {
        id: String,
        labelled: bool,
        #[serde(skip)]
        resolved: Option<Item>,
    },
}

/// What a piece has lost of its durability, by what is seen of it.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub(super) struct WearRecord {
    plain: u32,
    cuts: u32,
    holes: u32,
    dents: u32,
    hardest: u32,
}

impl From<Wear> for WearRecord {
    fn from(wear: Wear) -> Self {
        let Wear {
            plain,
            cuts,
            holes,
            dents,
            hardest,
        } = wear;
        Self {
            plain,
            cuts,
            holes,
            dents,
            hardest,
        }
    }
}

impl From<WearRecord> for Wear {
    fn from(wear: WearRecord) -> Self {
        let WearRecord {
            plain,
            cuts,
            holes,
            dents,
            hardest,
        } = wear;
        Self {
            plain,
            cuts,
            holes,
            dents,
            hardest,
        }
    }
}

impl From<Item> for ItemRecord {
    fn from(item: Item) -> Self {
        let labelled = item.labelled();
        if let Some(key) = item.source() {
            return Self::Equipment {
                revision: key.revision,
                equipment: key.equipment.clone(),
                material: key.material.clone(),
                wear: item.wear().expect("gear").into(),
                labelled,
                resolved: Some(item),
            };
        }
        if let Some(id) = item.supply_id() {
            return Self::Supply {
                id: id.into(),
                labelled,
                resolved: Some(item),
            };
        }
        Self::Plain {
            name: item.name.clone(),
            grams: item.weight_g(),
            labelled,
        }
    }
}

impl ItemRecord {
    /// Whether this piece can only be rebuilt from the item definitions.
    pub(super) fn needs_catalog(&self) -> bool {
        !matches!(self, Self::Plain { .. })
    }

    pub(super) fn resolve(&mut self, catalog: Option<&Catalog>) -> Option<()> {
        match self {
            Self::Plain { .. } => {}
            Self::Equipment {
                revision,
                equipment,
                material,
                wear,
                labelled,
                resolved,
            } => {
                let key = GearKey {
                    revision: *revision,
                    equipment: equipment.clone(),
                    material: material.clone(),
                };
                let item = catalog?.resolve(&key).ok()?.with_label(*labelled);
                *resolved = Some(item.with_wear((*wear).into())?);
            }
            Self::Supply {
                id,
                labelled,
                resolved,
            } => *resolved = Some(catalog?.supply(id)?.with_label(*labelled)),
        }
        Some(())
    }

    pub(super) fn into_item(self) -> Option<Item> {
        match self {
            Self::Plain {
                name,
                grams,
                labelled,
            } => (!name.trim().is_empty()).then(|| Item::plain(name, grams).with_label(labelled)),
            Self::Equipment { resolved, .. } | Self::Supply { resolved, .. } => resolved,
        }
    }
}

// Serde remote derives check the external fields and variants at compile time.
// A transparent wrapper lets those derives work inside Option as well.
macro_rules! optional {
    ($module:ident, $ty:ident, $record:literal) => {
        pub(super) mod $module {
            use super::*;

            #[derive(Serialize, Deserialize)]
            struct Value(#[serde(with = $record)] $ty);

            pub fn serialize<S: Serializer>(value: &Option<$ty>, s: S) -> Result<S::Ok, S::Error> {
                value.clone().map(Value).serialize(s)
            }

            pub fn deserialize<'de, D: Deserializer<'de>>(d: D) -> Result<Option<$ty>, D::Error> {
                Ok(Option::<Value>::deserialize(d)?.map(|v| v.0))
            }
        }
    };
}

optional!(bag, Bag, "BagRecord");
optional!(routine, Routine, "RoutineRecord");
optional!(round, Round, "RoundRecord");
optional!(daily, Daily, "DailyRecord");
optional!(placement, Placement, "PlacementRecord");
optional!(ties, Ties, "TiesRecord");

#[derive(Serialize, Deserialize)]
#[serde(remote = "Ties")]
pub(super) struct TiesRecord {
    pub home: Option<u64>,
    pub settlement: Option<u64>,
}

#[derive(Serialize, Deserialize)]
#[serde(remote = "Placement")]
enum PlacementRecord {
    Grid { x: u8, y: u8, rotated: bool },
    Worn(#[serde(with = "SlotRecord")] Slot),
}

#[derive(Serialize, Deserialize)]
#[serde(remote = "Slot")]
pub(super) enum SlotRecord {
    Body,
    Head,
    Hand,
}

#[derive(Serialize, Deserialize)]
#[serde(remote = "Bag")]
struct BagRecord {
    used_slots: u32,
    weight_g: u32,
    max_slots: u32,
    max_weight_g: u32,
}

#[derive(Serialize, Deserialize)]
#[serde(remote = "Routine")]
struct RoutineRecord {
    name: String,
    #[serde(with = "round")]
    round: Option<Round>,
}

type Point = (i32, i32);

#[derive(Serialize, Deserialize)]
#[serde(remote = "Round")]
struct RoundRecord {
    #[serde(with = "stops")]
    stops: Vec<Stop>,
    end: Point,
    #[serde(with = "daily")]
    daily: Option<Daily>,
    retry_ticks: u64,
    at: usize,
    arrived_at: Option<u64>,
    #[serde(with = "PhaseRecord")]
    phase: Phase,
}

#[derive(Serialize, Deserialize)]
#[serde(remote = "Stop")]
struct StopRecord {
    place: Point,
    stay_ticks: u64,
}

mod stops {
    use super::*;

    #[derive(Serialize, Deserialize)]
    struct Value(#[serde(with = "StopRecord")] Stop);

    pub fn serialize<S: Serializer>(stops: &[Stop], s: S) -> Result<S::Ok, S::Error> {
        s.collect_seq(stops.iter().copied().map(Value))
    }

    pub fn deserialize<'de, D: Deserializer<'de>>(d: D) -> Result<Vec<Stop>, D::Error> {
        Ok(Vec::<Value>::deserialize(d)?
            .into_iter()
            .map(|v| v.0)
            .collect())
    }
}

#[derive(Serialize, Deserialize)]
#[serde(remote = "Daily")]
struct DailyRecord {
    departure_tick: u64,
    day_ticks: NonZeroU64,
}

#[derive(Serialize, Deserialize)]
#[serde(remote = "Phase")]
enum PhaseRecord {
    Standing,
    Walking {
        last_position: Point,
        changed_at: u64,
        retried: bool,
    },
    Blocked {
        since: u64,
    },
}

/// A stay that is over is no fault: something may keep someone from leaving in time.
pub(super) fn validate_routine(routine: &Routine, area: &super::Area, tick: u64) -> Option<()> {
    if routine.name.trim().is_empty() {
        return None;
    }
    let Some(r) = &routine.round else {
        return Some(());
    };
    let inside = |(x, y)| area.contains(super::Pos { x, y }.cell());
    let within = r.daily.map_or(u64::MAX, |daily| daily.day_ticks.get());
    let sound = inside(r.end)
        && r.stops
            .iter()
            .all(|s| inside(s.place) && (1..within).contains(&s.stay_ticks))
        && (1..within).contains(&r.retry_ticks)
        && r.daily.is_none_or(|daily| daily.departure_tick > 0)
        && r.at <= r.stops.len()
        && r.arrived_at.is_none_or(|at| at <= tick)
        && match r.phase {
            Phase::Standing => true,
            Phase::Walking {
                last_position,
                changed_at,
                ..
            } => inside(last_position) && changed_at <= tick,
            Phase::Blocked { since } => since <= tick,
        };
    sound.then_some(())
}
