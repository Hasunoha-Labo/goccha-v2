//! The only mapping from persistent IDs to runtime handles. Within a
//! phase and rule, process individuals in ID order, never in query order.
use std::collections::BTreeMap;

#[path = "ability/ecs.rs"]
mod ability;
#[path = "world/animal/ecs.rs"]
mod animal;
#[path = "knowledge/appraisal/ecs.rs"]
mod appraisal;
#[cfg(any(test, feature = "audit"))]
pub(super) mod audit;
#[path = "cart/ecs.rs"]
mod cart;
mod changes;
#[cfg(test)]
mod oracle;
mod place;
pub(super) mod reconstruction;
#[path = "world/rescue/ecs.rs"]
mod rescue;
#[path = "thing/ecs.rs"]
mod thing;
#[path = "trade/ecs.rs"]
mod trade;
#[path = "world/vitals/ecs.rs"]
mod vitals;

use super::observation::{Eye, Look, PICKUP_REACH};
use super::spatial::{Index, Plane, within};
use super::step::{Known, PickupPlan, Seen, Sighting, Sightings};
use super::{Area, Calling, Cell, PersonLook, Pos, Velocity, noticing};

use super::ability::Abilities;
use super::appraisal::Appraiser;
use super::cart::{CART_REACH, Cart, Drawn};
use super::chest::{CHEST_REACH, Chest, Inside, Shut};
use super::identity::{Ids, PersistentId};
use super::items::inventory::Placement;
use super::knowledge::Knowledge;
use super::sack::{SACK_REACH, Sack};
use super::thing::{Covered, Placed};
use super::trade::{KeepsShop, Purse, Shop, StockedBy, TRADE_REACH, TradingHouse};
use super::world::{
    Motion,
    animal::Animal,
    combat::{Attention, Drive, Dwells, Fighter, Pose, Seat},
    rescue::{Felled, Rescuer},
    sound::Tread,
    vitals::Metabolism,
};
use changes::Changes;
use goccha_deeds::Ties;
use goccha_items::{Bag, Condition, Durability, Item};
use goccha_residents::Routine;
use place::Place;

#[derive(Clone, Debug, PartialEq, Eq)]
pub(super) struct CarriedBy(pub PersistentId, pub Placement);

/// The fallen body this piece on the ground came off. A fact about where it
/// lies, not custody or ownership: whoever takes it ends the link.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) struct ShedFrom(pub PersistentId);

/// Loot exists exactly once: worn on the body while its owner lives, else on
/// the ground or taken. `wears` is whether the owner has such a piece now: never
/// the traveller's own fighter, nor a kind that wears nothing. `link` is the
/// custody of a piece.
fn armor_is_worn(
    owner: PersistentId,
    wears: bool,
    armor: Option<PersistentId>,
    link: impl FnOnce(PersistentId) -> Option<CarriedBy>,
) -> bool {
    if wears != armor.is_some() {
        return false;
    }
    let worn = CarriedBy(owner, Placement::Worn(goccha_items::Slot::Body));
    armor.is_none_or(|armor| link(armor) == Some(worn))
}

/// Whether somebody is seen as a person or as a creature: by the body, and one without a body yet
/// by the day they have.
fn is_person(fighter: Option<&Fighter>, has_routine: impl FnOnce() -> bool) -> bool {
    fighter.map_or_else(has_routine, Fighter::is_person)
}

#[derive(Default)]
pub(super) struct Individuals {
    ids: Ids,
    spatial: Index,
    covered: Covered,
    shut: Shut,
    changes: Changes,
    storage: hecs::World,
    by_id: BTreeMap<PersistentId, hecs::Entity>,
}

impl Individuals {
    /// One simultaneous set, with a unique, stable source key per character.
    /// Neither enumeration order nor the runtime handles determine identity.
    /// Separate commands during play remain ordered by the caller.
    pub(super) fn spawn_characters<K: Ord, const N: usize>(
        &mut self,
        mut requests: [(K, Pos, Motion, Knowledge); N],
    ) -> [(K, PersistentId); N] {
        requests.sort_unstable_by(|a, b| a.0.cmp(&b.0));
        assert!(
            requests.windows(2).all(|pair| pair[0].0 != pair[1].0),
            "duplicate character key"
        );
        requests.map(|(key, position, motion, knowledge)| {
            let id = self.ids.allocate();
            self.insert(id, position, motion, knowledge);
            (key, id)
        })
    }

    fn insert(&mut self, id: PersistentId, position: Pos, motion: Motion, knowledge: Knowledge) {
        self.restore(
            id,
            Components {
                position: Some(position),
                plane: Some(Plane::default()),
                sightings: Some(Sightings::default()),
                motion: Some(motion),
                knowledge: Some(knowledge),
                ..Components::default()
            },
        );
    }

    /// One sorted batch per domain, in the fixed order in step::populate.
    pub(super) fn spawn_batch<T>(
        &mut self,
        requests: BTreeMap<u32, T>,
        build: impl Fn(T) -> Components,
    ) {
        for parts in requests.into_values().map(build) {
            let id = self.ids.allocate();
            self.restore(id, parts);
        }
    }

    pub(super) fn read_observer<R>(
        &self,
        observer: PersistentId,
        f: impl FnOnce(Option<&Sightings>, Option<&Bag>) -> R,
    ) -> R {
        let entity = self.storage.entity(self.by_id[&observer]).unwrap();
        f(
            entity.get::<&Sightings>().as_deref(),
            entity.get::<&Bag>().as_deref(),
        )
    }

    pub(super) fn item(&self, id: PersistentId) -> Option<Item> {
        self.storage
            .get::<&Item>(*self.by_id.get(&id)?)
            .ok()
            .map(|item| (*item).clone())
    }

    /// What gear on the ground is made of and what is left of it, if `observer` knows the piece.
    /// Only its carrier ever learns that, so one remembered out of sight keeps the name, the
    /// material and the wear it was seen with.
    pub(super) fn gear_shown(
        &self,
        observer: PersistentId,
        target: PersistentId,
    ) -> Option<(String, Durability)> {
        let item = self.storage.get::<&Item>(*self.by_id.get(&target)?).ok()?;
        let shown = (item.source()?.material.clone(), item.gauge()?);
        self.recognizes(observer, target, &item).then_some(shown)
    }

    pub(super) fn ground_item(
        &self,
        id: PersistentId,
        plane: Plane,
        position: Pos,
    ) -> Option<Item> {
        let entity = self.storage.entity(*self.by_id.get(&id)?).ok()?;
        if *entity.get::<&Pos>()? != position || *entity.get::<&Plane>()? != plane {
            return None;
        }
        self.item(id)
    }

    /// Only the already resolved target and its observer can be affected.
    pub(super) fn commit(&mut self, plan: PickupPlan) {
        self.take(plan.observer, plan.id, plan.target, plan.placement);
        for (id, place) in plan.moved {
            let link = CarriedBy(plan.observer, place);
            self.storage.insert_one(self.by_id[&id], link).unwrap();
        }
        self.storage
            .insert_one(self.by_id[&plan.observer], plan.transfer.bag)
            .unwrap();
    }

    /// Move one seen piece, off the ground, off a body or out of a chest, a sack or a
    /// shop, into `owner`'s hands. The caller has planned the owner's own load. A sack is gone
    /// with its last piece; whoever else saw it remembers it, as with any piece taken away.
    pub(super) fn take(
        &mut self,
        owner: PersistentId,
        id: super::ObservedId,
        target: PersistentId,
        place: Placement,
    ) {
        let from = self.relocate(target, Place::Carried(owner, place));
        if let Place::Carried(holder, _) = from {
            self.unburden(holder, target);
        }
        let emptied = match from {
            Place::Inside(holder) if self.is_sack(holder) && self.is_empty(holder) => Some(holder),
            _ => None,
        };
        if let Some(sack) = emptied {
            self.forget_entity(sack);
        }
        let mut seen = self
            .storage
            .get::<&mut Sightings>(self.by_id[&owner])
            .unwrap();
        seen.records.get_mut(&id).unwrap().state = Seen::Carried;
        if let Some(sack) = emptied {
            seen.release(sack);
        }
    }

    /// `holder` no longer has `target`, which is already in another place.
    fn unburden(&mut self, holder: PersistentId, target: PersistentId) {
        let weight = self.item(target).unwrap().weight_g();
        self.storage
            .get::<&mut Sightings>(self.by_id[&holder])
            .unwrap()
            .release(target);
        self.storage
            .get::<&mut Bag>(self.by_id[&holder])
            .unwrap()
            .weight_g -= weight;
        self.count_cells(holder);
    }

    /// After a change of what `holder` has, or of what it knows of that.
    fn count_cells(&mut self, holder: PersistentId) {
        let used_slots = self.used_slots(holder);
        if let Ok(mut bag) = self.storage.get::<&mut Bag>(self.by_id[&holder]) {
            bag.used_slots = used_slots;
        }
    }

    pub(super) fn shed_from(&self, target: PersistentId) -> Option<PersistentId> {
        let link = self.storage.get::<&ShedFrom>(*self.by_id.get(&target)?);
        link.ok().map(|link| link.0)
    }

    pub(super) fn carried(
        &self,
        owner: PersistentId,
        id: PersistentId,
    ) -> Option<(Item, Placement)> {
        let link = self.storage.get::<&CarriedBy>(*self.by_id.get(&id)?).ok()?;
        (link.0 == owner).then(|| (self.item(id).expect("carried item"), link.1))
    }

    pub(super) fn store_bag(
        &mut self,
        owner: PersistentId,
        bag: Bag,
        changes: impl Iterator<Item = (PersistentId, Item, Placement)>,
    ) {
        self.changes.alter();
        for (id, item, place) in changes {
            self.storage
                .insert(self.by_id[&id], (item, CarriedBy(owner, place)))
                .unwrap();
        }
        self.storage.insert_one(self.by_id[&owner], bag).unwrap();
    }

    pub(super) fn consume(
        &mut self,
        owner: PersistentId,
        id: super::ObservedId,
        target: PersistentId,
    ) {
        self.changes.alter();
        self.storage
            .get::<&mut Sightings>(self.by_id[&owner])
            .unwrap()
            .consume(id);
        self.storage
            .despawn(self.by_id.remove(&target).unwrap())
            .unwrap();
    }

    pub(super) fn residents(&self) -> Vec<PersistentId> {
        let mut ids: Vec<_> = self
            .storage
            .query::<(&PersistentId, &Routine)>()
            .iter()
            .map(|(&id, _)| id)
            .collect();
        ids.sort_unstable();
        ids
    }

    pub(super) fn resident_mut(&mut self, id: PersistentId) -> (&Pos, &mut Routine) {
        self.storage
            .query_one_mut::<(&Pos, &mut Routine)>(self.by_id[&id])
            .unwrap()
    }

    pub(super) fn plane(&self, id: PersistentId) -> Plane {
        *self.storage.get::<&Plane>(self.by_id[&id]).unwrap()
    }

    pub(super) fn change_plane(
        &mut self,
        id: PersistentId,
        to: Plane,
        arrival: Pos,
        remember: impl FnOnce(Plane, &mut Knowledge),
    ) {
        // A cart takes no stairs.
        self.let_go(id);
        let (at, plane, motion, knowledge, routine, fighter) = self
            .storage
            .query_one_mut::<(
                &mut Pos,
                &mut Plane,
                &mut Motion,
                &mut Knowledge,
                Option<&Routine>,
                Option<&Fighter>,
            )>(self.by_id[&id])
            .expect("complete character");
        if routine.is_some() || fighter.is_some() {
            let longest = self.spatial.longest(*plane, id).expect("found by sight");
            self.spatial.remove(id, *plane, *at);
            self.spatial.insert(id, to, arrival, longest);
        }
        remember(*plane, knowledge);
        *at = arrival;
        *plane = to;
        motion.reset();
    }

    pub(super) fn read_body<R>(&self, id: PersistentId, f: impl FnOnce(Pos, &Motion) -> R) -> R {
        let mut query = self.storage.query_one::<(&Pos, &Motion)>(self.by_id[&id]);
        let (position, motion) = query.get().expect("moving body");
        f(*position, motion)
    }

    pub(super) fn body_mut(&mut self, id: PersistentId) -> (&Pos, &mut Motion) {
        self.storage
            .query_one_mut::<(&Pos, &mut Motion)>(self.by_id[&id])
            .expect("moving body")
    }

    pub(super) fn move_body(&mut self, id: PersistentId, run: impl FnOnce(&mut Pos, &mut Motion)) {
        let (at, motion, plane, routine, fighter) = self
            .storage
            .query_one_mut::<(
                &mut Pos,
                &mut Motion,
                &Plane,
                Option<&Routine>,
                Option<&Fighter>,
            )>(self.by_id[&id])
            .expect("moving body");
        let old = *at;
        run(at, motion);
        if routine.is_some() || fighter.is_some() {
            self.spatial.moved(id, *plane, old, *at);
        }
    }

    /// Moves a character onto `to` at `arrival` in-stride (walking across a stepped passage):
    /// releases any pulled cart and ends any previous-floor route, while preserving held intent,
    /// velocity, momentum and facing.
    pub(super) fn step_plane(
        &mut self,
        id: PersistentId,
        to: Plane,
        arrival: Pos,
        remember: impl FnOnce(Plane, &mut Knowledge),
    ) {
        self.let_go(id);
        let (at, plane, motion, knowledge, routine, fighter) = self
            .storage
            .query_one_mut::<(
                &mut Pos,
                &mut Plane,
                &mut Motion,
                &mut Knowledge,
                Option<&Routine>,
                Option<&Fighter>,
            )>(self.by_id[&id])
            .expect("complete character");
        if routine.is_some() || fighter.is_some() {
            let longest = self.spatial.longest(*plane, id).expect("found by sight");
            self.spatial.remove(id, *plane, *at);
            self.spatial.insert(id, to, arrival, longest);
        }
        remember(*plane, knowledge);
        *at = arrival;
        *plane = to;
        motion.clear_travel();
    }

    pub(super) fn read_character<R>(
        &self,
        id: PersistentId,
        f: impl FnOnce(Pos, &Motion, &Knowledge) -> R,
    ) -> R {
        let mut query = self
            .storage
            .query_one::<(&Pos, &Motion, &Knowledge)>(self.by_id[&id]);
        let (position, motion, knowledge) = query.get().expect("complete character");
        f(*position, motion, knowledge)
    }

    pub(super) fn character_mut(
        &mut self,
        id: PersistentId,
    ) -> (&Pos, &mut Motion, &mut Knowledge) {
        self.storage
            .query_one_mut::<(&Pos, &mut Motion, &mut Knowledge)>(self.by_id[&id])
            .expect("complete character")
    }

    /// The only mutable position loan. Keep same-bucket movement free of
    /// index writes, even though sight must be sampled again.
    pub(super) fn move_character(
        &mut self,
        id: PersistentId,
        run: impl FnOnce(&mut Pos, &mut Motion, &mut Knowledge),
    ) {
        let (at, motion, knowledge, plane, routine, fighter) = self
            .storage
            .query_one_mut::<(
                &mut Pos,
                &mut Motion,
                &mut Knowledge,
                &Plane,
                Option<&Routine>,
                Option<&Fighter>,
            )>(self.by_id[&id])
            .expect("complete character");
        let old = *at;
        run(at, motion, knowledge);
        if routine.is_some() || fighter.is_some() {
            self.spatial.moved(id, *plane, old, *at);
        }
    }

    /// Each observer writes only its own memory. No other observer reads it. Gives the cells
    /// each has just found something in that nobody can walk over.
    pub(super) fn perceive_objects(&mut self, area: &Area, tick: u64) -> Vec<(PersistentId, Cell)> {
        self.find_changes();
        let taken = self.find_things(area);
        self.sample_objects(area, tick, true, |seen, detections| {
            seen.refresh(detections);
            Some(())
        })
        .expect("ordinary perception always refreshes");
        self.changes.settle();
        taken
    }

    fn sample_objects(
        &mut self,
        area: &Area,
        tick: u64,
        looks: bool,
        mut sample: impl FnMut(&mut Sightings, &mut dyn Iterator<Item = Known>) -> Option<()>,
    ) -> Option<()> {
        #[cfg(test)]
        let expected = self.look_everywhere(area, tick, looks);
        let (held, stocks) = if self.anybody_looks() {
            (self.open_to_search(), self.stocks())
        } else {
            Default::default()
        };
        let mut far = Vec::new();
        for (&observer, &position, &plane, knowledge, seen, purse) in self
            .storage
            .query::<(
                &PersistentId,
                &Pos,
                &Plane,
                &Knowledge,
                &mut Sightings,
                Option<&Purse>,
            )>()
            .iter()
        {
            if self.spared(plane, position, knowledge) {
                seen.look_on(tick);
                continue;
            }
            let eye = Eye {
                area: plane.area(area)?,
                position,
                plane,
                knowledge,
                tick,
                look: Look::Near,
            };
            self.far_off(&eye, observer, seen, looks, &mut far);
            let nearby = self.spatial.near(plane, position, knowledge.sight_units());
            sample(
                seen,
                &mut nearby
                    .into_iter()
                    .filter(|&id| id != observer)
                    .flat_map(|id| {
                        let (people, eye) = (&*self, &eye);
                        let held = held.get(&id).into_iter().flatten();
                        // Goods are for those who deal in money.
                        let stock = stocks.get(&id).filter(|_| purse.is_some());
                        let stock = stock.into_iter().flatten();
                        people.detect(eye, observer, id).into_iter().chain(
                            held.copied()
                                .chain(stock.map(|&item| (item, TRADE_REACH)))
                                .filter_map(move |(item, reach)| {
                                    people.detect_held(eye, observer, id, item, reach)
                                }),
                        )
                    })
                    .chain(far.drain(..)),
            )?;
        }
        #[cfg(test)]
        self.check_looked(expected, tick);
        Some(())
    }

    /// What `observer` has in view beyond where everything is noticed: where all that already was
    /// in view is now, and what its turn finds or loses. Without `looks` only the first.
    fn far_off(
        &self,
        eye: &Eye<'_>,
        observer: PersistentId,
        seen: &Sightings,
        looks: bool,
        found: &mut Vec<Known>,
    ) {
        found.clear();
        let (knowledge, plane) = (eye.knowledge, eye.plane);
        if knowledge.far_sight_units(0).is_none() {
            return;
        }
        let Some(turns) = self.spatial.turns_on(plane) else {
            return;
        };
        let near = knowledge.sight_units();
        let mut look = |id: PersistentId, longest: i32, known: bool, looks: bool| {
            let reach = knowledge.far_sight_units(longest).expect("sees by size");
            if reach == near {
                return;
            }
            let reach = reach + if known { noticing::LINGER } else { 0 };
            found.extend(self.detect_with(eye, observer, id, |at| {
                // Out of range, or the look at everything near has already found it.
                if !within(eye.position, at, reach) || eye.sees(at) {
                    return None;
                }
                // That look asks for land in sight all along the line besides. Whoever comes
                // closer over a clear line stays in sight without it, and is gone at once behind
                // anything.
                Some(match looks || eye.near(at) {
                    true => Look::Far { reach },
                    false => Look::Following { reach },
                })
            }));
        };
        let tick_turn = eye.tick % noticing::TURNS;
        for id in seen.in_view() {
            if !looks || noticing::turn(id) != tick_turn {
                // Whatever is gone from this floor or too small has no turn.
                if let Some(longest) = super::spatial::Index::longest_in(turns, id) {
                    look(id, longest, true, false);
                }
            }
        }
        if looks {
            for &(id, longest) in &turns[tick_turn as usize] {
                if id != observer {
                    look(id, longest, seen.has_in_view(id), true);
                }
            }
        }
        // Not by whose turn it was: a loaded world has them in the same order.
        if found.len() > 1 {
            found.sort_unstable_by_key(|known| known.target);
        }
    }

    /// What each fallen body still holds, each open chest, sack and cart, and from how
    /// far it can be made out, read before observers borrow their own
    /// memories. The living keep theirs to themselves, and so do a closed
    /// chest and a cart that somebody pulls.
    fn open_to_search(&self) -> BTreeMap<PersistentId, Vec<(PersistentId, i32)>> {
        let mut found: BTreeMap<_, Vec<_>> = self
            .storage
            .query::<(&PersistentId, &Fighter, &Sightings)>()
            .iter()
            .filter(|(_, fighter, _)| !fighter.alive())
            .map(|(&id, _, seen)| {
                let carried = |k: &&Known| matches!(k.state, Seen::Carried);
                let held = seen.records.values().filter(carried);
                (id, held.map(|k| (k.target, PICKUP_REACH)).collect())
            })
            .collect();
        for (&id, &Inside(holder)) in self.storage.query::<(&PersistentId, &Inside)>().iter() {
            if let Some(reach) = self.search_reach(holder) {
                found.entry(holder).or_default().push((id, reach));
            }
        }
        // The storage has an order of its own.
        found.values_mut().for_each(|held| held.sort_unstable());
        found
    }

    /// Things can be made out only from where their holder can be searched, or
    /// traded with.
    fn detect_held(
        &self,
        eye: &Eye<'_>,
        observer: PersistentId,
        body: PersistentId,
        target: PersistentId,
        reach: i32,
    ) -> Option<Known> {
        let row = self.storage.entity(self.by_id[&body]).unwrap();
        let (at, plane) = (*row.get::<&Pos>().unwrap(), *row.get::<&Plane>().unwrap());
        // Before any look along the way there: most are out of reach.
        if !within(eye.position, at, reach) {
            return None;
        }
        let seen = self.item_sighting(eye, observer, target, at, plane, reach)?;
        Some(Known {
            target,
            state: Seen::Held(seen),
        })
    }

    fn item_sighting(
        &self,
        eye: &Eye<'_>,
        observer: PersistentId,
        target: PersistentId,
        at: Pos,
        plane: Plane,
        reach: i32,
    ) -> Option<Sighting> {
        let item = self.storage.get::<&Item>(self.by_id[&target]).unwrap();
        let known = || self.read_appraiser(observer, |a| a.knows(target)) == Some(true);
        let name = if !eye.near(at) {
            String::new()
        } else if item.labelled() || known() {
            item.identified_name()
        } else {
            item.unidentified_name()
        };
        let mut seen = eye.sighting(at, plane, reach, &name, Velocity::default())?;
        // A type key only: identical for every material and every observer.
        seen.appearance = item.appearance().into();
        Some(seen)
    }

    fn detect(&self, eye: &Eye<'_>, observer: PersistentId, target: PersistentId) -> Option<Known> {
        self.detect_with(eye, observer, target, |_| Some(eye.look))
    }

    fn detect_with(
        &self,
        base: &Eye<'_>,
        observer: PersistentId,
        target: PersistentId,
        look_at: impl FnOnce(Pos) -> Option<Look>,
    ) -> Option<Known> {
        let row = self.storage.entity(self.by_id[&target]).unwrap();
        let at = *row.get::<&Pos>().unwrap();
        let eye = &Eye {
            look: look_at(at)?,
            ..*base
        };
        let plane = *row.get::<&Plane>().unwrap();
        let state = if let Some(fighter) = row.get::<&Fighter>() {
            let mut seen = eye.sighting(at, plane, 0, "", Velocity::default())?;
            seen.moves = fighter.alive();
            if fighter.is_person() {
                seen.velocity = row.get::<&Motion>().unwrap().velocity;
                if let Some(routine) = row.get::<&Routine>().filter(|_| eye.near(at)) {
                    seen.name.clone_from(&routine.name);
                }
                Seen::Resident(seen)
            } else {
                Seen::Combatant(seen)
            }
        } else if row.has::<Item>() {
            Seen::Item(self.item_sighting(eye, observer, target, at, plane, PICKUP_REACH)?)
        } else if let Some(chest) = row.get::<&Chest>() {
            chest.seen(eye, at, plane)?
        } else if let Some(sack) = row.get::<&Sack>() {
            sack.seen(eye, at, plane)?
        } else if let Some(cart) = row.get::<&Cart>() {
            cart.seen(eye, at, plane, row.has::<Drawn>())?
        } else {
            let mut seen = eye.sighting(at, plane, 0, "", Velocity::default())?;
            seen.moves = true;
            if is_person(None, || row.has::<Routine>()) {
                seen.velocity = row.get::<&Motion>().unwrap().velocity;
                if let Some(routine) = row.get::<&Routine>().filter(|_| eye.near(at)) {
                    seen.name.clone_from(&routine.name);
                }
                Seen::Resident(seen)
            } else {
                Seen::Combatant(seen)
            }
        };
        Some(Known { target, state })
    }

    pub(super) fn chest(&self, id: PersistentId) -> Option<Chest> {
        let chest = self.storage.get::<&Chest>(*self.by_id.get(&id)?);
        chest.ok().map(|chest| *chest)
    }

    pub(super) fn is_sack(&self, id: PersistentId) -> bool {
        let entity = self.by_id.get(&id);
        entity.is_some_and(|&entity| self.storage.get::<&Sack>(entity).is_ok())
    }

    fn is_empty(&self, holder: PersistentId) -> bool {
        let mut inside = self.storage.query::<&Inside>();
        !inside.iter().any(|&Inside(other)| other == holder)
    }

    /// Those of one floor that fill their cell, in persistent ID order.
    pub(super) fn chests(&self, plane: Plane) -> &[(PersistentId, Pos)] {
        self.shut.on(plane)
    }

    pub(super) fn open(&mut self, id: PersistentId) {
        self.changes.alter();
        self.storage
            .query_one_mut::<&mut Chest>(self.by_id[&id])
            .unwrap()
            .opened = true;
    }

    /// The piece if `source` holds it, and the cells it shares there.
    pub(super) fn held_in(
        &self,
        source: PersistentId,
        id: PersistentId,
    ) -> Option<(Item, Placement)> {
        match self.by_id.get(&id).map(|_| self.place(id)) {
            Some(Ok(Place::Carried(owner, place))) if owner == source => {
                Some((self.item(id)?, place))
            }
            // Nothing inside has a cell of its own, so like lies with like.
            Some(Ok(Place::Inside(holder))) if holder == source => {
                Some((self.item(id)?, Placement::CORNER))
            }
            _ => None,
        }
    }

    /// What a blow leaves of this piece. Its condition, if that changed.
    pub(super) fn wear_down(
        &mut self,
        id: PersistentId,
        blow: impl FnOnce(&mut Item) -> Option<Durability>,
    ) -> Option<Condition> {
        let mut item = self.storage.get::<&mut Item>(self.by_id[&id]).ok()?;
        let before = item.gauge()?.condition();
        let after = blow(&mut item)?.condition();
        (after != before).then_some(after)
    }

    /// Stands in for the blows of many fights.
    #[cfg(test)]
    pub(super) fn wear_item(&mut self, id: PersistentId, amount: u32) {
        self.storage
            .get::<&mut Item>(self.by_id[&id])
            .unwrap()
            .damage(amount);
        let link = self.storage.get::<&CarriedBy>(self.by_id[&id]);
        let holder = link.ok().map(|link| link.0);
        if let Some(holder) = holder {
            self.count_cells(holder);
        }
    }

    #[cfg(test)]
    pub(super) fn remember(&mut self, observer: PersistentId, seen: Sightings) {
        self.changes.alter();
        self.storage
            .insert_one(self.by_id[&observer], seen)
            .unwrap();
    }

    #[cfg(test)]
    pub(super) fn lengthen(&mut self, id: PersistentId, longest: i32) {
        self.spatial.lengthen(id, self.plane(id), longest);
    }

    /// What anybody remembers of it stays.
    pub(super) fn forget_entity(&mut self, id: PersistentId) {
        self.changes.alter();
        let parts = self.components(id);
        if let Some(position) = parts.position
            && parts.found_by_sight()
        {
            self.spatial.remove(id, parts.plane.unwrap(), position);
        }
        if let (Some(plane), Some(chest)) = (parts.plane, parts.chest) {
            self.shut.remove(id, plane, chest);
        }
        self.storage
            .despawn(self.by_id.remove(&id).unwrap())
            .unwrap();
    }

    fn ordered_ids(&self) -> impl Iterator<Item = PersistentId> + '_ {
        self.by_id.keys().copied()
    }
}

// One closed list for attachment, copying, equality and the typed H1 input.
// A new component inserted outside this list must fail loudly, even in release.
macro_rules! components {
    ($($field:ident: $ty:ty),+ $(,)?) => {
        #[derive(Clone, Debug, Default, PartialEq, Eq)]
        pub(super) struct Components {
            $(pub(super) $field: Option<$ty>,)+
        }

        impl Individuals {
            fn restore(&mut self, id: PersistentId, parts: Components) {
                self.changes.alter();
                if let Some(position) = parts.position
                    && parts.found_by_sight()
                {
                    let plane = parts.plane.expect("placed target");
                    self.spatial.insert(id, plane, position, parts.longest());
                }
                if let Some(placed) = &parts.placed {
                    let (plane, at) = (parts.plane, parts.position);
                    let (plane, at) = plane.zip(at).expect("it lies somewhere");
                    let free = self.covered.insert(id, plane, at.cell(), placed);
                    free.expect("room for it");
                }
                if let (Some(plane), Some(at), Some(chest)) = (parts.plane, parts.position, parts.chest) {
                    self.shut.insert(id, plane, at, chest);
                }
                let handle = self.storage.spawn((id,));
                $(if let Some(value) = parts.$field {
                    self.storage.insert_one(handle, value).unwrap();
                })+
                assert!(self.by_id.insert(id, handle).is_none());
            }

            fn components(&self, id: PersistentId) -> Components {
                let entity = self.storage.entity(self.by_id[&id]).unwrap();
                assert_eq!(*entity.get::<&PersistentId>().unwrap(), id);
                let parts = Components {
                    $($field: entity.get::<&$ty>().map(|value| (*value).clone()),)+
                };
                assert_eq!(entity.len(), 1 $(+ usize::from(parts.$field.is_some()))+,
                    "unregistered ECS component");
                parts
            }
        }
    };
}

components! {
    position: Pos,
    plane: Plane,
    motion: Motion,
    knowledge: Knowledge,
    item: Item,
    carried_by: CarriedBy,
    shed_from: ShedFrom,
    inside: Inside,
    chest: Chest,
    sack: Sack,
    cart: Cart,
    placed: Placed,
    drawn: Drawn,
    stocked_by: StockedBy,
    bag: Bag,
    purse: Purse,
    shop: Shop,
    keeps_shop: KeepsShop,
    calling: Calling,
    ties: Ties,
    trading_house: TradingHouse,
    rescuer: Rescuer,
    routine: Routine,
    fighter: Fighter,
    animal: Animal,
    drive: Drive,
    abilities: Abilities,
    seat: Seat,
    attention: Attention,
    tread: Tread,
    metabolism: Metabolism,
    felled: Felled,
    sightings: Sightings,
    appraiser: Appraiser,
}

impl Components {
    /// Whether the index holds it once it is placed.
    fn found_by_sight(&self) -> bool {
        self.item.is_some()
            || self.routine.is_some()
            || self.fighter.is_some()
            || self.chest.is_some()
            || self.sack.is_some()
            || self.cart.is_some()
    }

    /// The longest side of what is drawn of it.
    fn longest(&self) -> i32 {
        if let Some(fighter) = &self.fighter {
            fighter.longest()
        } else if let Some(item) = &self.item {
            item.longest()
        } else if self.chest.is_some() {
            noticing::CHEST
        } else if self.sack.is_some() {
            noticing::SACK
        } else if self.cart.is_some() {
            noticing::CART
        } else {
            noticing::PERSON
        }
    }
}

impl Individuals {
    /// Include the allocation high-water mark even after removals.
    pub(super) fn projection(
        &self,
    ) -> (&Ids, impl Iterator<Item = (PersistentId, Components)> + '_) {
        assert_eq!(self.storage.len() as usize, self.by_id.len());
        (
            &self.ids,
            self.ordered_ids().map(|id| (id, self.components(id))),
        )
    }
}

impl Clone for Individuals {
    fn clone(&self) -> Self {
        let (ids, records) = self.projection();
        let mut copy = Self {
            ids: ids.clone(),
            ..Self::default()
        };
        for (id, parts) in records {
            copy.restore(id, parts);
        }
        copy
    }
}

impl PartialEq for Individuals {
    fn eq(&self, other: &Self) -> bool {
        let (ids, records) = self.projection();
        let (other_ids, other_records) = other.projection();
        ids == other_ids && records.eq(other_records)
    }
}

impl Eq for Individuals {}

#[cfg(test)]
impl std::fmt::Debug for Individuals {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let (ids, records) = self.projection();
        f.debug_tuple("Individuals")
            .field(ids)
            .field(&records.collect::<Vec<_>>())
            .finish()
    }
}

impl Individuals {
    pub(super) fn spawn_one(&mut self, parts: Components) -> PersistentId {
        let id = self.ids.allocate();
        self.restore(id, parts);
        id
    }

    pub(super) fn make_fighter(&mut self, id: PersistentId, fighter: Fighter) {
        self.changes.alter();
        let entity = self.by_id[&id];
        let (&position, &plane) = self
            .storage
            .query_one_mut::<(&Pos, &Plane)>(entity)
            .unwrap();
        let longest = fighter.longest();
        self.storage.insert_one(entity, fighter).unwrap();
        // Whoever has a day of their own is found by sight already.
        if self.storage.get::<&Routine>(entity).is_ok() {
            self.spatial.lengthen(id, plane, longest);
        } else {
            self.spatial.insert(id, plane, position, longest);
        }
    }

    /// What somebody in view looks like, in the world of `seed`.
    pub(super) fn look(&self, id: PersistentId, seed: u64) -> PersonLook {
        PersonLook::new(seed, id, self.calling(id))
    }

    pub(super) fn calling(&self, id: PersistentId) -> Option<Calling> {
        self.storage
            .get::<&Calling>(*self.by_id.get(&id)?)
            .ok()
            .map(|c| *c)
    }

    pub(super) fn dress(&mut self, id: PersistentId, calling: Calling) {
        self.changes.alter();
        self.storage.insert_one(self.by_id[&id], calling).unwrap();
    }

    pub(super) fn ties(&self, id: PersistentId) -> Ties {
        self.storage
            .get::<&Ties>(self.by_id[&id])
            .map_or(Ties::default(), |t| *t)
    }

    pub(super) fn set_ties(&mut self, id: PersistentId, ties: Ties) {
        self.storage.insert_one(self.by_id[&id], ties).unwrap();
    }

    /// How somebody in view holds themselves, if they have a body.
    pub(super) fn pose(&self, id: PersistentId) -> Option<Pose> {
        let row = self.storage.entity(*self.by_id.get(&id)?).ok()?;
        let facing = row.get::<&Motion>()?.facing();
        Some(row.get::<&Fighter>()?.pose(facing))
    }

    pub(super) fn fighter(&self, id: PersistentId) -> Option<Fighter> {
        self.storage
            .get::<&Fighter>(*self.by_id.get(&id)?)
            .ok()
            .map(|f| (*f).clone())
    }

    pub(super) fn fighter_mut(&mut self, id: PersistentId) -> &mut Fighter {
        self.storage
            .query_one_mut::<&mut Fighter>(self.by_id[&id])
            .unwrap()
    }

    pub(super) fn fighters(&self) -> Vec<PersistentId> {
        let mut ids: Vec<_> = self
            .storage
            .query::<(&PersistentId, &Fighter)>()
            .iter()
            .map(|(&id, _)| id)
            .collect();
        ids.sort_unstable();
        ids
    }

    #[cfg(test)]
    pub(super) fn take_body(&mut self, id: PersistentId) {
        self.changes.alter();
        let entity = self.by_id[&id];
        self.storage.remove::<(Fighter, Drive)>(entity).unwrap();
    }

    #[cfg(test)]
    pub(super) fn creatures(&self) -> Vec<PersistentId> {
        let mut ids = self.fighters();
        ids.retain(|&id| self.fighter(id).unwrap().is_creature());
        ids
    }

    pub(super) fn drive(&self, id: PersistentId) -> Option<Drive> {
        let drive = self.storage.get::<&Drive>(*self.by_id.get(&id)?);
        drive.ok().map(|drive| (*drive).clone())
    }

    /// Whether `id` has a drive that goes for such a one.
    pub(super) fn wants(&self, id: PersistentId, other: &Fighter) -> bool {
        let drive = self.storage.get::<&Drive>(self.by_id[&id]);
        drive.is_ok_and(|drive| drive.wants(other))
    }

    /// Everyone with a drive, in persistent ID order.
    pub(super) fn driven(&self) -> Vec<(PersistentId, Drive)> {
        let mut found: Vec<_> = self
            .storage
            .query::<(&PersistentId, &Drive)>()
            .iter()
            .map(|(&id, drive)| (id, drive.clone()))
            .collect();
        found.sort_unstable_by_key(|&(id, _)| id);
        found
    }

    /// The living who want somebody, on the floors `on` picks.
    pub(super) fn seekers(&self, on: impl Fn(Plane) -> bool) -> Vec<(PersistentId, Drive)> {
        self.storage
            .query::<(&PersistentId, &Drive, &Plane, &Fighter)>()
            .iter()
            .filter(|(_, drive, plane, fighter)| {
                on(**plane) && drive.home().is_some() && fighter.alive()
            })
            .map(|(&id, drive, ..)| (id, drive.clone()))
            .collect()
    }

    /// The living whom only a drive moves, in persistent ID order, the floor each is on, and what
    /// the dwellers among them attend to.
    pub(super) fn hunters(&self) -> Vec<(PersistentId, Drive, Plane, Option<Dwells>)> {
        let mut found: Vec<_> = self
            .storage
            .query::<(
                &PersistentId,
                &Drive,
                &Plane,
                &Fighter,
                Option<(&Seat, &Attention)>,
            )>()
            .without::<&Routine>()
            .iter()
            .filter(|(_, _, _, fighter, _)| fighter.alive())
            .map(|(&id, drive, &plane, _, dwells)| {
                let dwells = dwells.map(|(&Seat(seat), &own)| (seat, own));
                (id, drive.clone(), plane, dwells)
            })
            .collect();
        found.sort_unstable_by_key(|&(id, ..)| id);
        found
    }

    pub(super) fn dwells(&self, id: PersistentId) -> Option<Dwells> {
        let mut query = self
            .storage
            .query_one::<(&Seat, &Attention)>(*self.by_id.get(&id)?);
        query.get().ok().map(|(&Seat(seat), &own)| (seat, own))
    }

    /// Everybody on this floor who attends to what goes on, and how well each hears, in persistent
    /// ID order.
    pub(super) fn listeners(&self, plane: Plane) -> Vec<(PersistentId, u32)> {
        let mut found: Vec<_> = self
            .storage
            .query::<(&PersistentId, &Plane, &Drive, &Fighter)>()
            .with::<(&Seat, &Attention)>()
            .iter()
            .filter(|&(_, &on, _, fighter)| on == plane && fighter.alive())
            .map(|(&id, _, drive, _)| (id, drive.hunt.hearing))
            .collect();
        found.sort_unstable();
        found
    }

    pub(super) fn tread(&self, id: PersistentId) -> Option<Tread> {
        let tread = self.storage.get::<&Tread>(*self.by_id.get(&id)?);
        tread.ok().map(|tread| (*tread).clone())
    }

    pub(super) fn set_tread(&mut self, id: PersistentId, tread: Tread) {
        *self
            .storage
            .query_one_mut::<&mut Tread>(self.by_id[&id])
            .unwrap() = tread;
    }

    pub(super) fn make_tread(&mut self, id: PersistentId, tread: Tread) {
        self.storage.insert_one(self.by_id[&id], tread).unwrap();
    }

    pub(super) fn set_attention(&mut self, id: PersistentId, own: Attention) {
        *self
            .storage
            .query_one_mut::<&mut Attention>(self.by_id[&id])
            .unwrap() = own;
    }

    /// What `pick` makes of every fighter in one pass, in no particular order.
    pub(super) fn pick_fighters<T>(
        &self,
        pick: impl Fn(PersistentId, &Fighter, Plane) -> Option<T>,
    ) -> Vec<T> {
        self.storage
            .query::<(&PersistentId, &Fighter, &Plane)>()
            .iter()
            .filter_map(|(&id, fighter, &plane)| pick(id, fighter, plane))
            .collect()
    }

    pub(super) fn give_drive(&mut self, id: PersistentId, drive: Drive) {
        self.storage.insert_one(self.by_id[&id], drive).unwrap();
    }

    #[cfg(test)]
    pub(super) fn move_home(&mut self, id: PersistentId, home: Pos) {
        use super::world::combat::Want;
        let mut drive = self.storage.get::<&mut Drive>(self.by_id[&id]).unwrap();
        drive.want = Want::Intruders(home);
        if let Ok(mut seat) = self.storage.get::<&mut Seat>(self.by_id[&id]) {
            seat.0 = home;
        }
    }

    #[cfg(test)]
    pub(super) fn keeps_routine(&self, id: PersistentId) -> bool {
        self.storage.get::<&Routine>(self.by_id[&id]).is_ok()
    }

    // The same item changes custody twice: worn -> on the ground -> picked up,
    // through the normal bag command or off the body it stays linked to.
    // It lands at `at` on the owner's own plane.
    pub(super) fn drop_armor(&mut self, owner: PersistentId, armor: PersistentId, at: Pos) {
        let plane = self.plane(owner);
        let from = self.relocate(armor, Place::Ground(plane, at));
        assert!(matches!(from, Place::Carried(id, Placement::Worn(_)) if id == owner));
        self.unburden(owner, armor);
        self.storage
            .insert_one(self.by_id[&armor], ShedFrom(owner))
            .unwrap();
    }

    /// `owner` puts a piece from its grid down where it stands, on its own
    /// plane, or into `sack`. Having just put it there, `owner` remembers it there under
    /// the same handle; seeing it again is left to the next sampling.
    pub(super) fn lay_down(
        &mut self,
        owner: PersistentId,
        target: PersistentId,
        sack: Option<PersistentId>,
        name: String,
        tick: u64,
    ) {
        let (at, plane) = {
            let row = self.storage.entity(self.by_id[&sack.unwrap_or(owner)]);
            let row = row.unwrap();
            (*row.get::<&Pos>().unwrap(), *row.get::<&Plane>().unwrap())
        };
        let entity = self.by_id[&target];
        let appearance = self
            .storage
            .get::<&Item>(entity)
            .unwrap()
            .appearance()
            .into();
        let to = sack.map_or(Place::Ground(plane, at), Place::Inside);
        let from = self.relocate(target, to);
        assert!(matches!(from, Place::Carried(id, Placement::Grid { .. }) if id == owner));
        let seen = Sighting {
            name,
            appearance,
            plane,
            position: at,
            velocity: Default::default(),
            visible: false,
            moves: false,
            last_seen_tick: tick,
            in_reach: false,
        };
        let seen = sack.map_or(Seen::Item as fn(_) -> _, |_| Seen::Held)(seen);
        self.storage
            .get::<&mut Sightings>(self.by_id[&owner])
            .unwrap()
            .set_down(target, seen);
    }

    /// Everything the index places within `radius`, in persistent ID order.
    pub(super) fn placed_near(
        &self,
        plane: Plane,
        at: Pos,
        radius: i32,
    ) -> Vec<(PersistentId, Pos)> {
        self.spatial
            .near(plane, at, radius)
            .into_iter()
            .map(|id| (id, *self.storage.get::<&Pos>(self.by_id[&id]).unwrap()))
            .filter(|&(_, p)| within(at, p, radius))
            .collect()
    }

    pub(super) fn remember_carried(&mut self, owner: PersistentId, target: PersistentId) {
        self.changes.alter();
        self.storage
            .get::<&mut Sightings>(self.by_id[&owner])
            .unwrap()
            .record_carried(target);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::explore::{Cell, MoveIntent, SurfaceTuning, fixture};

    fn spawn(people: &mut Individuals, x: i32) -> PersistentId {
        let [((), id)] = people.spawn_characters([(
            (),
            Cell::new(x, 34).center(),
            Motion::new(MoveIntent::STOP),
            Knowledge::new(&fixture::frontier(), SurfaceTuning::STANDARD),
        )]);
        id
    }

    #[test]
    #[should_panic(expected = "duplicate character key")]
    fn ambiguous_creation_keys_are_rejected() {
        let request = (
            1,
            Cell::new(4, 34).center(),
            Motion::new(MoveIntent::STOP),
            Knowledge::new(&fixture::frontier(), SurfaceTuning::STANDARD),
        );
        Individuals::default().spawn_characters([request.clone(), request]);
    }

    #[test]
    fn deletion_and_clone_never_reuse_ids() {
        let mut people = Individuals::default();
        let first = spawn(&mut people, 4);
        let last = spawn(&mut people, 5);
        people
            .storage
            .despawn(people.by_id.remove(&last).unwrap())
            .unwrap();
        let mut copy = people.clone();
        let next = spawn(&mut people, 6);
        assert!(first < last && last < next);
        assert_eq!(spawn(&mut copy, 6), next);
        assert_eq!(people, copy);
    }

    #[test]
    #[should_panic(expected = "unregistered ECS component")]
    fn an_unregistered_component_cannot_be_silently_dropped() {
        let mut people = Individuals::default();
        let first = spawn(&mut people, 4);
        people
            .storage
            .insert_one(people.by_id[&first], 1u8)
            .unwrap();
        let _ = people.clone();
    }

    #[test]
    fn processing_order_is_independent_of_storage_order() {
        let mut people = Individuals::default();
        let first = spawn(&mut people, 4);
        let second = spawn(&mut people, 5);
        let mut reversed = Individuals {
            ids: people.ids.clone(),
            ..Individuals::default()
        };
        for id in [second, first] {
            people.read_character(id, |p, m, k| reversed.insert(id, p, m.clone(), k.clone()));
        }
        let query_ids = |world: &Individuals| {
            world
                .storage
                .query::<&PersistentId>()
                .iter()
                .copied()
                .collect::<Vec<_>>()
        };
        assert_ne!(query_ids(&people), query_ids(&reversed));
        assert_eq!(reversed.ordered_ids().collect::<Vec<_>>(), [first, second]);
        assert_eq!(people, reversed);
        assert_eq!(reversed, reversed.clone());
    }
}
