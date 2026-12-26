//! The chests of the game a player starts: where they stand, what is in them, and that nothing
//! tells of one before it is seen or of its goods before it is open.
use super::*;
use crate::explore::Dungeons;
use crate::explore::chest::{Chest, Inside};
use crate::explore::ecs::Components;
use crate::explore::items::shipped;
use crate::explore::{LootAction, LootRefusal, SiteRole};
use goccha_items::Item;
use std::collections::BTreeSet;
use std::sync::LazyLock;

type Stood = (PersistentId, Cell, Chest);

/// New journeys of the first seeds, by seed. Making one is most of what these checks cost.
static NEW: LazyLock<Vec<World>> = LazyLock::new(|| (0..24).map(expedition).collect());

fn chests(w: &World, plane: Plane) -> Vec<Stood> {
    let found = w.individuals.chests(plane).iter();
    found
        .map(|&(id, at)| {
            assert_eq!(at, at.cell().center());
            (id, at.cell(), w.individuals.chest(id).unwrap())
        })
        .collect()
}

fn goods(w: &World, chest: PersistentId) -> Vec<Item> {
    let rows = w.individuals.projection().1;
    rows.filter(|(_, c)| c.inside == Some(Inside(chest)))
        .map(|(_, c)| c.item.unwrap())
        .collect()
}

fn kind(w: &World, plane: Plane) -> String {
    match w.area.role(plane.exit(&w.area).unwrap().id) {
        Some(SiteRole::Entrance(kind)) => format!("{kind:?}"),
        role => panic!("{role:?}"),
    }
}

/// `chests.json` with other numbers.
fn tuned(changes: &[(&str, Value)]) -> Content {
    let change =
        |(field, value): &(&str, Value)| Change::new(Kind::Chests, None, field, value.clone());
    let changes: Vec<_> = changes.iter().map(change).collect();
    OWN.with(&changes).unwrap()
}

/// As many in every dungeon.
fn each(chests: u32) -> (&'static str, Value) {
    let number = json!([{"chests": chests, "weight": 1}]);
    ("/per_dungeon", number)
}

fn front((_, at, chest): &Stood) -> Cell {
    let (x, y) = chest.facing;
    Cell::new(at.x + i32::from(x), at.y + i32::from(y))
}

/// One or two a dungeon, in its vaults first and any of them, against a wall and out of the way,
/// checked against the floor alone: every tile is still reached, and so is the ring, unnoticed.
#[test]
fn every_dungeon_has_its_chests_in_the_quiet_corners_and_keeps_every_way() {
    let mut counts = BTreeMap::new();
    for (seed, w) in NEW.iter().enumerate() {
        for (plane, _) in gates(w) {
            let (area, layout) = (plane.area(&w.area).unwrap(), plane.layout(&w.area).unwrap());
            let found = chests(w, plane);
            let at = format!("{seed} {plane:?} {}", kind(w, plane));
            assert!((1..=2).contains(&found.len()), "{at}: {found:?}");
            *counts
                .entry(kind(w, plane))
                .or_insert(BTreeMap::new())
                .entry(found.len())
                .or_insert(0) += 1;
            let watches = watches(w, plane, &OWN);
            let creatures = fighters_on(w, plane);
            let has_dwellers = match w.area.role(plane.exit(&w.area).unwrap().id) {
                Some(SiteRole::Entrance(k)) => OWN
                    .dwellers()
                    .places
                    .by_name()
                    .into_iter()
                    .find(|(name, _)| *name == dungeon::kind_name(k))
                    .is_some_and(|(_, d)| !d.is_empty()),
                _ => false,
            };
            assert_eq!(
                !creatures.is_empty(),
                has_dwellers,
                "{at}: dwellers mismatch"
            );
            let shut = |c: Cell| found.iter().any(|(_, at, _)| *at == c);
            let mut rooms = Vec::new();
            for stood in &found {
                let (_, cell, chest) = *stood;
                assert!(!chest.opened && area.walkable(cell), "{at}");
                let (x, y) = chest.facing;
                let behind = Cell::new(cell.x - i32::from(x), cell.y - i32::from(y));
                assert!(!area.walkable(behind), "{at}: no wall behind {cell:?}");
                assert!(area.walkable(front(stood)) && !shut(front(stood)), "{at}");
                assert_ne!(cell, layout.relic, "{at}");
                assert!(watches.iter().all(|(home, _)| home.cell() != cell), "{at}");
                assert!(
                    creatures.iter().all(|(_, stands)| stands.cell() != cell),
                    "{at}: a creature on {cell:?}"
                );
                let room = layout.rooms.iter().position(|room| {
                    (0..room.size.x).contains(&(cell.x - room.origin.x))
                        && (0..room.size.y).contains(&(cell.y - room.origin.y))
                });
                let room = room.unwrap_or_else(|| panic!("{at}: {cell:?} in no room"));
                assert_ne!(room, layout.landing, "{at}");
                let centre = layout.rooms[room].centre;
                assert!(
                    cell.x != centre.x && cell.y != centre.y,
                    "{at}: on a passage"
                );
                rooms.push(room);
            }
            let vaults = rooms.iter().filter(|room| layout.vaults.contains(room));
            let most = found.len().min(layout.vaults.len());
            assert_eq!(vaults.count(), most, "{at}: {rooms:?}");
            rooms.dedup();
            assert_eq!(rooms.len(), found.len(), "{at}: two in one room");
            // Fewest steps over what is left, to every tile there was.
            for y in 0..area.height() {
                for x in 0..area.width() {
                    let c = Cell::new(x, y);
                    if area.walkable(c) && !shut(c) && !area.walkable(Cell::new(x - 1, y)) {
                        assert!(route(area, area.start(), c, shut).is_some(), "{at}: {c:?}");
                    }
                }
            }
            let noticed = |c: Cell| shut(c) || watches.iter().any(|&watch| notices(area, watch, c));
            assert!(
                route(area, area.start(), layout.relic, noticed).is_some(),
                "{at}"
            );
        }
    }
    println!("chests to a dungeon, by kind of entrance: {counts:?}");
    assert!((1..=2).all(|n| counts.values().any(|own| own.contains_key(&n))));
}

/// The only chest of a dungeon may be in any of its vaults.
#[test]
fn the_only_chest_is_in_either_vault() {
    let mut held = [0, 0];
    for w in NEW.iter() {
        for (plane, _) in gates(w) {
            let layout = plane.layout(&w.area).unwrap();
            let found = chests(w, plane);
            if (found.len(), layout.vaults.len()) == (1, 2) {
                let holds = |&vault: &usize| layout.rooms[vault].contains(found[0].1);
                held[layout.vaults.iter().position(holds).unwrap()] += 1;
            }
        }
    }
    println!("in the first and in the second vault: {held:?}");
    assert!(held.iter().all(|&n| n > 0), "{held:?}");
}

/// Small floors and narrow rooms, where a vault may have no place for a chest and a creature may
/// wait where one could stand.
#[test]
fn a_tight_floor_has_all_that_were_drawn_and_none_on_a_creature() {
    let two = tuned(&[each(2)]);
    let layouts = Dungeons::built_in().layouts;
    let row = "ruins\t44\t34\t4\t3\t5\t5\t900\t3\t1\t0";
    assert_eq!(layouts.matches(row).count(), 1);
    let caves = "ruins\t32\t20\t5\t3\t4\t4\t820\t2\t1\t1";
    let narrow = "ruins\t44\t34\t5\t3\t3\t3\t820\t2\t1\t0";
    let (mut perched, mut short) = (0, 0);
    for (seed, tight) in [(16, narrow), (75, caves), (106, caves)] {
        let w = begin(
            seed,
            &two,
            COMBAT,
            Dungeons::laid_by(&layouts.replace(row, tight)),
        );
        for (plane, _) in gates(&w) {
            let layout = plane.layout(&w.area).unwrap();
            let found = chests(&w, plane);
            let at = format!("{seed} {plane:?} {}: {found:?}", kind(&w, plane));
            assert_eq!(found.len(), 2, "{at}");
            for (_, stands) in fighters_on(&w, plane) {
                let middle = layout.rooms.iter().any(|r| r.centre == stands.cell());
                perched += usize::from(!middle);
                assert!(found.iter().all(|c| c.1 != stands.cell()), "{at}");
            }
            let held = |room: usize| {
                let room = &layout.rooms[room];
                found.iter().any(|(_, c, _)| {
                    (0..room.size.x).contains(&(c.x - room.origin.x))
                        && (0..room.size.y).contains(&(c.y - room.origin.y))
                })
            };
            let vaults = layout.vaults.iter().filter(|&&vault| held(vault)).count();
            short += layout.vaults.len().min(2) - vaults;
        }
    }
    assert!(perched > 0 && short > 0, "{perched} {short}");
}

/// One piece of gear nobody has named and one to three of a supply, in every chest.
#[test]
fn a_chest_holds_unlabelled_gear_and_a_few_of_a_labelled_supply() {
    let mut kinds: BTreeMap<String, usize> = BTreeMap::new();
    for w in NEW.iter() {
        for goods in w.chest_contents() {
            let (gear, supplies): (Vec<_>, Vec<_>) = goods
                .iter()
                .partition(|item| item.source().is_some_and(|s| !s.material.is_empty()));
            assert_eq!(gear.len(), 1, "{goods:?}");
            assert!((1..=3).contains(&supplies.len()), "{goods:?}");
            assert!(supplies.iter().all(|s| *s == supplies[0]), "{goods:?}");
            assert!(!gear[0].labelled() && supplies[0].labelled());
            for piece in [gear[0], supplies[0]] {
                *kinds.entry(piece.appearance().into()).or_default() += 1;
            }
        }
    }
    println!("{kinds:?}");
    let supplies = ["salve", "travel_ration", "whetstone", "scroll_identify"];
    for kind in supplies {
        assert!(kinds.contains_key(kind), "never a {kind}: {kinds:?}");
    }
    // Too few chests to find one of every kind of gear in: what may lie in one is the file's to say.
    let listed = &OWN.chests().contents.gear.kinds;
    let listed: BTreeSet<_> = listed.iter().map(|kind| kind.item.as_str()).collect();
    let all = shipped::weapons().chain(shipped::armors());
    assert_eq!(
        listed,
        all.collect(),
        "what no chest holds or what is no gear"
    );
    let found = listed.iter().filter(|kind| kinds.contains_key(**kind));
    assert!(
        kinds
            .keys()
            .all(|kind| supplies.contains(&kind.as_str()) || listed.contains(kind.as_str()))
    );
    assert!(found.count() > listed.len() / 2, "{kinds:?}");
}

/// Two games that differ by the chests alone have the same people, the same ring, the same goods
/// and the same land in the same order, and are one game to a traveller who has seen none.
#[test]
fn chests_move_nothing_and_nobody_else() {
    let (two, bare) = (tuned(&[each(2)]), tuned(&[each(0)]));
    let (mut seen, mut furthest) = (0, 0);
    for seed in [7, 8] {
        let without = begin(seed, &bare, COMBAT, Dungeons::built_in());
        let with = &NEW[seed as usize];
        assert_eq!(with.area, without.area);
        // The traveller comes last, so what they set out with is alone numbered after the chests.
        // Whoever sees it knows it by that number, so what is seen is compared apart from numbers.
        let rows = |w: &World| -> (Vec<_>, Vec<_>) {
            let rows = w.individuals.projection().1;
            let (supplies, rest): (Vec<_>, Vec<_>) = rows
                .filter(|(_, c)| c.chest.is_none() && c.inside.is_none())
                .map(|(id, c)| {
                    (
                        id,
                        c.sightings.is_some(),
                        Components {
                            sightings: None,
                            ..c
                        },
                    )
                })
                .partition(|(.., c)| c.item.is_some() && c.plane == Some(Plane::default()));
            (rest, supplies.into_iter().map(|(.., c)| c).collect())
        };
        let (rest, supplies) = rows(with);
        assert!(!supplies.is_empty());
        assert_eq!((&rest, &supplies), (&rows(&without).0, &rows(&without).1));
        let told = |w: &World| {
            let mut rows = w.individuals.save_rows(w.control).apart_from_ids();
            rows.retain(|row| !row.contains(" chest: Some(") && !row.contains(" inside: Some("));
            rows
        };
        assert!(told(with) == told(&without));
        let all = without.individuals.projection().1;
        let all = all.filter(|(_, c)| c.chest.is_none() && c.inside.is_none());
        let all = all.count();
        assert_eq!(all, told(with).len());
        assert_eq!(all, rest.len() + supplies.len());
        assert_eq!(with.observe(), without.observe());
        assert_eq!(with.objects(), without.objects());
        // Two in each, for more of them and further off.
        let with = begin(seed, &two, COMBAT, Dungeons::built_in());
        let (met, from) = the_walk_to_each_is_the_same_until_one_is_in_sight(&with, &without);
        seen += met;
        furthest = furthest.max(from);
    }
    assert_eq!(seen, 11);
    assert!(furthest > 8 * 8, "{furthest}");
}

/// Below ground a chest comes into sight from further than on the surface, and until one does, the
/// way there and everything on the screen are those of the game without chests. How many were
/// seen, and the furthest off, squared.
fn the_walk_to_each_is_the_same_until_one_is_in_sight(with: &World, without: &World) -> (u32, i64) {
    let travel = |w: &World| {
        let read = |_: Pos, m: &crate::explore::world::Motion, _: &_| m.travel.clone();
        w.individuals.read_character(w.control.0, read)
    };
    let (mut seen, mut furthest) = (0, 0);
    for (plane, area) in dungeon::floors(&with.area) {
        for (_, at, _) in chests(with, plane) {
            let (mut with, mut without) = (with.clone(), without.clone());
            for w in [&mut with, &mut without] {
                stand_on(w, plane, area.start().center());
            }
            for tick in 0..60 * TICKS_PER_SECOND {
                if let Some(first) = with.objects().chests.first() {
                    let here = with.observe().player.position.cell();
                    furthest = furthest.max(here.distance_squared(first.position.cell()));
                    break;
                }
                if with.fallen() {
                    break;
                }
                if tick == 0 {
                    for w in [&mut with, &mut without] {
                        w.apply(Command::MoveTo(at.center())).unwrap();
                    }
                }
                assert_eq!(travel(&with), travel(&without), "{plane:?} {at:?} {tick}");
                if tick % 16 == 0 {
                    assert_eq!(with.observe(), without.observe());
                    assert_eq!(with.objects(), without.objects());
                }
                assert_eq!(with.advance(TICK_MICROS), without.advance(TICK_MICROS));
            }
            // Some are watched, and the straight way there is the traveller's last.
            assert!(!with.objects().chests.is_empty() || with.fallen());
            seen += u32::from(!with.objects().chests.is_empty());
        }
    }
    println!(
        "first seen from up to {:.1} tiles",
        (furthest as f64).sqrt()
    );
    (seen, furthest)
}

/// To the front of a chest from the landing, past the creatures where there is such a way.
fn way_to(w: &World, plane: Plane, stood: &Stood) -> Vec<Cell> {
    let area = plane.area(&w.area).unwrap();
    let watches = watches(w, plane, &OWN);
    let shut = |c: Cell| chests(w, plane).iter().any(|(_, at, _)| *at == c);
    let quiet = |c: Cell| shut(c) || watches.iter().any(|&watch| notices(area, watch, c));
    let to = front(stood);
    route(area, area.start(), to, quiet)
        .or_else(|| route(area, area.start(), to, shut))
        .unwrap()
}

/// The first chest of the default region that is reached unnoticed, with its floor and gate.
fn quiet_chest(w: &World) -> (Plane, Pos, Stood) {
    for (plane, gate) in gates(w) {
        for stood in chests(w, plane) {
            let area = plane.area(&w.area).unwrap();
            let watches = watches(w, plane, &OWN);
            let way = way_to(w, plane, &stood);
            if !way
                .iter()
                .any(|&c| watches.iter().any(|&watch| notices(area, watch, c)))
            {
                return (plane, gate, stood);
            }
        }
    }
    panic!("every chest is watched");
}

/// An ordinary trip to a chest: two games whose chests hold other things cannot be told apart on
/// the way there nor standing in front of it, and are once it is open. The same trip through a
/// file at every stage is the trip without files.
#[test]
fn what_is_in_a_chest_shows_only_once_it_is_open_also_through_files() {
    let other = tuned(&[
        (
            "/contents/gear/kinds",
            json!([{"item": "vest", "material": "iron", "weight": 1}]),
        ),
        ("/contents/supplies/count", json!(3)),
    ]);
    let mut t = Twice::new(7);
    let mut twin = begin(7, &other, COMBAT, Dungeons::built_in());
    let (plane, gate, stood) = quiet_chest(&t.uncut);
    let way = way_to(&t.uncut, plane, &stood);
    let (id, ..) = stood;
    assert_ne!(goods(&t.uncut, id), goods(&twin, id));
    let mut both = |t: &mut Twice, act: &dyn Fn(&mut World) -> Vec<Event>| {
        let told = t.play(act);
        assert_eq!(act(&mut twin), told);
        assert_eq!(twin.observe(), t.uncut.observe());
        assert_eq!(twin.objects(), t.uncut.objects());
        for n in 1..200 {
            let n = ObservedId(n.try_into().unwrap());
            assert_eq!(twin.query_loot(n), t.uncut.query_loot(n));
        }
        assert_eq!(twin.query_ground(), t.uncut.query_ground());
    };
    both(&mut t, &|w| {
        stand_at(w, gate);
        w.apply(Command::UseStairs).unwrap();
        Vec::new()
    });
    assert!(
        t.uncut.objects().chests.is_empty(),
        "in sight of the landing"
    );
    t.reopen();
    for leg in 1..way.len() {
        both(&mut t, &|w| follow(w, &way[leg - 1..=leg]));
    }
    t.reopen();
    let here = t.uncut.objects().chests;
    let near = here.iter().find(|c| c.position.cell() == stood.1).unwrap();
    let chest = near.observed_id;
    assert_eq!(t.uncut.query_loot(chest), Err(LootRefusal::Closed));
    // Which chest is opened, and when, makes no difference to what is in it.
    let held = goods(&t.uncut, id);
    t.play(|w| w.apply(Command::Open(chest)).unwrap());
    twin.apply(Command::Open(chest)).unwrap();
    assert_ne!(twin.query_loot(chest), t.uncut.query_loot(chest));
    t.reopen();
    let rows = t.play(|w| w.query_loot(chest).unwrap().items);
    let pieces: u32 = rows.iter().map(|r| r.item.count).sum();
    assert_eq!(pieces as usize, held.len());
    t.play(|w| w.loot_action(chest, LootAction::TakeAll).unwrap());
    t.reopen();
    assert!(t.play(|w| w.query_loot(chest).unwrap().items.is_empty()));
    // Back from upstairs it stands open and empty.
    let back: Vec<_> = way.iter().rev().copied().collect();
    t.play(|w| {
        follow(w, &back);
        w.apply(Command::UseStairs).unwrap();
        w.apply(Command::UseStairs).unwrap();
        follow(w, &way);
    });
    t.reopen();
    assert!(t.play(|w| w.query_loot(chest).unwrap().items.is_empty()));
    t.cut.audit().unwrap();
    println!(
        "{} files; {:?}",
        t.files,
        held.iter().map(Item::identified_name).collect::<Vec<_>>()
    );
}

/// `chests.json` is read as a journey begins and never again. Whatever it says later, a journey
/// opens, and finds the chests it began with, on the floors it has yet to visit as well.
#[test]
fn a_journey_keeps_its_own_chests_whatever_the_file_says_later() {
    let many = tuned(&[each(8), ("/contents/supplies/count", json!(4))]);
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    let begun = expedition(7);
    let (_, gate, stood) = quiet_chest(&begun);
    let mut open = begun.clone();
    stand_at(&mut open, gate);
    open.apply(Command::UseStairs).unwrap();
    follow(
        &mut open,
        &way_to(&begun, begun.individuals.plane(stood.0), &stood),
    );
    let near = open.objects().chests;
    let near = near.iter().find(|c| c.position.cell() == stood.1).unwrap();
    open.apply(Command::Open(near.observed_id)).unwrap();
    for content in [&tuned(&[each(0)]), &many] {
        // The file does say otherwise.
        let fresh = begin(7, content, COMBAT, Dungeons::built_in());
        assert_ne!(fresh.chest_contents(), begun.chest_contents());
        let now = Definitions {
            content: Some(content),
            ..*DEFINITIONS
        };
        for w in [&begun, &open] {
            w.save_with(&path, *DEFINITIONS).unwrap();
            let back = World::resume_with(&path, now).unwrap();
            assert_eq!(
                back.individuals.save_rows(back.control),
                w.individuals.save_rows(w.control)
            );
            // Its own record, written under the other file, opens under both.
            back.save_with(&path, now).unwrap();
            for definitions in [now, *DEFINITIONS] {
                let again = World::resume_with(&path, definitions).unwrap();
                assert_eq!(again.chest_contents(), w.chest_contents());
                assert_eq!(again.objects(), w.objects());
            }
        }
    }
}

/// A journey goes on by the rules alone: the files that only start one may be gone or spoiled.
#[test]
fn a_journey_resumes_without_the_files_that_only_start_one() {
    use goccha_definitions::content::{CHESTS, DEPARTURE, DWELLERS, Rules, SHOP, SHOPKEEPER};
    const STARTING: [&str; 5] = [CHESTS, DEPARTURE, DWELLERS, SHOP, SHOPKEEPER];
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    // The files as they are, so nothing of `OWN`.
    let shipped = Definitions {
        content: Some(&CONTENT),
        ..*DEFINITIONS
    };
    let begun = &begin(7, &CONTENT, COMBAT, Dungeons::built_in());
    begun.save_with(&path, shipped).unwrap();
    for left in [None, Some("{}")] {
        let read = |file: &str| match left {
            _ if !STARTING.contains(&file) => std::fs::read_to_string(root.join(file)),
            Some(text) => Ok(text.into()),
            None => Err(std::io::ErrorKind::NotFound.into()),
        };
        assert!(Content::read(read).is_err());
        let rules = Rules::read(read).unwrap();
        let now = Definitions {
            content: Some(&rules),
            ..*DEFINITIONS
        };
        let back = World::resume_with(&path, now).unwrap();
        assert!(back == *begun);
        back.save_with(&path, now).unwrap();
        assert!(World::resume_with(&path, shipped).unwrap() == *begun);
    }
}

/// A journey begun while the best pieces were scarcer opens under the shipped file, with what its
/// chests held all along.
#[test]
fn a_journey_begun_with_scarcer_finds_opens_and_keeps_its_chests() {
    let scarcer = tuned(&[("/contents/gear/scarce/kept_permille", json!(1))]);
    let before = Definitions {
        content: Some(&scarcer),
        ..*DEFINITIONS
    };
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    // Each has one of the best pieces in a chest.
    for seed in [25, 27, 38] {
        let begun = begin(seed, &scarcer, COMBAT, Dungeons::built_in());
        assert_ne!(begun.chest_contents(), expedition(seed).chest_contents());
        begun.save_with(&path, before).unwrap();
        let back = World::resume_with(&path, *DEFINITIONS).unwrap();
        assert_eq!(back.chest_contents(), begun.chest_contents());
        assert_eq!(back.objects(), begun.objects());
    }
}
