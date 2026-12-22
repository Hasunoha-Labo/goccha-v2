//! Resolve local handles to the carrier's actual individuals. Plan every
//! rearrangement on copies; publish only a complete, legal placement.
//! What a row shows comes from one fact: whether this observer knows the item.
//! Its weight alone is felt without knowing it, so that is always the real one.
use crate::explore::{
    BagAction, BagRefusal, CarriedItem, Condition, ItemAction, LootRefusal, ObservedId,
    PickupRefusal,
    appraisal::{AppraisalRefusal, KnowledgeSource},
    ecs::Individuals,
    identity::PersistentId,
    step::{Seen, Sightings},
    trade::Prices,
};
use BagRefusal::{Known, NoEffect, NoKit, NoScroll, NoSpace, Unavailable};
use goccha_definitions::content::Rules;
use goccha_items::{Bag, Effect, EquipmentProfile, GearStats, Item, Pickup, Slot, Transfer, Units};
use std::cmp::Reverse;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(in crate::explore) enum Placement {
    Grid { x: u8, y: u8, rotated: bool },
    Worn(Slot),
}

impl Placement {
    /// For a piece whose real cell is still to be decided.
    pub(in crate::explore) const CORNER: Self = Self::Grid {
        x: 0,
        y: 0,
        rotated: false,
    };
}

pub(super) struct Stack {
    pub(super) members: Vec<(ObservedId, PersistentId)>,
    pub(super) item: Item,
    pub(super) place: Placement,
    // Labelled items are known to everyone. Only singletons can be unknown.
    pub(super) known: bool,
}

/// What the observer can do to a piece with what is in the bag, read at the current tick, and
/// what a hand does without one.
#[derive(Clone, Copy, Default)]
pub(super) struct Means {
    appraiser: bool,
    scroll: bool,
    /// How far the best repair kit repairs.
    kit: Option<u16>,
    retry: Option<u64>,
    bare: Option<GearStats>,
}

/// A planned change to one carrier, worked out on copies of the stacks.
pub(super) struct Change {
    stacks: Vec<Stack>,
    bag: Bag,
    spent: Option<(ObservedId, PersistentId)>,
    reveal: Option<PersistentId>,
}

const UNITS: Units = Units {
    units_per_tile: crate::explore::UNITS_PER_TILE,
    millimetres_per_tile: crate::explore::MILLIMETRES_PER_TILE,
    ticks_per_second: crate::explore::TICKS_PER_SECOND,
};

fn scroll(item: &Item) -> bool {
    item.labelled() && item.effect() == Some(Effect::Identify)
}

/// How far this repairs a piece, if it is a repair kit.
fn kit(item: &Item) -> Option<u16> {
    match item.effect() {
        Some(Effect::Repair(permille)) if item.labelled() => Some(permille),
        _ => None,
    }
}

impl Means {
    /// What fights with the piece on: its own numbers, or once it is broken the bare hand's and no
    /// protection.
    fn counts(self, item: &Item) -> Option<GearStats> {
        item.gear_stats().or_else(|| match item.slot()? {
            Slot::Hand => self.bare,
            Slot::Body => Some(GearStats::Armor { protection: 0 }),
            Slot::Head => None,
        })
    }
}

impl Stack {
    pub(super) fn id(&self) -> ObservedId {
        self.members[0].0
    }

    fn grams(&self) -> u32 {
        self.item.weight_g() * self.members.len() as u32
    }

    pub(super) fn can_stack(&self, item: &Item) -> bool {
        item.labelled()
            && item.supply_id().is_some()
            && self.members.len() < usize::from(item.stack_limit())
            && self.item == *item
    }

    /// Whether the grid cell belongs to this stack.
    fn covers(&self, (x, y): (u8, u8)) -> bool {
        let cell = |cells: u32| x < 8 && y < 4 && cells >> (8 * y + x) & 1 == 1;
        mask(&self.item, self.place).is_some_and(cell)
    }

    /// Durability is hidden until identified, so offer the attempt.
    pub(super) fn wearable(&self) -> bool {
        matches!(self.item.slot(), Some(Slot::Hand | Slot::Body))
            && (!self.known || self.item.durability() != Some(0))
    }

    pub(super) fn usable(&self) -> bool {
        self.known
            && matches!(
                self.item.effect(),
                Some(Effect::Mend(_) | Effect::Heal(_) | Effect::Food { .. })
            )
    }

    pub(super) fn row(&self, means: Means) -> CarriedItem {
        let item = &self.item;
        let identified = self.known;
        let mut actions = Vec::new();
        let repairs = identified && means.kit.is_some_and(|k| item.repairable(k) > 0);
        let (x, y, rotated) = match self.place {
            Placement::Worn(_) => {
                actions.push(ItemAction::Unequip);
                if repairs {
                    actions.push(ItemAction::Repair)
                }
                (-1, -1, false)
            }
            Placement::Grid { x, y, rotated } => {
                if self.wearable() {
                    actions.push(ItemAction::Equip)
                }
                if self.usable() {
                    actions.push(ItemAction::Use)
                }
                if !identified && item.source().is_some() {
                    if means.appraiser && means.retry.is_none() {
                        actions.push(ItemAction::Identify)
                    }
                    if means.scroll {
                        actions.push(ItemAction::IdentifyScroll)
                    }
                }
                if repairs {
                    actions.push(ItemAction::Repair)
                }
                actions.push(ItemAction::Move);
                let (w, h) = item.shape();
                if w != h {
                    actions.push(ItemAction::Rotate)
                }
                // Worn gear comes off first, as in v1, which offers this only to unworn pieces.
                actions.push(ItemAction::Drop);
                (i32::from(x), i32::from(y), rotated)
            }
        };
        let (width, height) = dimensions(item, rotated);
        CarriedItem {
            observed_id: self.id(),
            name: if identified {
                item.identified_name()
            } else {
                item.unidentified_name()
            },
            weight_g: self.grams(),
            count: self.members.len() as u32,
            slot: match item.slot() {
                Some(Slot::Hand) => "hand",
                Some(Slot::Body) => "body",
                Some(Slot::Head) => "head",
                None => "",
            },
            equipped: matches!(self.place, Placement::Worn(_)),
            identified,
            description: if identified {
                item.description(UNITS)
            } else if item.source().is_some() {
                // v1 identify_rules.gd UNIDENTIFIED_HINT, without the merchant
                // and the use path, which this base does not offer for gear.
                "未鑑定：鑑定・鑑定の巻物・装備で正体が判明".into()
            } else {
                String::new()
            },
            gear_stats: if identified { means.counts(item) } else { None },
            durability: item.gauge().filter(|_| identified),
            refill_key: item.refill_key().map(Into::into),
            retry_tick: means.retry,
            // The same type key as on the ground, whatever the observer knows.
            appearance: item.appearance().into(),
            material: item
                .source()
                .filter(|_| identified)
                .map(|s| s.material.clone()),
            actions,
            x,
            y,
            width,
            height,
            rotated,
        }
    }
}

fn dimensions(item: &Item, rotated: bool) -> (u8, u8) {
    let (w, h) = item.shape();
    if rotated { (h, w) } else { (w, h) }
}

// One bit per cell, row-major. A worn piece occupies its body slot only.
fn mask(item: &Item, place: Placement) -> Option<u32> {
    let Placement::Grid { x, y, rotated } = place else {
        return Some(0);
    };
    let (w, h) = dimensions(item, rotated);
    if x.checked_add(w)? > 8 || y.checked_add(h)? > 4 {
        return None;
    }
    let row = ((1u32 << w) - 1) << x;
    Some((y..y + h).fold(0, |bits, r| bits | (row << (8 * r))))
}

fn vacant(bits: u32, item: &Item, place: Placement) -> bool {
    mask(item, place).is_some_and(|cells| cells & bits == 0)
}

fn fit(bits: u32, item: &Item) -> Option<Placement> {
    for rotated in [false, true] {
        for y in 0..4 {
            for x in 0..8 {
                let p = Placement::Grid { x, y, rotated };
                if vacant(bits, item, p) {
                    return Some(p);
                }
            }
        }
    }
    None
}

fn occupied(stacks: &[Stack]) -> Option<u32> {
    let mut bits = 0;
    for s in stacks {
        let cells = mask(&s.item, s.place)?;
        if cells & bits != 0 {
            return None;
        }
        bits |= cells;
    }
    Some(bits)
}

// Returns the piece to reveal when the placement is accepted.
fn rearrange(
    stacks: &mut Vec<Stack>,
    action: BagAction,
) -> Result<Option<PersistentId>, BagRefusal> {
    use BagAction::*;
    let id = match action {
        Equip(id) | Unequip(id) | Move(id, ..) | Rotate(id) => id,
        Pack | SortWeight => {
            // Ties preserve observer order, never a hidden definition key.
            stacks.sort_by_key(|s| {
                Reverse(if action == SortWeight {
                    s.grams()
                } else {
                    let (w, h) = s.item.shape();
                    u32::from(w * h)
                })
            });
            let mut bits = 0;
            for s in stacks {
                if matches!(s.place, Placement::Worn(_)) {
                    continue;
                }
                s.place = fit(bits, &s.item).ok_or(NoSpace)?;
                bits |= mask(&s.item, s.place).unwrap();
            }
            return Ok(None);
        }
        _ => return Err(Unavailable),
    };
    let i = stacks
        .iter()
        .position(|s| s.id() == id)
        .ok_or(Unavailable)?;
    let mut selected = stacks.remove(i);
    let item = &selected.item;
    let bits = occupied(stacks).ok_or(NoSpace)?;
    use Placement::*;
    selected.place = match (action, selected.place) {
        (Equip(_), Grid { .. }) if item.durability() != Some(0) => {
            let Some(slot @ (Slot::Hand | Slot::Body)) = item.slot() else {
                return Err(Unavailable);
            };
            if let Some(old) = stacks.iter_mut().find(|s| s.place == Worn(slot)) {
                old.place = fit(bits, &old.item).ok_or(NoSpace)?;
            }
            Worn(slot)
        }
        (Unequip(_), Worn(_)) => fit(bits, item).ok_or(NoSpace)?,
        (Move(_, x, y), Grid { rotated, .. }) => Grid { x, y, rotated },
        (Rotate(_), Grid { x, y, rotated }) if item.shape().0 != item.shape().1 => Grid {
            x,
            y,
            rotated: !rotated,
        },
        _ => return Err(Unavailable),
    };
    if !vacant(bits, item, selected.place) {
        return Err(NoSpace);
    }
    let reveal = (matches!(action, Equip(_)) && !selected.known).then(|| selected.members[0].1);
    stacks.push(selected);
    Ok(reveal)
}

/// Where `item` goes in this load, and the load with it. Unchanged on refusal.
/// With a cell `at`, only there: into the stack that covers it, or onto free
/// cells from it, the way the piece is shown. Without one, wherever it fits first.
fn plan_place(
    stacks: &[Stack],
    bag: &Bag,
    item: &Item,
    at: Option<(u8, u8)>,
    decide: fn(Pickup<'_>) -> Result<Transfer, PickupRefusal>,
) -> Result<(Placement, Transfer), PickupRefusal> {
    let mut load = bag.clone();
    let meant = |s: &Stack| at.is_none_or(|cell| s.covers(cell));
    let place = if let Some(stack) = stacks.iter().find(|s| meant(s) && s.can_stack(item)) {
        // plan accounts for one new cell; reuse the stack's existing one.
        load.used_slots -= 1;
        stack.place
    } else {
        let bits = occupied(stacks).unwrap();
        let place = match at {
            None => fit(bits, item),
            Some((x, y)) => Some(Placement::Grid {
                x,
                y,
                rotated: false,
            })
            .filter(|&place| vacant(bits, item, place)),
        }
        .ok_or(PickupRefusal::NoSpace)?;
        load.used_slots += mask(item, place).unwrap().count_ones() - 1;
        place
    };
    Ok((place, decide(Pickup { bag: &load, item })?))
}

impl Change {
    /// The same storage rule as a piece picked up off the ground.
    pub(super) fn store(
        &mut self,
        member: (ObservedId, PersistentId),
        item: &Item,
        known: bool,
        at: Option<(u8, u8)>,
    ) -> Result<(), PickupRefusal> {
        let (place, transfer) = plan_place(&self.stacks, &self.bag, item, at, goccha_items::plan)?;
        self.bag = transfer.bag;
        match self.stacks.iter_mut().find(|s| s.place == place) {
            Some(stack) => stack.members.push(member),
            None => self.stacks.push(Stack {
                members: vec![member],
                item: item.clone(),
                place,
                known,
            }),
        }
        Ok(())
    }

    /// Whether one more `item` would go in, by the rule that stores it.
    pub(super) fn fits(&self, item: &Item) -> Result<(), PickupRefusal> {
        plan_place(&self.stacks, &self.bag, item, None, goccha_items::plan).map(drop)
    }

    /// Straight onto the body, through no grid cell. What was worn there
    /// returns to the grid, and the whole load still counts.
    pub(super) fn wear(&mut self, stack: Stack) -> Result<(), LootRefusal> {
        let (id, item) = (stack.id(), stack.item.clone());
        self.stacks.push(Stack {
            place: Placement::CORNER,
            ..stack
        });
        self.reveal = rearrange(&mut self.stacks, BagAction::Equip(id))?;
        self.bag.used_slots = occupied(&self.stacks).unwrap().count_ones();
        if self.bag.used_slots > self.bag.max_slots {
            return Err(LootRefusal::NoSpace);
        }
        // Space is settled above; ask the pickup rule about weight alone.
        let load = Bag {
            used_slots: 0,
            ..self.bag.clone()
        };
        let pickup = Pickup {
            bag: &load,
            item: &item,
        };
        self.bag.weight_g = goccha_items::plan(pickup)?.bag.weight_g;
        Ok(())
    }

    /// The stack a stored piece ended up in, under its own handle.
    pub(super) fn holding(&self, target: PersistentId) -> Option<ObservedId> {
        let holds = |s: &&Stack| s.members.iter().any(|m| m.1 == target);
        self.stacks.iter().find(holds).map(Stack::id)
    }

    fn spend(&mut self, i: usize) {
        self.spent = Some(self.part_with(i));
    }

    /// One piece of row `i` leaves the load; the caller says where to. It is the last, so what
    /// is left of the row keeps its handle.
    pub(super) fn part_with(&mut self, i: usize) -> (ObservedId, PersistentId) {
        self.bag.weight_g -= self.stacks[i].item.weight_g();
        let member = self.stacks[i].members.pop().expect("a row is of something");
        if self.stacks[i].members.is_empty() {
            self.stacks.remove(i);
        }
        self.bag.used_slots = occupied(&self.stacks).unwrap().count_ones();
        member
    }

    pub(super) fn stacks(&self) -> &[Stack] {
        &self.stacks
    }
}

impl Individuals {
    fn stacks(&self, owner: PersistentId, seen: Option<&Sightings>) -> Vec<Stack> {
        let mut stacks: Vec<Stack> = Vec::new();
        for (&id, k) in seen.into_iter().flat_map(|s| &s.records) {
            if !matches!(k.state, Seen::Carried) {
                continue;
            }
            let (item, place) = self.carried(owner, k.target).expect("validated custody");
            if let Some(stack) = stacks
                .iter_mut()
                .find(|s| s.place == place && s.can_stack(&item))
            {
                stack.members.push((id, k.target));
            } else {
                let known = self.knows(owner, k.target, &item);
                stacks.push(Stack {
                    members: vec![(id, k.target)],
                    item,
                    place,
                    known,
                });
            }
        }
        stacks
    }

    /// Whether `owner` knows what a carried piece really is. Only gear has a
    /// hidden material; a labelled or plain item hides nothing.
    pub(in crate::explore) fn knows(
        &self,
        owner: PersistentId,
        target: PersistentId,
        item: &Item,
    ) -> bool {
        item.labelled()
            || item.source().is_none()
            || self.appraisal(owner, target, 0).is_ok_and(|v| v.identified)
    }

    /// The same for a piece only seen, as its name on the ground shows.
    pub(in crate::explore) fn recognizes(
        &self,
        observer: PersistentId,
        target: PersistentId,
        item: &Item,
    ) -> bool {
        item.labelled()
            || item.source().is_none()
            || self.read_appraiser(observer, |a| a.knows(target)) == Some(true)
    }

    pub(in crate::explore) fn validate_bag(&self, owner: PersistentId, bag: &Bag) -> Option<()> {
        let stacks = self.read_observer(owner, |seen, _| self.stacks(owner, seen));
        let mut weight = 0u32;
        for (i, s) in stacks.iter().enumerate() {
            weight = weight.checked_add(s.item.weight_g().checked_mul(s.members.len() as u32)?)?;
            if let Placement::Worn(slot) = s.place
                && (s.item.slot() != Some(slot)
                    || !matches!(slot, Slot::Hand | Slot::Body)
                    || stacks[..i].iter().any(|a| a.place == s.place))
            {
                return None;
            }
        }
        (occupied(&stacks)?.count_ones() == bag.used_slots
            && weight == bag.weight_g
            && weight <= bag.max_weight_g
            && bag.used_slots <= bag.max_slots)
            .then_some(())
    }

    /// The means of someone who only looks.
    pub(super) fn hands(&self, observer: PersistentId) -> Means {
        Means {
            bare: self.fighter(observer).map(|f| f.bare_hands()),
            ..Means::default()
        }
    }

    pub(in crate::explore) fn bag_rows(
        &self,
        owner: PersistentId,
        seen: Option<&Sightings>,
        tick: u64,
    ) -> Vec<CarriedItem> {
        let stacks = self.stacks(owner, seen);
        let means = Means {
            appraiser: self.read_appraiser(owner, |_| ()).is_some(),
            scroll: stacks.iter().any(|s| scroll(&s.item)),
            kit: stacks.iter().filter_map(|s| kit(&s.item)).max(),
            ..self.hands(owner)
        };
        stacks
            .iter()
            .map(|s| {
                let retry = if s.known {
                    None
                } else {
                    self.appraisal(owner, s.members[0].1, tick)
                        .ok()
                        .and_then(|v| v.retry_tick)
                };
                s.row(Means { retry, ..means })
            })
            .collect()
    }

    pub(in crate::explore) fn plan_storage(
        &self,
        owner: PersistentId,
        seen: Option<&Sightings>,
        bag: Option<&Bag>,
        item: &Item,
        at: Option<(u8, u8)>,
        decide: fn(Pickup<'_>) -> Result<Transfer, PickupRefusal>,
    ) -> Result<(Placement, Transfer), PickupRefusal> {
        let stacks = self.stacks(owner, seen);
        plan_place(&stacks, &bag.cloned().unwrap_or_default(), item, at, decide)
    }

    /// Grid cells taken by what `owner` carries now.
    pub(in crate::explore) fn used_slots(&self, owner: PersistentId) -> u32 {
        let stacks = self.read_observer(owner, |seen, _| self.stacks(owner, seen));
        occupied(&stacks).unwrap().count_ones()
    }

    // The combat system reads this directly. Never export an unidentified
    // actor's private statistics as an observation through the bridge.
    pub(in crate::explore) fn equipment(&self, owner: PersistentId) -> EquipmentProfile {
        self.read_observer(owner, |seen, _| {
            let stacks = self.stacks(owner, seen);
            let worn = |slot| {
                stacks
                    .iter()
                    .find(|s| s.place == Placement::Worn(slot))
                    .map(|s| &s.item)
            };
            EquipmentProfile::worn(worn(Slot::Hand), worn(Slot::Body))
        })
    }

    /// Wears down what `owner` has on in `slot` by one blow. The owner's handle of it and its
    /// condition, if that changed.
    pub(in crate::explore) fn wear(
        &mut self,
        owner: PersistentId,
        slot: Slot,
    ) -> Option<(ObservedId, Condition)> {
        let (id, target) = self.read_observer(owner, |seen, _| {
            let worn = |s: &Stack| s.place == Placement::Worn(slot);
            let stacks = self.stacks(owner, seen);
            stacks.into_iter().find(worn).map(|s| s.members[0])
        })?;
        self.wear_down(target).map(|condition| (id, condition))
    }

    pub(in crate::explore) fn bag_action(
        &mut self,
        owner: PersistentId,
        action: BagAction,
    ) -> Result<(), BagRefusal> {
        let mut change = self.load(owner);
        self.act(owner, &mut change, action)?;
        self.settle(owner, change);
        Ok(())
    }

    /// Sets a whole unworn row down at `owner`'s feet, or into `sack`. Each piece stays the same
    /// individual under the same handle, and whatever `owner` knew of it goes
    /// with it. Worn gear and unknown handles are refused.
    pub(in crate::explore) fn set_down(
        &mut self,
        owner: PersistentId,
        id: ObservedId,
        sack: Option<PersistentId>,
        tick: u64,
    ) -> Result<(), BagRefusal> {
        let mut change = self.load(owner);
        let i = change
            .stacks
            .iter()
            .position(|s| s.id() == id && matches!(s.place, Placement::Grid { .. }))
            .ok_or(Unavailable)?;
        let stack = change.stacks.remove(i);
        change.bag.weight_g -= stack.item.weight_g() * stack.members.len() as u32;
        change.bag.used_slots = occupied(&change.stacks).unwrap().count_ones();
        for &(_, target) in &stack.members {
            let name = if stack.known {
                stack.item.identified_name()
            } else {
                stack.item.unidentified_name()
            };
            self.lay_down(owner, target, sack, name, tick);
        }
        self.settle(owner, change);
        Ok(())
    }

    /// The rows of `owner`'s bag, without what it wears, the finest first: gear by the tier of its
    /// material, then gear of which `owner` does not know the material, then what is made of none.
    /// Among equals the one a shop would show `owner` the higher price for comes first. So the
    /// order tells nothing of an unidentified piece that `owner` does not know.
    pub(in crate::explore) fn finest(
        &self,
        owner: PersistentId,
        content: &Rules,
    ) -> Vec<ObservedId> {
        let prices = Prices::new(content);
        let tier = |s: &Stack| {
            let made_of = &s.item.source().filter(|_| s.known)?.material;
            let mut materials = content.materials().iter();
            let material = materials.find(|m| m.id.as_str() == made_of)?;
            Some(material.tier.get())
        };
        let mut stacks = self.read_observer(owner, |seen, _| self.stacks(owner, seen));
        stacks.retain(|s| matches!(s.place, Placement::Grid { .. }));
        stacks.sort_by_key(|s| {
            let price = prices.pay(&s.item, s.known);
            let plain = s.item.source().is_none();
            (Reverse(tier(s)), plain, Reverse(price), s.id())
        });
        stacks.iter().map(Stack::id).collect()
    }

    /// What `owner` carries now, as a change that does nothing yet.
    pub(super) fn load(&self, owner: PersistentId) -> Change {
        self.read_observer(owner, |seen, bag| Change {
            stacks: self.stacks(owner, seen),
            bag: bag.cloned().unwrap_or_default(),
            spent: None,
            reveal: None,
        })
    }

    /// Work one action into `change`. Effects on the body and on knowledge
    /// happen here, last; a refusal leaves everything alone.
    pub(super) fn act(
        &mut self,
        owner: PersistentId,
        change: &mut Change,
        action: BagAction,
    ) -> Result<(), BagRefusal> {
        let stacks = &mut change.stacks;
        match action {
            BagAction::Use(id) => {
                let i = stacks
                    .iter()
                    .position(|s| s.id() == id && s.item.labelled())
                    .ok_or(Unavailable)?;
                let changed = match stacks[i].item.effect().ok_or(Unavailable)? {
                    Effect::Mend(amount) => stacks
                        .iter_mut()
                        .find(|s| s.place == Placement::Worn(Slot::Hand))
                        .is_some_and(|s| s.item.mend(amount)),
                    Effect::Heal(amount) => self.heal(owner, amount),
                    Effect::Food { satiety, hp, sp } => self.eat(owner, satiety, hp, sp),
                    // A scroll needs a target; read it with IdentifyScroll.
                    // So does a kit, with Repair.
                    Effect::Identify | Effect::Repair(_) => return Err(Unavailable),
                };
                if !changed {
                    return Err(NoEffect);
                }
                change.spend(i);
            }
            BagAction::IdentifyScroll(id) => {
                let target = stacks
                    .iter()
                    .find(|s| s.id() == id)
                    .filter(|s| s.item.source().is_some())
                    .ok_or(Unavailable)?;
                if target.known {
                    return Err(Known);
                }
                let target = target.members[0].1;
                let i = stacks
                    .iter()
                    .position(|s| scroll(&s.item))
                    .ok_or(NoScroll)?;
                // The last check. A refusal here leaves knowledge and the scroll alone.
                self.reveal(owner, target, KnowledgeSource::Scroll)
                    .map_err(refusal)?;
                change.spend(i);
            }
            BagAction::Repair(id) => {
                let target = stacks
                    .iter()
                    .position(|s| s.id() == id && s.known && s.item.source().is_some())
                    .ok_or(Unavailable)?;
                // The best of them, and of equals the first.
                let kits = stacks.iter().enumerate();
                let kits = kits.filter_map(|(i, s)| Some((kit(&s.item)?, Reverse(i))));
                let (permille, Reverse(i)) = kits.max().ok_or(NoKit)?;
                let points = stacks[target].item.repairable(permille);
                if !stacks[target].item.mend(points) {
                    return Err(NoEffect);
                }
                change.spend(i);
            }
            _ => change.reveal = rearrange(stacks, action)?,
        }
        change.bag.used_slots = occupied(&change.stacks).unwrap().count_ones();
        if change.bag.used_slots > change.bag.max_slots {
            return Err(NoSpace);
        }
        Ok(())
    }

    /// Publish an accepted change. Every piece in it is in `owner`'s custody.
    pub(super) fn settle(&mut self, owner: PersistentId, change: Change) {
        let Change {
            stacks,
            bag,
            spent,
            reveal,
        } = change;
        if let Some((id, target)) = spent {
            self.consume(owner, id, target);
        }
        if let Some(target) = reveal {
            // Equipping is accepted. A world without appraisal has no one to tell.
            self.reveal(owner, target, KnowledgeSource::Equip).ok();
        }
        self.store_bag(
            owner,
            bag,
            stacks.iter().flat_map(|s| {
                s.members
                    .iter()
                    .map(|&(_, id)| (id, s.item.clone(), s.place))
            }),
        );
    }
}

pub(in crate::explore) fn refusal(r: AppraisalRefusal) -> BagRefusal {
    match r {
        AppraisalRefusal::AlreadyKnown => Known,
        AppraisalRefusal::Cooldown(tick) => BagRefusal::Cooldown(tick),
        _ => Unavailable,
    }
}
