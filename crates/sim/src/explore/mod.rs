//! Realtime exploration with public terrain and separate observations of
//! what the player character has perceived.

// Count cell probes, scans, bulk initializations and copied records in tests.
macro_rules! work {
    ($n:expr) => {
        #[cfg(test)]
        crate::explore::tests::budget::WORK.with(|total| total.set(total.get() + $n))
    };
}

// Keep the original probe budget separate from sight sort comparisons,
// directory/record initialization, delta copies and vector growth.
macro_rules! overhead {
    ($n:expr) => {
        #[cfg(test)]
        crate::explore::tests::budget::OVERHEAD.with(|total| total.set(total.get() + $n))
    };
}

// Charge the existing elements that a growing push may have to move.
macro_rules! growth {
    ($v:expr) => {
        #[cfg(test)]
        if $v.len() == $v.capacity() {
            overhead!($v.len());
        }
    };
}

// Meter repeated-element allocations at the call site, including new ones
// added later. Leave literal lists and all non-test builds alone.
#[cfg(test)]
macro_rules! vec {
    ($value:expr; $n:expr) => {{
        let values = std::vec![$value; $n];
        work!(values.len());
        values
    }};
    ($($items:tt)*) => { std::vec![$($items)*] };
}

mod ability;
mod area;
mod cart;
mod chest;
mod content;
mod dungeon;
mod ecs;
mod edited_map;
pub mod fixture;
pub mod house;
mod identity;
mod knowledge;
pub mod manner;
mod motion;
mod noticing;
mod observation;
mod sack;
mod shed;
mod spatial;
mod surface;
mod thing;
mod time;
mod trade;
mod travel;
mod world;

// Domain registration and the dynamic observation contract.
mod items;
mod protocol;
mod residents;
mod step;

pub use ability::Able;
pub use content::{WeaponKind, catalog, departure, supply_name, weapons};
pub use dungeon::{Dungeons, Masonry, Steps, Stone, WalkSteps};
pub use edited_map::{MapRefusal, map_land};
pub use goccha_deeds as deeds;
pub use goccha_definitions as definitions;
pub use goccha_definitions::content::{Change, Content, Kind, Rules};
pub use goccha_definitions::{Fault, Refusal, look::Looks, resident, taking::Taking};
pub use goccha_items::{COLUMNS as BAG_COLUMNS, ROWS as BAG_ROWS};
pub use goccha_map as map;
pub use goccha_vitals::{Load as BurdenTier, Tier as HungerTier};
pub use protocol::{
    BagAction, BagRefusal, BagView, CarriedItem, CartView, ChestView, Condition, Durability,
    GearStats, ItemAction, ItemView, LootAction, LootItem, LootRefusal, LootVerb, LootView,
    Objects, ObservedId, PickupRefusal, Query, ResidentView, SackView, Slot, SourceView,
    target_cell,
};
pub use residents::{Calling, PersonLook};
pub use shed::{Shed, sheds};
pub use step::DefinitionError;
pub use thing::ThingView;
pub use trade::{TRADE_REACH, Terms, TradeAction, TradeRefusal, TradeRow, TradeView};
pub use world::animal::AnimalAct;
pub use world::combat::{CombatantKind, CombatantView, Cue, Outside, Phase, Pose, Tell};
pub use world::person::PersonView;
pub use world::rescue::{Defeat, FallCause, Refuge, RescueRefusal};
pub use world::sound::{Reach, ground_rings};
pub use world::under_way::{Given, UnderWay};
pub use world::vitals::VitalsView;
#[cfg(any(test, feature = "audit"))]
pub use {
    ecs::audit::Flaw,
    world::audit::{Audit, Breach, Lifecycle, Permit},
};

pub use area::{
    Area, AreaError, Cell, Corners, ELEVATION_UNITS_PER_STEP, EntityId, EntityKind, Feature,
    Ground, MAX_AREA_SIDE, MAX_HEIGHT_STEPS, MILLIMETRES_PER_HEIGHT_STEP, MILLIMETRES_PER_TILE,
    Place, Pos, SLOPE_LIMIT_STEPS, Terrain, Tile, UNITS_PER_TILE,
};
pub use knowledge::appraisal;
pub use knowledge::{BuildingView, EntityView, FAR_SIGHT_RADIUS, LandView, SIGHT_RADIUS};
pub use motion::{BODY_RADIUS_UNITS, MOVE_FULL, MoveIntent, Velocity};
pub use noticing::{building as noticed_building, sizes as noticed_sizes};
pub use surface::{
    BuildingRole, Chain, Climate, Crossing, EntranceKind, Leads, Livelihood, OLD_MINUTES,
    OLD_SIGHT_M, OldBank, OldKind, RegionError, RegionInput, Resource, Settlement, SiteRole,
    SurfaceTuning,
};
pub use time::{
    CalendarTime, MAX_TICKS_PER_ADVANCE, Start, TICK_MICROS, TICKS_PER_SECOND, TimeScale,
};
pub use world::{
    CameraView, Command, Definitions, Event, Floor, JourneyView, Observation, PlayerView,
    QuickSlot, QuickSlots, Rejected, STAIRS_REACH, SaveError, Shortcut, Stair,
    WALK_MILLIMETRES_PER_SECOND, World,
};

#[cfg(test)]
mod tests;
