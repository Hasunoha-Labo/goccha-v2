//! What the shipped materials come to on the shipped bodies, by the one rule of a blow: which of
//! them is better, and by how much, is settled by their numbers alone (#283).
use super::super::data::Laws;
use super::*;
use crate::explore::content::catalog;
use goccha_items::{
    ARM, Catalog, Condition, Durability, Form, Harm, Item, Layer, POINT, Striker, Swing, plate,
};
use std::num::NonZeroU32;
use std::sync::Arc;

/// Of what the world hands out. The tiers above are of no use yet.
const TIERS: std::ops::RangeInclusive<u8> = 0..=3;

struct Ladder {
    catalog: Catalog,
    laws: Laws,
}

/// Somebody a blow lands on.
struct Body {
    name: String,
    layers: Vec<Layer>,
    hp: u32,
}

impl Body {
    /// How many blows it stands. None where they do not hurt it.
    fn stands(&self, blow: &Striker) -> Option<u32> {
        let pain = blow.on(&self.layers).pain();
        (pain > 0).then(|| self.hp.div_ceil(pain))
    }
}

impl Ladder {
    fn new(content: &Content) -> Self {
        Self {
            catalog: catalog(content),
            laws: Laws::new(RULES, content).unwrap(),
        }
    }

    /// Every material of one tier or more that a piece may be of.
    fn materials(&self) -> Vec<(&str, u8)> {
        let all = self.catalog.materials().map(|(id, m)| (id, m.tier));
        all.filter(|(_, tier)| TIERS.contains(tier)).collect()
    }

    fn blow(&self, weapon: &str, material: &str) -> Striker {
        let item = self.catalog.equipment(weapon, material).unwrap();
        item.strike().unwrap().wielded(ARM * POINT)
    }

    fn plate(&self, armor: &str, material: &str) -> Layer {
        let item = self.catalog.equipment(armor, material).unwrap();
        item.plate().unwrap()
    }

    fn creature(&self, id: &str) -> Arc<Law> {
        self.laws.creature(id).unwrap()
    }

    /// Every creature, every person and the traveller.
    fn everybody(&self) -> Vec<(String, Arc<Law>)> {
        let creatures = CONTENT.enemies().iter().map(|enemy| enemy.id.as_str());
        let people = CONTENT.people().iter().map(|person| person.id.as_str());
        let creatures = creatures.map(|id| (id, self.creature(id)));
        let people = people.map(|id| (id, self.laws.person(id).unwrap()));
        let all = creatures.chain(people);
        all.chain([("player", self.laws.player())])
            .map(|(id, law)| (id.to_owned(), law))
            .collect()
    }

    /// Everybody there is, with nothing on.
    fn bodies(&self) -> Vec<Body> {
        let bare = |(name, law): (String, Arc<Law>)| Body {
            name,
            layers: law.layers.clone(),
            hp: law.max_hp.into(),
        };
        self.everybody().into_iter().map(bare).collect()
    }

    /// Everybody there is, with nothing on and in every armor of every material.
    fn bare_and_in_every_armor(&self) -> Vec<Body> {
        let mut all = self.bodies();
        for bare in self.bodies() {
            for armor in shipped::armors() {
                all.extend(self.materials().into_iter().map(|(material, _)| Body {
                    name: format!("{} in a {armor} of {material}", bare.name),
                    layers: [&[self.plate(armor, material)], &bare.layers[..]].concat(),
                    hp: bare.hp,
                }));
            }
        }
        all
    }

    /// What a blow of `striker` comes to on the traveller in this.
    fn worn(&self, striker: &Striker, plate: Option<Layer>) -> Harm {
        let skin = self.laws.player();
        let layers: Vec<_> = plate.iter().chain(&skin.layers).copied().collect();
        striker.on(&layers)
    }
}

/// The owner's answer to #283 (「上の素材ほど一撃も強いままにする」): from tier 2 on, a
/// weapon of a rarer material hits nobody less hard than any of a commoner one, whatever they wear.
#[test]
#[ignore = "balance: from tier 2 on, nobody is hit less hard by the rarer (the owner, #283)"]
fn a_rarer_material_strikes_no_weaker() {
    let ladder = Ladder::new(&CONTENT);
    let materials = ladder.materials();
    assert_eq!(materials.len(), 24);
    let everybody = ladder.bare_and_in_every_armor();
    assert_eq!(everybody.len(), ladder.bodies().len() * (1 + 2 * 24));
    let mut below = Vec::new();
    for weapon in shipped::weapons() {
        let blow = |material| ladder.blow(weapon, material);
        for &(rare, high) in materials.iter().filter(|(_, tier)| *tier >= 2) {
            for &(plain, _) in materials.iter().filter(|(_, tier)| *tier < high) {
                let (more, less) = (blow(rare), blow(plain));
                assert!(
                    more.force >= less.force,
                    "a {weapon} of {rare} below {plain}"
                );
                below.extend(everybody.iter().filter_map(|body| {
                    let [more, less] = [&more, &less].map(|blow| blow.on(&body.layers).pain());
                    let name = &body.name;
                    (more < less)
                        .then(|| format!("{weapon}: {rare} {more} below {plain} {less} on {name}"))
                }));
            }
        }
    }
    println!("{} blows of a rarer material are weaker", below.len());
    assert!(below.is_empty(), "{}", below.join("\n"));
}

/// The prices read the same length of a blow as the fight.
#[test]
fn a_strike_takes_as_long_for_the_prices_as_in_a_fight() {
    let ladder = Ladder::new(&CONTENT);
    assert_eq!(ladder.laws.player().strike, crate::explore::trade::STRIKE);
}

/// The table the owner accepted (#283), where it is about how many blows the beetle of the first
/// journey stands, and that the best there is needs no more than two.
#[test]
#[ignore = "balance: 3 of an iron sword, 2 of an iron spear, 5 of a fist, and 2 at most of any weapon of tier 3 (the owner, #283)"]
fn the_beetle_stands_as_many_blows_as_agreed() {
    let ladder = Ladder::new(&CONTENT);
    let beetle = ladder.bodies().swap_remove(0);
    assert_eq!(beetle.name, "iron_beetle");
    let fist = ladder.laws.player().bare.striker;
    let of = |weapon, material| beetle.stands(&ladder.blow(weapon, material));
    let stands = [
        of("sword", "iron"),
        of("spear", "iron"),
        beetle.stands(&fist),
    ];
    let best = ladder
        .materials()
        .into_iter()
        .filter(|(_, tier)| *tier == 3);
    let best =
        best.flat_map(|(material, _)| ["sword", "spear"].map(|w| (of(w, material), w, material)));
    let most = best.max().unwrap();
    println!("iron sword, iron spear, fist: {stands:?}, the most of tier 3: {most:?}");
    assert_eq!(stands, [Some(3), Some(2), Some(5)]);
    assert!(most.0 <= Some(2), "{most:?}");
}

/// The owner's answer to #120 (「遠征およそ3回ぶん」): an iron sword lasts for the foes of about three
/// of the places of a land, each with its share of them. The land has four, and a beetle is posted in
/// each and at the start.
#[test]
#[ignore = "balance: 2.5 to 3.5 places (the owner, #120)"]
fn an_iron_sword_lasts_about_three_places() {
    let ladder = Ladder::new(&CONTENT);
    let places = CONTENT.dwellers().places.by_name();
    let mut foes = vec![("iron_beetle", 1 + places.len() as u32)];
    let dwellers = places.iter().flat_map(|(_, own)| own.iter());
    foes.extend(dwellers.map(|own| (own.enemy.as_str(), own.count.get())));
    let blow = ladder.blow("sword", "iron");
    let wear: u32 = foes
        .into_iter()
        .map(|(id, count)| {
            let law = ladder.creature(id);
            let harm = blow.on(&law.layers);
            count * u32::from(law.max_hp).div_ceil(harm.pain()) * harm.wear
        })
        .sum();
    let sword = ladder.catalog.equipment("sword", "iron").unwrap();
    let tenths = sword.gauge().unwrap().whole * 10 * places.len() as u32 / wear;
    println!("{tenths} tenths of a place");
    assert!((25..=35).contains(&tenths), "{tenths} tenths of a place");
}

/// Whatever a weapon can hurt it also fells before it breaks, if it was whole.
#[test]
#[ignore = "balance: every whole weapon outlasts everybody it can hurt"]
fn no_weapon_breaks_on_the_first_it_fights() {
    let ladder = Ladder::new(&CONTENT);
    let mut fewest = (u32::MAX, String::new());
    for (material, _) in ladder.materials() {
        for weapon in ["sword", "spear"] {
            let blow = ladder.blow(weapon, material);
            let whole = ladder.catalog.equipment(weapon, material).unwrap().gauge();
            for body in ladder.bodies() {
                let lasts = whole.unwrap().blows(blow.on(&body.layers).wear);
                let stands = body.stands(&blow).expect("everybody bare can be hurt");
                let what = format!("{weapon} of {material} on {}", body.name);
                fewest = fewest.min((lasts.saturating_sub(stands), what.clone()));
                assert!(stands <= lasts, "{what}");
            }
        }
    }
    println!("fewest blows left: {fewest:?}");
}

/// The supervisor's rule for the warning, on everything the game ships: who is told that a piece
/// wears out has four more blows like the last left, unless one blow takes over a fifth of it, and
/// is told once.
#[test]
fn whatever_breaks_was_told_of_four_blows_before() {
    let ladder = Ladder::new(&CONTENT);
    let lasts = |mut piece: Item, blow: &dyn Fn(&mut Item) -> Option<Durability>, by: &str| {
        let what = format!("{} by {by}", piece.identified_name());
        let mut seen = vec![piece.gauge().unwrap()];
        while let Some(gauge) = blow(&mut piece) {
            seen.push(gauge);
        }
        let changes = seen.windows(2).enumerate();
        let changes = changes.filter(|(_, own)| own[0].condition() != own[1].condition());
        let told: Vec<_> = changes
            .map(|(i, own)| (own[1].condition(), i))
            .filter(|(condition, _)| *condition >= Condition::Worn)
            .collect();
        let heavy = seen[1].hardest * 5 > seen[0].whole;
        match told[..] {
            [(Condition::Worn, first), (Condition::Broken, last)] => {
                assert!(heavy || last - first >= 4, "{what}: {told:?}");
            }
            _ => assert!(heavy, "{what}: {told:?}"),
        }
        heavy
    };
    let (mut all, mut heavy) = (0, 0);
    let mut count = |own: bool| (all, heavy) = (all + 1, heavy + u32::from(own));
    let fists = ladder.everybody().into_iter();
    let mut blows: Vec<_> = fists.map(|(id, law)| (id, law.bare.striker)).collect();
    for (material, _) in ladder.materials() {
        for weapon in ["sword", "spear"] {
            let blow = ladder.blow(weapon, material);
            for body in ladder.bare_and_in_every_armor() {
                let wear = blow.on(&body.layers).wear;
                let piece = ladder.catalog.equipment(weapon, material).unwrap();
                count(lasts(piece, &|item| item.struck(wear), &body.name));
            }
            blows.push((format!("{weapon} of {material}"), blow));
        }
    }
    for (material, _) in ladder.materials() {
        for armor in ["vest", "scale_armor"] {
            for (by, blow) in &blows {
                let scar = ladder.worn(blow, Some(ladder.plate(armor, material))).worn[0];
                let piece = ladder.catalog.equipment(armor, material).unwrap();
                count(lasts(piece, &|item| item.hit(scar), by));
            }
        }
    }
    assert!(all - heavy > 5000, "{heavy} of {all}");
}

/// No armor makes a blow worse, whatever it is of. One of a soft substance, which no blow has to
/// break, still keeps some off.
#[test]
fn every_armor_that_gives_way_or_is_hard_keeps_something_off() {
    let ladder = Ladder::new(&CONTENT);
    let strikers: Vec<_> = CONTENT
        .enemies()
        .iter()
        .map(|enemy| ladder.creature(enemy.id.as_str()).bare.striker)
        .collect();
    for armor in shipped::armors() {
        for blow in &strikers {
            let bare = ladder.worn(blow, None);
            let iron = ladder.worn(blow, Some(ladder.plate(armor, "iron")));
            assert!(iron.pain() < bare.pain());
            for (material, _) in ladder.materials() {
                let plate = ladder.plate(armor, material);
                let harm = ladder.worn(blow, Some(plate));
                assert!(harm.left <= bare.left, "{armor} {material}");
                let soft = plate.stuff.give() >= 25;
                assert!(!soft || harm.left < bare.left, "{armor} {material}");
            }
        }
    }
}

#[test]
#[ignore = "balance: from tier 2 on, an armor keeps off no less than one of iron of what any creature strikes with"]
fn an_armor_of_a_rare_material_keeps_off_as_much_as_one_of_iron() {
    let ladder = Ladder::new(&CONTENT);
    let mut worse = Vec::new();
    for enemy in CONTENT.enemies() {
        let blow = ladder.creature(enemy.id.as_str()).bare.striker;
        for armor in shipped::armors() {
            let left = |material| ladder.worn(&blow, Some(ladder.plate(armor, material))).left;
            let iron = left("iron");
            println!("{} on {armor}: {iron} comes through iron", enemy.id);
            for (material, tier) in ladder.materials() {
                if tier >= 2 && left(material) > iron {
                    worse.push(format!("{} on {armor} of {material}", enemy.id));
                }
            }
        }
    }
    println!("more comes through: {worse:?}");
    assert!(worse.is_empty());
}

/// A piece of what breaks easily says so in one word, a weapon as well as an armor.
#[test]
fn only_what_breaks_easily_says_so() {
    let ladder = Ladder::new(&CONTENT);
    let units = goccha_items::Units {
        units_per_tile: 1,
        millimetres_per_tile: 1,
        ticks_per_second: 1,
    };
    let mut told = 0;
    for piece in shipped::weapons().chain(shipped::armors()) {
        for (material, own) in ladder.catalog.materials() {
            let item = ladder.catalog.equipment(piece, material).unwrap();
            let says = item.description(units).contains("　もろい");
            assert_eq!(says, own.stuff.brittle() >= 50, "{piece} {material}");
            told += u32::from(says);
        }
    }
    assert!(told > 0);
}

/// Nobody has to find out by dying that what they set out with is of no use: a game where a weapon
/// of the departure breaks before it fells what lives in the land does not start.
#[test]
fn no_game_starts_against_what_the_departure_cannot_fell() {
    let shell = |depth: u32| shipped::beetle([("/layers/0/depth_hundredths_mm", depth)]);
    let started = |content: &Content| {
        let region = RegionInput::from_seed(7, SurfaceTuning::for_radius(64));
        let dungeons = Dungeons::built_in();
        World::expedition(7, &region, content, APPRAISAL, RULES, VITALS, dungeons)
    };
    let chitin = CONTENT
        .enemies()
        .iter()
        .find(|e| e.id.as_str() == "iron_beetle")
        .unwrap()
        .layers[0]
        .depth_hundredths_mm
        .get();
    assert!(started(&shell(chitin - 1)).is_ok());
    let told = started(&shell(2000)).unwrap_err().to_string();
    assert!(told.contains("does not fell iron_beetle"), "{told}");
}

/// What the agreed blows were measured on neither gives way nor counts as brittle, so that what
/// soft layers take up changes none of them.
#[test]
#[ignore = "balance: neither iron nor the shell of any creature gives way"]
fn iron_and_shell_give_no_way() {
    let ladder = Ladder::new(&CONTENT);
    let shells = CONTENT.enemies().iter().flat_map(|enemy| {
        let law = ladder.creature(enemy.id.as_str());
        let own = enemy.layers.iter().zip(law.layers.clone());
        own.filter(|(layer, _)| layer.of.as_str() == "chitin")
            .map(|(_, layer)| layer)
            .collect::<Vec<_>>()
    });
    let iron = ladder.plate("scale_armor", "iron");
    let gives: Vec<_> = shells.chain([iron]).map(|own| own.stuff.give()).collect();
    println!("how much the shells and iron give: {gives:?}");
    assert!(gives.len() >= 2 && gives.iter().all(|&give| give == 0));
}

/// Weapons as heavy and long as real ones: grams, how far out their weight lies and what strikes,
/// and what strikes.
const GENERATED_WEAPONS: [(u32, u32, u32, Form); 6] = [
    (
        450,
        130,
        172,
        Form {
            width: 60,
            thickness: 2,
        },
    ),
    (
        900,
        240,
        280,
        Form {
            width: 100,
            thickness: 3,
        },
    ),
    (
        1200,
        208,
        294,
        Form {
            width: 160,
            thickness: 2,
        },
    ),
    (
        1400,
        544,
        641,
        Form {
            width: 48,
            thickness: 3,
        },
    ),
    (
        1500,
        380,
        392,
        Form {
            width: 50,
            thickness: 40,
        },
    ),
    (
        2750,
        355,
        432,
        Form {
            width: 200,
            thickness: 2,
        },
    ),
];

/// How deep torso armors of any real weight and size are.
fn generated_plates() -> impl Iterator<Item = u32> {
    let nz = |v: u32| NonZeroU32::new(v).unwrap();
    [2500, 3900, 7000, 10_000, 14_000]
        .into_iter()
        .flat_map(move |grams| {
            [[420, 260, 260], [448, 256, 288], [480, 300, 300]]
                .map(|sides| plate(nz(grams), sides.map(nz)))
        })
}

/// They are as thick as real plate is, 0.15 to 2.50 mm (#428).
#[test]
fn an_armor_of_a_real_weight_is_as_thick_as_a_real_one() {
    let deep: Vec<_> = generated_plates().collect();
    assert!(deep.iter().all(|d| (15..=250).contains(d)), "{deep:?}");
}

/// No blow of a rarer material than another's is weaker on whoever wears an armor, whatever that and
/// the weapon weigh.
#[test]
#[ignore = "balance: from tier 2 on, nobody is hit less hard by the rarer (the owner, #283), over weapons and armors of any real weight"]
fn a_rarer_material_strikes_no_weaker_whatever_the_gear_weighs() {
    let ladder = Ladder::new(&CONTENT);
    let materials = ladder.materials();
    let mut generated_bodies = Vec::new();
    let flesh = ladder.laws.player().layers.clone();
    for depth in generated_plates() {
        for &(mat_id, _) in &materials {
            let stuff = ladder.catalog.material(mat_id).unwrap().stuff;
            let mut layers = vec![Layer { stuff, depth }];
            layers.extend_from_slice(&flesh);
            generated_bodies.push(layers);
        }
    }
    let mut weaker = Vec::new();
    for &(grams, radius, strikes_at, form) in &GENERATED_WEAPONS {
        let swing = Swing {
            grams,
            radius,
            strikes_at,
        };
        let behind = swing.behind();
        let striker = |mat_id: &str| {
            let m = ladder.catalog.material(mat_id).unwrap();
            let force = ARM * POINT + (u64::from(behind) * u64::from(m.attack.get()) / 500) as u32;
            Striker {
                form,
                stuff: m.stuff,
                force,
            }
        };
        for &(rare, high) in materials.iter().filter(|(_, tier)| *tier >= 2) {
            for &(plain, _) in materials.iter().filter(|(_, tier)| *tier < high) {
                let (more, less) = (striker(rare), striker(plain));
                for layers in &generated_bodies {
                    if more.on(layers).pain() < less.on(layers).pain() {
                        weaker.push(format!("{grams} g: {rare} below {plain}"));
                    }
                }
            }
        }
    }
    println!("{} blows of a rarer material are weaker", weaker.len());
    assert!(weaker.is_empty(), "{}", weaker.join("\n"));
}

/// The rules before #428, which took a weapon three times as heavy at the size of the model, and a
/// layer two and a half times as deep: the ticks to raise it and to be ready again, and the grams
/// behind its blow.
fn old_swing(grams: u32, radius: u32, strikes_at: u32) -> (u32, u32, u32) {
    let load = u64::from(grams) * u64::from(radius) * u64::from(radius);
    let th = |factor: u64, ld: u64| (factor * ld / 10_000).isqrt() as u32;
    let raised = th(2755, load + 208_000_000);
    let wu = (raised + 500) / 1000;
    let rec = (th(2936, load + 717_000_000) + 500) / 1000;
    let far = u64::from(radius.max(strikes_at).max(1));
    let behind = ((load * 10_000) / (far * far * u64::from(raised))).min(u64::from(grams)) as u32;
    (wu, rec, behind)
}

/// The ticks of a weapon of a material that weighs so much beside iron.
fn old_swung(ticks: u32, behind: u32, weight_permille: u16) -> u32 {
    let heft = |p: u16| u64::from(ARM * POINT) + u64::from(behind) * u64::from(p) / 1500;
    let (own, plain) = (u64::from(ticks) * heft(weight_permille), heft(1000));
    ((2 * own + plain) / (2 * plain)).max(1) as u32
}

/// What a blow comes to: its pain, the wear of the weapon and of the outermost layer.
fn old_harm(striker: &Striker, layers: &[Layer]) -> (u32, u32, u32) {
    let [w, t] = [
        u64::from(striker.form.width),
        u64::from(striker.form.thickness),
    ];
    let sent = u64::from(striker.force).min((w + t).pow(2) * 10);
    let (mut left, mut wear, mut armor_wear) = (sent, 0u64, 0u32);
    for (i, layer) in layers.iter().enumerate() {
        let load = left;
        let lh = u32::from(layer.stuff.hardness());
        let harder = (lh * 100 / u32::from(striker.stuff.hardness())).min(150);
        let dear = u128::from(lh * harder) * u128::from(layer.depth);
        let cut = 150 * dear * u128::from(t) / (100 * 6000);
        let most = (1920 / w.min(t).max(1)).max(80);
        let rim = u128::from((2 * (w + t)).min(most));
        let crack = 2 * dear * (100 - u128::from(layer.stuff.brittle())) * rim / (100 * 6000 * 100);
        let through = cut.min(crack) as u64;
        let over = i + 1 < layers.len();
        let soaked = if over {
            let give =
                u128::from(u64::from(layer.stuff.give()) * t.min(8)) * u128::from(layer.depth);
            (u128::from(load) * give / 640_000) as u64
        } else {
            0
        };
        left -= through.saturating_add(soaked).min(left);
        let shared = |ld: u64, ag: goccha_items::Stuff, ow: goccha_items::Stuff, div: u64| {
            let both = u64::from(ag.hardness()) + u64::from(ow.hardness());
            ld * u64::from(ag.hardness()) * (100 + u64::from(ow.brittle())) / (both * 100 * div)
        };
        wear = wear.max(shared(load, layer.stuff, striker.stuff, 1) / 6);
        if i == 0 {
            armor_wear = shared(load, striker.stuff, layer.stuff, 2) as u32;
        }
    }
    if left * 4 < sent {
        left = 0;
    }
    (goccha_items::points(left as u32), wear as u32, armor_wear)
}

/// Weapons of their real weight take as long and hit as hard as three times as heavy ones did before
/// #428, of every material.
#[test]
fn a_weapon_of_its_real_weight_swings_as_before() {
    let ladder = Ladder::new(&CONTENT);
    let materials = ladder.materials();
    for &(grams, radius, strikes_at, _) in &GENERATED_WEAPONS {
        let now_swing = Swing {
            grams,
            radius,
            strikes_at,
        };
        let (old_wu, old_rec, old_beh) = old_swing(grams * 3, radius, strikes_at);
        assert_eq!(now_swing.windup(), old_wu, "gen windup {grams}g");
        assert_eq!(now_swing.recovery(), old_rec, "gen recovery {grams}g");
        for &(mat_id, _) in &materials {
            let m = ladder.catalog.material(mat_id).unwrap();
            let now_force = ARM * POINT
                + (u64::from(now_swing.behind()) * u64::from(m.attack.get()) / 500) as u32;
            let old_force =
                ARM * POINT + (u64::from(old_beh) * u64::from(m.attack.get()) / 1500) as u32;
            let bound = u32::from(m.attack.get()).div_ceil(500) + 1;
            assert!(
                now_force.abs_diff(old_force) <= bound,
                "gen force {grams}g {mat_id}: {now_force} vs {old_force} (bound {bound})"
            );
        }
    }
}

/// What the game shipped before #428 fights as it did, now that all of it has its real weight.
#[test]
#[ignore = "balance: the sword, the spear, the vest and the scale armor of every material take the blows, the ticks and the wear on the beetle and the bat that they took before #428"]
fn real_weights_change_no_fight_of_before() {
    let ladder = Ladder::new(&CONTENT);
    let materials = ladder.materials();
    let flesh = ladder.laws.player().layers.clone();
    let mut same = 0;
    for enemy in ["iron_beetle", "cave_bat"] {
        let foe = ladder.creature(enemy);
        let old_layers: Vec<_> = foe
            .layers
            .iter()
            .map(|l| Layer {
                depth: l.depth * 5 / 2,
                ..*l
            })
            .collect();
        for weapon in ["sword", "spear"] {
            let record = CONTENT
                .items()
                .iter()
                .find(|i| i.id.as_str() == weapon)
                .unwrap();
            let crate::explore::definitions::item::Kind::Weapon(wdef) = record.kind else {
                unreachable!();
            };
            let (old_base_wu, old_base_rec, old_beh) = old_swing(
                record.base_weight_grams.get() * 3,
                wdef.swing_radius_units.get(),
                wdef.strikes_at_units.get(),
            );
            for &(mat_id, _) in &materials {
                let m = ladder.catalog.material(mat_id).unwrap();
                let item = ladder.catalog.equipment(weapon, mat_id).unwrap();
                let strike = item.strike().unwrap();
                let blow = strike.wielded(ARM * POINT);
                let old_blow = Striker {
                    force: ARM * POINT
                        + (u64::from(old_beh) * u64::from(m.attack.get()) / 1500) as u32,
                    ..blow
                };
                let old_wu = old_swung(old_base_wu, old_beh, m.weight.get());
                let old_rec = old_swung(old_base_rec, old_beh, m.weight.get());
                let now = blow.on(&foe.layers);
                let (old_pain, old_wear, _) = old_harm(&old_blow, &old_layers);
                let hp = u32::from(foe.max_hp);
                let now_blows = hp.div_ceil(now.pain());
                let old_blows = hp.div_ceil(old_pain);
                assert_eq!(now_blows, old_blows, "{weapon} {mat_id} vs {enemy}: blows");
                let now_ticks =
                    (now_blows - 1) * (strike.windup + 6 + strike.recovery) + strike.windup;
                let old_ticks = (old_blows - 1) * (old_wu + 6 + old_rec) + old_wu;
                assert_eq!(
                    now_ticks, old_ticks,
                    "{weapon} {mat_id} vs {enemy}: kill ticks"
                );
                let gauge = item.gauge().unwrap();
                assert_eq!(
                    gauge.blows(now.wear),
                    gauge.blows(old_wear),
                    "{weapon} {mat_id} vs {enemy}: durability blows"
                );
                same += 1;
            }
        }
        let foe_blow = foe.bare.striker;
        let old_skin = Layer {
            depth: flesh[0].depth * 5 / 2,
            ..flesh[0]
        };
        let (old_bare_pain, _, _) = old_harm(&foe_blow, &[old_skin]);
        assert_eq!(
            ladder.worn(&foe_blow, None).pain(),
            old_bare_pain,
            "bare vs {enemy}"
        );
        for armor in ["vest", "scale_armor"] {
            let record = CONTENT
                .items()
                .iter()
                .find(|i| i.id.as_str() == armor)
                .unwrap();
            let [w, h, d] = [
                record.size.width_units.get(),
                record.size.height_units.get(),
                record.size.thickness_units.get(),
            ]
            .map(u128::from);
            let old_grams = u128::from(record.base_weight_grams.get()) * 62 / 100;
            let old_depth = (old_grams * 100 * 1024 * 1024 / (2 * (w + d) * h * 7870)) as u32;
            for &(mat_id, _) in &materials {
                let plate = ladder.plate(armor, mat_id);
                let now = ladder.worn(&foe_blow, Some(plate));
                let old_plate = Layer {
                    depth: old_depth,
                    ..plate
                };
                let (old_pain, _, old_armor_wear) = old_harm(&foe_blow, &[old_plate, old_skin]);
                assert_eq!(now.pain(), old_pain, "{armor} {mat_id} vs {enemy}: pain");
                assert_eq!(
                    now.worn[0].wear, old_armor_wear,
                    "{armor} {mat_id} vs {enemy}: wear"
                );
                same += 1;
            }
        }
    }
    println!("{same} pairs of gear and creature as before");
}
