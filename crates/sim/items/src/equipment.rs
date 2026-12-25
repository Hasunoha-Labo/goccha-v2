use crate::{ARM, Form, Gear, Item, Layer, POINT, Slot, Striker, Stuff};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Effect {
    Heal(u32),
    /// Durability for the weapon in the hand, in hundredths of a point.
    Mend(u32),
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
    pub effect: Option<Effect>,
    /// Whether other things are made of it.
    pub material: bool,
    pub stacked: Stacked,
    pub key: String,
}

/// The cells of the bag one lies on, width then height, and how many alike share them.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Stacked {
    pub cells: (u8, u8),
    /// The longest side of one, as a position length.
    pub longest: i32,
    pub limit: u32,
}

/// What a weapon gives to its wielder's blow: `reach` as a position length, times in ticks.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Strike {
    pub form: Form,
    pub stuff: Stuff,
    /// Added to the wielder's own, in hundredths of a point.
    pub force: u32,
    pub reach: i32,
    pub windup: u32,
    pub recovery: u32,
}

impl Strike {
    /// What comes down when somebody swings it with this force of their own.
    pub fn wielded(&self, own: u32) -> Striker {
        Striker {
            form: self.form,
            stuff: self.stuff,
            force: self.force.saturating_add(own),
        }
    }
}

/// What one piece contributes when worn, in the simulation's own units: `reach`
/// as a position length, timings in ticks. The slot decides which fields exist.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum GearStats {
    Weapon {
        /// The whole blow, arm and all, in points.
        force: u32,
        hardness: u8,
        reach: i32,
        windup_ticks: u32,
        recovery_ticks: u32,
    },
    Armor {
        /// In hundredths of a millimetre.
        thickness: u32,
        hardness: u8,
    },
}

impl GearStats {
    /// What a player is told of a blow. Less than a whole point is left out.
    pub fn weapon(blow: Striker, reach: i32, windup_ticks: u32, recovery_ticks: u32) -> Self {
        Self::Weapon {
            force: blow.force / POINT,
            hardness: blow.stuff.hardness(),
            reach,
            windup_ticks,
            recovery_ticks,
        }
    }
}

/// Contributions of the two worn individuals only, with nothing of the wearer's own. A broken piece
/// gives none.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct EquipmentProfile {
    pub strike: Option<Strike>,
    pub plate: Option<Layer>,
    /// What each looks like, empty for none.
    pub weapon: String,
    pub armor: String,
}

impl EquipmentProfile {
    pub fn worn(hand: Option<&Item>, body: Option<&Item>) -> Self {
        fn whole(item: Option<&Item>, slot: Slot) -> Option<&Gear> {
            let gear = item?.gear.as_ref()?;
            (gear.slot == slot && !gear.gauge().broken()).then_some(gear)
        }
        let (hand, body) = (whole(hand, Slot::Hand), whole(body, Slot::Body));
        let look =
            |gear: Option<&Gear>| gear.map_or_else(String::new, |g| g.source.equipment.clone());
        Self {
            strike: hand.and_then(|gear| gear.strike),
            plate: body.map(Gear::plate),
            weapon: look(hand),
            armor: look(body),
        }
    }
}

impl Gear {
    fn plate(&self) -> Layer {
        Layer {
            stuff: self.stuff,
            depth: self.depth,
        }
    }
}

impl Item {
    pub fn slot(&self) -> Option<Slot> {
        self.gear.as_ref().map(|g| g.slot)
    }

    /// The longest side of the whole piece, as a position length. A plain one has none.
    pub fn longest(&self) -> i32 {
        match (&self.gear, &self.supply) {
            (Some(gear), _) => gear.longest,
            (_, Some(supply)) => supply.stacked.longest,
            _ => 0,
        }
    }

    /// The cells of the bag it takes before it is turned, for whoever `known` says knows it. A
    /// broken piece takes fewer, but not in the bag of one who does not know that it is broken.
    pub fn cells(&self, known: bool) -> (u8, u8) {
        match (&self.gear, &self.supply) {
            (Some(gear), _) if known && gear.gauge().broken() => gear.broken_cells,
            (Some(gear), _) => gear.cells,
            (_, Some(supply)) => supply.stacked.cells,
            _ => (1, 1),
        }
    }

    pub fn effect(&self) -> Option<Effect> {
        self.supply.as_ref().and_then(|s| s.effect)
    }

    /// How it strikes, broken or not. `None` for what is no weapon.
    pub fn strike(&self) -> Option<Strike> {
        self.gear.as_ref()?.strike
    }

    /// What a blow meets of it on the body it is made for, broken or not. `None` for what is no
    /// armor.
    pub fn plate(&self) -> Option<Layer> {
        let gear = self.gear.as_ref().filter(|g| g.strike.is_none())?;
        Some(gear.plate())
    }

    /// The numbers combat would use with this piece worn, by the same rule as
    /// [`EquipmentProfile::worn`]. `None` when it contributes nothing: not worn
    /// gear, or broken. This is the actual piece; the caller must not show it
    /// to an observer who has not identified it.
    pub fn gear_stats(&self) -> Option<GearStats> {
        let worn = EquipmentProfile::worn(Some(self), Some(self));
        if let Some(strike) = worn.strike {
            return Some(GearStats::weapon(
                strike.wielded(ARM * POINT),
                strike.reach,
                strike.windup,
                strike.recovery,
            ));
        }
        worn.plate.map(|plate| GearStats::Armor {
            thickness: plate.depth,
            hardness: plate.stuff.hardness(),
        })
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

    pub fn stack_limit(&self) -> u32 {
        self.supply.as_ref().map_or(1, |s| s.stacked.limit)
    }

    pub fn appearance(&self) -> &str {
        self.source()
            .map(|k| k.equipment.as_str())
            .or_else(|| self.supply.as_ref().map(|s| s.key.as_str()))
            .unwrap_or_default()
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
            let brittle = if g.stuff.shatters() {
                "　もろい"
            } else {
                ""
            };
            let hardness = format!("硬さ {}{brittle}", g.stuff.hardness());
            return match g.strike {
                Some(s) => format!(
                    "勢い {}　{hardness}　間合い {} m　予備 {} 秒 / 硬直 {} 秒",
                    s.wielded(ARM * POINT).force / POINT,
                    units.metres(s.reach),
                    units.seconds(s.windup),
                    units.seconds(s.recovery)
                ),
                None => format!("厚さ {} mm　{hardness}", hundredths(g.depth.into(), 100)),
            };
        }
        match self.effect() {
            Some(Effect::Mend(n)) => format!("装備中の武器の耐久を {} 回復", n / POINT),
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
            None if self.supply.as_ref().is_some_and(|s| s.material) => "素材".into(),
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
