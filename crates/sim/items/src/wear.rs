//! What gear has lost by use, and by what.
use crate::{Gear, Item, Mark, POINT, Scar};

/// A piece that lasts for fewer blows like the hardest it met is as good as worn out, however much
/// that is of it.
const FEW: u32 = 5;

/// What a piece has lost of its durability, in hundredths of a point, apart by what is seen of it.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Wear {
    /// Of no mark: what a weapon loses by striking, and what a piece came with.
    pub plain: u32,
    pub cuts: u32,
    pub holes: u32,
    pub dents: u32,
    /// The most that one blow took of it since it was last mended. Part of the others.
    pub hardest: u32,
}

impl Wear {
    pub fn total(&self) -> u32 {
        let own = [self.plain, self.cuts, self.holes, self.dents];
        own.into_iter().fold(0, u32::saturating_add)
    }

    fn of(&mut self, mark: Option<Mark>) -> &mut u32 {
        match mark {
            None => &mut self.plain,
            Some(Mark::Cut) => &mut self.cuts,
            Some(Mark::Hole) => &mut self.holes,
            Some(Mark::Dent) => &mut self.dents,
        }
    }

    /// The same kinds of it, each as much less as all of it is, `most` together. What took them is
    /// forgotten with that.
    fn at_most(self, most: u32) -> Self {
        let (mut had, mut left) = (u64::from(self.total()), u64::from(most));
        if had <= left {
            return self;
        }
        // Each takes its share of what those before it left, so that nothing is lost in rounding.
        let mut share = |own: u32| {
            let own = u64::from(own);
            let kept = (own * left).checked_div(had).unwrap_or(0);
            (had, left) = (had - own, left - kept);
            kept as u32
        };
        Self {
            plain: share(self.plain),
            cuts: share(self.cuts),
            holes: share(self.holes),
            dents: share(self.dents),
            hardest: 0,
        }
    }
}

/// How worn a piece is, at v1's bounds (equipment_gauge.gd), and sooner for one that wears fast.
/// Only the last makes a difference in a fight.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Condition {
    /// Three quarters of its durability or more.
    Good,
    Used,
    /// Three tenths or less, or too little for five more blows like the hardest since it was last
    /// mended. So whoever is told of it has some of them left, whatever the piece is of.
    Worn,
    /// None left. It adds nothing until it is repaired.
    Broken,
}

impl Condition {
    pub const ALL: [Self; 4] = [Self::Good, Self::Used, Self::Worn, Self::Broken];

    pub fn code(self) -> &'static str {
        match self {
            Self::Good => "good",
            Self::Used => "used",
            Self::Worn => "worn",
            Self::Broken => "broken",
        }
    }
}

/// What is left of a piece, in hundredths of a point.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Durability {
    pub left: u32,
    pub whole: u32,
    /// [`Wear::hardest`].
    pub hardest: u32,
}

impl Durability {
    pub fn broken(self) -> bool {
        self.left == 0
    }

    /// What is left and all of it in whole points. The last part of a point counts as one: only a
    /// broken piece has none.
    pub fn points(self) -> [u32; 2] {
        [self.left, self.whole].map(|n| n.div_ceil(POINT))
    }

    pub fn condition(self) -> Condition {
        let (left, whole) = (u64::from(self.left), u64::from(self.whole));
        match left {
            0 => Condition::Broken,
            _ if left * 10 <= whole * 3 || self.blows(self.hardest) < FEW => Condition::Worn,
            _ if left * 4 >= whole * 3 => Condition::Good,
            _ => Condition::Used,
        }
    }

    /// The blows of so much wear that it lasts for. The one that breaks it is one of them: it is
    /// struck, or taken, in full.
    pub fn blows(self, wear: u32) -> u32 {
        self.left.div_ceil(least(wear))
    }
}

/// No blow is for nothing.
fn least(wear: u32) -> u32 {
    wear.max(1)
}

impl Gear {
    pub(crate) fn gauge(&self) -> Durability {
        Durability {
            left: self.durability - self.wear.total(),
            whole: self.durability,
            hardest: self.wear.hardest,
        }
    }

    /// What it really lost.
    fn lose(&mut self, mark: Option<Mark>, amount: u32) -> u32 {
        let amount = amount.min(self.gauge().left);
        *self.wear.of(mark) += amount;
        amount
    }
}

impl Item {
    pub fn wear(&self) -> Option<Wear> {
        self.gear.as_ref().map(|gear| gear.wear)
    }

    /// The same piece as worn as that. None for what cannot be: more than there is of it, a blow that
    /// took more than all of them, or marks on what is no armor.
    pub fn with_wear(mut self, wear: Wear) -> Option<Self> {
        let gear = self.gear.as_mut()?;
        let marked = wear.total() > wear.plain;
        let total = wear.total();
        if total > gear.durability || wear.hardest > total || marked && gear.strike.is_some() {
            return None;
        }
        gear.wear = wear;
        Some(self)
    }

    /// Whether it is gear of which nothing is left.
    pub fn broken(&self) -> bool {
        self.gauge().is_some_and(Durability::broken)
    }

    /// Lost by nothing that leaves a mark.
    pub fn damage(&mut self, amount: u32) {
        if let Some(gear) = &mut self.gear {
            gear.lose(None, amount);
        }
    }

    /// One more blow struck with it. What it leaves, or `None` for what was broken before and had
    /// no part in the blow, and for what is not gear.
    pub fn struck(&mut self, wear: u32) -> Option<Durability> {
        let gear = self.gear.as_mut().filter(|gear| !gear.gauge().broken())?;
        let lost = gear.lose(None, least(wear));
        gear.wear.hardest = gear.wear.hardest.max(lost);
        Some(gear.gauge())
    }

    /// The same of one more blow taken on it.
    pub fn hit(&mut self, scar: Scar) -> Option<Durability> {
        self.hits(&[scar])
    }

    /// One or more blows taken together in one tick. Order does not matter: when they break it
    /// together, each mark takes its share of what was left, and the hardest is the worst of them
    /// up to what was left. Returns `None` if no blow landed, or it was broken before, or it is
    /// not gear.
    pub fn hits(&mut self, scars: &[Scar]) -> Option<Durability> {
        if scars.is_empty() {
            return None;
        }
        let gear = self.gear.as_mut().filter(|gear| !gear.gauge().broken())?;
        let left = gear.gauge().left;
        let mut by_mark = [0u64; 3];
        let mut hardest = 0u32;
        for &Scar { wear, mark } in scars {
            let wear = least(wear);
            by_mark[mark as usize] += u64::from(wear);
            hardest = hardest.max(wear);
        }
        let total: u64 = by_mark.iter().sum();
        if total <= u64::from(left) {
            gear.wear.cuts += by_mark[Mark::Cut as usize] as u32;
            gear.wear.holes += by_mark[Mark::Hole as usize] as u32;
            gear.wear.dents += by_mark[Mark::Dent as usize] as u32;
        } else {
            let (mut had, mut room) = (u128::from(total), u128::from(left));
            let mut share = |own: u64| {
                let own = u128::from(own);
                let kept = (own * room).checked_div(had).unwrap_or(0);
                (had, room) = (had - own, room - kept);
                kept as u32
            };
            gear.wear.cuts += share(by_mark[Mark::Cut as usize]);
            gear.wear.holes += share(by_mark[Mark::Hole as usize]);
            gear.wear.dents += share(by_mark[Mark::Dent as usize]);
        }
        gear.wear.hardest = gear.wear.hardest.max(hardest.min(left));
        Some(gear.gauge())
    }

    /// Gives it back so many hundredths of a point, of every mark in proportion. Whether there was
    /// anything to give back.
    pub fn mend(&mut self, amount: u32) -> bool {
        let Some(gear) = &mut self.gear else {
            return false;
        };
        let worn = gear.wear.total();
        gear.wear = gear.wear.at_most(worn.saturating_sub(amount));
        worn > 0 && amount > 0
    }

    /// Durability a repair up to `permille` of the whole would add. Zero for what is above that
    /// already, and for what is not gear.
    pub fn repairable(&self, permille: u16) -> u32 {
        self.gauge().map_or(0, |gauge| {
            let whole = u64::from(gauge.whole);
            let limit = (whole * u64::from(permille) / 1000).min(whole) as u32;
            limit.saturating_sub(gauge.left)
        })
    }
}

#[cfg(test)]
mod tests;
