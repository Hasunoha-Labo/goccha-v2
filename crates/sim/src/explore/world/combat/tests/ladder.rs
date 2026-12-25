//! What the shipped materials come to on the shipped bodies, by the one rule of a blow: which of
//! them is better, and by how much, is settled by their numbers alone (#283).
use super::super::data::Laws;
use super::*;
use crate::explore::content::catalog;
use goccha_items::{ARM, Catalog, Condition, Durability, Harm, Item, Layer, POINT, Striker};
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
            for armor in ["scale_armor", "vest"] {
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

/// The owner's answer to #283 (「上の素材ほど一撃も強いままにする」): from the third tier on, a
/// weapon of a rarer material hits nobody less hard than any of a commoner one, whatever they wear.
#[test]
fn a_rarer_material_strikes_no_weaker() {
    let ladder = Ladder::new(&CONTENT);
    let materials = ladder.materials();
    assert_eq!(materials.len(), 24);
    let everybody = ladder.bare_and_in_every_armor();
    assert_eq!(everybody.len(), ladder.bodies().len() * (1 + 2 * 24));
    let mut below = Vec::new();
    for weapon in ["sword", "spear"] {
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
    assert_eq!(stands, [Some(3), Some(2), Some(5)]);
    for (material, tier) in ladder.materials() {
        for weapon in ["sword", "spear"] {
            assert!(
                tier < 3 || of(weapon, material) <= Some(2),
                "{weapon} {material}"
            );
        }
    }
}

/// The owner's answer to #120 (「遠征およそ3回ぶん」): an iron sword lasts for the foes of about three
/// of the places of a land, each with its share of them. The land has four, and a beetle is posted in
/// each and at the start.
#[test]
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
    assert!((25..=35).contains(&tenths), "{tenths} tenths of a place");
}

/// Whatever a weapon can hurt it also fells before it breaks, if it was whole.
#[test]
fn no_weapon_breaks_on_the_first_it_fights() {
    let ladder = Ladder::new(&CONTENT);
    for (material, _) in ladder.materials() {
        for weapon in ["sword", "spear"] {
            let blow = ladder.blow(weapon, material);
            let whole = ladder.catalog.equipment(weapon, material).unwrap().gauge();
            for body in ladder.bodies() {
                let lasts = whole.unwrap().blows(blow.on(&body.layers).wear);
                let stands = body.stands(&blow).expect("everybody bare can be hurt");
                assert!(stands <= lasts, "{weapon} of {material} on {}", body.name);
            }
        }
    }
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

/// No armor makes a blow worse, whatever it is of, and one of a rarer metal than iron keeps off no
/// less than iron. One of a soft substance, which no blow has to break, still keeps some off.
#[test]
fn every_armor_that_gives_way_or_is_hard_keeps_something_off() {
    let ladder = Ladder::new(&CONTENT);
    let strikers: Vec<_> = CONTENT
        .enemies()
        .iter()
        .map(|enemy| ladder.creature(enemy.id.as_str()).bare.striker)
        .collect();
    for armor in ["scale_armor", "vest"] {
        for blow in &strikers {
            let bare = ladder.worn(blow, None);
            let iron = ladder.worn(blow, Some(ladder.plate(armor, "iron")));
            assert!(iron.pain() < bare.pain());
            for (material, tier) in ladder.materials() {
                let plate = ladder.plate(armor, material);
                let harm = ladder.worn(blow, Some(plate));
                assert!(harm.left <= bare.left, "{armor} {material}");
                assert!(tier < 2 || harm.left <= iron.left, "{armor} {material}");
                let soft = plate.stuff.give() >= 25;
                assert!(!soft || harm.left < bare.left, "{armor} {material}");
            }
        }
    }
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
    for piece in ["sword", "spear", "vest", "scale_armor"] {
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
    assert!(started(&shell(281)).is_ok());
    let told = started(&shell(2000)).unwrap_err().to_string();
    assert!(told.contains("does not fell iron_beetle"), "{told}");
}

/// What the agreed blows were measured on neither gives way nor counts as brittle, so that what
/// soft layers take up changes none of them.
#[test]
fn iron_and_shell_give_no_way() {
    let ladder = Ladder::new(&CONTENT);
    let bodies = ladder.bodies();
    let shells = bodies
        .iter()
        .flat_map(|body| body.layers.split_last().unwrap().1.iter().copied());
    let iron = ladder.plate("scale_armor", "iron");
    let mut hard = shells.chain([iron]);
    assert!(hard.clone().count() >= 2 && hard.all(|own| own.stuff.give() == 0));
}
