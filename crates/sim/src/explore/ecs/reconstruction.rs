//! Internal value rows at a completed observation boundary. H1c supplies
//! the corresponding area and elapsed tick. Domain components stay intact.
mod animal;
mod fighter;
mod metabolism;
mod records;
mod shop;
use super::*;
use crate::explore::CombatantKind;
use crate::explore::ability::AbilitiesRecord;
use crate::explore::appraisal::{AppraisalRules, AppraiserRecord};
use crate::explore::cart::DRAWN_WITHIN;
use crate::explore::identity::Control;
use crate::explore::knowledge::{objects::Associations, reconstruction::Memories};
use crate::explore::spatial::within;
use crate::explore::thing::{Covered, Piece, Placed};
use crate::explore::trade::{Prices, caravan::Caravan};
use goccha_definitions::content::Rules;
use std::collections::BTreeSet;
use std::sync::Arc;

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(in crate::explore) struct Population {
    high: u64,
    control: u64,
    /// What the things among the rows are pieces of.
    pieces: Vec<Piece>,
    pub(in crate::explore) rows: Vec<(u64, Row)>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(in crate::explore) struct Row {
    position: Option<Pos>,
    plane: Option<Plane>,
    motion: Option<Motion>,
    knowledge: Option<Memories>,
    item: Option<records::ItemRecord>,
    carried_by: Option<u64>,
    #[serde(with = "records::placement")]
    placement: Option<Placement>,
    shed_from: Option<u64>,
    inside: Option<u64>,
    chest: Option<Chest>,
    sack: Option<Sack>,
    cart: Option<Cart>,
    /// One of the pieces by its id, and the way it looks.
    placed: Option<(String, (i8, i8))>,
    drawn: Option<u64>,
    /// Whose shop or house it is at, and since which tick.
    stocked_by: Option<(u64, u64)>,
    #[serde(with = "records::bag")]
    bag: Option<Bag>,
    purse: Option<u64>,
    shop: Option<shop::ShopRecord>,
    keeps_shop: Option<u64>,
    calling: Option<Calling>,
    #[serde(with = "records::ties")]
    ties: Option<Ties>,
    trading_house: Option<shop::HouseRecord>,
    rescuer: bool,
    #[serde(with = "records::routine")]
    routine: Option<Routine>,
    fighter: Option<fighter::FighterRecord>,
    animal: Option<animal::AnimalRecord>,
    drive: Option<fighter::DriveRecord>,
    abilities: Option<AbilitiesRecord>,
    seat: Option<Seat>,
    attention: Option<Attention>,
    tread: Option<fighter::TreadRecord>,
    metabolism: Option<metabolism::MetabolismRecord>,
    sightings: Option<Associations>,
    appraiser: Option<AppraiserRecord>,
}

impl From<Components> for Row {
    fn from(parts: Components) -> Self {
        // Exhaustive: extending the component inventory requires a decision here.
        let Components {
            position,
            plane,
            motion,
            knowledge,
            item,
            carried_by,
            shed_from,
            inside,
            chest,
            sack,
            cart,
            placed,
            drawn,
            stocked_by,
            bag,
            purse,
            shop,
            keeps_shop,
            calling,
            ties,
            trading_house,
            rescuer,
            routine,
            fighter,
            animal,
            drive,
            abilities,
            seat,
            attention,
            tread,
            metabolism,
            // No record is written of a fallen traveller.
            felled: _,
            appraiser,
            sightings,
        } = parts;
        Self {
            position,
            plane,
            motion,
            knowledge: knowledge.map(|k| k.memories()),
            item: item.map(Into::into),
            placement: carried_by.as_ref().map(|c| c.1),
            carried_by: carried_by.map(|c| c.0.stored()),
            shed_from: shed_from.map(|body| body.0.stored()),
            inside: inside.map(|holder| holder.0.stored()),
            chest,
            sack,
            cart,
            placed: placed.map(|own| (own.piece.id.clone(), own.facing)),
            drawn: drawn.map(|by| by.0.stored()),
            stocked_by: stocked_by.map(|by| (by.shop.stored(), by.since)),
            bag,
            purse: purse.map(|purse| purse.0),
            shop: shop.map(Into::into),
            keeps_shop: keeps_shop.map(|by| by.0.stored()),
            calling,
            ties,
            trading_house: trading_house.map(Into::into),
            rescuer: rescuer.is_some(),
            routine,
            fighter: fighter.map(Into::into),
            animal: animal.map(Into::into),
            drive: drive.map(Into::into),
            abilities: abilities.map(Into::into),
            seat,
            attention,
            tread: tread.map(Into::into),
            metabolism: metabolism.map(Into::into),
            sightings: sightings.map(Sightings::associations),
            appraiser: appraiser.map(Into::into),
        }
    }
}

impl Individuals {
    pub(in crate::explore) fn save_rows(&self, control: Control) -> Population {
        let (ids, rows) = self.projection();
        Population {
            high: ids.high_water(),
            control: control.0.stored(),
            pieces: self.pieces(),
            rows: rows
                .map(|(id, parts)| (id.stored(), parts.into()))
                .collect(),
        }
    }
}

#[cfg(test)]
impl Row {
    /// The number of everybody and everything the row names, but its own.
    fn each_named(&mut self, mut f: impl FnMut(&mut u64)) {
        for id in [
            &mut self.carried_by,
            &mut self.shed_from,
            &mut self.inside,
            &mut self.drawn,
            &mut self.keeps_shop,
        ] {
            id.iter_mut().for_each(&mut f);
        }
        self.stocked_by.iter_mut().for_each(|by| f(&mut by.0));
        if let Some(fighter) = &mut self.fighter {
            for id in [&mut fighter.armor, &mut fighter.target] {
                id.iter_mut().for_each(&mut f);
            }
        }
        if let Some(seen) = &mut self.sightings {
            seen.rows.iter_mut().for_each(|(_, id, _)| f(id));
            seen.things.iter_mut().for_each(|(_, id)| f(id));
        }
    }
}

#[cfg(test)]
impl Population {
    /// Every individual but the numbers they go by, in an order that no number decides: two worlds
    /// that give the same differ in numbers alone. Whoever a row names is told in place of the
    /// number.
    pub(in crate::explore) fn apart_from_ids(&self) -> Vec<String> {
        let rows: BTreeMap<u64, &Row> = self.rows.iter().map(|(id, row)| (*id, row)).collect();
        let alone = |row: &Row| {
            let mut row = row.clone();
            if let Some(seen) = &mut row.sightings {
                seen.rows.sort_by_key(|(_, _, state)| format!("{state:?}"));
                for (handle, ..) in &mut seen.rows {
                    *handle = 0;
                }
            }
            let mut named = Vec::new();
            row.each_named(|id| named.push(std::mem::take(id)));
            (format!("{row:?}"), named)
        };
        let told = |(_, row): &(u64, Row)| {
            let (own, named) = alone(row);
            let others: Vec<_> = named.iter().map(|id| alone(rows[id]).0).collect();
            format!("{own} -> {others:?}")
        };
        let mut all: Vec<_> = self.rows.iter().map(told).collect();
        all.sort();
        all
    }

    /// The same under other numbers, which `new` gives for the old ones, each its own.
    pub(in crate::explore) fn renumbered(mut self, new: impl Fn(u64) -> u64) -> Self {
        self.control = new(self.control);
        for (id, row) in &mut self.rows {
            *id = new(*id);
            row.each_named(|id| *id = new(*id));
        }
        self.rows.sort_by_key(|(id, _)| *id);
        self
    }

    /// The same without one of them.
    pub(in crate::explore) fn without(mut self, id: u64) -> Self {
        self.rows.retain(|(other, _)| *other != id);
        self
    }
}

impl Population {
    /// One definition per world: `init_appraisal` refuses a second one.
    pub(in crate::explore) fn appraisal(&self) -> Option<Option<Arc<AppraisalRules>>> {
        let mut found: Option<&Arc<AppraisalRules>> = None;
        for record in self.rows.iter().filter_map(|(_, r)| r.appraiser.as_ref()) {
            let rules = record.rules()?;
            if found.is_some_and(|f| f != rules) {
                return None;
            }
            found = Some(rules);
        }
        Some(found.cloned())
    }

    /// Whether anything can only be rebuilt from the content: a piece, the
    /// prices somebody trades by, or what they are able to do.
    pub(in crate::explore) fn needs_catalog(&self) -> bool {
        self.rows.iter().any(|(_, r)| {
            r.shop.is_some()
                || r.abilities.is_some()
                || r.item.as_ref().is_some_and(|i| i.needs_catalog())
        })
    }

    /// Whether any body fights by the combat table and its kind's record.
    pub(in crate::explore) fn needs_combat(&self) -> bool {
        self.rows
            .iter()
            .any(|(_, r)| r.fighter.is_some() || r.animal.is_some())
    }

    /// Whether any body lives by the vitals laws.
    pub(in crate::explore) fn needs_vitals(&self) -> bool {
        self.rows.iter().any(|(_, r)| r.metabolism.is_some())
    }

    /// Attach the checked file definitions before the normal reconstruction.
    pub(in crate::explore) fn resolve(
        &mut self,
        catalog: Option<&goccha_items::Catalog>,
        content: Option<&Rules>,
        appraisal: Option<&Arc<AppraisalRules>>,
        vitals: Option<&Arc<goccha_vitals::Laws>>,
        fighters: Option<&crate::explore::world::combat::Laws>,
    ) -> Option<()> {
        // One of each for all who trade.
        let prices = content.map(|content| Arc::new(Prices::new(content)));
        let caravan = content.map(|content| Arc::new(Caravan::new(content)));
        for (_, row) in &mut self.rows {
            if let Some(item) = &mut row.item {
                item.resolve(catalog)?;
            }
            if let Some(record) = &mut row.appraiser {
                record.attach(appraisal?);
            }
            if let Some(record) = &mut row.abilities {
                record.attach(content?.ability_effects());
            }
            if let Some(record) = &mut row.metabolism {
                record.attach(vitals?);
            }
            if let Some(record) = &mut row.shop {
                record.attach(prices.as_ref()?);
            }
            if let Some(record) = &mut row.trading_house {
                record.attach(caravan.as_ref()?);
            }
            if let Some(fighter) = &mut row.fighter {
                fighter.resolve(fighters?)?;
            }
            if let Some(animal) = &mut row.animal {
                animal.resolve(fighters?)?;
            }
            if let Some(drive) = &mut row.drive {
                drive.resolve(fighters?)?;
            }
            if let Some(tread) = &mut row.tread {
                tread.attach(fighters?);
            }
        }
        Some(())
    }

    pub(in crate::explore) fn rebuild(
        self,
        area: &Area,
        tick: u64,
    ) -> Option<(Individuals, Control)> {
        if self.high == u64::MAX {
            return None;
        }
        let ids = Ids::restore(self.high, self.rows.iter().map(|r| r.0))?;
        let control = Control(ids.live_id(self.control)?);
        let mut pieces = BTreeMap::new();
        for piece in self.pieces {
            let sound = piece.valid();
            if !sound || pieces.insert(piece.id.clone(), Arc::new(piece)).is_some() {
                return None;
            }
        }
        let mut rows = Vec::with_capacity(self.rows.len());
        let mut covered = Covered::default();
        for (raw, row) in self.rows {
            let id = ids.live_id(raw)?;
            let parts = row.rebuild(&ids, area, tick, &pieces)?;
            if let Some(placed) = &parts.placed {
                covered.insert(id, parts.plane?, parts.position?.cell(), placed)?;
            }
            rows.push((id, parts));
        }
        validate_links(&rows, control)?;
        fighter::validate(&rows, control, area)?;
        for (_, parts) in &rows {
            if let Some(routine) = &parts.routine {
                records::validate_routine(routine, area, tick)?;
            }
        }
        let mut people = Individuals {
            ids: ids.into_ids(),
            ..Default::default()
        };
        for (id, parts) in rows {
            people.restore(id, parts);
        }
        for &id in people.by_id.keys() {
            if let Ok(bag) = people.storage.get::<&Bag>(people.by_id[&id]) {
                people.validate_bag(id, &bag)?;
            }
        }
        people.recall_things(area)?;
        people.sample_objects(area, tick, false, Sightings::rebuild_visible)?;
        Some((people, control))
    }
}

impl Row {
    fn rebuild(
        self,
        ids: &crate::explore::identity::RestoredIds,
        surface: &Area,
        tick: u64,
        pieces: &BTreeMap<String, Arc<Piece>>,
    ) -> Option<Components> {
        if self.shop.is_some() || self.trading_house.is_some() || self.rescuer {
            // One of the three with its money and nothing else: no place, no body and no other.
            let shop = Row {
                shop: self.shop.clone(),
                purse: self.purse,
                ..Row::default()
            };
            let house = Row {
                trading_house: self.trading_house.clone(),
                purse: self.purse,
                ..Row::default()
            };
            let rescuer = Row {
                rescuer: true,
                purse: self.purse,
                ..Row::default()
            };
            if self != shop && self != house && self != rescuer {
                return None;
            }
            return Some(Components {
                shop: match self.shop {
                    Some(shop) => Some(shop.restore(surface, tick)?),
                    None => None,
                },
                trading_house: match self.trading_house {
                    Some(house) => Some(house.restore()?),
                    None => None,
                },
                rescuer: self.rescuer.then_some(Rescuer),
                purse: Some(Purse(self.purse?)),
                ..Components::default()
            });
        }
        let area = self.plane.unwrap_or_default().area(surface)?;
        let fighter = match self.fighter {
            Some(record) => Some(record.restore(ids, tick)?),
            None => None,
        };
        if self.position.is_some() != self.plane.is_some()
            || self.position.is_some_and(|p| !area.contains(p.cell()))
        {
            return None;
        }
        // A chest fills a cell of floor: nobody could reach one in the rock.
        if self.chest.is_some()
            && !self
                .position
                .is_some_and(|p| area.walkable(p.cell()) && p == p.cell().center())
        {
            return None;
        }
        // A sack lies and a cart stands where somebody could stand.
        if (self.sack.is_some() || self.cart.is_some())
            && !self.position.is_some_and(|p| area.walkable(p.cell()))
        {
            return None;
        }
        let placed = match self.placed {
            Some((piece, facing)) => {
                let piece = pieces.get(&piece)?.clone();
                let placed = Placed { piece, facing };
                let at = self.position?;
                if at != at.cell().center() || !placed.fits(area, at.cell()) {
                    return None;
                }
                Some(placed)
            }
            None => None,
        };
        // Whatever does not move by itself.
        let things = [
            self.item.is_some(),
            self.chest.is_some(),
            self.sack.is_some(),
            self.cart.is_some(),
            placed.is_some(),
        ];
        let things = things.into_iter().filter(|&is| is).count();
        let (knowledge, sightings, animal) = if things > 0 {
            if things > 1
                || self.item.is_none() && self.shed_from.is_some()
                || self.cart.is_none() && self.drawn.is_some()
                || self.chest.is_some_and(|c| !c.valid())
                || self.motion.is_some()
                || self.knowledge.is_some()
                || self.sightings.is_some()
                || self.appraiser.is_some()
                || self.bag.is_some()
                || self.purse.is_some()
                || self.keeps_shop.is_some()
                || self.calling.is_some()
                || self.ties.is_some()
                || self.routine.is_some()
                || fighter.is_some()
                || self.animal.is_some()
                || self.abilities.is_some()
                || self.metabolism.is_some()
            {
                return None;
            }
            (None, None, None)
        } else if let Some(record) = self.animal {
            let own = fighter.as_ref()?;
            if !own.is_animal()
                || self.shed_from.is_some()
                || self.drawn.is_some()
                || self.knowledge.is_some()
                || self.routine.is_some()
                || self.drive.is_some()
                || self.seat.is_some()
                || self.attention.is_some()
                || self.appraiser.is_some()
                || self.shop.is_some()
                || self.purse.is_some()
                || !self.motion.as_ref()?.valid_for(area)
            {
                return None;
            }
            let animal = record.restore(area, tick, own.alive())?;
            if own.kind() != &CombatantKind::Animal(animal.law.id.clone()) {
                return None;
            }
            let sightings = match self.sightings {
                Some(seen) => Some(seen.rebuild(ids, surface, tick)?),
                None => None,
            };
            (None, sightings, Some(animal))
        } else {
            if self.shed_from.is_some()
                || self.drawn.is_some()
                || fighter.as_ref().is_some_and(Fighter::is_animal)
                || !self.motion.as_ref()?.valid_for(area)
            {
                return None;
            }
            // A creature born below ground has never observed the surface.
            let origin = fighter.as_ref().map(|f| f.origin).unwrap_or_default();
            (
                Some(self.knowledge?.rebuild(
                    surface,
                    self.plane?,
                    origin,
                    self.position?.cell(),
                    tick,
                )?),
                Some(self.sightings?.rebuild(ids, surface, tick)?),
                None,
            )
        };
        // A drive moves a body and strikes with it.
        let drive = match self.drive {
            Some(_) if fighter.is_none() => return None,
            Some(record) => Some(record.restore()?),
            None => None,
        };
        let abilities = match self.abilities {
            Some(record) => Some(record.restore()?),
            None => None,
        };
        // Whoever has a seat attends to what goes on around it, and a drive takes them there.
        if self.seat.is_some() != self.attention.is_some()
            || self.seat.is_some() && drive.is_none()
            || self.seat.is_some_and(|seat| !area.contains(seat.0.cell()))
            || self.attention.is_some_and(|own| !own.valid(area, tick))
        {
            return None;
        }
        let tread = match self.tread {
            Some(_) if fighter.is_none() => return None,
            Some(record) => Some(record.restore()?),
            None => None,
        };
        // A body is reachable under its own laws and starves through its HP.
        let metabolism = match self.metabolism {
            Some(_) if fighter.is_none() => return None,
            Some(record) => Some(record.restore()?),
            None => None,
        };
        let carried_by = match (self.carried_by, self.placement) {
            (Some(raw), Some(place)) => Some(CarriedBy(ids.live_id(raw)?, place)),
            (None, None) => None,
            _ => return None,
        };
        let shed_from = match self.shed_from {
            Some(raw) => Some(ShedFrom(ids.live_id(raw)?)),
            None => None,
        };
        let inside = match self.inside {
            Some(raw) => Some(Inside(ids.live_id(raw)?)),
            None => None,
        };
        let drawn = match self.drawn {
            Some(raw) => Some(Drawn(ids.live_id(raw)?)),
            None => None,
        };
        let stocked_by = match self.stocked_by {
            Some((_, since)) if since > tick => return None,
            Some((raw, since)) => Some(StockedBy {
                shop: ids.live_id(raw)?,
                since,
            }),
            None => None,
        };
        let keeps_shop = match self.keeps_shop {
            Some(raw) => Some(KeepsShop(ids.live_id(raw)?)),
            None => None,
        };
        Some(Components {
            position: self.position,
            plane: self.plane,
            motion: self.motion,
            knowledge,
            sightings,
            routine: self.routine,
            appraiser: match self.appraiser {
                Some(record) => Some(record.restore(ids, tick, abilities.map(|own| own.born))?),
                None => None,
            },
            abilities,
            item: match self.item {
                Some(record) => Some(record.into_item()?),
                None => None,
            },
            fighter,
            animal,
            drive,
            seat: self.seat,
            attention: self.attention,
            tread,
            metabolism,
            felled: None,
            bag: self.bag,
            purse: self.purse.map(Purse),
            shop: None,
            keeps_shop,
            calling: self.calling,
            ties: self.ties,
            trading_house: None,
            rescuer: None,
            carried_by,
            shed_from,
            inside,
            chest: self.chest,
            sack: self.sack,
            cart: self.cart,
            placed,
            drawn,
            stocked_by,
        })
    }
}

fn validate_links(rows: &[(PersistentId, Components)], control: Control) -> Option<()> {
    let live: BTreeMap<_, _> = rows.iter().map(|(id, c)| (*id, c)).collect();
    live.get(&control.0)?.motion.as_ref()?;
    let mut carried = BTreeMap::new();
    let mut money = 0u64;
    let mut pullers = BTreeSet::new();
    let mut kept = BTreeSet::new();
    let holders: BTreeSet<_> = rows
        .iter()
        .filter_map(|(_, c)| c.inside.map(|i| i.0))
        .collect();
    let person = |p: &Components| is_person(p.fighter.as_ref(), || p.routine.is_some());
    for (id, parts) in rows {
        // An empty sack would never go away.
        if parts.sack.is_some() && !holders.contains(id) {
            return None;
        }
        if let Some(Purse(held)) = parts.purse {
            money = money.checked_add(held)?;
        }
        if parts.shop.is_some() || parts.trading_house.is_some() || parts.rescuer.is_some() {
            continue;
        }
        if (parts.calling.is_some() || parts.ties.is_some()) && !person(parts) {
            return None;
        }
        if let Some(KeepsShop(shop)) = parts.keeps_shop {
            let store = live.get(&shop).and_then(|s| s.shop.as_ref())?;
            let alive = parts.fighter.as_ref().is_none_or(Fighter::alive);
            if *id == control.0
                || !person(parts)
                || !kept.insert(shop)
                || (alive && store.vacant_since.is_some())
            {
                return None;
            }
        }
        let place = Place::of(parts).ok()?;
        if parts.item.is_none() && !matches!(place, Place::Ground(..)) {
            return None;
        }
        if let Some((holder, holds)) = place.holder()
            && !holds.in_parts(live.get(&holder)?)
        {
            return None;
        }
        if let Place::Carried(owner, _) = place {
            carried.insert(*id, owner);
        }
        if let Some(Drawn(puller)) = parts.drawn {
            let body = live.get(&puller)?;
            let near = |(at, stands)| within(at, stands, DRAWN_WITHIN);
            if body.motion.is_none()
                || body.fighter.as_ref().is_some_and(|f| !f.can_draw())
                || body.plane != parts.plane
                || !body.position.zip(parts.position).is_some_and(near)
                || !pullers.insert(puller)
            {
                return None;
            }
        }
        if let Some(ShedFrom(body)) = parts.shed_from {
            let body = live.get(&body)?;
            if parts.plane.is_none() || parts.plane != body.plane || body.fighter.as_ref()?.alive()
            {
                return None;
            }
        }
    }
    if money > Purse::LIMIT {
        return None;
    }
    let houses = rows.iter().filter(|(_, c)| c.trading_house.is_some());
    let shops = rows.iter().filter(|(_, c)| c.shop.is_some());
    if houses.count() > shops.count().min(1) {
        return None;
    }
    if rows.iter().filter(|(_, c)| c.rescuer.is_some()).count() > 1 {
        return None;
    }
    for (observer, parts) in rows {
        let Some(seen) = &parts.sightings else {
            continue;
        };
        if parts.animal.is_some()
            && (seen.things_after(None).next().is_some()
                || seen
                    .records
                    .values()
                    .any(|k| !matches!(k.state, Seen::Carried)))
        {
            return None;
        }
        let mut things = seen.things_after(None);
        if things.any(|(_, id)| live.get(&id).is_none_or(|p| p.placed.is_none())) {
            return None;
        }
        for Known { target, state } in seen.records.values() {
            if target == observer {
                return None;
            }
            let actual = live.get(target);
            match state {
                Seen::Item(_) | Seen::Held(_) if actual.is_some_and(|p| p.item.is_none()) => {
                    return None;
                }
                Seen::Combatant(_) if actual.is_some_and(|p| p.fighter.is_none() || person(p)) => {
                    return None;
                }
                Seen::Chest(_, seen)
                    if !seen.valid() || actual.is_some_and(|p| p.chest.is_none()) =>
                {
                    return None;
                }
                Seen::Sack(_) if actual.is_some_and(|p| p.sack.is_none()) => return None,
                Seen::Cart(..) if actual.is_some_and(|p| p.cart.is_none()) => return None,
                Seen::Resident(_) if actual.is_some_and(|p| !person(p)) => return None,
                Seen::Carried if carried.remove(target) != Some(*observer) => return None,
                _ => {}
            }
        }
    }
    carried.is_empty().then_some(())
}

#[cfg(test)]
mod tests;
