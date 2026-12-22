//! The only mapping from persistent IDs to runtime handles. Within a
//! phase and rule, process individuals in ID order, never in query order.
use std::collections::BTreeMap;

#[path = "knowledge/appraisal/ecs.rs"]
mod appraisal;
#[cfg(any(test, feature = "audit"))]
pub(super) mod audit;
#[path = "cart/ecs.rs"]
mod cart;
mod place;
pub(super) mod reconstruction;
#[path = "world/rescue/ecs.rs"]
mod rescue;
#[path = "trade/ecs.rs"]
mod trade;
#[path = "world/vitals/ecs.rs"]
mod vitals;

use super::observation::{Eye, PICKUP_REACH};
use super::spatial::{Index, Plane};
use super::step::{Known, PickupPlan, Seen, Sighting, Sightings};
use super::{Area, Pos, Velocity};

use super::appraisal::Appraiser;
use super::cart::{CART_REACH, Cart, Drawn};
use super::chest::{CHEST_REACH, Chest, Inside};
use super::identity::{Ids, PersistentId};
use super::items::inventory::Placement;
use super::knowledge::Knowledge;
use super::sack::{SACK_REACH, Sack};
use super::trade::{Purse, Shop, StockedBy, TRADE_REACH, TradingHouse};
use super::world::{
    Motion,
    combat::Fighter,
    rescue::{Felled, Rescuer},
    vitals::Metabolism,
};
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

#[derive(Default)]
pub(super) struct Individuals {
    ids: Ids,
    spatial: Index,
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
        let used_slots = self.used_slots(holder);
        let mut bag = self.storage.get::<&mut Bag>(self.by_id[&holder]).unwrap();
        bag.weight_g -= weight;
        bag.used_slots = used_slots;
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
            self.spatial.remove(id, *plane, *at);
            self.spatial.insert(id, to, arrival);
        }
        remember(*plane, knowledge);
        *at = arrival;
        *plane = to;
        motion.reset();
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

    // Each observer writes only its own memory. No other observer reads it.
    pub(super) fn perceive_objects(&mut self, area: &Area, tick: u64) {
        self.sample_objects(area, tick, |seen, detections| {
            seen.refresh(detections);
            Some(())
        })
        .expect("ordinary perception always refreshes");
    }

    fn sample_objects(
        &mut self,
        area: &Area,
        tick: u64,
        mut sample: impl FnMut(&mut Sightings, &mut dyn Iterator<Item = Known>) -> Option<()>,
    ) -> Option<()> {
        let held = self.open_to_search();
        let stocks = self.stocks();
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
            let eye = Eye {
                area: plane.area(area)?,
                position,
                plane,
                knowledge,
                tick,
            };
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
                    }),
            )?;
        }
        Some(())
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
        if !super::spatial::within(eye.position, at, reach) {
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
        let name = if item.labelled() || known() {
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
        let row = self.storage.entity(self.by_id[&target]).unwrap();
        let at = *row.get::<&Pos>().unwrap();
        let plane = *row.get::<&Plane>().unwrap();
        let state = if row.has::<Item>() {
            Seen::Item(self.item_sighting(eye, observer, target, at, plane, PICKUP_REACH)?)
        } else if let Some(chest) = row.get::<&Chest>() {
            chest.seen(eye, at, plane)?
        } else if let Some(sack) = row.get::<&Sack>() {
            sack.seen(eye, at, plane)?
        } else if let Some(cart) = row.get::<&Cart>() {
            cart.seen(eye, at, plane, row.has::<Drawn>())?
        } else {
            if row.has::<Fighter>() {
                return Some(Known {
                    target,
                    state: Seen::Combatant(eye.sighting(at, plane, 0, "", Velocity::default())?),
                });
            }
            let resident = row.get::<&Routine>().unwrap();
            let velocity = row.get::<&Motion>().unwrap().velocity;
            Seen::Resident(eye.sighting(at, plane, 0, &resident.name, velocity)?)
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

    /// Those of one floor, in persistent ID order.
    pub(super) fn chests(&self, plane: Plane) -> Vec<(PersistentId, Pos)> {
        let mut found: Vec<_> = self
            .storage
            .query::<(&PersistentId, &Plane, &Pos, &Chest)>()
            .iter()
            .filter(|&(_, &on, ..)| on == plane)
            .map(|(&id, _, &at, _)| (id, at))
            .collect();
        found.sort_unstable_by_key(|&(id, _)| id);
        found
    }

    pub(super) fn open(&mut self, id: PersistentId) {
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

    /// One blow's wear on this piece. Its condition, if that changed.
    pub(super) fn wear_down(&mut self, id: PersistentId) -> Option<Condition> {
        let mut item = self.storage.get::<&mut Item>(self.by_id[&id]).ok()?;
        let before = item.gauge()?.condition();
        let after = item.wear()?.condition();
        (after != before).then_some(after)
    }

    /// Stands in for the blows of many fights.
    #[cfg(test)]
    pub(super) fn wear_item(&mut self, id: PersistentId, amount: u16) {
        self.storage
            .get::<&mut Item>(self.by_id[&id])
            .unwrap()
            .damage(amount);
    }

    #[cfg(test)]
    pub(super) fn remember(&mut self, observer: PersistentId, seen: Sightings) {
        self.storage
            .insert_one(self.by_id[&observer], seen)
            .unwrap();
    }

    /// What anybody remembers of it stays.
    pub(super) fn forget_entity(&mut self, id: PersistentId) {
        let parts = self.components(id);
        if let Some(position) = parts.position
            && parts.found_by_sight()
        {
            self.spatial.remove(id, parts.plane.unwrap(), position);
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
                if let Some(position) = parts.position
                    && parts.found_by_sight()
                {
                    self.spatial.insert(id, parts.plane.expect("placed target"), position);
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
    drawn: Drawn,
    stocked_by: StockedBy,
    bag: Bag,
    purse: Purse,
    shop: Shop,
    trading_house: TradingHouse,
    rescuer: Rescuer,
    routine: Routine,
    fighter: Fighter,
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
        let entity = self.by_id[&id];
        let (&position, &plane) = self
            .storage
            .query_one_mut::<(&Pos, &Plane)>(entity)
            .unwrap();
        self.storage.insert_one(entity, fighter).unwrap();
        self.spatial.insert(id, plane, position);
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
            .filter(|&(_, p)| super::spatial::within(at, p, radius))
            .collect()
    }

    pub(super) fn remember_carried(&mut self, owner: PersistentId, target: PersistentId) {
        self.storage
            .get::<&mut Sightings>(self.by_id[&owner])
            .unwrap()
            .refresh(std::iter::once(Known {
                target,
                state: Seen::Carried,
            }));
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
