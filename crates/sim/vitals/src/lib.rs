//! Metabolism laws (#60 J): one SP pool, satiety and its tiers, and the
//! extra satiety a heavy load costs per metre walked. Runtime TSV, one
//! schema and one content revision per file. v1 ba6af630 sources:
//! player_wanderer.json, playable_species.gd, actor_rules.gd, rtwp_sim.gd,
//! turn_context.gd. Burden costs satiety, never SP (owner, 2026-12-20).
//!
//! ```text
//! vitals       1    revision
//! protagonist  species_id                  (the body a new game's traveller starts with)
//! species      id   max_sp   max_satiety   start_satiety   meal_minutes (0: needs no food)
//! tier         full|normal|hungry|starving   min_satiety   recover(0|1)   sp_loss   hp_loss
//! sp_regen     seconds   points
//! hp_regen     minutes   points              (both only in tiers with recover 1)
//! deprivation  minutes                       (tier sp_loss and hp_loss fall on these boundaries)
//! burden       normal|overburdened|overloaded   from_load_permille   milli_satiety_per_metre
//! ```
//!
//! Time rules fire on fixed boundaries of the elapsed world tick, so the
//! state depends on the tick and the component alone: no time remainder
//! exists, and any split of the same ticks gives the same result. Only the
//! distance-based burden cost carries a fraction. Within one tick the order
//! is v1's: recovery by the tier at the start of the tick (rtwp_sim.gd
//! `_tick_regen` runs before `advance_time`), then decay, then deprivation by
//! the tier after decay (turn_context.gd `_apply_elapsed`).
#![forbid(unsafe_code)]

use std::collections::BTreeMap;
use std::num::NonZeroU32;

/// World conversions the laws are read against. All exact integers.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Units {
    pub ticks_per_second: u64,
    pub ticks_per_game_minute: u64,
    /// Length units of a walked distance per metre.
    pub distance_per_metre: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Tier {
    Full,
    Normal,
    Hungry,
    Starving,
}

impl Tier {
    pub const ALL: [Self; 4] = [Self::Full, Self::Normal, Self::Hungry, Self::Starving];

    pub fn key(self) -> &'static str {
        match self {
            Self::Full => "full",
            Self::Normal => "normal",
            Self::Hungry => "hungry",
            Self::Starving => "starving",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Load {
    Normal,
    Overburdened,
    Overloaded,
}

impl Load {
    pub const ALL: [Self; 3] = [Self::Normal, Self::Overburdened, Self::Overloaded];

    pub fn key(self) -> &'static str {
        match self {
            Self::Normal => "normal",
            Self::Overburdened => "overburdened",
            Self::Overloaded => "overloaded",
        }
    }
}

/// The per-individual component. Integers only; `burden_carry` is the
/// walked fraction of one satiety point, below [`Laws::burden_denominator`].
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Vitals {
    pub species: String,
    pub sp: u16,
    pub satiety: u16,
    pub burden_carry: u64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum LawsError {
    Header,
    InvalidRow(usize),
    Duplicate(usize),
    /// A required row is absent or the tiers do not form a descending ladder.
    Incomplete,
}

#[derive(Clone, Debug, PartialEq, Eq)]
struct Species {
    max_sp: u16,
    max_satiety: u16,
    start_satiety: u16,
    /// 0: this body needs no food, and its satiety never changes.
    meal_ticks: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct TierRule {
    min: u16,
    recover: bool,
    sp_loss: u16,
    hp_loss: u16,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Laws {
    revision: NonZeroU32,
    protagonist: String,
    species: BTreeMap<String, Species>,
    /// Indexed like [`Tier::ALL`], thresholds strictly descending to 0.
    tiers: [TierRule; 4],
    regen_ticks: u64,
    regen_points: u16,
    hp_regen_ticks: u64,
    hp_regen_points: u16,
    deprivation_ticks: u64,
    /// Indexed like [`Load::ALL`]: (from permille, milli-satiety per metre).
    burden: [(u32, u32); 3],
    distance_per_metre: u64,
}

/// How fast a body recovers its health: `points` against the `ordinary` ones of the laws.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Pace {
    pub points: u32,
    pub ordinary: NonZeroU32,
}

impl Pace {
    pub const ORDINARY: Self = Self {
        points: 1,
        ordinary: NonZeroU32::MIN,
    };

    /// How many of the boundaries that `every` ticks set at the ordinary pace fall on `tick`.
    /// From the tick alone, like the laws themselves: nothing is left over between two ticks.
    fn due(self, every: u64, tick: u64) -> u32 {
        (self.whole(every, tick) - self.whole(every, tick.saturating_sub(1))) as u32
    }

    /// How many of them fall up to `tick`.
    fn whole(self, every: u64, tick: u64) -> u128 {
        let whole = u128::from(every) * u128::from(self.ordinary.get());
        u128::from(tick) * u128::from(self.points) / whole
    }
}

/// What one elapsed tick asks of the rest of the body.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Elapsed {
    /// HP the body recovers now, before any loss. The caller applies both
    /// through its HP owner.
    pub hp_gain: u32,
    /// HP the body loses now.
    pub hp_loss: u32,
}

fn number<T: std::str::FromStr>(field: &str) -> Option<T> {
    // Canonical decimal only: no sign, no padding, no leading zeros.
    let canonical = !field.is_empty()
        && field.bytes().all(|c| c.is_ascii_digit())
        && (field == "0" || !field.starts_with('0'));
    canonical.then(|| field.parse().ok()).flatten()
}

impl Laws {
    pub fn parse(text: &str, units: Units) -> Result<Self, LawsError> {
        use LawsError::*;
        if units.ticks_per_second == 0
            || units.ticks_per_game_minute == 0
            || units.distance_per_metre == 0
        {
            return Err(Header);
        }
        let mut lines = text.lines();
        let revision = lines
            .next()
            .and_then(|line| line.strip_prefix("vitals\t1\t"))
            .and_then(number::<u32>)
            .and_then(NonZeroU32::new)
            .ok_or(Header)?;
        let mut species = BTreeMap::new();
        let mut protagonist = None;
        let mut tiers: [Option<TierRule>; 4] = [None; 4];
        let mut regen = None;
        let mut hp_regen = None;
        let mut deprivation = None;
        let mut burden: [Option<(u32, u32)>; 3] = [None; 3];
        for (i, row) in lines.enumerate() {
            let line = i + 2;
            let bad = InvalidRow(line);
            let fields: Vec<_> = row.split('\t').collect();
            let fresh = match fields.as_slice() {
                ["species", id, max_sp, max_satiety, start, meal] => {
                    if id.is_empty()
                        || !id
                            .bytes()
                            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == b'_')
                    {
                        return Err(bad);
                    }
                    let max_sp = number::<u16>(max_sp)
                        .filter(|&v| v > 0)
                        .ok_or(bad.clone())?;
                    let max_satiety = number::<u16>(max_satiety)
                        .filter(|&v| v > 0)
                        .ok_or(bad.clone())?;
                    let start_satiety = number::<u16>(start)
                        .filter(|&v| v <= max_satiety)
                        .ok_or(bad.clone())?;
                    let minutes = number::<u32>(meal)
                        .filter(|&v| v <= 24 * 60)
                        .ok_or(bad.clone())?;
                    species
                        .insert(
                            (*id).to_owned(),
                            Species {
                                max_sp,
                                max_satiety,
                                start_satiety,
                                meal_ticks: u64::from(minutes) * units.ticks_per_game_minute,
                            },
                        )
                        .is_none()
                }
                ["protagonist", id] => protagonist.replace((*id).to_owned()).is_none(),
                ["tier", key, min, regen_flag, sp_loss, hp_loss] => {
                    let i = Tier::ALL
                        .iter()
                        .position(|t| t.key() == *key)
                        .ok_or(bad.clone())?;
                    let recover = match *regen_flag {
                        "0" => false,
                        "1" => true,
                        _ => return Err(bad),
                    };
                    let rule = TierRule {
                        min: number(min).ok_or(bad.clone())?,
                        recover,
                        sp_loss: number(sp_loss).ok_or(bad.clone())?,
                        hp_loss: number(hp_loss).ok_or(bad.clone())?,
                    };
                    tiers[i].replace(rule).is_none()
                }
                ["sp_regen", seconds, points] => {
                    let seconds = number::<u32>(seconds)
                        .filter(|&v| (1..=3600).contains(&v))
                        .ok_or(bad.clone())?;
                    let points = number::<u16>(points)
                        .filter(|&v| v > 0)
                        .ok_or(bad.clone())?;
                    regen
                        .replace((u64::from(seconds) * units.ticks_per_second, points))
                        .is_none()
                }
                ["hp_regen", minutes, points] => {
                    let minutes = number::<u32>(minutes)
                        .filter(|&v| (1..=24 * 60).contains(&v))
                        .ok_or(bad.clone())?;
                    let points = number::<u16>(points)
                        .filter(|&v| v > 0)
                        .ok_or(bad.clone())?;
                    hp_regen
                        .replace((u64::from(minutes) * units.ticks_per_game_minute, points))
                        .is_none()
                }
                ["deprivation", minutes] => {
                    let minutes = number::<u32>(minutes)
                        .filter(|&v| (1..=24 * 60).contains(&v))
                        .ok_or(bad.clone())?;
                    deprivation
                        .replace(u64::from(minutes) * units.ticks_per_game_minute)
                        .is_none()
                }
                ["burden", key, from, rate] => {
                    let i = Load::ALL
                        .iter()
                        .position(|l| l.key() == *key)
                        .ok_or(bad.clone())?;
                    let from = number::<u32>(from)
                        .filter(|&v| v <= 10_000)
                        .ok_or(bad.clone())?;
                    let rate = number::<u32>(rate)
                        .filter(|&v| v <= 1_000_000)
                        .ok_or(bad.clone())?;
                    burden[i].replace((from, rate)).is_none()
                }
                _ => return Err(bad),
            };
            if !fresh {
                return Err(Duplicate(line));
            }
        }
        let tiers = tiers.map(|t| t.ok_or(Incomplete));
        let [a, b, c, d] = tiers;
        let tiers = [a?, b?, c?, d?];
        let burden = burden.map(|b| b.ok_or(Incomplete));
        let [x, y, z] = burden;
        let burden = [x?, y?, z?];
        let (regen_ticks, regen_points) = regen.ok_or(Incomplete)?;
        let (hp_regen_ticks, hp_regen_points) = hp_regen.ok_or(Incomplete)?;
        let ladder = tiers.windows(2).all(|w| w[0].min > w[1].min) && tiers[3].min == 0;
        let loads = burden[0].0 == 0 && burden.windows(2).all(|w| w[0].0 < w[1].0);
        let fits = species
            .values()
            .all(|s: &Species| tiers[0].min <= s.max_satiety);
        let protagonist = protagonist
            .filter(|p| species.contains_key(p))
            .ok_or(Incomplete)?;
        if !ladder || !loads || !fits {
            return Err(Incomplete);
        }
        Ok(Self {
            revision,
            protagonist,
            species,
            tiers,
            regen_ticks,
            regen_points,
            hp_regen_ticks,
            hp_regen_points,
            deprivation_ticks: deprivation.ok_or(Incomplete)?,
            burden,
            distance_per_metre: units.distance_per_metre,
        })
    }

    /// The health that comes back at this pace within `ticks` of a body that is fed.
    pub fn recovered_in(&self, ticks: u64, pace: Pace) -> u32 {
        pace.whole(self.hp_regen_ticks, ticks) as u32 * u32::from(self.hp_regen_points)
    }

    pub fn revision(&self) -> NonZeroU32 {
        self.revision
    }

    pub fn protagonist(&self) -> &str {
        &self.protagonist
    }

    /// A fresh body: full SP, the species' starting satiety, no carry.
    pub fn spawn(&self, species: &str) -> Option<Vitals> {
        let s = self.species.get(species)?;
        Some(Vitals {
            species: species.to_owned(),
            sp: s.max_sp,
            satiety: s.start_satiety,
            burden_carry: 0,
        })
    }

    /// Whether a stored component is reachable under these laws.
    pub fn accepts(&self, v: &Vitals) -> bool {
        self.species.get(&v.species).is_some_and(|s| {
            v.sp <= s.max_sp
                && v.satiety <= s.max_satiety
                && v.burden_carry < self.burden_denominator()
                && (s.meal_ticks > 0 || (v.satiety == s.start_satiety && v.burden_carry == 0))
        })
    }

    /// One whole satiety point of walking cost, in carry units.
    pub fn burden_denominator(&self) -> u64 {
        1000 * self.distance_per_metre
    }

    fn of(&self, v: &Vitals) -> &Species {
        &self.species[&v.species]
    }

    pub fn max_sp(&self, v: &Vitals) -> u16 {
        self.of(v).max_sp
    }

    pub fn max_satiety(&self, v: &Vitals) -> u16 {
        self.of(v).max_satiety
    }

    pub fn needs_food(&self, v: &Vitals) -> bool {
        self.of(v).meal_ticks > 0
    }

    pub fn tier(&self, v: &Vitals) -> Tier {
        let i = self
            .tiers
            .iter()
            .position(|t| v.satiety >= t.min)
            .unwrap_or(3);
        Tier::ALL[i]
    }

    /// The load class for carried weight against capacity, both as the
    /// carrier perceives them.
    pub fn load(&self, weight_g: u32, max_weight_g: u32) -> Load {
        let permille = u64::from(weight_g) * 1000 / u64::from(max_weight_g.max(1));
        let i = self
            .burden
            .iter()
            .rposition(|b| permille >= u64::from(b.0))
            .unwrap_or(0);
        Load::ALL[i]
    }

    /// Where [`Load::Overburdened`] starts, per mille of capacity: the very
    /// bound [`Self::load`] applies. The parsed ordering keeps it in 1..=9999.
    pub fn burden_threshold_permille(&self) -> u32 {
        self.burden[Load::Overburdened as usize].0
    }

    /// The rules of the elapsed `tick`, in v1's order (see the module
    /// note). A body without HP left is not processed at all.
    pub fn elapse(&self, v: &mut Vitals, tick: u64, alive: bool, pace: Pace) -> Elapsed {
        let mut out = Elapsed::default();
        if !alive {
            return out;
        }
        let on = |every: u64| every > 0 && tick.is_multiple_of(every);
        let (max_sp, meal_ticks) = (self.max_sp(v), self.of(v).meal_ticks);
        if self.tiers[self.tier(v) as usize].recover {
            if on(self.regen_ticks) {
                v.sp = v.sp.saturating_add(self.regen_points).min(max_sp).max(v.sp);
            }
            out.hp_gain = pace.due(self.hp_regen_ticks, tick) * u32::from(self.hp_regen_points);
        }
        if on(meal_ticks) {
            v.satiety = v.satiety.saturating_sub(1);
        }
        if on(self.deprivation_ticks) {
            let rule = self.tiers[self.tier(v) as usize];
            v.sp = v.sp.saturating_sub(rule.sp_loss);
            out.hp_loss = u32::from(rule.hp_loss);
        }
        out
    }

    /// Extra satiety for `distance` actually walked this tick under `load`.
    /// The fraction stays in `burden_carry`; no body needing no food pays.
    pub fn walk(&self, v: &mut Vitals, load: Load, distance: u64) {
        let rate = self.burden[load as usize].1;
        if rate == 0 || distance == 0 || !self.needs_food(v) {
            return;
        }
        let den = u128::from(self.burden_denominator());
        let total = u128::from(v.burden_carry) + u128::from(distance) * u128::from(rate);
        let points = total / den;
        v.burden_carry = (total % den) as u64;
        v.satiety = u16::try_from(points).map_or(0, |p| v.satiety.saturating_sub(p));
    }

    /// The body after eating, if anything about it improves. SP and
    /// satiety clamp at their maxima; a body needing no food gains no satiety.
    pub fn fed(&self, v: &Vitals, satiety: u16, sp: u16) -> Option<Vitals> {
        let s = self.of(v);
        let mut after = v.clone();
        if s.meal_ticks > 0 {
            after.satiety = v
                .satiety
                .saturating_add(satiety)
                .min(s.max_satiety)
                .max(v.satiety);
        }
        after.sp = v.sp.saturating_add(sp).min(s.max_sp).max(v.sp);
        (after != *v).then_some(after)
    }
}
