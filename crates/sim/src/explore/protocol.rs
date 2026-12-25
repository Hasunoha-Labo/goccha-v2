//! Dynamic objects have a separate observer-local namespace from static places.
use super::{Pos, Pose, Velocity};
use std::num::NonZeroU32;

pub use goccha_items::{Condition, Durability, GearStats, Refusal as PickupRefusal, Slot};

#[derive(
    Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, serde::Serialize, serde::Deserialize,
)]
pub struct ObservedId(pub NonZeroU32);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
/// A read-only prediction at the current instant. Rules receive shared
/// inputs, and only an item decision can authorize an inventory effect.
///
/// ```compile_fail,E0594
/// fn overwrite(input: goccha_items::Pickup<'_>) {
///     input.bag.weight_g = 0;
/// }
/// ```
/// ```compile_fail,E0594
/// fn overwrite(input: goccha_residents::Turn<'_>) {
///     input.routine.round = None;
/// }
/// ```
/// ```compile_fail,E0308
/// fn forge(change: goccha_residents::Decision) -> goccha_items::Transfer {
///     change
/// }
/// ```
pub enum Query {
    Attack(ObservedId),
    UseStairs,
    PickUp(ObservedId),
    /// The same for a piece in sight wherever it lies, as far as the traveller can tell: the weight
    /// and the shape of one they do not recognize show only within reach.
    Carry(ObservedId),
    /// Whether this chest would open.
    Open(ObservedId),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ItemView {
    pub observed_id: ObservedId,
    pub name: String,
    /// Type-level visual key, never the material or the observer's private
    /// knowledge: "sword", "whetstone", "stone_chunk", "silver_ring". Empty if unknown.
    pub appearance: String,
    /// The id of what identified gear is made of, as its bag row has it.
    pub material: Option<String>,
    /// What is left of identified gear, as its bag row has it.
    pub durability: Option<Durability>,
    pub position: Pos,
    pub visible: bool,
    pub last_seen_tick: u64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ResidentView {
    pub observed_id: ObservedId,
    pub name: String,
    pub position: Pos,
    pub velocity: Velocity,
    pub visible: bool,
    pub last_seen_tick: u64,
    /// Only while in view.
    pub look: Option<super::PersonLook>,
    /// Only while in view, and of someone with a body.
    pub pose: Option<Pose>,
}

/// A chest as it was last seen. What is in it is [`World::query_loot`]'s to
/// tell, once it is open: from outside all are alike.
///
/// [`World::query_loot`]: super::World::query_loot
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ChestView {
    pub observed_id: ObservedId,
    pub position: Pos,
    /// The neighbouring cell its lock looks at, as a step from its own.
    pub facing: (i8, i8),
    pub opened: bool,
    /// Whether nobody can walk over its cell.
    pub blocks: bool,
    pub visible: bool,
    pub last_seen_tick: u64,
}

/// A sack of what a fallen traveller left, where it was last seen. What is in it is
/// [`World::query_loot`]'s to show, within reach alone.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SackView {
    pub observed_id: ObservedId,
    pub position: Pos,
    pub visible: bool,
    pub last_seen_tick: u64,
}

/// A hand cart as it was last seen. What is in it is [`World::query_loot`]'s to show, within reach
/// and while nobody pulls it: from outside a full one and an empty one are alike.
///
/// [`World::query_loot`]: super::World::query_loot
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CartView {
    pub observed_id: ObservedId,
    pub position: Pos,
    /// Where its shafts point.
    pub heading: super::MoveIntent,
    /// Somebody has the shafts in their hands.
    pub pulled: bool,
    pub visible: bool,
    pub last_seen_tick: u64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CarriedItem {
    pub observed_id: ObservedId,
    pub name: String,
    pub weight_g: u32,
    pub count: u32,
    pub slot: &'static str,
    pub equipped: bool,
    pub identified: bool,
    pub description: String,
    /// For comparing pieces of one slot without reading `description`: what counts with it on
    /// now, so for a broken piece the bare hand's blow or no protection, while `description`
    /// keeps what it gives once mended. `None` for everything this observer has not
    /// identified, whatever its state, for what is not worn gear, and for a broken weapon in a
    /// world without fighting.
    pub gear_stats: Option<GearStats>,
    /// How much wear gear has left in it. `None` for everything this observer has not
    /// identified and for what is not gear.
    pub durability: Option<Durability>,
    /// The kind of a labelled supply: the next piece with this key can take the
    /// place of the last one. `None` says only that nothing can, never why. The
    /// key is the row's own `appearance`, so it tells nothing new.
    pub refill_key: Option<String>,
    /// The observer's own failed attempt allows no retry before this tick.
    pub retry_tick: Option<u64>,
    pub appearance: String,
    /// The id of what identified gear is made of, broken or not. `None` for everything this
    /// observer has not identified and for what is not gear.
    pub material: Option<String>,
    pub actions: Vec<ItemAction>,
    pub x: i32,
    pub y: i32,
    pub width: u8,
    pub height: u8,
    pub rotated: bool,
}

/// What a row offers to this observer now. The only codes the bridge accepts
/// for a row; whole-bag codes are [`BagAction::BAG_CODES`].
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ItemAction {
    Equip,
    Unequip,
    Use,
    Move,
    Rotate,
    Identify,
    IdentifyScroll,
    /// With a repair kit from the bag, which is used up.
    Repair,
    /// Set down at the carrier's feet, as the same piece (v1 足元に置く).
    Drop,
}

impl ItemAction {
    pub const ALL: [Self; 9] = [
        Self::Equip,
        Self::Unequip,
        Self::Use,
        Self::Move,
        Self::Rotate,
        Self::Identify,
        Self::IdentifyScroll,
        Self::Repair,
        Self::Drop,
    ];

    pub fn code(self) -> &'static str {
        match self {
            Self::Equip => "equip",
            Self::Unequip => "unequip",
            Self::Use => "use",
            Self::Move => "move",
            Self::Rotate => "rotate",
            Self::Identify => "identify",
            Self::IdentifyScroll => "identify_scroll",
            Self::Repair => "repair",
            Self::Drop => "drop",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BagAction {
    Equip(ObservedId),
    Unequip(ObservedId),
    Use(ObservedId),
    Move(ObservedId, u8, u8),
    Rotate(ObservedId),
    Pack,
    SortWeight,
    Identify(ObservedId),
    IdentifyScroll(ObservedId),
    /// The gear, not the kit.
    Repair(ObservedId),
    Drop(ObservedId),
}

impl BagAction {
    pub const BAG_CODES: [&'static str; 2] = ["pack", "sort_weight"];

    /// The single parser for commands from outside. A row action needs a
    /// nonzero observer-local id, a whole-bag action exactly 0, and only
    /// `move` takes a cell; every other combination is no command at all.
    pub fn parse(id: i64, code: &str, x: i64, y: i64) -> Option<Self> {
        let cell = |v: i64| u8::try_from(v).ok();
        let none = x == -1 && y == -1;
        if id == 0 {
            return match code {
                "pack" if none => Some(Self::Pack),
                "sort_weight" if none => Some(Self::SortWeight),
                _ => None,
            };
        }
        let id = ObservedId(u32::try_from(id).ok()?.try_into().ok()?);
        let action = *ItemAction::ALL.iter().find(|a| a.code() == code)?;
        if action == ItemAction::Move {
            return Some(Self::Move(id, cell(x)?, cell(y)?));
        }
        none.then_some(match action {
            ItemAction::Equip => Self::Equip(id),
            ItemAction::Unequip => Self::Unequip(id),
            ItemAction::Use => Self::Use(id),
            ItemAction::Rotate => Self::Rotate(id),
            ItemAction::Identify => Self::Identify(id),
            ItemAction::IdentifyScroll => Self::IdentifyScroll(id),
            ItemAction::Repair => Self::Repair(id),
            ItemAction::Drop => Self::Drop(id),
            ItemAction::Move => unreachable!(),
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BagRefusal {
    /// The traveller has fallen and can no longer handle anything.
    Fallen,
    Unavailable,
    NoSpace,
    NoEffect,
    /// This observer already knows the piece. Nothing was spent.
    Known,
    NoScroll,
    NoKit,
    /// The observer's own retry tick.
    Cooldown(u64),
}

impl BagRefusal {
    pub const CODES: [&'static str; 8] = [
        "fallen",
        "unavailable",
        "no_space",
        "no_effect",
        "known",
        "no_scroll",
        "no_kit",
        "cooldown",
    ];

    pub fn code(self) -> &'static str {
        match self {
            Self::Fallen => "fallen",
            Self::Unavailable => "unavailable",
            Self::NoSpace => "no_space",
            Self::NoEffect => "no_effect",
            Self::Known => "known",
            Self::NoScroll => "no_scroll",
            Self::NoKit => "no_kit",
            Self::Cooldown(_) => "cooldown",
        }
    }
}

/// What one row on a fallen body, in a chest, a sack or a cart offers. `take` moves the whole row.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LootVerb {
    Take,
    TakeEquip,
    TakeUse,
}

impl LootVerb {
    pub const ALL: [Self; 3] = [Self::Take, Self::TakeEquip, Self::TakeUse];

    pub fn code(self) -> &'static str {
        match self {
            Self::Take => "take",
            Self::TakeEquip => "take_equip",
            Self::TakeUse => "take_use",
        }
    }
}

/// The bag cell a taking command from outside may name: `Some(None)` for
/// -1, -1, which names none, and `None` for what is no cell at all.
pub fn target_cell(x: i64, y: i64) -> Option<Option<(u8, u8)>> {
    if (x, y) == (-1, -1) {
        return Some(None);
    }
    Some(Some((u8::try_from(x).ok()?, u8::try_from(y).ok()?)))
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LootAction {
    Row(ObservedId, LootVerb),
    /// `take` into that cell of the bag (column, row) or onto the stack there,
    /// the whole row or nothing.
    TakeTo(ObservedId, u8, u8),
    TakeAll,
}

impl LootAction {
    pub const ALL_CODE: &'static str = "take_all";

    /// The single parser for commands from outside: a row verb needs a nonzero
    /// observer-local id and `take_all` exactly 0. Only `take` may name a cell.
    pub fn parse(id: i64, code: &str, x: i64, y: i64) -> Option<Self> {
        let at = target_cell(x, y)?;
        if id == 0 {
            return (code == Self::ALL_CODE && at.is_none()).then_some(Self::TakeAll);
        }
        let id = ObservedId(u32::try_from(id).ok()?.try_into().ok()?);
        let verb = *LootVerb::ALL.iter().find(|v| v.code() == code)?;
        match at {
            None => Some(Self::Row(id, verb)),
            Some((x, y)) => (verb == LootVerb::Take).then_some(Self::TakeTo(id, x, y)),
        }
    }
}

/// One row on a fallen body, in a chest, a sack or a cart: `item` exactly as its bag row would show
/// it to this observer, but with no bag actions, cell or wearer, and `actions`
/// instead.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LootItem {
    pub item: CarriedItem,
    pub actions: Vec<LootVerb>,
}

/// What a fallen body, an open chest, a sack or a cart shows this observer now.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LootView {
    pub items: Vec<LootItem>,
    /// Why `take_all` would take nothing now, as trying it would answer.
    pub take_all_blocked: Option<LootRefusal>,
}

/// Something in sight that holds goods and can be looked into, whatever it is: a fallen body, a
/// chest, a sack, or a cart that nobody pulls. Whether anything is in it is not told.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SourceView {
    pub observed_id: ObservedId,
    pub position: Pos,
    /// The neighbouring cell from which it is opened, as a step from its own, if it has such a side.
    pub faces: Option<(i8, i8)>,
    /// False for what has to be opened before anything in it shows.
    pub opened: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LootRefusal {
    /// The traveller has fallen and can no longer handle anything.
    Fallen,
    /// No such fallen body, chest, sack or cart in sight, or no such piece or action on it.
    Unavailable,
    OutOfReach,
    /// A chest nobody has opened yet. It says nothing of what is in it.
    Closed,
    /// A cart that somebody pulls. It says nothing of what is in it.
    Pulled,
    NoSpace,
    TooHeavy,
    NoEffect,
}

impl LootRefusal {
    pub const CODES: [&'static str; 8] = [
        "fallen",
        "unavailable",
        "out_of_reach",
        "closed",
        "pulled",
        "no_space",
        "too_heavy",
        "no_effect",
    ];

    pub fn code(self) -> &'static str {
        match self {
            Self::Fallen => "fallen",
            Self::Unavailable => "unavailable",
            Self::OutOfReach => "out_of_reach",
            Self::Closed => "closed",
            Self::Pulled => "pulled",
            Self::NoSpace => "no_space",
            Self::TooHeavy => "too_heavy",
            Self::NoEffect => "no_effect",
        }
    }
}

impl From<BagRefusal> for LootRefusal {
    fn from(refusal: BagRefusal) -> Self {
        match refusal {
            BagRefusal::Fallen => Self::Fallen,
            BagRefusal::NoSpace => Self::NoSpace,
            BagRefusal::NoEffect => Self::NoEffect,
            // No loot action appraises or repairs anything.
            BagRefusal::Unavailable
            | BagRefusal::Known
            | BagRefusal::NoScroll
            | BagRefusal::NoKit
            | BagRefusal::Cooldown(_) => Self::Unavailable,
        }
    }
}

impl From<PickupRefusal> for LootRefusal {
    fn from(refusal: PickupRefusal) -> Self {
        match refusal {
            PickupRefusal::Unavailable => Self::Unavailable,
            PickupRefusal::OutOfReach => Self::OutOfReach,
            PickupRefusal::TooHeavy => Self::TooHeavy,
            PickupRefusal::NoSpace => Self::NoSpace,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BagView {
    pub items: Vec<CarriedItem>,
    pub used_slots: u32,
    pub max_slots: u32,
    pub weight_g: u32,
    pub max_weight_g: u32,
}

impl Default for BagView {
    fn default() -> Self {
        // The ECS attaches a bag only on the first successful pickup.
        super::items::bag_view(&goccha_items::Bag::default(), Vec::new())
    }
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Objects {
    pub combatants: Vec<super::CombatantView>,
    pub items: Vec<ItemView>,
    pub residents: Vec<ResidentView>,
    pub chests: Vec<ChestView>,
    pub sacks: Vec<SackView>,
    pub carts: Vec<CartView>,
    pub bag: BagView,
}
