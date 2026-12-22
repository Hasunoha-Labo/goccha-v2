//! The screen's part of a journey as the client's dictionaries.
//! `camera`: `yaw`, `pitch` (degrees), `distance` (metres) and `look`, the
//! point looked at once the view was slid off the traveller, else null.
//! `hotbar`: `slots`, ten of null (never used), 0 (emptied), an observed
//! handle or the `refill_key` string of a supply, and `removed`, the handles
//! and keys the player took off.
use super::objects::{exact, observed};
use goccha_sim::explore::{CameraView, JourneyView, QuickSlot, QuickSlots, Shortcut};
use godot::prelude::*;

fn shortcut(value: &Variant) -> Option<Shortcut> {
    if let Some(id) = exact(value, VariantType::INT) {
        return observed(id).map(Shortcut::Item);
    }
    let key: GString = exact(value, VariantType::STRING)?;
    Some(Shortcut::Supply(key.to_string()))
}

fn slot(value: &Variant) -> Option<QuickSlot> {
    if value.is_nil() {
        Some(QuickSlot::Free)
    } else if exact(value, VariantType::INT) == Some(0i64) {
        Some(QuickSlot::Emptied)
    } else {
        shortcut(value).map(QuickSlot::Set)
    }
}

/// `None` unless every field is there with its exact type. Whether the world
/// can have such a screen is checked when it is saved.
pub(super) fn read(view: &VarDictionary) -> Option<JourneyView> {
    let part = |key| exact::<VarDictionary>(&view.get(key)?, VariantType::DICTIONARY);
    let (camera, hotbar) = (part("camera")?, part("hotbar")?);
    let number = |key| exact::<f64>(&camera.get(key)?, VariantType::FLOAT);
    let look = camera.get("look")?;
    let list = |key| exact::<VarArray>(&hotbar.get(key)?, VariantType::ARRAY);
    let slots: Vec<_> = list("slots")?
        .iter_shared()
        .map(|value| slot(&value))
        .collect::<Option<_>>()?;
    Some(JourneyView {
        camera: CameraView {
            yaw_degrees: number("yaw")?,
            pitch_degrees: number("pitch")?,
            distance_m: number("distance")?,
            look: if look.is_nil() {
                None
            } else {
                let at: Vector3 = exact(&look, VariantType::VECTOR3)?;
                Some([at.x, at.y, at.z])
            },
        },
        quick: QuickSlots {
            slots: slots.try_into().ok()?,
            removed: list("removed")?
                .iter_shared()
                .map(|value| shortcut(&value))
                .collect::<Option<_>>()?,
        },
    })
}

pub(super) fn show(view: &JourneyView) -> VarDictionary {
    let shown = |shortcut: &Shortcut| match shortcut {
        Shortcut::Item(id) => i64::from(id.0.get()).to_variant(),
        Shortcut::Supply(key) => GString::from(key.as_str()).to_variant(),
    };
    let CameraView {
        yaw_degrees,
        pitch_degrees,
        distance_m,
        look,
    } = view.camera;
    let look = look.map_or(Variant::nil(), |[x, y, z]| {
        Vector3::new(x, y, z).to_variant()
    });
    let slots: VarArray = view
        .quick
        .slots
        .iter()
        .map(|slot| match slot {
            QuickSlot::Free => Variant::nil(),
            QuickSlot::Emptied => 0i64.to_variant(),
            QuickSlot::Set(shortcut) => shown(shortcut),
        })
        .collect();
    let removed: VarArray = view.quick.removed.iter().map(shown).collect();
    vdict! {
        "camera" => &vdict! {
            "yaw" => yaw_degrees,
            "pitch" => pitch_degrees,
            "distance" => distance_m,
            "look" => &look,
        },
        "hotbar" => &vdict! { "slots" => &slots, "removed" => &removed },
    }
}
