//! A hand cart holds goods as a chest or a sack does, is always open and stays when it is empty
//! (#115). It is in nobody's way and has no motion of its own: whoever pulls it draws it along.
use super::identity::PersistentId;
use super::observation::Eye;
use super::spatial::Plane;
use super::step::{Seen, Sighting};
use super::{CartView, MoveIntent, ObservedId, Pos, UNITS_PER_TILE, Velocity};

/// From here it can be searched: beside it, as with a chest.
pub(super) const CART_REACH: i32 = super::chest::CHEST_REACH;
/// Never further than this from whoever pulls it: the shafts are in their hands.
pub(super) const DRAWN_WITHIN: i32 = UNITS_PER_TILE * 5 / 8;
const OWN_WEIGHT_G: u64 = 20_000;
/// Pulling this much, cart and goods, one goes half as fast.
const HALVING_WEIGHT_G: u64 = 100_000;

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(super) struct Cart {
    /// Where its shafts point: towards whoever drew it last.
    pub heading: MoveIntent,
}

/// The component of a cart that this one pulls.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) struct Drawn(pub PersistentId);

/// All that shows from outside, never whether anything is in it.
#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(crate) struct CartLook {
    pub heading: MoveIntent,
    pub pulled: bool,
}

impl Cart {
    pub(super) fn seen(self, eye: &Eye<'_>, at: Pos, plane: Plane, pulled: bool) -> Option<Seen> {
        let mut seen = eye.sighting(at, plane, CART_REACH, "", Velocity::default())?;
        seen.moves = pulled;
        let heading = self.heading;
        Some(Seen::Cart(seen, CartLook { heading, pulled }))
    }
}

pub(super) fn view(id: ObservedId, seen: &Sighting, look: CartLook) -> CartView {
    CartView {
        observed_id: id,
        position: seen.position,
        heading: look.heading,
        pulled: look.pulled,
        visible: seen.visible,
        last_seen_tick: seen.last_seen_tick,
    }
}

/// What is left of a walking speed for one who pulls these goods. Never nothing.
pub(super) fn slowed(speed_mm_per_second: i64, goods_g: u64) -> i64 {
    let load = i128::from(HALVING_WEIGHT_G + OWN_WEIGHT_G + goods_g);
    let slow = i128::from(speed_mm_per_second) * i128::from(HALVING_WEIGHT_G) / load;
    (slow as i64).max(1)
}
