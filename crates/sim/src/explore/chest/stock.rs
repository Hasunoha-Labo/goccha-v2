//! Which chests and which shelves that open a new journey begins with, and what lies in each. All
//! of it is drawn from the journey's seed and is state from then on, so nothing done in the game
//! can shift it.
use super::{Chest, Inside};
use crate::explore::dungeon::{self, Beings, OwnDice, Stand, Watch};
use crate::explore::ecs::{Components, Individuals};
use crate::explore::identity::PersistentId;
use crate::explore::{Area, spatial::Plane};
use goccha_definitions::chest::{Chests, Contents, Scarce};
use goccha_definitions::loot::Positive;
use goccha_definitions::thing::Things;
use goccha_items::{Catalog, Dice, GearKey, Item, Origin};
use std::collections::{BTreeMap, BTreeSet};

const PLACES: u64 = 0x6368_6573_7473_6174;
/// The first from `..6f64` on by which seed 7, the one world played so far, begins without a piece
/// of the scarcest tier. Any value does once journeys begin in different worlds.
const GOODS: u64 = 0x6368_6573_7467_6f65;
const SHELVES: u64 = 0x7368_656c_7665_7361;
/// The first from `..6c64` on by which one of the two shelves in the crypt by the start of seed 7
/// holds something and the other nothing.
const LAID: u64 = 0x7368_656c_7665_6c6a;
/// No two shelves that open are nearer to each other, squared.
const APART: i64 = 16;
/// A draw that keeps coming out scarce ends with the material of the definition.
const TRIES: u32 = 256;

fn weighted<'a, T>(dice: &mut OwnDice, kinds: &'a [T], weight: impl Fn(&T) -> Positive) -> &'a T {
    let mut pick = dice.below(kinds.iter().map(|kind| weight(kind).get()).sum());
    let found = kinds.iter().find(|kind| {
        let weight = weight(kind).get();
        let here = pick < weight;
        pick = pick.wrapping_sub(weight);
        here
    });
    found.expect("within the sum")
}

fn due(chests: &Chests, dice: &mut OwnDice) -> u32 {
    let drawn = weighted(dice, &chests.per_dungeon, |own| own.weight);
    drawn.chests.get()
}

/// The chests of one dungeon, each with what is in it, after everybody who lives there. As many
/// whatever its floors are, `floors` from the first one down with the origin of what is on each.
pub(in crate::explore) fn furnish(
    people: &mut Individuals,
    surface: &Area,
    seed: u64,
    floors: &[(Plane, Vec<Watch>)],
    origins: &[Origin],
    (chests, catalog): (&Chests, &Catalog),
) -> Option<()> {
    let &(first, _) = floors.first()?;
    let mut dice = OwnDice::new(PLACES, seed, first, 0);
    let due = due(chests, &mut dice);
    let stands = stands(people, surface, floors, due, &mut dice)?;
    for (nth, (floor, stand)) in stands.into_iter().enumerate() {
        let chest = people.spawn_one(Components {
            position: Some(stand.at.center()),
            plane: Some(floors[floor].0),
            chest: Some(Chest {
                opened: false,
                facing: stand.facing,
                blocks: true,
            }),
            ..Components::default()
        });
        let mut dice = OwnDice::new(GOODS, seed, first, nth);
        let goods = contents(&chests.contents, catalog, origins[floor], &mut dice);
        lay(people, chest, goods);
    }
    Some(())
}

fn lay(people: &mut Individuals, holder: PersistentId, goods: Vec<Item>) {
    for item in goods {
        people.spawn_one(Components {
            item: Some(item),
            inside: Some(Inside(holder)),
            ..Components::default()
        });
    }
}

/// The shelves of one dungeon whose lid came loose, each with what is in it. They are drawn from
/// all that open and lie clear, whatever each then holds.
pub(in crate::explore) fn loosen(
    people: &mut Individuals,
    surface: &Area,
    seed: u64,
    floors: &[(Plane, Vec<Watch>)],
    origins: &[Origin],
    (chests, things, catalog): (&Chests, &Things, &Catalog),
) -> Option<()> {
    let &(first, _) = floors.first()?;
    let own = &chests.shelves;
    let mut dice = OwnDice::new(SHELVES, seed, first, 0);
    let due = weighted(&mut dice, &own.per_dungeon, |own| own.weight);
    let mut shelves = opening(surface, floors, things);
    let mut nth = 0;
    while nth < due.shelves.get() as usize && !shelves.is_empty() {
        let (floor, stand) = shelves.swap_remove(dice.below(shelves.len() as u32) as usize);
        shelves.retain(|(other, s)| *other != floor || s.at.distance_squared(stand.at) >= APART);
        let shelf = people.spawn_one(Components {
            position: Some(stand.at.center()),
            plane: Some(floors[floor].0),
            chest: Some(Chest {
                opened: false,
                facing: stand.facing,
                blocks: false,
            }),
            ..Components::default()
        });
        let mut dice = OwnDice::new(LAID, seed, first, nth);
        let held = weighted(&mut dice, &own.holds, |held| held.weight);
        if let Some(held) = &held.contents {
            let goods = contents(held, catalog, origins[floor], &mut dice);
            lay(people, shelf, goods);
        }
        nth += 1;
    }
    Some(())
}

/// Everything there that opens and has nothing in its cell but what is in the wall across it, with
/// which of the floors it is on.
fn opening(surface: &Area, floors: &[(Plane, Vec<Watch>)], things: &Things) -> Vec<(usize, Stand)> {
    let opens = things.records.iter().filter(|thing| thing.opens);
    let opens: BTreeSet<_> = opens.map(|thing| thing.id.as_str()).collect();
    let lived = floors.iter().enumerate();
    let lived = lived.filter_map(|(nth, (plane, _))| Some((nth, plane.lived(surface)?)));
    let shelves = lived.flat_map(|(nth, lived)| {
        let mut on = BTreeMap::<_, Vec<_>>::new();
        for (_, stand) in &lived.things {
            on.entry(stand.at).or_default().push(stand.facing);
        }
        let clear = |own: &Stand| match on[&own.at][..] {
            [_] => true,
            [(ax, ay), (bx, by)] => (ax, ay) == (-bx, -by),
            _ => false,
        };
        let own = lived.things.iter();
        let own = own.filter(|(piece, stand)| opens.contains(piece) && clear(stand));
        own.map(|&(_, stand)| (nth, stand)).collect::<Vec<_>>()
    });
    shelves.collect()
}

/// Where the `due` chests of a dungeon stand, each with which of its floors it is on.
fn stands(
    people: &Individuals,
    surface: &Area,
    floors: &[(Plane, Vec<Watch>)],
    due: u32,
    dice: &mut OwnDice,
) -> Option<Vec<(usize, Stand)>> {
    let &(plane, ref watches) = floors.first()?;
    if let Some(lived) = plane.lived(surface) {
        return Some(lived.chests.iter().copied().take(due as usize).collect());
    }
    let (area, layout) = (plane.area(surface)?, plane.layout(surface)?);
    // Everyone there is, whatever placed them, and not only the middle each group keeps.
    let cells = people.fighters().into_iter();
    let cells = cells.filter(|&id| people.plane(id) == plane);
    let cells: Vec<_> = cells
        .map(|id| people.read_character(id, |at, _, _| at.cell()))
        .collect();
    let beings = Beings {
        watches,
        cells: &cells,
    };
    let stands = dungeon::corners(area, layout, beings, due, &mut dice.0);
    Some(stands.into_iter().map(|stand| (0, stand)).collect())
}

fn contents(own: &Contents, catalog: &Catalog, origin: Origin, dice: &mut OwnDice) -> Vec<Item> {
    let mut found = Vec::new();
    for _ in 0..own.gear.count.get() {
        let kind = weighted(dice, &own.gear.kinds, |kind| kind.weight);
        let plain = catalog.key(kind.item.as_str(), kind.material.as_str());
        let key = graded(&plain, own.gear.scarce, catalog, origin, dice);
        found.push(catalog.resolve(&key).expect("a defined piece and material"));
    }
    for _ in 0..own.supplies.count.get() {
        let kind = weighted(dice, &own.supplies.kinds, |kind| kind.weight);
        let (least, most) = (kind.at_least.get(), kind.at_most.get());
        let count = least + dice.below(most - least + 1);
        let piece = catalog
            .supply(kind.item.as_str())
            .expect("a defined supply");
        found.extend(std::iter::repeat_n(piece.with_label(true), count as usize));
    }
    found
}

/// The draw every piece of the world is made by, begun again on most of its scarce results. The
/// others keep their odds to each other.
fn graded(
    plain: &GearKey,
    scarce: Scarce,
    catalog: &Catalog,
    origin: Origin,
    dice: &mut OwnDice,
) -> GearKey {
    for _ in 0..TRIES {
        let key = catalog.graded(plain, origin, dice);
        let tier = catalog.material(&key.material).expect("defined").tier;
        if u32::from(tier) < scarce.from_tier.get() || dice.chance(scarce.kept_permille.get()) {
            return key;
        }
    }
    plain.clone()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::explore::definitions::json;
    use crate::explore::items::shipped::CONTENT;
    use crate::explore::{Change, EntityId, Kind, catalog};

    /// Each number of chests comes up as often as its weight says, whatever the weights are.
    #[test]
    fn a_dungeon_has_one_chest_or_two_as_often_as_the_file_says() {
        const SEEDS: u32 = 5_000;
        for (one, two) in [(1, 1), (3, 1)] {
            let weight = |row: usize, weight: u32| {
                let field = format!("/per_dungeon/{row}/weight");
                Change::new(Kind::Chests, None, &field, json!(weight))
            };
            let content = CONTENT.with(&[weight(0, one), weight(1, two)]).unwrap();
            let mut found = BTreeMap::new();
            for (seed, entrance) in (0..SEEDS).flat_map(|s| (1..=3).map(move |e| (s, e))) {
                let plane = Plane::below(EntityId(entrance));
                let mut dice = OwnDice::new(PLACES, seed.into(), plane, 0);
                *found.entry(due(content.chests(), &mut dice)).or_insert(0) += 1;
            }
            println!("{one} to {two}: {found:?}");
            assert_eq!(found.keys().copied().collect::<Vec<_>>(), [1, 2]);
            let share = f64::from(found[&1]) / f64::from(3 * SEEDS);
            let told = f64::from(one) / f64::from(one + two);
            assert!((share - told).abs() < 0.015, "{share} for {told}");
        }
    }

    /// The scarcity of a tier is a number in the file. At none no chest holds it, at all the draw
    /// is the world's own, and between the lower tiers it changes nothing.
    #[test]
    fn a_tier_is_as_scarce_as_the_file_says_and_the_others_keep_their_odds() {
        const DRAWS: usize = 20_000;
        let catalog = catalog(&CONTENT);
        let origin = Origin {
            danger: 2,
            depth: 1,
            kind: Some("crypt"),
        };
        let tiers = |permille: u32| {
            let field = "/contents/gear/scarce/kept_permille";
            let change = Change::new(Kind::Chests, None, field, json!(permille));
            let content = CONTENT.with(&[change]).unwrap();
            let own = &content.chests().contents;
            let mut dice = OwnDice::new(GOODS, 7, Plane::below(EntityId(1)), 0);
            let mut found = [0_u32; 6];
            for _ in 0..DRAWS {
                let goods = contents(own, &catalog, origin, &mut dice);
                let gear = goods.iter().filter_map(Item::source);
                let made: Vec<_> = gear.filter_map(|g| catalog.material(&g.material)).collect();
                assert_eq!(made.len(), 1);
                found[usize::from(made[0].tier)] += 1;
            }
            found
        };
        let (none, some, all) = (tiers(0), tiers(100), tiers(1000));
        println!(
            "tiers in {DRAWS} chests, kept 0, 100 and 1000 permille: {none:?} {some:?} {all:?}"
        );
        assert_eq!(none[3..], [0; 3]);
        assert!(all[3] > 500, "{all:?}");
        let share = |found: &[u32; 6], tier: usize| {
            f64::from(found[tier]) / f64::from(found[..3].iter().sum::<u32>())
        };
        let scarcer = share(&all, 3) / share(&some, 3);
        assert!((7.0..14.0).contains(&scarcer), "{scarcer}");
        for tier in 0..3 {
            for other in [&none, &some] {
                assert!(
                    (share(other, tier) - share(&all, tier)).abs() < 0.015,
                    "{tier}"
                );
            }
        }
    }
}
