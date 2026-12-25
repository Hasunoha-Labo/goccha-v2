//! What people make of what others did (#124): from the deeds they know of, one opinion of each
//! doer; from that and the danger, whether they leave, go for them or refuse to deal.
//!
//! The rules are the same for everyone. None names a kind of person, a place or an outcome.
//!
//! Nothing here is kept between calls but the deeds and who knows of them. A [`Mind`] is worked
//! out from those alone, and what it says at a tick depends on that tick alone, so it can be thrown
//! away and worked out again at any time.
#![forbid(unsafe_code)]

use std::collections::{BTreeMap, BTreeSet};
use std::num::{NonZeroU32, NonZeroU64};

/// Whoever can do something, a person or a beast.
pub type Id = u64;
pub type DeedId = u64;

/// Shares, pity and opinions are parts of this: a whole body, or a death.
const WHOLE: i64 = 1000;
/// What sharing a home or a settlement is worth.
const SAME_HOME: i64 = 800;
const SAME_SETTLEMENT: i64 = 300;
/// How far an opinion returns to its bond in a day. What would be gone in a day is not worth telling.
const FADE_PER_DAY: i64 = 25;
/// How far anger outweighs the foe's blow, of [`WHOLE`].
const ANGER: i64 = 1300;
/// Whoever leaves keeps at least this far away.
const APART_METRES: u32 = 3;
const MINUTES_PER_DAY: u64 = 24 * 60;

/// World conversions the rules are read against.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Units {
    pub ticks_per_game_minute: NonZeroU64,
    pub distance_per_metre: u32,
}

/// What someone is like. Three numbers, whoever they are.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Nature {
    pity: u16,
    nerve: u16,
    price: NonZeroU32,
}

impl Nature {
    pub const MAX_PITY: u16 = 1000;
    pub const MAX_NERVE: u16 = 4000;

    /// `pity` is how much of a stranger's pain they feel. `nerve` is how hard a blow they stand up
    /// to, against the health they have left: at 1000, one that would fell them. `price` is how
    /// many coins weigh as much as a whole body. `None` beyond the ranges.
    pub fn new(pity: u16, nerve: u16, price: NonZeroU32) -> Option<Self> {
        (pity <= Self::MAX_PITY && nerve <= Self::MAX_NERVE).then_some(Self { pity, nerve, price })
    }

    pub fn pity(self) -> u16 {
        self.pity
    }

    pub fn nerve(self) -> u16 {
        self.nerve
    }

    pub fn price(self) -> NonZeroU32 {
        self.price
    }
}

/// Where someone belongs. A robbers' den is a home like any other; a beast has neither.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Ties {
    pub home: Option<Id>,
    pub settlement: Option<Id>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Who {
    pub id: Id,
    pub ties: Ties,
}

impl Ties {
    /// What two people are to each other before either did anything.
    fn bond(self, other: Self) -> i64 {
        let shared = |a: Option<Id>, b| a.is_some() && a == b;
        if shared(self.home, other.home) {
            SAME_HOME
        } else if shared(self.settlement, other.settlement) {
            SAME_SETTLEMENT
        } else {
            0
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Deed {
    pub tick: u64,
    pub actor: Id,
    pub affected: Id,
    pub act: Act,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Act {
    Struck {
        /// How hard the blow was, even if less health than that was left.
        blow: NonZeroU32,
        /// The health left at the start of the tick, before any blow of that tick.
        health: NonZeroU32,
    },
    Healed {
        points: NonZeroU32,
        /// The health of the whole body.
        whole: NonZeroU32,
    },
    /// Coins given for nothing. A trade is no deed.
    Gave { coins: NonZeroU32 },
}

impl Act {
    /// How much it matters to the one affected, harm above zero. No single deed outweighs a death.
    fn share(self, price: NonZeroU32) -> i64 {
        let part = |of: NonZeroU32, whole: NonZeroU32| {
            (i64::from(of.get()) * WHOLE / i64::from(whole.get())).min(WHOLE)
        };
        match self {
            Self::Struck { blow, health } => part(blow, health),
            Self::Healed { points, whole } => -part(points, whole),
            Self::Gave { coins } => -part(coins, price),
        }
    }

    fn blow(self) -> u32 {
        match self {
            Self::Struck { blow, .. } => blow.get(),
            Self::Healed { .. } | Self::Gave { .. } => 0,
        }
    }
}

/// How far an opinion has faded from the start of the world to a game minute. Only differences of
/// this are used, so fading in two steps is fading in one.
fn faded_by(minute: u64) -> i64 {
    let fade = FADE_PER_DAY.unsigned_abs();
    let (days, rest) = (minute / MINUTES_PER_DAY, minute % MINUTES_PER_DAY);
    i64::try_from(days * fade + rest * fade / MINUTES_PER_DAY).unwrap_or(i64::MAX)
}

fn faded(value: i64, from: u64, to: u64) -> i64 {
    let gone = (faded_by(to) - faded_by(from)).max(0);
    value.signum() * (value.abs() - gone).max(0)
}

/// What is left at some minute of what someone's deeds did to an opinion.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
struct Feeling {
    /// How far the opinion is from the bond. A grudge has no floor, so that one gift cannot pay for
    /// five deaths.
    offset: i64,
    minute: u64,
    /// The hardest blow known of them since the opinion was last at its bond. Whoever is at ease
    /// with someone again no longer carries the old fright.
    blow: u32,
}

impl Feeling {
    fn at(self, minute: u64) -> Self {
        let offset = faded(self.offset, self.minute, minute);
        let blow = if offset == 0 { 0 } else { self.blow };
        Self {
            offset,
            minute,
            blow,
        }
    }
}

/// All that one doer did in one tick, as someone weighs it.
#[derive(Default)]
struct Sum {
    good: i64,
    harm: i64,
    blow: u32,
}

/// What a deed someone knows of was worth to them when it happened.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Weighed {
    deed: DeedId,
    minute: u64,
    weight: i64,
}

/// The body that would take the blows. Only the living make up their minds.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Body {
    pub health: NonZeroU32,
    pub whole: NonZeroU32,
}

/// Those in someone's view, whoever is nearest first, and what they need to judge them.
#[derive(Clone, Copy, Debug)]
pub struct View<'a> {
    pub tick: u64,
    pub others: &'a [Who],
    /// How far they see.
    pub sight: u32,
    /// The blow of a bare hand, expected of a foe of whom no blow counts.
    pub bare_hand: NonZeroU32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Stance {
    /// Nobody in view is a foe.
    AsUsual,
    /// Too much for them. Keeps this far from every foe in view.
    Leave { distance: u32 },
    /// Goes for this one and strikes.
    GoFor(Id),
    /// Goes on with the day, but neither talks nor trades with a foe.
    Refuse,
}

/// What someone thinks of everyone they know a deed of. It holds until they learn of another deed,
/// their nature changes, or the ties of anyone in it do: their own, or those of whoever did or
/// suffered a deed they know of.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Mind {
    me: Who,
    nature: Nature,
    units: Units,
    feelings: BTreeMap<Id, Feeling>,
    weighed: Vec<Weighed>,
}

impl Mind {
    /// Goes through the deeds they know of once, in the order they happened. `deed` is asked once
    /// for each of them.
    pub fn new(
        me: Who,
        nature: Nature,
        known: &BTreeSet<DeedId>,
        deed: impl Fn(DeedId) -> Deed,
        ties: impl Fn(Id) -> Ties,
        units: Units,
    ) -> Self {
        let mut deeds: Vec<(DeedId, Deed)> = known.iter().map(|&id| (id, deed(id))).collect();
        deeds.sort_by_key(|(_, deed)| deed.tick);
        let mut mind = Self {
            me,
            nature,
            units,
            feelings: BTreeMap::new(),
            weighed: Vec::new(),
        };
        for tick in deeds.chunk_by(|(_, a), (_, b)| a.tick == b.tick) {
            mind.judge(tick, &ties);
        }
        mind
    }

    /// Weighs the deeds of one tick from what was thought before it, so that their order cannot
    /// matter.
    fn judge(&mut self, deeds: &[(DeedId, Deed)], ties: &impl Fn(Id) -> Ties) {
        let Some(&(_, Deed { tick, .. })) = deeds.first() else {
            return;
        };
        let minute = self.minute(tick);
        let who = |id| Who { id, ties: ties(id) };
        let mut sums: BTreeMap<Id, Sum> = BTreeMap::new();
        for &(id, deed) in deeds {
            // Nobody judges what they did themselves.
            if deed.actor == self.me.id {
                continue;
            }
            let share = deed.act.share(self.nature.price);
            let weight = share * self.care(who(deed.affected), tick) / WHOLE;
            self.weighed.push(Weighed {
                deed: id,
                minute,
                weight,
            });
            let sum = sums.entry(deed.actor).or_default();
            sum.good += (-weight).max(0);
            sum.harm += weight.max(0);
            sum.blow = sum.blow.max(deed.act.blow());
        }
        for (actor, sum) in sums {
            let bond = self.bond(who(actor));
            let before = self.feeling(actor, minute);
            // Goodwill stops at a whole body before the harm is taken off it: nobody can lay in a
            // stock of blows beforehand.
            let offset = (bond + before.offset + sum.good).min(WHOLE) - sum.harm - bond;
            let at_ease_again = before.offset < 0 && offset >= 0;
            let old_blow = if at_ease_again { 0 } else { before.blow };
            self.feelings.insert(
                actor,
                Feeling {
                    offset,
                    minute,
                    blow: old_blow.max(sum.blow),
                },
            );
        }
    }

    fn minute(&self, tick: u64) -> u64 {
        tick / self.units.ticks_per_game_minute
    }

    fn bond(&self, other: Who) -> i64 {
        self.me.ties.bond(other.ties)
    }

    fn feeling(&self, other: Id, minute: u64) -> Feeling {
        self.feelings
            .get(&other)
            .map_or_else(Feeling::default, |feeling| feeling.at(minute))
    }

    /// From -1000, unforgivable, to 1000. Below zero they are a foe: no talk and no trade.
    pub fn opinion(&self, other: Who, tick: u64) -> i64 {
        let offset = self.feeling(other.id, self.minute(tick)).offset;
        (self.bond(other) + offset).clamp(-WHOLE, WHOLE)
    }

    /// How much of what happens to someone they feel as their own. What hurts a foe is welcome.
    ///
    /// This jumps where an opinion crosses zero, from the pity for a stranger to nothing at all.
    /// It is what clears whoever strikes back, without a mark for who began.
    fn care(&self, other: Who, tick: u64) -> i64 {
        if other.id == self.me.id {
            return WHOLE;
        }
        let opinion = self.opinion(other, tick);
        if opinion < 0 {
            opinion
        } else {
            opinion.max(i64::from(self.nature.pity))
        }
    }

    /// What they do about those in view: fear first, then anger. Fear holds the foes' blows against
    /// the health left, anger against the whole body, so that a wound counts once.
    pub fn stance(&self, body: Body, view: View<'_>) -> Stance {
        let minute = self.minute(view.tick);
        let mut blows = 0_u64;
        let mut worst: Option<(i64, Id)> = None;
        for &other in view.others {
            let opinion = self.opinion(other, view.tick);
            if opinion >= 0 {
                continue;
            }
            let known = NonZeroU32::new(self.feeling(other.id, minute).blow);
            blows += u64::from(known.unwrap_or(view.bare_hand).get());
            if worst.is_none_or(|(least, _)| opinion < least) {
                worst = Some((opinion, other.id));
            }
        }
        let Some((opinion, foe)) = worst else {
            return Stance::AsUsual;
        };
        let against = |health: NonZeroU32| {
            u128::from(blows) * u128::from(WHOLE.unsigned_abs()) / u128::from(health.get())
        };
        let danger = against(body.health);
        let nerve = u128::from(self.nature.nerve);
        if danger > nerve {
            let far = u128::from(view.sight) * (danger - nerve) / danger;
            let apart = APART_METRES.saturating_mul(self.units.distance_per_metre);
            return Stance::Leave {
                distance: u32::try_from(far).unwrap_or(u32::MAX).max(apart),
            };
        }
        let anger = u128::from((-opinion * ANGER / WHOLE).unsigned_abs());
        if anger > against(body.whole) {
            Stance::GoFor(foe)
        } else {
            Stance::Refuse
        }
    }

    /// The deeds they would tell `listener`: the dearer the listener, the smaller the matter.
    fn tells(&self, listener: Who, tick: u64) -> impl Iterator<Item = DeedId> {
        let (care, minute) = (self.care(listener, tick), self.minute(tick));
        self.weighed.iter().filter_map(move |known| {
            let left = faded(known.weight.abs(), known.minute, minute);
            (left * care / WHOLE >= FADE_PER_DAY).then_some(known.deed)
        })
    }
}

/// Someone who takes part in a talk.
#[derive(Clone, Copy, Debug)]
pub struct Party<'a> {
    pub mind: &'a Mind,
    pub knows: &'a BTreeSet<DeedId>,
}

/// Who hears of which deed as these pairs meet. Everyone tells what they knew before, so news goes
/// one step however many pairs meet at once, and their order cannot matter.
pub fn talk<'a>(
    tick: u64,
    pairs: impl IntoIterator<Item = [Party<'a>; 2]>,
) -> BTreeSet<(Id, DeedId)> {
    let mut heard = BTreeSet::new();
    for [a, b] in pairs {
        for (teller, listener) in [(a, b), (b, a)] {
            let to = listener.mind.me;
            let news = teller.mind.tells(to, tick);
            heard.extend(
                news.filter(|deed| !listener.knows.contains(deed))
                    .map(|deed| (to.id, deed)),
            );
        }
    }
    heard
}
