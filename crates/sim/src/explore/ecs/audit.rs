//! Whether every individual is still the same one and in exactly one valid
//! place, read from the storage itself and not from what anyone observes.
//! [`crate::explore::Audit`] is the public side.
use super::place::{Holds, Misplaced};
use super::*;
use goccha_items::{GearKey, Wear};
use std::collections::BTreeSet;

#[cfg(test)]
mod spoil;
#[cfg(test)]
pub(in crate::explore) use spoil::Spoil;

/// What is wrong. Which individual it is stays inside the simulation.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Flaw {
    /// One that was there is no more, and no permit covers it.
    Missing,
    /// One is there that was not.
    Extra,
    /// The same individual is now another kind of thing.
    Changed,
    /// The storage and the directory of individuals disagree.
    Unregistered,
    /// Nowhere, or outside its floor.
    Unplaced,
    /// On the ground, carried, in a chest or a sack or in a shop, and more than one of them at once.
    TwoPlaces,
    /// Carried by nobody who exists and has a bag, or in no chest or sack. A fallen
    /// body is somebody.
    NoCarrier,
    /// For sale at nobody's who exists and trades, nor held by the trading house.
    NoKeeper,
    /// A shop's duty held by one who cannot hold it, pointing at no shop, or held by two.
    Duty,
    /// The money there is in all purses is not what there was.
    Money,
    /// The carrier does not hold it exactly once, or holds what it has not.
    Unheld,
    /// The bag's cells, weight or worn slots do not follow from what is in it.
    Bag,
    /// A body's own armour is not what it wears, or a fallen one still has it.
    Armor,
    /// Said to have come off somebody who has not fallen on this floor.
    Shed,
    /// The index that sight and reach search has it nowhere, elsewhere or twice.
    Unindexed,
    /// A sack with nothing in it.
    EmptySack,
    /// A cart pulled by one who cannot have it, or two by the same one.
    Drawn,
    /// The game accepted using a piece up, and all of the row are still there.
    Unspent,
    /// Ticks passed without a check, or since the permit.
    Unchecked,
}

impl std::fmt::Display for Flaw {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(match self {
            Self::Missing => "an item or a body is no more",
            Self::Extra => "there is an item or a body that was not there",
            Self::Changed => "an individual is another kind of thing now",
            Self::Unregistered => "the storage and its directory disagree",
            Self::Unplaced => "an item or a body is in no place on any floor",
            Self::TwoPlaces => "an item is in two places",
            Self::NoCarrier => "an item is carried by nobody",
            Self::NoKeeper => "an item is for sale at nobody's",
            Self::Duty => "a shop's duty is broken",
            Self::Money => "there is more or less money than there was",
            Self::Unheld => "a carrier and what it carries disagree",
            Self::Bag => "a bag does not add up",
            Self::Armor => "a body's armour is not what it wears",
            Self::Shed => "a piece came off a body that has not fallen there",
            Self::Unindexed => "the index of places is wrong",
            Self::EmptySack => "a sack has nothing in it",
            Self::Drawn => "a cart is pulled by one who cannot have it",
            Self::Unspent => "an item was used up and is still there",
            Self::Unchecked => "ticks passed without an audit",
        })
    }
}

/// What never changes about an individual as long as it is itself.
#[derive(Clone, Debug, PartialEq, Eq)]
enum Kind {
    Body,
    Chest,
    Cart,
    /// One that stays.
    Thing,
    /// Nowhere, like the trading house and the rescuer.
    Shop,
    House,
    Rescuer,
    Item {
        looks: String,
        made: Option<GearKey>,
    },
}

/// Everyone and everything alive at one instant, on all floors, by identity,
/// and all the money there is. Not the sacks: they come and go in ordinary play.
#[derive(Clone, Debug)]
pub(in crate::explore) struct Census {
    kinds: BTreeMap<PersistentId, Kind>,
    money: u64,
}

impl Census {
    /// Without `id`, if `sound` holds of the rest. Otherwise nothing changes.
    pub(in crate::explore) fn forget(
        &mut self,
        id: PersistentId,
        sound: impl FnOnce(&Self) -> Result<(), Flaw>,
    ) -> Result<(), Flaw> {
        let kind = self.kinds.remove(&id);
        let found = sound(self);
        if found.is_err() {
            self.kinds.extend(kind.map(|kind| (id, kind)));
        }
        found
    }
}

impl Individuals {
    /// Takes into `census` whoever and whatever is new on the floors of `made`, and what those
    /// carry. Anything new elsewhere stays unknown to it.
    pub(in crate::explore) fn admit(&self, census: &mut Census, made: &[Plane]) {
        let here = |id| match self.place(id) {
            Ok(Place::Ground(plane, _)) => made.contains(&plane),
            _ => false,
        };
        let there = |id| match self.place(id) {
            Ok(Place::Carried(owner, _)) => here(owner) && !census.kinds.contains_key(&owner),
            _ => here(id),
        };
        let now = self.census().kinds;
        let new: Vec<_> = now
            .into_iter()
            .filter(|(id, _)| !census.kinds.contains_key(id) && there(*id))
            .collect();
        census.kinds.extend(new);
    }

    pub(in crate::explore) fn census(&self) -> Census {
        let kind = |entity| match self.storage.get::<&Item>(entity) {
            Ok(item) => Kind::Item {
                looks: item.appearance().into(),
                made: item.source().cloned(),
            },
            Err(_) if self.storage.get::<&Chest>(entity).is_ok() => Kind::Chest,
            Err(_) if self.storage.get::<&Cart>(entity).is_ok() => Kind::Cart,
            Err(_) if self.storage.get::<&Placed>(entity).is_ok() => Kind::Thing,
            Err(_) if self.storage.get::<&Shop>(entity).is_ok() => Kind::Shop,
            Err(_) if self.storage.get::<&TradingHouse>(entity).is_ok() => Kind::House,
            Err(_) if self.storage.get::<&Rescuer>(entity).is_ok() => Kind::Rescuer,
            Err(_) => Kind::Body,
        };
        Census {
            kinds: self
                .lasting()
                .map(|id| (id, kind(self.by_id[&id])))
                .collect(),
            money: self.money(),
        }
    }

    /// All but the sacks, in persistent ID order.
    fn lasting(&self) -> impl Iterator<Item = PersistentId> {
        self.ordered_ids().filter(|&id| !self.is_sack(id))
    }

    /// How many there are, each on its floor, where sight searches, and with something in it.
    fn audit_sacks(&self, surface: &Area) -> Result<usize, Flaw> {
        let mut found = 0;
        for &id in self.by_id.keys().filter(|&&id| self.is_sack(id)) {
            let Ok(Place::Ground(plane, at)) = self.place(id) else {
                return Err(Flaw::Unplaced);
            };
            let floor = plane.area(surface).ok_or(Flaw::Unplaced)?;
            if !floor.contains(at.cell()) {
                return Err(Flaw::Unplaced);
            }
            if !self.spatial.holds(id, plane, at) {
                return Err(Flaw::Unindexed);
            }
            if self.is_empty(id) {
                return Err(Flaw::EmptySack);
            }
            if self.has_duty(id) {
                return Err(Flaw::Duty);
            }
            found += 1;
        }
        Ok(found)
    }

    pub(in crate::explore) fn gauges(&self) -> BTreeMap<PersistentId, Wear> {
        let mut items = self.storage.query::<(&PersistentId, &Item)>();
        let gear = items.iter();
        gear.filter_map(|(id, item)| Some((*id, item.wear()?)))
            .collect()
    }

    #[cfg(test)]
    pub(in crate::explore) fn surface_placed_cells(&self) -> Vec<Cell> {
        self.by_id
            .keys()
            .filter_map(|&id| match self.place(id) {
                Ok(Place::Ground(plane, at)) if plane.floor == 0 => Some(at.cell()),
                _ => None,
            })
            .collect()
    }

    pub(in crate::explore) fn alive(&self, id: PersistentId) -> bool {
        self.by_id.contains_key(&id)
    }

    /// The pieces of the row that `id` names in `owner`'s bag: those that share
    /// its cells, and are a stack for that reason alone.
    pub(in crate::explore) fn row_members(
        &self,
        owner: PersistentId,
        id: crate::explore::ObservedId,
    ) -> Option<Vec<PersistentId>> {
        self.read_observer(owner, |seen, _| {
            let carried = |k: &Known| {
                let held = matches!(k.state, Seen::Carried);
                held.then(|| self.carried(owner, k.target)).flatten()
            };
            let records = &seen?.records;
            let (_, place) = carried(records.get(&id)?)?;
            let same = |k: &&Known| carried(k).is_some_and(|(_, p)| p == place);
            Some(records.values().filter(same).map(|k| k.target).collect())
        })
    }

    /// The pieces like the one that `id` names in something `owner` looks into, there and in
    /// `owner`'s bag, where it joins them before one is used.
    pub(in crate::explore) fn found_members(
        &self,
        owner: PersistentId,
        id: crate::explore::ObservedId,
    ) -> Option<Vec<PersistentId>> {
        let holder = |id| self.place(id).ok()?.holder().map(|(holder, _)| holder);
        let target = self.read_observer(owner, |seen, _| {
            let known = seen?.records.get(&id)?;
            matches!(known.state, Seen::Held(_)).then_some(known.target)
        })?;
        let (item, from) = (self.item(target)?, holder(target)?);
        let near = |&id: &PersistentId| holder(id).is_some_and(|h| h == from || h == owner);
        let like = self.ordered_ids().filter(near);
        Some(
            like.filter(|&id| self.item(id).as_ref() == Some(&item))
                .collect(),
        )
    }

    /// Runs once a tick: nothing is cloned but the pieces in bags.
    pub(in crate::explore) fn audit(
        &self,
        surface: &Area,
        census: &Census,
        tick: u64,
    ) -> Result<(), Flaw> {
        if self.storage.len() as usize != self.by_id.len() {
            return Err(Flaw::Unregistered);
        }
        let mut live = self.lasting();
        for want in census.kinds.keys() {
            match live.next() {
                Some(id) if id == *want => {}
                Some(id) if id < *want => return Err(Flaw::Extra),
                _ => return Err(Flaw::Missing),
            }
        }
        if live.next().is_some() {
            return Err(Flaw::Extra);
        }
        let mut indexed = self.audit_sacks(surface)?;
        let (mut carried, mut held) = (Vec::new(), Vec::new());
        // On whose body, by custody. The traveller chooses theirs freely.
        let mut worn = Vec::new();
        // Judged last, as both follow from who carries what.
        let (mut fighters, mut bags) = (Vec::new(), Vec::new());
        let mut pullers = BTreeSet::new();
        let mut kept = BTreeSet::new();
        let mut covered = 0;
        for (id, kind) in self.lasting().zip(census.kinds.values()) {
            let entity = self.by_id[&id];
            let row = self.storage.entity(entity);
            let row = row.map_err(|_| Flaw::Unregistered)?;
            if row.get::<&PersistentId>().as_deref() != Some(&id) {
                return Err(Flaw::Unregistered);
            }
            let same = match kind {
                Kind::Shop => Some(row.has::<Shop>() && row.has::<Purse>()),
                Kind::House => Some(row.has::<TradingHouse>() && row.has::<Purse>()),
                Kind::Rescuer => Some(row.has::<Rescuer>() && row.has::<Purse>()),
                _ => None,
            };
            if let Some(same) = same {
                if self.has_duty(id)
                    || row
                        .get::<&Shop>()
                        .is_some_and(|s| s.vacant_since.is_some_and(|t| t > tick))
                {
                    return Err(Flaw::Duty);
                }
                // With a body or any other component it would be something else.
                if !same || row.len() != 3 || self.place(id) != Err(Misplaced::Nowhere) {
                    return Err(Flaw::Changed);
                }
                continue;
            }
            let place = self.place(id).map_err(|misplaced| match misplaced {
                Misplaced::Nowhere => Flaw::Unplaced,
                Misplaced::Twice => Flaw::TwoPlaces,
            })?;
            if let Place::Ground(plane, at) = place {
                let floor = plane.area(surface).ok_or(Flaw::Unplaced)?;
                if !floor.contains(at.cell()) {
                    return Err(Flaw::Unplaced);
                }
            }
            if !matches!(kind, Kind::Body) && self.has_duty(id) {
                return Err(Flaw::Duty);
            }
            let searched = match (kind, row.get::<&Item>()) {
                (Kind::Item { looks, made }, Some(item)) => {
                    if item.appearance() != looks || item.source() != made.as_ref() {
                        return Err(Flaw::Changed);
                    }
                    if let Some(shed) = row.get::<&ShedFrom>() {
                        self.audit_shed(shed.0, place)?;
                    }
                    if let Some((holder, holds)) = place.holder()
                        && !self.can_hold(holder, holds)
                    {
                        return Err(match holds {
                            Holds::Bag | Holds::Container => Flaw::NoCarrier,
                            Holds::Shop => Flaw::NoKeeper,
                        });
                    }
                    if let Place::Carried(owner, at) = place {
                        carried.push((owner, id));
                        if at == Placement::Worn(goccha_items::Slot::Body) {
                            worn.push((owner, id));
                        }
                    }
                    true
                }
                (Kind::Chest, None) if row.has::<Chest>() => {
                    if !matches!(place, Place::Ground(..)) {
                        return Err(Flaw::Unplaced);
                    }
                    true
                }
                (Kind::Cart, None) if row.has::<Cart>() => {
                    if !matches!(place, Place::Ground(..)) {
                        return Err(Flaw::Unplaced);
                    }
                    if let Some(&Drawn(puller)) = row.get::<&Drawn>().as_deref()
                        && !(self.can_draw(puller, id) && pullers.insert(puller))
                    {
                        return Err(Flaw::Drawn);
                    }
                    true
                }
                (Kind::Thing, None) if row.has::<Placed>() => {
                    let placed = row.get::<&Placed>().expect("just asked");
                    let Place::Ground(plane, at) = place else {
                        return Err(Flaw::Unplaced);
                    };
                    if !self.covered.holds(id, plane, at.cell(), &placed) {
                        return Err(Flaw::Unindexed);
                    }
                    covered += placed.cells(at.cell()).count();
                    false
                }
                (Kind::Body, None)
                    if !row.has::<Chest>()
                        && !row.has::<Cart>()
                        && !row.has::<Shop>()
                        && !row.has::<TradingHouse>()
                        && !row.has::<Rescuer>() =>
                {
                    if !matches!(place, Place::Ground(..)) {
                        return Err(Flaw::Unplaced);
                    }
                    let person =
                        is_person(row.get::<&Fighter>().as_deref(), || row.has::<Routine>());
                    if self.has_duty(id) && !person {
                        return Err(Flaw::Duty);
                    }
                    if let Some(&KeepsShop(shop)) = row.get::<&KeepsShop>().as_deref() {
                        let store = self
                            .by_id
                            .get(&shop)
                            .and_then(|&e| self.storage.get::<&Shop>(e).ok());
                        let alive = row.get::<&Fighter>().as_deref().is_none_or(Fighter::alive);
                        if store.is_none()
                            || !kept.insert(shop)
                            || (alive && store.is_some_and(|s| s.vacant_since.is_some()))
                        {
                            return Err(Flaw::Duty);
                        }
                    }
                    if let Some(seen) = row.get::<&Sightings>() {
                        let own = seen.records.values();
                        let own = own.filter(|k| matches!(k.state, Seen::Carried));
                        held.extend(own.map(|k| (id, k.target)));
                    }
                    if row.has::<Bag>() {
                        bags.push((id, entity));
                    }
                    let fights = row.has::<Fighter>();
                    if fights {
                        fighters.push((id, entity));
                    }
                    fights || row.has::<Routine>()
                }
                _ => return Err(Flaw::Changed),
            };
            if searched && let Place::Ground(plane, at) = place {
                if !self.spatial.holds(id, plane, at) {
                    return Err(Flaw::Unindexed);
                }
                indexed += 1;
            }
        }
        // Everyone is where they belong, so any more are elsewhere or twice.
        if self.spatial.len() != indexed || self.covered.len() != covered {
            return Err(Flaw::Unindexed);
        }
        carried.sort_unstable();
        held.sort_unstable();
        if carried != held {
            return Err(Flaw::Unheld);
        }
        for (id, entity) in fighters {
            let fighter = self.storage.get::<&Fighter>(entity).expect("just seen");
            let state = fighter.state();
            let link = |armor| {
                let link = self.storage.get::<&CarriedBy>(*self.by_id.get(&armor)?);
                link.ok().map(|link| (*link).clone())
            };
            if !armor_is_worn(id, fighter.wears_loot(), state.armor, link) {
                return Err(Flaw::Armor);
            }
            let other = |&(owner, piece): &_| owner == id && Some(piece) != state.armor;
            if fighter.armored() && worn.iter().any(other) {
                return Err(Flaw::Armor);
            }
        }
        for (owner, entity) in bags {
            let bag = self.storage.get::<&Bag>(entity).expect("just seen");
            self.validate_bag(owner, &bag).ok_or(Flaw::Bag)?;
        }
        let money = self
            .storage
            .query::<&Purse>()
            .iter()
            .try_fold(0u64, |sum, p| sum.checked_add(p.0));
        if money.is_none_or(|money| money > Purse::LIMIT || money != census.money) {
            return Err(Flaw::Money);
        }
        Ok(())
    }

    fn has_duty(&self, id: PersistentId) -> bool {
        let Some(&e) = self.by_id.get(&id) else {
            return false;
        };
        self.storage.get::<&KeepsShop>(e).is_ok()
            || self.storage.get::<&Calling>(e).is_ok()
            || self.storage.get::<&Ties>(e).is_ok()
    }

    fn audit_shed(&self, body: PersistentId, place: Place) -> Result<(), Flaw> {
        let fallen = self.fighter(body).is_some_and(|f| !f.alive());
        let there = matches!(place, Place::Ground(plane, _) if fallen && self.plane(body) == plane);
        there.then_some(()).ok_or(Flaw::Shed)
    }
}
