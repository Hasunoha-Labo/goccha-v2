//! Breaks a population the way a faulty rule would.
use super::*;
use crate::explore::UNITS_PER_TILE;

/// `item` lies on the ground, is worn by `body` or is in a chest.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(in crate::explore) enum Spoil {
    Lost,
    /// Another of the same, where the first is.
    Copied,
    /// Another of the same, fifty tiles away.
    CopiedAfar,
    /// Another of the same instead of it.
    Replaced,
    /// The same individual is another thing.
    Turned,
    /// Alive, but on no floor.
    Nowhere,
    /// Also on the ground where its carrier stands, or also carried.
    TwoPlaces,
    /// Where it is, and for sale as well.
    AlsoStocked,
    /// For sale at one who does not trade, and nowhere else.
    NoKeeper,
    /// One coin more in somebody's purse.
    Coined,
    /// Carried by one, or in a chest, that does not exist.
    NoCarrier,
    /// Carried, but its carrier does not know.
    Unheld,
    /// Not where sight searches.
    Unindexed,
    /// Where it is and elsewhere, for sight.
    IndexedTwice,
    BodyLost,
    BodyCopied,
    BodyNowhere,
    /// Heavier than what is in it.
    Bag,
    /// The body's armour is a piece it does not wear.
    StaleArmor,
    /// Off the wearer, whose fighter still has it.
    ArmorAside,
    /// Still on the fallen body, in every way but its fighter's word.
    StillWorn,
    /// Lies there as if from somebody who still stands.
    ShedByLiving,
    /// A sack with nothing in it, where the body is.
    HollowSack,
    /// In the storage without being registered.
    Stray,
    /// The caravan's house, given the body's place.
    Settled,
    /// The shop, given the same.
    ShopSettled,
    /// The rescuer, given the same.
    RescuerSettled,
    /// A duty pointing at nobody.
    DutyDangling,
    /// A duty pointing at something that is not a shop.
    DutyNotShop,
    /// Two people holding the duty of the same shop.
    DutyTwice,
    /// A creature holding a shop's duty.
    DutyOnCreature,
}

impl Individuals {
    pub(in crate::explore) fn spoil(
        &mut self,
        spoil: Spoil,
        item: PersistentId,
        body: PersistentId,
    ) {
        let entity = self.by_id[&item];
        let link = |people: &Self| {
            let link = people.storage.get::<&CarriedBy>(entity);
            link.ok().map(|link| (*link).clone())
        };
        let lies = |people: &Self| {
            let at = people.storage.get::<&Pos>(entity).ok().map(|at| *at);
            at.map(|at| (people.plane(item), at))
        };
        match spoil {
            Spoil::Lost => {
                match link(self) {
                    Some(CarriedBy(owner, _)) => {
                        self.storage.remove_one::<CarriedBy>(entity).unwrap();
                        self.unburden(owner, item);
                        if self.fighter(owner).is_some() {
                            self.fighter_mut(owner).armor = None;
                        }
                    }
                    None => {
                        if let Some((plane, at)) = lies(self) {
                            self.spatial.remove(item, plane, at);
                        }
                    }
                }
                self.by_id.remove(&item);
                self.storage.despawn(entity).unwrap();
            }
            Spoil::Copied | Spoil::CopiedAfar => {
                let mut copy = self.components(item);
                if spoil == Spoil::CopiedAfar {
                    let afar = copy.position.as_mut().unwrap();
                    afar.x += 50 * UNITS_PER_TILE;
                }
                let copy = self.spawn_one(copy);
                if let Some(CarriedBy(owner, _)) = link(self) {
                    self.remember_carried(owner, copy);
                }
            }
            Spoil::Replaced => {
                let copy = self.components(item);
                self.spoil(Spoil::Lost, item, body);
                self.spawn_one(copy);
            }
            Spoil::Turned => {
                let other = Item::plain("stone".into(), 1);
                self.storage.insert_one(entity, other).unwrap();
            }
            Spoil::Nowhere => {
                let (plane, at) = lies(self).unwrap();
                self.spatial.remove(item, plane, at);
                self.storage.remove::<(Pos, Plane)>(entity).unwrap();
            }
            Spoil::TwoPlaces => match lies(self) {
                Some(_) => {
                    let link = CarriedBy(body, Placement::Worn(goccha_items::Slot::Body));
                    self.storage.insert_one(entity, link).unwrap();
                }
                None => {
                    let (at, plane) = (self.read_character(body, |at, _, _| at), self.plane(body));
                    self.storage.insert(entity, (at, plane)).unwrap();
                    self.spatial.insert(item, plane, at, 0);
                }
            },
            Spoil::AlsoStocked => {
                let shop = self
                    .storage
                    .query::<(&PersistentId, &Shop)>()
                    .iter()
                    .map(|(&id, _)| id)
                    .next()
                    .unwrap_or(body);
                self.storage
                    .insert_one(entity, StockedBy { shop, since: 0 })
                    .unwrap();
            }
            Spoil::NoKeeper => {
                self.spoil(Spoil::Nowhere, item, body);
                self.storage
                    .insert_one(
                        entity,
                        StockedBy {
                            shop: body,
                            since: 0,
                        },
                    )
                    .unwrap();
            }
            Spoil::Coined => {
                let mut purses = self.storage.query::<&mut Purse>();
                purses.iter().next().unwrap().0 += 1;
            }
            Spoil::NoCarrier => {
                let nobody = self.ids.allocate();
                match link(self) {
                    Some(CarriedBy(_, place)) => {
                        let link = CarriedBy(nobody, place);
                        self.storage.insert_one(entity, link).unwrap();
                    }
                    None => self.storage.insert_one(entity, Inside(nobody)).unwrap(),
                }
            }
            Spoil::Unheld => {
                let mut seen = self.storage.get::<&mut Sightings>(self.by_id[&body]);
                seen.as_mut().unwrap().release(item);
            }
            Spoil::Unindexed => {
                let (plane, at) = lies(self).unwrap();
                self.spatial.remove(item, plane, at);
            }
            Spoil::IndexedTwice => {
                let (plane, mut at) = lies(self).unwrap();
                at.x += 50 * UNITS_PER_TILE;
                self.spatial.insert(item, plane, at, 0);
            }
            Spoil::BodyLost => self.forget_entity(body),
            Spoil::BodyCopied => {
                // Naked, as what it wears has only one wearer.
                let copy = Components {
                    fighter: None,
                    sightings: Some(Sightings::default()),
                    bag: None,
                    ..self.components(body)
                };
                self.spawn_one(copy);
            }
            Spoil::BodyNowhere => {
                let far = Pos { x: -1, y: -1 };
                self.move_character(body, |at, _, _| *at = far);
            }
            Spoil::Bag => {
                let mut bag = self.storage.get::<&mut Bag>(self.by_id[&body]).unwrap();
                bag.weight_g += 1;
            }
            Spoil::StaleArmor => self.fighter_mut(body).armor = Some(item),
            Spoil::ArmorAside => {
                let armor = self.fighter(body).unwrap().armor;
                let at = self.read_character(body, |at, _, _| at);
                self.drop_armor(body, item, at);
                self.storage.remove_one::<ShedFrom>(entity).unwrap();
                self.fighter_mut(body).armor = armor;
            }
            Spoil::StillWorn => {
                let (plane, at) = lies(self).unwrap();
                self.spatial.remove(item, plane, at);
                self.storage
                    .remove::<(Pos, Plane, ShedFrom)>(entity)
                    .unwrap();
                let link = CarriedBy(body, Placement::Worn(goccha_items::Slot::Body));
                self.storage.insert_one(entity, link).unwrap();
                self.remember_carried(body, item);
                let weight = self.item(item).unwrap().weight_g();
                let mut bag = self.storage.get::<&mut Bag>(self.by_id[&body]).unwrap();
                bag.weight_g += weight;
            }
            Spoil::ShedByLiving => self.storage.insert_one(entity, ShedFrom(body)).unwrap(),
            Spoil::HollowSack => {
                self.spawn_one(Components {
                    position: Some(self.read_character(body, |at, _, _| at)),
                    plane: Some(self.plane(body)),
                    sack: Some(Sack),
                    ..Components::default()
                });
            }
            Spoil::Stray => {
                let position = Pos { x: 0, y: 0 };
                self.storage.spawn((position,));
            }
            Spoil::Settled | Spoil::ShopSettled | Spoil::RescuerSettled => {
                let nowhere = match spoil {
                    Spoil::Settled => self.trading_house().unwrap().0,
                    Spoil::ShopSettled => self
                        .storage
                        .query::<(&PersistentId, &Shop)>()
                        .iter()
                        .map(|(&id, _)| id)
                        .next()
                        .unwrap(),
                    _ => self.rescuer().unwrap(),
                };
                let place = (self.read_character(body, |at, _, _| at), self.plane(body));
                self.storage.insert(self.by_id[&nowhere], place).unwrap();
            }
            Spoil::DutyDangling => {
                let nobody = self.ids.allocate();
                let keeper = self.residents()[0];
                self.storage
                    .insert_one(self.by_id[&keeper], KeepsShop(nobody))
                    .unwrap();
            }
            Spoil::DutyNotShop => {
                let keeper = self.residents()[0];
                let target = self.trading_house().map(|(house, _)| house).unwrap_or(body);
                self.storage
                    .insert_one(self.by_id[&keeper], KeepsShop(target))
                    .unwrap();
            }
            Spoil::DutyTwice => {
                let shop = self
                    .storage
                    .query::<(&PersistentId, &Shop)>()
                    .iter()
                    .map(|(&id, _)| id)
                    .next()
                    .unwrap();
                let other = self
                    .ordered_ids()
                    .find(|&id| {
                        self.kept_shop(id).is_none()
                            && self.fighter(id).is_some_and(|f| !f.is_creature())
                    })
                    .unwrap();
                self.storage
                    .insert_one(self.by_id[&other], KeepsShop(shop))
                    .unwrap();
            }
            Spoil::DutyOnCreature => {
                let shop = self
                    .storage
                    .query::<(&PersistentId, &Shop)>()
                    .iter()
                    .map(|(&id, _)| id)
                    .next()
                    .unwrap();
                let keeper = self.residents()[0];
                self.relieve_shop(keeper);
                self.storage
                    .insert_one(self.by_id[&body], KeepsShop(shop))
                    .unwrap();
            }
        }
    }
}
