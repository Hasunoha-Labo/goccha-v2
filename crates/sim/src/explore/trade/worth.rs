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
    use crate::explore::items::shipped::{self, CONTENT, edited};
    use crate::explore::trade::Prices;
    use crate::explore::{Change, Kind};
    use goccha_definitions::json;
    use goccha_items::{Stuff, Swing};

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
        for id in shipped::armors() {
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

    /// Of two weapons that hurt as much and last as long, one whose blow takes twice as long, from
    /// raising it to being ready again, is worth half as much.
    #[test]
    fn a_weapon_is_worth_less_by_as_much_as_its_blow_takes_longer() {
        let foe = foe(&CONTENT);
        for id in shipped::weapons() {
            // As much of each is behind the blow, and the farther out it lies the longer it takes.
            let merits = [100, 300, 500, 700].map(|radius| {
                let all_of = |grams| Swing {
                    grams,
                    radius,
                    strikes_at: radius,
                };
                let grams = (1..60_000).find(|grams| all_of(*grams).behind() == 600);
                let content = edited(
                    &CONTENT,
                    Kind::Item,
                    Some(id),
                    [
                        ("/base_weight_grams", grams.unwrap()),
                        ("/kind/weapon/swing_radius_units", radius),
                        ("/kind/weapon/strikes_at_units", radius),
                    ],
                );
                let piece = catalog(&content).equipment(id, "iron").unwrap();
                let strike = piece.strike().unwrap();
                let took = u64::from(strike.windup) + STRIKE + u64::from(strike.recovery);
                (took, foe.merit(&piece).unwrap())
            });
            let (quick, best) = merits[0];
            for (took, merit) in merits {
                let share = merit.beside(best);
                assert!(
                    share.abs_diff(WHOLE * quick / took) <= 1,
                    "{id}, {took}: {share}"
                );
            }
            assert!(merits[3].0 > 2 * quick, "{id}");
        }
    }

    /// Every type of gear with a price, of every material there is, costs to the nearest coin what
    /// follows from the definitions, worked out here on its own: the worth of its type, times what
    /// it does beside the same piece of the measure's material, times how rare its own tier is as
    /// far as it is any good, and never less than its substance. Without a number for its tier it
    /// has no price.
    #[test]
    fn every_piece_costs_what_it_does_and_how_rare_its_tier_is() {
        let priced = |scarcity: Option<[u16; 6]>| {
            let price = |field: &str, value| Change::new(Kind::Prices, None, field, value);
            let mut changes = vec![price("/shop_asks_permille", json!(1000))];
            if let Some(scarcity) = scarcity {
                let own = CONTENT.prices().tiers.iter().map(|own| {
                    let scarcity = scarcity[own.tier.get() as usize];
                    json!({"tier": own.tier, "scarcity_permille": scarcity})
                });
                changes.push(price("/tiers", json!(own.collect::<Vec<_>>())));
            }
            CONTENT.with(&changes).unwrap()
        };
        // As they ship, so common that the substance decides, and each far from the next.
        let rare = [700, 1_600, 5_000, 20_000, 40_000, 65_000];
        let (mut up, mut unpriced) = (0, 0);
        for scarcity in [None, Some([1; 6]), Some(rare)] {
            let content = priced(scarcity);
            let (catalog, foe) = (catalog(&content), foe(&content));
            let (own, prices) = (content.prices(), Prices::new(&content));
            let does = |item: &Item| {
                let lasts = |wear| f64::from(item.gauge().unwrap().blows(wear));
                if let Some(strike) = item.strike() {
                    let blow = strike.wielded(ARM * POINT).on(&foe.layers);
                    let took = u64::from(strike.windup + strike.recovery) + STRIKE;
                    return f64::from(blow.pain()).powi(2) * lasts(blow.wear) / took as f64;
                }
                let blow = foe
                    .striker
                    .on(&[item.plate().unwrap(), *foe.layers.last().unwrap()]);
                f64::from(blow.kept) * lasts(blow.worn[0].wear)
            };
            let mut dearest = 0.0_f64;
            for gear in shipped::weapons().chain(shipped::armors()) {
                let worth = own.items.iter().find(|w| w.item.as_str() == gear);
                let worth = f64::from(worth.unwrap().worth_money.unwrap().get());
                let plain = does(
                    &catalog
                        .equipment(gear, own.measure.material.as_str())
                        .unwrap(),
                );
                for material in content.materials() {
                    let what = format!("{gear} of {} at {scarcity:?}", material.id);
                    let piece = catalog.equipment(gear, material.id.as_str()).unwrap();
                    let asked = prices.ask(&piece, true);
                    let Some(tier) = own.tiers.iter().find(|own| own.tier == material.tier) else {
                        assert_eq!(asked, None, "{what}");
                        unpriced += 1;
                        continue;
                    };
                    let rare = f64::from(tier.scarcity_permille.get()) / 1000.0;
                    let merit = does(&piece) / plain;
                    let of_use = merit * (1.0 + (rare - 1.0) * merit.min(1.0));
                    let substance = f64::from(material.multipliers_permille.value.get()) / 1000.0;
                    let times = of_use.max(substance);
                    let exact = (worth * times).max(2.0);
                    // The shares are kept in millionths, each rounded down.
                    let slack = worth * 3.0 * rare.max(1.0) / 1e6;
                    let asked = asked.unwrap() as f64;
                    assert!(
                        (asked - exact).abs() <= 0.5 + slack,
                        "{what}: {asked} for {exact}"
                    );
                    dearest = dearest.max(times);
                    up += u32::from(asked > exact + slack);
                }
            }
            assert!(scarcity != Some(rare) || dearest > 20.0, "{dearest}");
        }
        assert!(
            up > 0 && unpriced > 0,
            "{up} rounded up, {unpriced} without"
        );
    }

    /// What a kind of weapon costs of iron is what it does beside the sword, to the nearest ten. The
    /// price of the spear is the owner's (#124), who set it before there was a rule.
    #[test]
    #[ignore = "balance: every weapon but the spear, of iron, costs what it does beside the sword, to the nearest ten"]
    fn a_kind_of_weapon_costs_what_it_does_beside_the_sword() {
        let (catalog, foe) = (catalog(&CONTENT), foe(&CONTENT));
        let merit = |id| foe.merit(&catalog.equipment(id, "iron").unwrap()).unwrap();
        let cost = |id| {
            let mut all = CONTENT.prices().items.iter();
            let own = all.find(|own| own.item.as_str() == id).unwrap();
            u64::from(own.worth_money.unwrap().get())
        };
        for id in shipped::weapons().filter(|id| *id != "spear") {
            let due = merit(id).beside(merit("sword")) * cost("sword");
            println!("{id}: {} for {:.1}", cost(id), due as f64 / WHOLE as f64);
            assert_eq!(cost(id), (due + 5 * WHOLE) / (10 * WHOLE) * 10, "{id}");
        }
    }

    /// A piece no worse in any of its numbers, and better in some, is never held to be worse:
    /// neither its price nor its place among the others says so.
    #[test]
    fn nothing_better_in_every_number_has_less_merit() {
        let (catalog, foe) = (catalog(&CONTENT), foe(&CONTENT));
        let mut compared = 0;
        for id in shipped::weapons().chain(shipped::armors()) {
            let materials = catalog.materials().filter(|(m, _)| catalog.circulates(m));
            let pieces: Vec<_> = materials
                .map(|(material, _)| (material, catalog.equipment(id, material).unwrap()))
                .collect();
            let hurts = |item: &Item| {
                let strike = item.strike()?;
                Some(strike.wielded(ARM * POINT).on(&foe.layers).pain())
            };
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
                    // A blow that is harder but takes no point more only wears the weapon out sooner.
                    let points = hurts(better);
                    if points.is_some() && more[0] > less[0] && points == hurts(worse) {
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
