//! What the player's screen was set to: the camera and the quick slots. It
//! travels in the journey file beside the world, so both come back from the
//! same moment. `World` never holds it, so no rule can read it.
use crate::explore::{ObservedId, World};
use goccha_items::Catalog;
use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;

/// Nobody turns or pans this far by hand; beyond it a float has no sense of
/// place. Degrees for the yaw, metres for the point looked at.
const FARTHEST: f64 = 1e9;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct JourneyView {
    pub camera: CameraView,
    pub quick: QuickSlots,
}

/// Exact, so that a key still held after the load means the same direction.
/// How far the controls tilt and zoom is the camera's own rule.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct CameraView {
    pub yaw_degrees: f64,
    pub pitch_degrees: f64,
    pub distance_m: f64,
    /// The point looked at once the view was slid off the traveller. `None`
    /// travels along.
    pub look: Option<[f32; 3]>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct QuickSlots {
    pub slots: [QuickSlot; Self::COUNT],
    /// Taken off by hand, so never put back on its own.
    pub removed: Vec<Shortcut>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub enum QuickSlot {
    /// Never used. Only such a slot takes a new item on its own.
    #[default]
    Free,
    /// Cleared by hand, or its item is gone for good.
    Emptied,
    Set(Shortcut),
}

/// What a slot stands for.
#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
pub enum Shortcut {
    /// One carried piece, by the controlled character's own handle.
    Item(ObservedId),
    /// Every carried supply with this `CarriedItem::refill_key`. With none
    /// left it waits for the next one, so no handle outlives its item.
    Supply(String),
}

impl QuickSlots {
    pub const COUNT: usize = 10;

    fn shortcuts(&self) -> impl Iterator<Item = &Shortcut> {
        let set = self.slots.iter().filter_map(|slot| match slot {
            QuickSlot::Set(shortcut) => Some(shortcut),
            QuickSlot::Free | QuickSlot::Emptied => None,
        });
        set.chain(&self.removed)
    }
}

impl JourneyView {
    /// Whether this can be the screen of `world`, whose items `catalog` defines.
    pub(super) fn fits(&self, world: &World, catalog: Option<&Catalog>) -> bool {
        self.camera.valid() && self.quick.fits(world, catalog)
    }

    /// A supply may be waited for when the world holds none, so the record
    /// itself then needs the item definitions.
    pub(super) fn needs_catalog(&self) -> bool {
        self.quick
            .shortcuts()
            .any(|s| matches!(s, Shortcut::Supply(_)))
    }
}

impl CameraView {
    // Comparisons are false for NaN.
    fn valid(&self) -> bool {
        self.yaw_degrees.abs() <= FARTHEST
            && self.pitch_degrees.abs() <= 90.0
            && self.distance_m > 0.0
            && self.distance_m <= FARTHEST
            && self
                .look
                .is_none_or(|at| at.iter().all(|v| f64::from(v.abs()) <= FARTHEST))
    }
}

impl QuickSlots {
    /// Every shortcut has one place here. A handle names one thing the
    /// controlled character carries now that has no kind to go by.
    fn fits(&self, world: &World, catalog: Option<&Catalog>) -> bool {
        let bag = world.objects().bag.items;
        let mut seen = BTreeSet::new();
        self.shortcuts().all(|shortcut| {
            seen.insert(shortcut)
                && match shortcut {
                    Shortcut::Item(id) => bag
                        .iter()
                        .any(|row| row.observed_id == *id && row.refill_key.is_none()),
                    Shortcut::Supply(key) => catalog
                        .and_then(|c| c.supply(key))
                        .is_some_and(|item| item.effect().is_some()),
                }
        })
    }
}
