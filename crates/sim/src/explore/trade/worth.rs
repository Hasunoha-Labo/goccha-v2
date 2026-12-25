//! What a piece of gear is good for, by the rule of a blow and beside the same piece of a material
//! that is known: the measure in `prices.json`.
use crate::explore::content::{catalog, layers, striker};
use goccha_definitions::content::Rules;
use goccha_items::{ARM, Harm, Item, Layer, POINT, Striker};
use std::collections::BTreeMap;

/// One, in the fractions below.
pub(super) const WHOLE: u64 = 1_000_000;

/// In millionths of what the same piece of the measure's material is worth.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) struct Worth {
    /// For what it does and how rare it is.
    pub(super) of_use: u64,
    /// That, or what its substance is worth if that is more.
    pub(super) in_all: u64,
}

/// The ticks between the windup and the recovery of every blow, as in `client/combat.tsv`.
pub(in crate::explore) const STRIKE: u64 = 6;

/// By the type and then the material. Of the tiers alone that have a number.
pub(super) type Worths = BTreeMap<String, BTreeMap<String, Worth>>;

/// The creature that gear is tried on.
struct Foe {
    layers: Vec<Layer>,
    striker: Striker,
}

/// What a piece is good for as a product and the quotient it is part of, so that two of them
/// compare without rounding.
#[derive(Clone, Copy)]
struct Merit {
    over: u128,
    under: u128,
}

impl Merit {
    /// In millionths of `measure`.
    fn beside(self, measure: Self) -> u64 {
        let under = self.under * measure.over;
        let share = (self.over * measure.under * u128::from(WHOLE)).checked_div(under);
        share.map_or(0, |share| u64::try_from(share).unwrap_or(u64::MAX))
    }
}

impl Foe {
    /// Its blow on this over a body. Whose does not matter for what is kept off, but there has to be
    /// one: the innermost layer is what gets hurt and spares nobody.
    fn on_somebody_in(&self, plate: Layer) -> Harm {
        let body = *self.layers.last().expect("checked");
        self.striker.on(&[plate, body])
    }

    /// How good a whole piece is. For a weapon, how much it hurts in a tick times how much before it
    /// breaks. For an armor, how much of the blows it takes before it breaks.
    fn merit(&self, item: &Item) -> Option<Merit> {
        let gauge = item.gauge()?;
        let lasts = |wear| u128::from(gauge.blows(wear));
        if let Some(strike) = item.strike() {
            let blow = strike.wielded(ARM * POINT).on(&self.layers);
            let round =
                u128::from(strike.windup) + u128::from(STRIKE) + u128::from(strike.recovery);
            return Some(Merit {
                over: u128::from(blow.pain()).pow(2) * lasts(blow.wear),
                under: round,
            });
        }
        let Harm { kept, worn, .. } = self.on_somebody_in(item.plate()?);
        Some(Merit {
            over: u128::from(kept) * lasts(worn[0].wear),
            under: 1,
        })
    }
}

/// Being rare counts as far as the piece is any good, so that there is no step where one gets as
/// good as the measure. A tier worth half of what it does or less would make the better piece the
/// cheaper one.
fn rare(merit: u64, scarcity_permille: u32) -> u64 {
    let (merit, whole) = (i128::from(merit), i128::from(WHOLE));
    let more = i128::from(scarcity_permille) - 1000;
    let worth = merit + merit * more * merit.min(whole) / (1000 * whole);
    u64::try_from(worth).unwrap_or(u64::MAX)
}

pub(super) fn worths(content: &Rules) -> Worths {
    let (catalog, prices) = (catalog(content), content.prices());
    let measure = &prices.measure;
    let mut enemies = content.enemies().iter();
    let enemy = enemies.find(|e| e.id == measure.enemy).expect("checked");
    let foe = Foe {
        layers: layers(content, &enemy.layers),
        striker: striker(
            content,
            enemy.attack.form,
            &enemy.attack.of,
            enemy.attack.power_points,
        ),
    };
    let of = |piece: &str| {
        let merit = |material: &str| foe.merit(&catalog.equipment(piece, material).ok()?);
        let plain = merit(measure.material.as_str())?;
        let own = content.materials().iter().filter_map(|m| {
            let tier = prices.tiers.iter().find(|own| own.tier == m.tier)?;
            let merit = merit(m.id.as_str())?.beside(plain);
            let of_use = rare(merit, tier.scarcity_permille.get());
            let value = u64::from(m.multipliers_permille.value.get()) * WHOLE / 1000;
            let in_all = of_use.max(value).min(WHOLE * WHOLE);
            Some((m.id.to_string(), Worth { of_use, in_all }))
        });
        Some(own.collect())
    };
    let pieces = content.items().iter().map(|item| item.id.as_str());
    let worths = pieces.filter_map(|id| Some((id.to_owned(), of(id)?)));
    worths.collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::explore::items::shipped::CONTENT;
    use goccha_items::Stuff;

    fn foe(content: &Rules) -> Foe {
        let measure = &content.prices().measure;
        let enemy = content.enemies().iter().find(|e| e.id == measure.enemy);
        let enemy = enemy.unwrap();
        Foe {
            layers: layers(content, &enemy.layers),
            striker: striker(
                content,
                enemy.attack.form,
                &enemy.attack.of,
                enemy.attack.power_points,
            ),
        }
    }

    /// An armor is worth what it does on the one who wears it: what soft ones take up counts, and
    /// more than what it costs to get through them.
    #[test]
    fn an_armor_counts_for_all_it_keeps_off_its_wearer() {
        let (catalog, foe) = (catalog(&CONTENT), foe(&CONTENT));
        let flesh = CONTENT.properties("flesh").unwrap();
        let flesh = Stuff::new(flesh.hardness.get() as u8, flesh.brittle.get() as u8).unwrap();
        // Half as deep as the traveller's: what is under the armor decides nothing.
        let skin = Layer {
            stuff: flesh,
            depth: 150,
        };
        let mut soft = 0;
        for id in ["vest", "scale_armor"] {
            for (material, _) in catalog.materials().filter(|(m, _)| catalog.circulates(m)) {
                let item = catalog.equipment(id, material).unwrap();
                let plate = item.plate().unwrap();
                let worn = foe.striker.on(&[plate, skin]);
                let blows = u128::from(item.gauge().unwrap().blows(worn.worn[0].wear));
                let merit = foe.merit(&item).unwrap();
                assert_eq!(merit.over, u128::from(worn.kept) * blows, "{material}");
                let alone = foe.striker.on(&[plate]);
                soft += u32::from(worn.kept > 2 * (alone.sent - alone.left));
            }
        }
        assert!(soft >= 6, "{soft}");
    }

    /// A piece that is hardly better is worth hardly more, on either side of the measure.
    #[test]
    fn being_a_little_better_is_worth_a_little_more() {
        let step = WHOLE / 1000;
        for scarcity in [500, 795, 1000, 1500, 8000] {
            for merit in (0..5 * WHOLE).step_by(step as usize) {
                let [less, more] = [merit, merit + step].map(|m| rare(m, scarcity));
                let most = step * 2 * u64::from(scarcity.max(1000)) / 1000 + 2;
                assert!(
                    (less..=less + most).contains(&more),
                    "{merit} at {scarcity}"
                );
            }
        }
    }

    /// A piece no worse in any of its numbers, and better in some, is never held to be worse:
    /// neither its price nor its place among the others says so.
    #[test]
    fn nothing_better_in_every_number_has_less_merit() {
        let (catalog, foe) = (catalog(&CONTENT), foe(&CONTENT));
        let mut compared = 0;
        for id in ["sword", "spear", "vest", "scale_armor"] {
            let materials = catalog.materials().filter(|(m, _)| catalog.circulates(m));
            let pieces: Vec<_> = materials
                .map(|(material, _)| (material, catalog.equipment(id, material).unwrap()))
                .collect();
            // The more the better, each of them.
            let shown = |item: &Item| {
                let (stuff, own) = match (item.strike(), item.plate()) {
                    (Some(s), _) => (s.stuff, [s.force as i64, -i64::from(s.windup + s.recovery)]),
                    (_, plate) => {
                        let plate = plate.unwrap();
                        (plate.stuff, [plate.depth.into(), plate.stuff.give().into()])
                    }
                };
                let lasts = i64::from(item.gauge().unwrap().whole);
                let kind = [
                    i64::from(stuff.hardness()),
                    -i64::from(stuff.brittle()),
                    lasts,
                ];
                [own[0], own[1], kind[0], kind[1], kind[2]]
            };
            for (a, better) in &pieces {
                for (b, worse) in &pieces {
                    let (more, less) = (shown(better), shown(worse));
                    if a == b || more.iter().zip(less).any(|(m, l)| *m < l) {
                        continue;
                    }
                    compared += 1;
                    let [high, low] = [better, worse].map(|i| foe.merit(i).unwrap());
                    let high = high.over * low.under >= low.over * high.under;
                    assert!(high, "a {id} of {a} below one of {b}");
                }
            }
        }
        assert!(compared > 100, "{compared}");
    }
}
