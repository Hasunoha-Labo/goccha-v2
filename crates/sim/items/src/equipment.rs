use crate::{Body, Item, Slot};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Effect {
    Heal(u32),
    /// Durability for the weapon in the hand.
    Mend(u16),
    /// One chosen piece of gear, up to this many thousandths of its full durability.
    Repair(u16),
    /// Reveals one held, unidentified piece to its reader.
    Identify,
    /// Eaten: satiety, then HP and SP, each clamped by its owner.
    Food {
        satiety: u16,
        hp: u16,
        sp: u16,
    },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct Supply {
    /// None for a resource.
    pub effect: Option<Effect>,
    pub limit: u8,
    pub key: String,
}

/// What a weapon adds to its wielder's blow: `reach` as a position length, times in ticks.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Strike {
    pub attack: u32,
    pub reach: i32,
    pub windup: u32,
    pub recovery: u32,
}

/// How worn a piece is, at v1's bounds (equipment_gauge.gd). Only the last makes a difference
/// in a fight.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Condition {
    /// Three quarters of its durability or more.
    Good,
    Used,
    /// Three tenths or less.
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

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Durability {
    pub points: u16,
    pub max: u16,
}

impl Durability {
    pub fn condition(self) -> Condition {
        let (points, max) = (u32::from(self.points), u32::from(self.max));
        match points {
            0 => Condition::Broken,
            _ if points * 10 <= max * 3 => Condition::Worn,
            _ if points * 4 >= max * 3 => Condition::Good,
            _ => Condition::Used,
        }
    }
}

/// What one piece contributes when worn, in the simulation's own units: `reach`
/// as a position length, timings in ticks. The slot decides which fields exist.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum GearStats {
    Weapon {
        attack: u32,
        reach: i32,
        windup_ticks: u32,
        recovery_ticks: u32,
    },
    Armor {
        protection: u32,
    },
}

/// Contributions of the two worn individuals only, with no innate stats.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct EquipmentProfile {
    pub attack: u32,
    pub protection: u32,
    pub reach: i32,
    pub windup_ticks: u32,
    pub recovery_ticks: u32,
    pub weapon: String,
    pub armor: String,
}

impl EquipmentProfile {
    pub fn worn(hand: Option<&Item>, body: Option<&Item>) -> Self {
        let mut profile = Self::default();
        if let Some(gear) = hand
            .and_then(|i| i.gear.as_ref())
            .filter(|g| g.slot == Slot::Hand && g.durability > 0)
        {
            profile.attack = gear.strike.attack;
            profile.reach = gear.strike.reach;
            profile.windup_ticks = gear.strike.windup;
            profile.recovery_ticks = gear.strike.recovery;
            profile.weapon.clone_from(&gear.source.equipment);
        }
        if let Some(gear) = body
            .and_then(|i| i.gear.as_ref())
            .filter(|g| g.slot == Slot::Body && g.durability > 0)
        {
            profile.protection = Body::new(Slot::Body, 0).protection(body);
            profile.armor.clone_from(&gear.source.equipment);
        }
        profile
    }
}

impl Item {
    pub fn slot(&self) -> Option<Slot> {
        self.gear.as_ref().map(|g| g.slot)
    }

    pub fn shape(&self) -> (u8, u8) {
        self.gear.as_ref().map_or((1, 1), |g| g.shape)
    }

    pub fn effect(&self) -> Option<Effect> {
        self.supply.as_ref().and_then(|s| s.effect)
    }

    /// The numbers combat would use with this piece worn, by the same rule as
    /// [`EquipmentProfile::worn`]. `None` when it contributes nothing: not worn
    /// gear, or broken. This is the actual piece; the caller must not show it
    /// to an observer who has not identified it.
    pub fn gear_stats(&self) -> Option<GearStats> {
        let worn = EquipmentProfile::worn(Some(self), Some(self));
        if !worn.weapon.is_empty() {
            Some(GearStats::Weapon {
                attack: worn.attack,
                reach: worn.reach,
                windup_ticks: worn.windup_ticks,
                recovery_ticks: worn.recovery_ticks,
            })
        } else if !worn.armor.is_empty() {
            Some(GearStats::Armor {
                protection: worn.protection,
            })
        } else {
            None
        }
    }

    /// Names the kind of a supply anyone can tell from its label. Two pieces
    /// with the same key are the same thing, so one can take the place of the
    /// other. Gear differs in wear and material and plain finds carry no label:
    /// neither has a key, and neither does anything that may hide something. A
    /// resource has none either, since it is never used up out of a slot.
    pub fn refill_key(&self) -> Option<&str> {
        let used_up = self.labelled && self.effect().is_some();
        self.supply_id().filter(|_| used_up)
    }

    pub fn stack_limit(&self) -> u8 {
        self.supply.as_ref().map_or(1, |s| s.limit)
    }

    pub fn mend(&mut self, amount: u16) -> bool {
        let Some(g) = &mut self.gear else {
            return false;
        };
        let old = g.durability;
        g.durability = old.saturating_add(amount).min(g.max_durability);
        g.durability != old
    }

    /// Durability a repair up to `permille` of the whole would add. Zero for what is above that
    /// already, and for what is not gear.
    pub fn repairable(&self, permille: u16) -> u16 {
        self.gear.as_ref().map_or(0, |g| {
            let limit = u32::from(g.max_durability) * u32::from(permille) / 1000;
            (limit as u16).saturating_sub(g.durability)
        })
    }

    /// One more blow struck with it or taken on it. The durability it leaves, or `None` for what
    /// was broken before and had no part in the blow, and for what is not gear.
    pub fn wear(&mut self) -> Option<Durability> {
        let wear = self.gear.as_ref().filter(|g| g.durability > 0)?.wear;
        self.damage(wear);
        self.gauge()
    }

    pub fn appearance(&self) -> &str {
        self.source()
            .map(|k| k.equipment.as_str())
            .or_else(|| self.supply.as_ref().map(|s| s.key.as_str()))
            .unwrap_or(&self.key)
    }

    /// What anyone who does not know this piece calls it: the type, never the material.
    pub fn unidentified_name(&self) -> String {
        if self.gear.is_some() {
            format!("未鑑定の{}", self.name)
        } else {
            self.name.clone()
        }
    }

    pub fn identified_name(&self) -> String {
        self.gear.as_ref().map_or_else(
            || self.name.clone(),
            |g| format!("{}の{}", g.material_name, self.name),
        )
    }

    /// Readable text for a known piece. The caller passes the simulation's
    /// own length and time constants; stored values stay in their units.
    pub fn description(&self, units: Units) -> String {
        if let Some(g) = &self.gear {
            return if g.slot == Slot::Hand {
                let s = g.strike;
                format!(
                    // The weapon's contribution, added to the wielder's own power.
                    "攻撃 +{}　間合い {} m　予備 {} 秒 / 硬直 {} 秒",
                    s.attack,
                    units.metres(s.reach),
                    units.seconds(s.windup),
                    units.seconds(s.recovery)
                )
            } else {
                format!("防御 {}", g.protection)
            };
        }
        match self.effect() {
            Some(Effect::Mend(n)) => format!("装備中の武器の耐久を {n} 回復"),
            Some(Effect::Repair(permille)) => {
                format!("選んだ装備一つの耐久を {}% まで直す", permille / 10)
            }
            Some(Effect::Heal(n)) => format!("体力を {n} 回復"),
            Some(Effect::Identify) => "鞄の中の未鑑定の装備を一つ鑑定する".into(),
            Some(Effect::Food { satiety, hp, sp }) => {
                let mut parts = vec![format!("満腹度を {satiety}")];
                if hp > 0 {
                    parts.push(format!("体力を {hp}"));
                }
                if sp > 0 {
                    parts.push(format!("SP を {sp}"));
                }
                format!("{} 回復", parts.join("、"))
            }
            None if self.supply.is_some() => "素材".into(),
            None => String::new(),
        }
    }
}

/// Output conversion only. Never feed the rounded text back into a rule.
#[derive(Clone, Copy, Debug)]
pub struct Units {
    pub units_per_tile: i32,
    pub millimetres_per_tile: i32,
    pub ticks_per_second: u64,
}

// Hundredths, rounded half up, with trailing zeros removed.
fn hundredths(value: i64, per: i64) -> String {
    let n = (value * 100 + per / 2).div_euclid(per);
    let text = format!("{}.{:02}", n / 100, n % 100);
    text.trim_end_matches('0').trim_end_matches('.').to_owned()
}

impl Units {
    pub fn metres(self, units: i32) -> String {
        let mm = i64::from(units) * i64::from(self.millimetres_per_tile);
        hundredths(mm, i64::from(self.units_per_tile) * 1000)
    }

    pub fn seconds(self, ticks: u32) -> String {
        hundredths(i64::from(ticks), self.ticks_per_second as i64)
    }
}

#[cfg(test)]
#[test]
fn readable_units_round_once_at_output() {
    let units = Units {
        units_per_tile: 1024,
        millimetres_per_tile: 1000,
        ticks_per_second: 64,
    };
    assert_eq!(units.metres(1536), "1.5");
    assert_eq!(units.metres(2304), "2.25");
    assert_eq!(units.metres(1024), "1");
    assert_eq!(units.seconds(10), "0.16");
    assert_eq!(units.seconds(16), "0.25");
    assert_eq!(units.seconds(24), "0.38");
    assert_eq!(units.seconds(64), "1");
}
