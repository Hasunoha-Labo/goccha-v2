//! Fixed F1 phases. Rules receive values from their own domain; IDs, access
//! to storage and the choice of the affected individual stay here.
use std::collections::BTreeMap;

use super::ecs::{Components, Individuals};
use super::identity::PersistentId;
use super::knowledge::Knowledge;
use super::spatial::Plane;
use super::world::Motion;
use super::{
    Area, MoveIntent, Objects, ObservedId, PickupRefusal, Pos, SackView, SurfaceTuning, cart,
    chest, items, residents, sack,
};
use goccha_definitions::{Definition, Fault, resident::Placement};
use goccha_items::{Item, Pickup, Transfer};

pub(super) use super::knowledge::objects::{Known, Seen, Sighting, Sightings};

/// `seed` is the world's.
pub(super) fn observe(
    people: &Individuals,
    observer: PersistentId,
    tick: u64,
    seed: u64,
) -> Objects {
    let plane = people.plane(observer);
    people.read_observer(observer, |seen, _| {
        let mut objects = Objects {
            bag: items::bag_view(&people.bag(observer), people.bag_rows(observer, seen, tick)),
            ..Objects::default()
        };
        for (&id, known) in seen.into_iter().flat_map(|s| &s.records) {
            match &known.state {
                Seen::Item(s)
                | Seen::Resident(s)
                | Seen::Chest(s, _)
                | Seen::Sack(s)
                | Seen::Cart(s, _)
                    if s.plane != plane =>
                {
                    continue;
                }
                Seen::Item(s) => {
                    // A piece too far off for its name keeps its material to itself too.
                    let named = !s.name.is_empty();
                    let gear = named.then(|| people.gear_shown(observer, known.target));
                    objects.items.push(items::view(id, s, gear.flatten()));
                }
                Seen::Resident(s) => {
                    let pose = s.visible.then(|| people.pose(known.target)).flatten();
                    let look = s.visible.then(|| people.look(known.target, seed));
                    objects.residents.push(residents::view(id, s, look, pose));
                }
                Seen::Chest(..) => objects.chests.extend(chest::view(id, known)),
                Seen::Sack(s) => objects.sacks.push(sack::view(id, s)),
                Seen::Cart(s, look) => objects.carts.push(cart::view(id, s, *look)),
                // `World::query_loot` shows what a body, a sack or a cart holds, never the floor list.
                Seen::Combatant(_) | Seen::Carried | Seen::Held(_) => {}
            }
        }
        objects
    })
}

/// The sacks `observer` knows of on any one floor.
pub(super) fn sacks(people: &Individuals, observer: PersistentId, plane: Plane) -> Vec<SackView> {
    people.read_observer(observer, |seen, _| {
        let records = seen.into_iter().flat_map(|s| &s.records);
        records
            .filter_map(|(&id, known)| match &known.state {
                Seen::Sack(s) if s.plane == plane => Some(sack::view(id, s)),
                _ => None,
            })
            .collect()
    })
}

pub(super) struct PickupPlan {
    pub observer: PersistentId,
    pub id: ObservedId,
    pub target: PersistentId,
    pub transfer: Transfer,
    pub placement: items::inventory::Placement,
    /// What is carried already and lies elsewhere from then on.
    pub moved: items::inventory::Moved,
}

/// The piece on the ground that `id` names, if `observer` sees it within reach.
pub(super) fn at_hand(
    people: &Individuals,
    observer: PersistentId,
    seen: Option<&Sightings>,
    id: ObservedId,
) -> Result<(PersistentId, Item), PickupRefusal> {
    use PickupRefusal::{OutOfReach, Unavailable};
    let known = seen.and_then(|s| s.records.get(&id)).ok_or(Unavailable)?;
    let Seen::Item(s) = &known.state else {
        return Err(Unavailable);
    };
    if !s.visible || s.plane != people.plane(observer) {
        return Err(Unavailable);
    }
    if !s.in_reach {
        return Err(OutOfReach);
    }
    let item = people
        .ground_item(known.target, s.plane, s.position)
        .ok_or(Unavailable)?;
    Ok((known.target, item))
}

/// Into the bag cell `at`, or wherever the piece fits best.
pub(super) fn pickup(
    people: &Individuals,
    observer: PersistentId,
    id: ObservedId,
    at: Option<(u8, u8)>,
    decide: fn(Pickup<'_>) -> Result<Transfer, PickupRefusal>,
) -> Result<PickupPlan, PickupRefusal> {
    people.read_observer(observer, |seen, _| {
        let (target, item) = at_hand(people, observer, seen, id)?;
        let known = people.recognizes(observer, target, &item);
        let (placement, moved, transfer) =
            people.plan_storage(observer, seen, (&item, known), at, decide)?;
        Ok(PickupPlan {
            observer,
            id,
            target,
            transfer,
            placement,
            moved,
        })
    })
}

/// Whether `observer` could take the piece `id` along once at it, by the plan of the taking itself.
pub(super) fn carries(
    people: &Individuals,
    observer: PersistentId,
    id: ObservedId,
    decide: fn(Pickup<'_>) -> Result<Transfer, PickupRefusal>,
) -> Result<(), PickupRefusal> {
    use PickupRefusal::{OutOfReach, Unavailable};
    let at_hand = pickup(people, observer, id, None, decide).map(drop);
    if at_hand != Err(OutOfReach) {
        return at_hand;
    }
    people.read_observer(observer, |seen, _| {
        let known = seen.and_then(|s| s.records.get(&id)).ok_or(Unavailable)?;
        let Seen::Item(s) = &known.state else {
            return Err(Unavailable);
        };
        let item = people.ground_item(known.target, s.plane, s.position);
        let item = item.ok_or(Unavailable)?;
        // From too far to tell what it is, or by its look alone, nothing says how it packs.
        if s.name.is_empty() || !people.recognizes(observer, known.target, &item) {
            return Ok(());
        }
        let plan = people.plan_storage(observer, seen, (&item, true), None, decide);
        plan.map(drop)
    })
}

/// The caller drives the same movement step for a resident as for a walker.
pub(super) fn turn(people: &mut Individuals, id: PersistentId, tick: u64) -> Option<Pos> {
    let (position, routine) = people.resident_mut(id);
    let decision = goccha_residents::plan(goccha_residents::Turn {
        tick,
        position: (position.x, position.y),
        routine,
    })?;
    *routine = decision.routine;
    decision.destination.map(|(x, y)| Pos { x, y })
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum DefinitionError {
    /// The line of the item table.
    Item(usize),
    /// Which of the residents, from 0, and what is wrong with them.
    Resident(usize, Fault),
}

// A domain-local numerical source key distinguishes even co-located copies.
// Check the entire input before allocating any IDs.
fn rows<T>(
    text: &str,
    area: &Area,
    parse: fn(&str, &str) -> Option<T>,
) -> Result<BTreeMap<u32, (Pos, T)>, usize> {
    let mut result = BTreeMap::new();
    for (i, line) in text.lines().enumerate() {
        let n = i + 1;
        let mut fields = line.split('\t');
        let key = fields.next().and_then(|x| x.parse().ok()).ok_or(n)?;
        let x = fields.next().and_then(|x| x.parse().ok()).ok_or(n)?;
        let y = fields.next().and_then(|x| x.parse().ok()).ok_or(n)?;
        let pos = Pos { x, y };
        let name = fields.next().filter(|s| !s.trim().is_empty()).ok_or(n)?;
        let definition = parse(name, fields.next().ok_or(n)?).ok_or(n)?;
        if fields.next().is_some()
            || !area.contains(pos.cell())
            || result.insert(key, (pos, definition)).is_some()
        {
            return Err(n);
        }
    }
    Ok(result)
}

// Check all of them before allocating any IDs.
fn placed(
    residents: &[Placement],
    area: &Area,
) -> Result<BTreeMap<u32, (Pos, goccha_residents::Routine)>, (usize, Fault)> {
    let mut result = BTreeMap::new();
    for (i, who) in residents.iter().enumerate() {
        who.check().map_err(|fault| (i, fault))?;
        let refuse = |field: &str, reason: String| Err((i, Fault::new(field, reason)));
        let at = Pos {
            x: who.position.x,
            y: who.position.y,
        };
        if !area.contains(at.cell()) {
            return refuse("position", "outside the land".into());
        }
        let bound = 0..super::MAX_AREA_SIDE * super::UNITS_PER_TILE;
        let store = who.commute.map(|c| c.store);
        if store.is_some_and(|s| !bound.contains(&s.x) || !bound.contains(&s.y)) {
            let reason = format!("x and y are not from 0 to {}", bound.end - 1);
            return refuse("commute.store", reason);
        }
        let id = who.id.get();
        if result.insert(id, (at, residents::placed(who))).is_some() {
            return refuse("id", format!("{id} is another resident's"));
        }
    }
    Ok(result)
}

pub(super) fn populate(
    people: &mut Individuals,
    area: &Area,
    tuning: SurfaceTuning,
    goods: BTreeMap<u32, (Pos, goccha_items::Item)>,
    locals: BTreeMap<u32, (Pos, goccha_residents::Routine)>,
) {
    people.spawn_batch(goods, |(position, item)| Components {
        position: Some(position),
        plane: Some(Default::default()),
        item: Some(item),
        ..Components::default()
    });
    people.spawn_batch(locals, |(position, routine)| {
        let mut knowledge = Knowledge::new(area, tuning);
        knowledge.perceive(area, position.cell(), 0);
        Components {
            position: Some(position),
            plane: Some(Default::default()),
            routine: Some(routine),
            motion: Some(Motion::new(MoveIntent::STOP)),
            knowledge: Some(knowledge),
            sightings: Some(Sightings::default()),
            ..Components::default()
        }
    });
}

pub(super) fn definitions(
    people: &mut Individuals,
    area: &Area,
    tuning: SurfaceTuning,
    items: &str,
    residents: &[Placement],
) -> Result<(), DefinitionError> {
    let goods = rows(items, area, items::definition).map_err(DefinitionError::Item)?;
    let locals =
        placed(residents, area).map_err(|(i, fault)| DefinitionError::Resident(i, fault))?;
    populate(people, area, tuning, goods, locals);
    Ok(())
}
