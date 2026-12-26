//! Where a thing is, in one enumeration. A further kind of place is one more variant here, and
//! moving, rebuilding, link validation and the audit all go through it.
use super::{
    CarriedBy, Components, Individuals, Item, PersistentId, Placement, Plane, Pos, ShedFrom,
};
use crate::explore::{chest::Inside, trade::StockedBy};

/// A piece is at exactly one of these. A body, a chest, a sack and a cart are always [`Place::Ground`],
/// and only a shop, the trading house and the rescuer are nowhere.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Place {
    Ground(Plane, Pos),
    /// In this one's bag, or worn.
    Carried(PersistentId, Placement),
    /// For sale at this shop or held by the trading house, since this tick.
    Stocked {
        shop: PersistentId,
        since: u64,
    },
    /// In this one, which stands on the ground itself: a chest, a sack or a cart.
    Inside(PersistentId),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Misplaced {
    Nowhere,
    Twice,
}

/// What a holder must have for things to be with it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Holds {
    Bag,
    /// To trade: a shop, or the house a caravan comes from.
    Shop,
    /// To be something things lie in. A further kind of that is one more alternative in the two
    /// checks below, and in [`Individuals::search_reach`].
    Container,
}

impl Place {
    /// The only reading of the components that place a thing.
    fn read(
        at: Option<Pos>,
        plane: Option<Plane>,
        carried: Option<&CarriedBy>,
        stocked: Option<&StockedBy>,
        inside: Option<&Inside>,
    ) -> Result<Self, Misplaced> {
        let ground = match (at, plane) {
            (Some(at), Some(plane)) => Some(Self::Ground(plane, at)),
            (None, None) => None,
            _ => return Err(Misplaced::Nowhere),
        };
        let carried = carried.map(|&CarriedBy(owner, place)| Self::Carried(owner, place));
        let stocked = stocked.map(|&StockedBy { shop, since }| Self::Stocked { shop, since });
        let inside = inside.map(|&Inside(holder)| Self::Inside(holder));
        let mut places = [ground, carried, stocked, inside].into_iter().flatten();
        let place = places.next().ok_or(Misplaced::Nowhere)?;
        match places.next() {
            None => Ok(place),
            Some(_) => Err(Misplaced::Twice),
        }
    }

    pub(super) fn of(parts: &Components) -> Result<Self, Misplaced> {
        Self::read(
            parts.position,
            parts.plane,
            parts.carried_by.as_ref(),
            parts.stocked_by.as_ref(),
            parts.inside.as_ref(),
        )
    }

    /// Whom or what a thing here is with, and what that needs for it.
    pub(super) fn holder(self) -> Option<(PersistentId, Holds)> {
        match self {
            Self::Ground(..) => None,
            Self::Carried(owner, _) => Some((owner, Holds::Bag)),
            Self::Stocked { shop, .. } => Some((shop, Holds::Shop)),
            Self::Inside(holder) => Some((holder, Holds::Container)),
        }
    }
}

impl Holds {
    pub(super) fn in_parts(self, parts: &Components) -> bool {
        match self {
            Self::Bag => parts.bag.is_some(),
            Self::Shop => parts.shop.is_some() || parts.trading_house.is_some(),
            Self::Container => {
                parts.chest.is_some() || parts.sack.is_some() || parts.cart.is_some()
            }
        }
    }
}

impl Individuals {
    pub(super) fn place(&self, target: PersistentId) -> Result<Place, Misplaced> {
        let row = self.storage.entity(self.by_id[&target]).unwrap();
        Place::read(
            row.get::<&Pos>().as_deref().copied(),
            row.get::<&Plane>().as_deref().copied(),
            row.get::<&CarriedBy>().as_deref(),
            row.get::<&StockedBy>().as_deref(),
            row.get::<&Inside>().as_deref(),
        )
    }

    #[cfg(any(test, feature = "audit"))]
    pub(super) fn can_hold(&self, holder: PersistentId, holds: Holds) -> bool {
        let row = self.by_id.get(&holder).map(|&e| self.storage.entity(e));
        row.and_then(Result::ok).is_some_and(|row| match holds {
            Holds::Bag => row.has::<super::Bag>(),
            Holds::Shop => row.has::<super::Shop>() || row.has::<super::TradingHouse>(),
            Holds::Container => {
                row.has::<super::Chest>() || row.has::<super::Sack>() || row.has::<super::Cart>()
            }
        })
    }

    /// From how far what is inside `holder` can be made out and taken, if it lies open.
    pub(super) fn search_reach(&self, holder: PersistentId) -> Option<i32> {
        match self.chest(holder) {
            Some(chest) => chest.opened.then_some(super::CHEST_REACH),
            None if self.is_cart(holder) => (!self.is_drawn(holder)).then_some(super::CART_REACH),
            None => self.is_sack(holder).then_some(super::SACK_REACH),
        }
    }

    /// The only way a piece changes its place: it leaves the old one, which is returned, for the
    /// new. What its former and new holders know and bear is the caller's to settle.
    pub(super) fn relocate(&mut self, target: PersistentId, to: Place) -> Place {
        self.changes.alter();
        let entity = self.by_id[&target];
        let from = self.place(target).expect("a piece is in one place");
        match from {
            Place::Ground(plane, at) => {
                self.storage.remove::<(Pos, Plane)>(entity).unwrap();
                self.spatial.remove(target, plane, at);
                // Only what fell off a body has this link.
                self.storage.remove_one::<ShedFrom>(entity).ok();
            }
            Place::Carried(..) => drop(self.storage.remove_one::<CarriedBy>(entity).unwrap()),
            Place::Stocked { .. } => drop(self.storage.remove_one::<StockedBy>(entity).unwrap()),
            Place::Inside(_) => drop(self.storage.remove_one::<Inside>(entity).unwrap()),
        }
        match to {
            Place::Ground(plane, at) => {
                let longest = self
                    .storage
                    .get::<&Item>(entity)
                    .expect("a piece")
                    .longest();
                self.storage.insert(entity, (at, plane)).unwrap();
                self.spatial.insert(target, plane, at, longest);
            }
            Place::Carried(owner, place) => {
                let link = CarriedBy(owner, place);
                self.storage.insert_one(entity, link).unwrap();
            }
            Place::Stocked { shop, since } => {
                let link = StockedBy { shop, since };
                self.storage.insert_one(entity, link).unwrap();
            }
            Place::Inside(holder) => {
                self.storage.insert_one(entity, Inside(holder)).unwrap();
            }
        }
        from
    }
}
