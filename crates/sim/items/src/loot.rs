//! Which material a piece the world hands out is made of, after v1
//! `loot_gen.gd` `roll`. A roll plus the danger of the place and its depth
//! gives a rank. A high rank, or luck, takes the material from a rung of the
//! ladder between bounds the rank and the danger set. That may be swapped for
//! another of its tier, and then for one local to the place of a tier near it.
//! Otherwise the piece keeps the material it is defined with.
use super::Material;
use std::collections::BTreeMap;
use std::num::NonZeroU32;

/// Where the numbers of one draw come from. The caller owns the sequence.
pub trait Dice {
    /// Uniform in `0..n`; `n` is positive.
    fn below(&mut self, n: u32) -> u32;

    /// What is certain takes no number.
    fn chance(&mut self, permille: u32) -> bool {
        permille >= 1000 || self.below(1000) < permille
    }
}

/// The place a piece comes from.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Origin<'a> {
    pub danger: u32,
    /// Floors below the surface.
    pub depth: u32,
    /// The kind of place whose `local` row applies, if any does.
    pub kind: Option<&'a str>,
}

/// The numbers of the draw and the materials it draws from, all by id.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Loot {
    /// Rungs from the lowest.
    pub ladder: Vec<String>,
    /// The roll is uniform in `0..sides`.
    pub sides: NonZeroU32,
    /// Points of quality for a step of danger and for a floor of depth.
    pub per_danger: u32,
    pub per_floor: u32,
    /// The least quality of each rank above 0, rising.
    pub ranks: Vec<u32>,
    /// The first rank whose chance is the high one.
    pub high_rank: usize,
    /// How many rungs below its own a rank may still reach.
    pub below: usize,
    pub chances: Chances,
    /// Metres from the start to each further step of danger.
    pub metres_per_step: NonZeroU32,
    /// The highest danger there is.
    pub highest: u32,
    /// Weights only compare within a kind of place, and their order counts.
    pub locals: BTreeMap<String, Vec<(String, u32)>>,
}

/// Permille chances and how many tiers a local material may lie away.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Chances {
    /// Of leaving the defined material, in a low rank and in a high one.
    pub low: u32,
    pub high: u32,
    pub sibling: u32,
    pub local: u32,
    pub reach: u8,
}

/// The materials above the circulating tier are already left out.
#[derive(Debug)]
pub(crate) struct Grading(Loot);

impl Grading {
    pub fn new(mut loot: Loot, handed_out: impl Fn(&str) -> bool) -> Self {
        loot.ladder.retain(|id| handed_out(id));
        for own in loot.locals.values_mut() {
            own.retain(|(id, _)| handed_out(id));
        }
        Self(loot)
    }

    /// v1: 1 in the camp's own land, one more for each step away from it.
    pub fn danger(&self, metres: u32) -> u32 {
        (metres / self.0.metres_per_step + 1).min(self.0.highest)
    }

    pub fn draw<'a>(
        &'a self,
        materials: &'a BTreeMap<String, Material>,
        plain: &'a str,
        origin: Origin,
        dice: &mut impl Dice,
    ) -> &'a str {
        let loot = &self.0;
        let quality = u64::from(dice.below(loot.sides.get()))
            + u64::from(origin.danger) * u64::from(loot.per_danger)
            + u64::from(origin.depth) * u64::from(loot.per_floor);
        let rank = loot.ranks.partition_point(|&c| u64::from(c) <= quality);
        let Chances { low, high, .. } = loot.chances;
        if !dice.chance(if rank < loot.high_rank { low } else { high }) {
            return plain;
        }
        let Some(top) = loot.ladder.len().checked_sub(1) else {
            return plain;
        };
        let high = rank.saturating_add(origin.danger as usize).max(1).min(top);
        let low = rank.saturating_sub(loot.below).min(high);
        let rung = low + dice.below((high - low + 1) as u32) as usize;
        let mut material = loot.ladder[rung].as_str();
        let tier = materials[material].tier;
        if dice.chance(loot.chances.sibling) {
            let siblings: Vec<_> = materials
                .iter()
                .filter(|(id, m)| m.tier == tier && *id != material)
                .collect();
            if !siblings.is_empty() {
                material = siblings[dice.below(siblings.len() as u32) as usize].0;
            }
        }
        let local = origin.kind.and_then(|kind| loot.locals.get(kind));
        if let Some(local) = local
            && dice.chance(loot.chances.local)
        {
            let near: Vec<_> = local
                .iter()
                .filter(|(id, _)| materials[id].tier.abs_diff(tier) <= loot.chances.reach)
                .collect();
            let total = near.iter().map(|(_, weight)| weight).sum();
            if total > 0 {
                let mut pick = dice.below(total);
                for (id, weight) in near {
                    if pick < *weight {
                        return id;
                    }
                    pick -= weight;
                }
            }
        }
        material
    }
}
