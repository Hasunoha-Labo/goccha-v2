//! Buying from and selling to a shopkeeper. A trade moves one piece one way and its price the
//! other: the piece stays the same individual, and the money there is stays the same sum.
//!
//! A price follows from the definitions and from what the traveller knows, and from nothing
//! else. Until gear is identified only its type counts, so neither a price nor a refusal tells
//! what it is made of or how worn it is. Once it is identified, its price falls with its wear as
//! it is at that moment.
use super::identity::PersistentId;
use super::protocol::target_cell;
use super::{CarriedItem, ObservedId, PickupRefusal, Pos, TICKS_PER_SECOND, UNITS_PER_TILE};
use goccha_deeds::Ties;
use goccha_definitions::content::Rules;
use goccha_items::Item;
use goccha_residents::{Daily, Phase, Round, Routine, Stop};
use std::{collections::BTreeMap, num::NonZeroU64, sync::Arc};

pub(super) mod caravan;
use caravan::{Caravan, Range};
mod worth;
#[cfg(test)]
pub(super) use worth::STRIKE;
use worth::{WHOLE, Worth, Worths, worths};

/// v1 traded with a neighbour, diagonals included, which are 1.41 tiles away.
pub const TRADE_REACH: i32 = UNITS_PER_TILE * 3 / 2;

/// How long in a row a shop's duty stays vacant before another person takes it over (#124): in
/// time of play, for the traveller waits it out.
pub(super) const VACANCY_TICKS: u64 = 30 * 60 * TICKS_PER_SECOND;

/// The money one person has. Somebody with none left has an empty purse; whoever never deals in
/// money has no purse at all.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) struct Purse(pub u64);

impl Purse {
    /// v1 custody.gd `HOLDING_LIMIT`, for all purses together: the largest whole number that a
    /// JSON or Godot float still keeps exact.
    pub(super) const LIMIT: u64 = (1 << 53) - 1;
}

/// Where a shop is kept and what daily hours it opens by, so any successor keeps the same hours.
#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(super) struct Shift {
    pub place: Pos,
    pub stay_ticks: u64,
    pub departure_tick: u64,
    pub day_ticks: NonZeroU64,
    pub retry_ticks: u64,
}

impl Shift {
    pub(super) fn from_routine(routine: &Routine) -> Option<Self> {
        let r = routine.round.as_ref()?;
        let (
            &Stop {
                place: (x, y),
                stay_ticks,
            },
            daily,
        ) = (r.stops.first()?, r.daily?);
        Some(Self {
            place: Pos { x, y },
            stay_ticks,
            departure_tick: daily.departure_tick,
            day_ticks: daily.day_ticks,
            retry_ticks: r.retry_ticks,
        })
    }

    pub(super) fn round_for(self, end: (i32, i32), tick: u64) -> Round {
        let day = self.day_ticks.get();
        let last = (tick >= self.departure_tick).then(|| tick - (tick - self.departure_tick) % day);
        let open = last.is_some_and(|l| tick < l.saturating_add(self.stay_ticks));
        let next = last.map_or(self.departure_tick, |l| l.saturating_add(day));
        Round {
            stops: vec![Stop {
                place: (self.place.x, self.place.y),
                stay_ticks: self.stay_ticks,
            }],
            end,
            daily: Some(Daily {
                departure_tick: next,
                day_ticks: self.day_ticks,
            }),
            retry_ticks: self.retry_ticks,
            at: usize::from(!open),
            arrived_at: open.then_some(last).flatten(),
            phase: Phase::Standing,
        }
    }

    pub(super) fn valid(self, surface: &super::Area) -> bool {
        let day = self.day_ticks.get();
        surface.contains(self.place.cell())
            && self.departure_tick > 0
            && (1..day).contains(&self.stay_ticks)
            && (1..day).contains(&self.retry_ticks)
    }
}

/// A shop, with prices that hold for the whole journey. It has a purse and a stock and no body,
/// like [`TradingHouse`]: whoever holds its duty ([`KeepsShop`]) trades for it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(super) struct Shop {
    pub prices: Arc<Prices>,
    pub range: Range,
    pub shift: Option<Shift>,
    pub ties: Ties,
    pub vacant_since: Option<u64>,
}

/// Holds the duty of this shop. At most one person per shop.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) struct KeepsShop(pub PersistentId);

/// The house in another town that the caravan comes from. It has a purse and a stock like a shop
/// and no body: nobody can meet it or see what it has. No more than one, and only where there is
/// a shop for the caravan to come to.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(super) struct TradingHouse(pub Arc<Caravan>);

/// For sale at this shop, or held by the trading house: it lies nowhere and is in nobody's
/// bag, so no bag's limits hold for a shop.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) struct StockedBy {
    pub shop: PersistentId,
    /// The tick it came there.
    pub since: u64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(super) struct Prices {
    asks: u64,
    pays: u64,
    unidentified: u64,
    worn_out: u64,
    /// By the public key of the type. `None` for what no shop deals in.
    worths: BTreeMap<String, Option<u64>>,
    /// No shop deals in an identified piece of any other material.
    gear: Worths,
}

impl Prices {
    pub(super) fn new(content: &Rules) -> Self {
        let prices = content.prices();
        let money = prices.items.iter().map(|w| (&w.item, w.worth_money));
        Self {
            asks: prices.shop_asks_permille.get().into(),
            pays: prices.shop_pays_permille.get().into(),
            unidentified: prices.unidentified_permille.get().into(),
            worn_out: prices.worn_out_permille.get().into(),
            worths: money
                .map(|(key, money)| (key.to_string(), money.map(|money| money.get().into())))
                .collect(),
            gear: worths(content),
        }
    }

    /// Whether the definitions say anything of this kind of piece, even that no shop deals in it.
    #[cfg(test)]
    pub(super) fn names(&self, item: &Item) -> bool {
        self.worths.contains_key(item.appearance())
    }

    /// `None` for what no shop deals in, whether the definitions say so or leave it out.
    fn worth(&self, item: &Item, known: bool) -> Option<u64> {
        let worth = (*self.worths.get(item.appearance())?)?;
        Some(match item.source() {
            None => worth,
            Some(_) if !known => worth * self.unidentified / 1000,
            Some(_) => {
                let whole = worth * self.gear(item)?.in_all + WHOLE / 2;
                self.worn(whole / WHOLE, item)
            }
        })
    }

    fn gear(&self, item: &Item) -> Option<Worth> {
        let source = item.source()?;
        self.gear
            .get(&source.equipment)?
            .get(&source.material)
            .copied()
    }

    /// What a piece whose material is known is good for, whatever its state and its type is worth.
    /// More is better, also between a weapon and an armor. `None` for what is of no material or has
    /// no price.
    pub(super) fn merit(&self, item: &Item) -> Option<u64> {
        Some(self.gear(item)?.of_use)
    }

    /// What is left of the `worth` of a whole piece: all of it, down to `worn_out` with no
    /// durability left, in a straight line between. Rounded up, so that no worn piece costs less
    /// than the shop pays for it once mended.
    fn worn(&self, worth: u64, item: &Item) -> u64 {
        let Some(gauge) = item.gauge() else {
            return worth;
        };
        let (left, whole) = (u64::from(gauge.left), u64::from(gauge.whole));
        let share = self.worn_out * whole + (1000 - self.worn_out) * left;
        (worth * share).div_ceil(1000 * whole)
    }

    /// What the shop asks. Rounded against the buyer, and at least v1's 2.
    pub(super) fn ask(&self, item: &Item, known: bool) -> Option<u64> {
        let worth = self.worth(item, known)?;
        Some((worth * self.asks).div_ceil(1000).max(2))
    }

    /// What the shop pays. Rounded against the seller, and at least v1's 1.
    pub(super) fn pay(&self, item: &Item, known: bool) -> Option<u64> {
        let worth = self.worth(item, known)?;
        Some((worth * self.pays / 1000).max(1))
    }
}

/// Why a trade is refused. A refused trade changes nothing.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TradeRefusal {
    /// The traveller has fallen and can no longer handle anything.
    Fallen,
    /// No such trader in sight, or no such piece in the shop or the bag.
    Unavailable,
    OutOfReach,
    /// Worn gear comes off first.
    Equipped,
    /// No shop deals in this.
    NotTraded,
    InsufficientMoney,
    /// Not even with every piece on the shelf that the traveller could take instead of money.
    ShopCannotPay,
    /// The shop has too little money, and goods would make up for it: none or too few are chosen.
    GoodsNeeded,
    NoSpace,
    TooHeavy,
}

impl TradeRefusal {
    pub const CODES: [&'static str; 10] = [
        "fallen",
        "unavailable",
        "out_of_reach",
        "equipped",
        "not_traded",
        "insufficient_money",
        "shop_cannot_pay",
        "goods_needed",
        "no_space",
        "too_heavy",
    ];

    pub fn code(self) -> &'static str {
        match self {
            Self::Fallen => "fallen",
            Self::Unavailable => "unavailable",
            Self::OutOfReach => "out_of_reach",
            Self::Equipped => "equipped",
            Self::NotTraded => "not_traded",
            Self::InsufficientMoney => "insufficient_money",
            Self::ShopCannotPay => "shop_cannot_pay",
            Self::GoodsNeeded => "goods_needed",
            Self::NoSpace => "no_space",
            Self::TooHeavy => "too_heavy",
        }
    }
}

impl From<PickupRefusal> for TradeRefusal {
    fn from(refusal: PickupRefusal) -> Self {
        match refusal {
            PickupRefusal::Unavailable => Self::Unavailable,
            PickupRefusal::OutOfReach => Self::OutOfReach,
            PickupRefusal::TooHeavy => Self::TooHeavy,
            PickupRefusal::NoSpace => Self::NoSpace,
        }
    }
}

/// One piece in the shop, or one row of the traveller's bag. A trade moves one piece of it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TradeRow {
    /// As the traveller's own bag row would show it, with no bag actions.
    pub item: CarriedItem,
    /// Of one piece: what the shop asks for it, or pays. `None` for what it does not deal in.
    pub price_money: Option<u64>,
    /// What trying this trade now would answer.
    pub refusal: Option<TradeRefusal>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct TradeView {
    /// The traveller's own money.
    pub money: u64,
    /// What the shop has left to pay with.
    pub shop_money: u64,
    pub shop: Vec<TradeRow>,
    pub bag: Vec<TradeRow>,
}

/// What one piece of the bag for some goods of the shop comes to. Goods count for what the shop
/// asks, and only the difference is paid in money: by the shop, or by a traveller whose goods are
/// worth more. So nothing is rounded again and nothing is left over, and it comes to the same as
/// selling the piece and then buying the goods where the shop has money enough.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Terms {
    /// What the shop pays for the piece.
    pub price_money: u64,
    /// What it asks for all the goods together.
    pub goods_money: u64,
    /// For how much more goods are to be chosen before the shop's money makes up the rest.
    pub short_money: u64,
    /// What trying it now would answer. What more goods cannot mend comes before
    /// [`TradeRefusal::GoodsNeeded`].
    pub refusal: Option<TradeRefusal>,
}

/// Both are one piece of the row that `ObservedId` names. To sell is to exchange for no goods.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TradeAction {
    Buy(ObservedId),
    /// `buy` into that cell of the bag (column, row) or onto the stack there, or not at all.
    BuyTo(ObservedId, u8, u8),
    Sell(ObservedId),
}

impl TradeAction {
    pub const CODES: [&'static str; 2] = ["buy", "sell"];

    /// Only `buy` may name a cell.
    pub fn parse(item: ObservedId, code: &str, x: i64, y: i64) -> Option<Self> {
        match (code, target_cell(x, y)?) {
            ("buy", None) => Some(Self::Buy(item)),
            ("buy", Some((x, y))) => Some(Self::BuyTo(item, x, y)),
            ("sell", None) => Some(Self::Sell(item)),
            _ => None,
        }
    }
}
