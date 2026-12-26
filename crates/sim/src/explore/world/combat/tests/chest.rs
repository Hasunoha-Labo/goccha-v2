//! A chest among bodies and loose goods, and in the way: what it lets a hand do, and how people
//! walk round it.
use super::drops::{GRASS, ground, place};
use super::loot::{NEAR, carried, cell, gear, goes_in, limit, row, stock, supply};
use super::*;
use crate::explore::chest::{Chest, Inside};
use crate::explore::ecs::Components;
use crate::explore::items::shipped::{every_shape, holds_only};
use crate::explore::spatial::Plane;
use crate::explore::{ChestView, Feature, Ground, LootAction, LootItem, LootRefusal, LootVerb};
use goccha_items::Item;

type Tiles = (Ground, Option<Feature>);

/// Level ground with nobody else on it, the traveller at the middle.
fn meadow(tile: impl Fn(Cell) -> Tiles) -> World {
    let mut w = World::from_definitions(ground(40, Cell::new(20, 20), tile), 7, "", &[]).unwrap();
    limit(&mut w, 32, 30_000);
    w
}

fn put(w: &mut World, at: Cell, goods: impl IntoIterator<Item = Item>) -> PersistentId {
    let chest = w.individuals.spawn_one(Components {
        position: Some(at.center()),
        plane: Some(Plane::default()),
        chest: Some(Chest {
            opened: false,
            facing: (0, 1),
            blocks: true,
        }),
        ..Components::default()
    });
    for item in goods {
        w.individuals.spawn_one(Components {
            item: Some(item),
            inside: Some(Inside(chest)),
            ..Components::default()
        });
    }
    w.refresh_objects();
    chest
}

fn goods() -> [Item; 4] {
    let sword = gear("sword", "silver").with_label(false);
    [sword, supply("salve"), supply("salve"), supply("whetstone")]
}

/// The only chest the traveller knows of.
fn seen(w: &World) -> ChestView {
    let chests = w.objects().chests;
    assert_eq!(chests.len(), 1);
    chests[0]
}

fn stand(w: &mut World, at: Pos) {
    let me = w.control.0;
    place(w, me, at, (0, -1000));
}

/// What is asked of a closed chest, or of an open one again, is refused and changes nothing.
fn untouched(w: &mut World, id: ObservedId, open: Rejected, loot: LootRefusal) {
    let before = w.clone();
    assert_eq!(w.query(Query::Open(id)), Err(open));
    assert_eq!(w.apply(Command::Open(id)), Err(open));
    assert_eq!(w.query_loot(id), Err(loot));
    assert_eq!(w.loot_action(id, LootAction::TakeAll), Err(loot));
    assert_eq!(*w, before);
}

#[test]
fn whatever_an_empty_bag_holds_goes_into_it_out_of_a_chest() {
    for (item, cells) in every_shape() {
        let mut w = meadow(|_| GRASS);
        put(&mut w, Cell::new(20, 19), [item.clone()]);
        let id = seen(&w).observed_id;
        w.apply(Command::Open(id)).unwrap();
        let piece = row(&w, id, "spear");
        goes_in(&w, id, piece, &item, cells);
        w.loot_action(id, LootAction::TakeAll).unwrap();
        holds_only(&w, piece, &item, cells, None);
    }
}

#[test]
fn a_chest_opens_once_within_reach_and_tells_nothing_before() {
    let mut w = meadow(|_| GRASS);
    let at = Cell::new(20, 17);
    put(&mut w, at, goods());
    let before = w.objects();
    let id = seen(&w).observed_id;
    // Three tiles off: a chest like any other, and none of the pieces in it is anywhere.
    assert!(before.items.is_empty() && before.chests[0].visible && !before.chests[0].opened);
    let mut bare = meadow(|_| GRASS);
    put(&mut bare, at, []);
    assert_eq!(bare.objects(), before);
    assert_eq!(bare.query_loot(id), w.query_loot(id));
    untouched(&mut w, id, Rejected::OutOfReach, LootRefusal::OutOfReach);
    // The next cell, corners included, and not the one after it.
    for (cell, near) in [
        ((20, 18), true),
        ((21, 18), true),
        ((20, 19), false),
        ((22, 17), false),
    ] {
        stand(&mut w, Cell::new(cell.0, cell.1).center());
        assert_eq!(w.query(Query::Open(id)).is_ok(), near, "{cell:?}");
    }
    stand(&mut w, Cell::new(20, 18).center());
    assert_eq!(w.query_loot(id), Err(LootRefusal::Closed));
    // No other handle was given out for what is in it.
    let next = |w: &World| {
        let me = w.control.0;
        w.individuals
            .read_observer(me, |s, _| s.unwrap().records.len())
    };
    assert_eq!(next(&w), 1);
    w.apply(Command::Open(id)).unwrap();
    assert!(seen(&w).opened);
    let rows = w.query_loot(id).unwrap().items;
    let shown: Vec<_> = rows
        .iter()
        .map(|r| (r.item.appearance.as_str(), r.item.count))
        .collect();
    let mut sorted = shown.clone();
    sorted.sort();
    assert_eq!(sorted, [("salve", 2), ("sword", 1), ("whetstone", 1)]);
    let sword = rows.iter().find(|r| r.item.appearance == "sword").unwrap();
    assert!(!sword.item.identified && !sword.item.name.contains('銀'));
    assert_eq!(w.query(Query::Open(id)), Err(Rejected::Unavailable));
    assert_eq!(w.apply(Command::Open(id)), Err(Rejected::Unavailable));
    // From outside it is an open chest and no more.
    stand(&mut w, Cell::new(20, 20).center());
    assert!(w.objects().items.is_empty() && seen(&w).opened);
    untouched(&mut w, id, Rejected::OutOfReach, LootRefusal::OutOfReach);
}

#[test]
fn taking_from_a_chest_moves_each_piece_once_and_an_emptied_one_stays() {
    let mut w = meadow(|_| GRASS);
    let chest = put(&mut w, Cell::new(20, 19), goods());
    let id = seen(&w).observed_id;
    let mut audit = w.audit().unwrap();
    w.apply(Command::Open(id)).unwrap();
    audit.check(&w).unwrap();
    // No room and no strength: nothing moves.
    let salves = row(&w, id, "salve");
    for (slots, grams, why) in [
        (0, 30_000, LootRefusal::NoSpace),
        (32, 1, LootRefusal::TooHeavy),
    ] {
        limit(&mut w, slots, grams);
        let before = w.clone();
        let take = LootAction::Row(salves, LootVerb::Take);
        assert_eq!(w.loot_action(id, take), Err(why));
        assert_eq!(w.loot_action(id, LootAction::TakeAll), Err(why));
        assert_eq!(w, before);
    }
    limit(&mut w, 32, 30_000);
    w.loot_action(id, LootAction::Row(salves, LootVerb::Take))
        .unwrap();
    audit.check(&w).unwrap();
    assert_eq!(carried(&w), [("salve".into(), 2, false)]);
    assert_eq!(w.query_loot(id).unwrap().items.len(), 2);
    // Half emptied, through a record.
    let mut w = w.save_state().rebuild().unwrap();
    let sword = row(&w, id, "sword");
    w.loot_action(id, LootAction::Row(sword, LootVerb::TakeEquip))
        .unwrap();
    w.loot_action(id, LootAction::TakeAll).unwrap();
    audit.check(&w).unwrap();
    assert!(w.query_loot(id).unwrap().items.is_empty());
    assert_eq!(w.equipment().weapon, "sword");
    assert_eq!(seen(&w).observed_id, id);
    assert!(w.individuals.chest(chest).unwrap().opened);
    // Nothing goes back in: what is laid down lies on the ground.
    w.bag_action(BagAction::Unequip(sword)).unwrap();
    w.bag_action(BagAction::Drop(sword)).unwrap();
    assert_eq!(w.objects().items.len(), 1);
    assert!(w.query_loot(id).unwrap().items.is_empty());
    audit.check(&w).unwrap();
}

/// The audit tells a piece lost from a chest, doubled, swapped, or in two places at once.
#[test]
fn every_way_to_break_what_is_in_a_chest_is_found() {
    use crate::explore::Flaw;
    use crate::explore::ecs::audit::Spoil;
    let mut w = meadow(|_| GRASS);
    let chest = put(&mut w, Cell::new(20, 19), goods());
    let me = w.control.0;
    let rows = w.individuals.projection().1;
    let inside = |c: &Components| c.inside == Some(Inside(chest));
    let piece = rows.into_iter().find(|(_, c)| inside(c)).unwrap().0;
    for (spoil, target, flaw) in [
        (Spoil::Lost, piece, Flaw::Missing),
        (Spoil::Copied, piece, Flaw::Extra),
        (Spoil::Replaced, piece, Flaw::Missing),
        (Spoil::Turned, piece, Flaw::Changed),
        (Spoil::TwoPlaces, piece, Flaw::TwoPlaces),
        (Spoil::AlsoStocked, piece, Flaw::TwoPlaces),
        (Spoil::NoCarrier, piece, Flaw::NoCarrier),
        (Spoil::Lost, chest, Flaw::Missing),
        (Spoil::Copied, chest, Flaw::Extra),
        (Spoil::Nowhere, chest, Flaw::Unplaced),
        (Spoil::Unindexed, chest, Flaw::Unindexed),
    ] {
        let (mut broken, mut audit) = (w.clone(), w.audit().unwrap());
        broken.individuals.spoil(spoil, target, me);
        let found = audit.check(&broken).unwrap_err().flaw;
        assert_eq!(found, flaw, "{spoil:?}");
    }
}

#[test]
fn a_chest_a_body_and_loose_goods_side_by_side_never_mix() {
    let mut w = super::drops::clad_arena(|_| GRASS);
    let me = w.objects().combatants[0].position;
    let foe = w.individuals.creatures()[0];
    let body = Pos {
        x: me.x,
        y: me.y - NEAR,
    };
    place(&mut w, foe, body, (0, 1000));
    super::drops::fell(&mut w, foe);
    put(&mut w, Cell::new(21, 20), goods());
    let id = seen(&w).observed_id;
    let corpse = enemy(&w);
    let shed = w.query_loot(corpse).unwrap();
    let ground = w.query_ground().unwrap();
    assert!(!ground.items.is_empty());
    w.apply(Command::Open(id)).unwrap();
    assert_eq!(w.query_loot(corpse).unwrap(), shed);
    assert_eq!(w.query_ground().unwrap(), ground);
    let inside = w.query_loot(id).unwrap().items;
    assert!(
        inside
            .iter()
            .all(|r| !ground.items.contains(r) && !shed.items.contains(r))
    );
    // A piece of one is refused through another.
    let one = LootAction::Row(inside[0].item.observed_id, LootVerb::Take);
    assert_eq!(w.loot_action(corpse, one), Err(LootRefusal::Unavailable));
    assert!(
        w.apply(Command::PickUp(inside[0].item.observed_id))
            .is_err()
    );
    w.loot_action(id, LootAction::TakeAll).unwrap();
    assert_eq!(w.query_loot(corpse).unwrap().items, shed.items);
    assert_eq!(w.query_ground().unwrap().items, ground.items);
}

/// Everything that tells of the pieces about the traveller: what it remembers and carries, then
/// the rows at its feet, on the body and in the chest.
type Told = (crate::explore::Objects, [Vec<LootItem>; 3]);

/// Two swords in each place a row is read from: the bag, the ground, a body and an open chest. As
/// they lie, then after each way the bag can be sorted.
fn swords_everywhere(made_of: [&str; 2], labelled: bool) -> [Told; 3] {
    let swords = || made_of.map(|material| gear("sword", material).with_label(labelled));
    let mut w = super::drops::clad_arena(|_| GRASS);
    limit(&mut w, 32, 30_000);
    let me = w.objects().combatants[0].position;
    let lay = |w: &mut World| {
        let [a, b] = swords().map(|sword| (me, sword));
        let goods = [(1, a), (2, b)].into();
        crate::explore::step::populate(
            &mut w.individuals,
            &w.area,
            w.tuning,
            goods,
            Default::default(),
        );
        w.refresh_objects();
    };
    lay(&mut w);
    for sword in w.objects().items {
        w.apply(Command::PickUp(sword.observed_id)).unwrap();
    }
    lay(&mut w);
    let foe = w.individuals.creatures()[0];
    for (x, sword) in [0, 3].into_iter().zip(swords()) {
        stock(&mut w, foe, sword, cell(x));
    }
    let north = Pos {
        x: me.x,
        y: me.y - NEAR,
    };
    place(&mut w, foe, north, (0, 1000));
    super::drops::fell(&mut w, foe);
    put(&mut w, Cell::new(21, 20), swords());
    let (body, chest) = (enemy(&w), seen(&w).observed_id);
    w.apply(Command::Open(chest)).unwrap();
    [None, Some(BagAction::Pack), Some(BagAction::SortWeight)].map(|sorted| {
        if let Some(action) = sorted {
            w.bag_action(action).unwrap();
        }
        let rows = [
            w.query_ground().unwrap().items,
            w.query_loot(body).unwrap().items,
            w.query_loot(chest).unwrap().items,
        ];
        (w.objects(), rows)
    })
}

/// What the swords of each place show of their material: the bag, the floor list, then the rows.
fn materials((objects, rows): &Told) -> [Vec<Option<&str>>; 5] {
    fn swords<'a>(
        rows: impl Iterator<Item = (&'a String, &'a Option<String>)>,
    ) -> Vec<Option<&'a str>> {
        let swords = rows.filter(|(appearance, _)| *appearance == "sword");
        let mut found: Vec<_> = swords.map(|(_, material)| material.as_deref()).collect();
        found.sort_unstable();
        found
    }
    let [ground, body, chest] = rows.each_ref().map(|rows| {
        let rows = rows.iter().map(|row| &row.item);
        swords(rows.map(|item| (&item.appearance, &item.material)))
    });
    let (bag, lying) = (objects.bag.items.iter(), objects.items.iter());
    [
        swords(bag.map(|item| (&item.appearance, &item.material))),
        swords(lying.map(|item| (&item.appearance, &item.material))),
        ground,
        body,
        chest,
    ]
}

/// All these are of one weight, so nothing at all may tell what the two are made of, nor whether
/// they are alike: no field, no order and no shared row.
#[test]
fn two_unidentified_pieces_tell_neither_their_materials_nor_whether_they_differ() {
    let pairs = [
        ["silver", "bronze"],
        ["bronze", "silver"],
        ["silver", "silver"],
        ["cloth", "bronze"],
    ];
    let expected = shipped::def_gear_weight(&OWN, "sword", pairs[0][0]);
    let weights = pairs.as_flattened().iter();
    assert!(weights.clone().all(|m| {
        let g = gear("sword", m).weight_g();
        g == shipped::def_gear_weight(&OWN, "sword", m) && g == expected
    }));
    let alike = swords_everywhere(["bronze", "bronze"], false);
    for told in &alike {
        assert_eq!(materials(told), [const { [None, None] }; 5]);
    }
    for pair in pairs {
        assert_eq!(swords_everywhere(pair, false), alike, "{pair:?}");
    }
}

/// The same places, with pieces anyone can tell by their label.
#[test]
fn a_known_piece_carries_its_material_wherever_it_is_shown() {
    for told in swords_everywhere(["silver", "bronze"], true) {
        assert_eq!(materials(&told), [[Some("bronze"), Some("silver")]; 5]);
        let (objects, [_, _, chest]) = &told;
        assert!(objects.bag.items.iter().all(|row| row.identified));
        assert!(chest.iter().all(|row| row.item.gear_stats.is_some()));
    }
}

/// The gear of a body that falls beside a chest is never in or behind it.
#[test]
fn armor_never_lands_in_a_chest() {
    for near in [(21, 20), (21, 19), (20, 19), (19, 20), (20, 21)] {
        let mut w = super::drops::clad_arena(|_| GRASS);
        let foe = w.individuals.creatures()[0];
        stand(&mut w, Cell::new(20, 24).center());
        place(&mut w, foe, Cell::new(20, 20).center(), (1000, 0));
        put(&mut w, Cell::new(near.0, near.1), []);
        super::drops::fell(&mut w, foe);
        let lying = w.objects().items;
        assert_eq!(lying.len(), 1);
        assert_ne!(lying[0].position.cell(), Cell::new(near.0, near.1));
    }
}

fn walk(w: &mut World, to: Pos) -> (Vec<Pos>, Vec<Event>) {
    let mut trail = vec![w.observe().player.position];
    let mut events = Vec::new();
    w.apply(Command::MoveTo(to)).unwrap();
    for _ in 0..64 * 30 {
        events.extend(tick(w));
        trail.push(w.observe().player.position);
        if w.observe().player.destination.is_none() {
            return (trail, events);
        }
    }
    panic!("still walking");
}

/// No body stands in the chest's cell, nor closer to it than to a wall.
fn clear_of(trail: &[Pos], chest: Cell) {
    let open = |cell| cell != chest;
    for leg in trail.windows(2) {
        assert!(
            motion::sweep_clear(open, BODY_RADIUS_UNITS, leg[0], leg[1]),
            "{leg:?}"
        );
    }
}

#[test]
fn a_chest_that_was_seen_is_walked_round_also_from_memory() {
    // A hedge hides the chest from where the walk begins.
    let tile = |c: Cell| match (c.x, c.y) {
        (17..=23, 18) => (Ground::Grass, Some(Feature::Tree)),
        _ => GRASS,
    };
    let chest = Cell::new(20, 16);
    for remembered in [false, true] {
        let mut w = meadow(if remembered { tile } else { |_| GRASS });
        let from = Cell::new(20, 20).center();
        stand(&mut w, Cell::new(20, 14).center());
        put(&mut w, chest, []);
        assert!(seen(&w).visible);
        stand(&mut w, from);
        assert_eq!(seen(&w).visible, !remembered);
        let plans = w.plans;
        let to = Cell::new(20, 12).center();
        let (trail, events) = walk(&mut w, to);
        assert_eq!((*trail.last().unwrap(), w.plans), (to, plans + 1));
        assert!(
            !events
                .iter()
                .any(|e| matches!(e, Event::Unreachable { .. }))
        );
        clear_of(&trail, chest);
    }
}

/// The way is planned as if the chest were not there, or it would tell where one stands. Then it
/// comes in sight, and the way is planned again once.
#[test]
fn an_unseen_chest_never_changes_the_way_and_one_seen_does_once() {
    // A wall with one gap; the chest stands beyond it, out of sight to the side of the gap.
    let tile = |c: Cell| match (c.x, c.y) {
        (25, 15) => GRASS,
        (_, 15) => (Ground::Grass, Some(Feature::Tree)),
        _ => GRASS,
    };
    let chest = Cell::new(20, 14);
    // To a place beyond it, and onto the chest's own cell.
    for (to, onto) in [(Cell::new(16, 14), false), (chest, true)] {
        let mut without = meadow(tile);
        let mut with = meadow(tile);
        put(&mut with, chest, goods());
        assert!(with.objects().chests.is_empty());
        for w in [&mut without, &mut with] {
            w.apply(Command::MoveTo(to.center())).unwrap();
        }
        // The very same way, answer and screen until it is in sight.
        let mut told = None;
        let mut trail = vec![with.observe().player.position];
        for i in 0..64 * 30 {
            let route = |w: &World| {
                let me = w.control.0;
                let read = |_: Pos, m: &crate::explore::world::Motion, _: &_| m.travel.clone();
                w.individuals.read_character(me, read)
            };
            if told.is_none() {
                assert_eq!(route(&with), route(&without), "tick {i}");
                assert_eq!(with.observe(), without.observe());
            }
            let plans = (with.plans, without.plans);
            let news = (tick(&mut with), tick(&mut without));
            trail.push(with.observe().player.position);
            if told.is_none() && !with.objects().chests.is_empty() {
                told = Some(i);
                assert_eq!(with.plans - plans.0, 1 + without.plans - plans.1);
                assert_eq!(news.0, news.1);
            } else if told.is_none() {
                assert_eq!(news.0, news.1);
            }
            if with.observe().player.destination.is_none() {
                break;
            }
        }
        assert!(told.is_some_and(|i| i > 64), "{told:?}");
        clear_of(&trail, chest);
        let end = with.observe().player.position;
        if onto {
            // Beside it, near enough to open it.
            assert!(
                with.query(Query::Open(seen(&with).observed_id)).is_ok(),
                "{end:?}"
            );
        } else {
            assert_eq!(end, to.center());
        }
    }
}

/// Held keys press against its sides and corners, and a click on it from there still finds a way.
#[test]
fn a_held_step_stops_at_the_chest_and_every_click_after_it_finds_a_way() {
    let chest = Cell::new(20, 17);
    for (x, y) in [
        (0, -1000),
        (30, -1000),
        (-400, -900),
        (500, -870),
        (1000, -1000),
    ] {
        let mut w = meadow(|_| GRASS);
        put(&mut w, chest, []);
        let step = MoveIntent::new(x, y);
        w.apply(Command::SetMove(step)).unwrap();
        let mut trail = vec![w.observe().player.position];
        for _ in 0..200 {
            tick(&mut w);
            trail.push(w.observe().player.position);
        }
        clear_of(&trail, chest);
        for to in [
            chest.center(),
            Cell::new(20, 14).center(),
            Cell::new(20, 20).center(),
        ] {
            let (trail, _) = walk(&mut w, to);
            clear_of(&trail, chest);
        }
        assert_eq!(w.observe().player.position, Cell::new(20, 20).center());
    }
}

/// A record in the middle of a walk round a chest goes on as the walk did.
#[test]
fn a_walk_round_a_chest_goes_on_the_same_through_a_record() {
    let mut w = meadow(|_| GRASS);
    let chest = Cell::new(20, 16);
    put(&mut w, chest, goods());
    w.apply(Command::MoveTo(Cell::new(20, 12).center()))
        .unwrap();
    for _ in 0..64 * 12 {
        let mut back = w.save_state().rebuild().unwrap();
        assert_eq!(tick(&mut back), tick(&mut w));
        assert_eq!((back.observe(), back.objects()), (w.observe(), w.objects()));
    }
    assert_eq!(w.observe().player.position, Cell::new(20, 12).center());
}

/// Creatures go no more through it than a traveller does.
#[test]
fn a_creature_stops_at_a_chest() {
    let mut w = super::drops::arena(|_| GRASS);
    let foe = w.individuals.creatures()[0];
    let home = w.individuals.read_character(foe, |p, _, _| p).cell();
    let chest = Cell::new(home.x, home.y + 1);
    stand(&mut w, Cell::new(home.x, home.y + 3).center());
    put(&mut w, chest, []);
    let at = |w: &World| w.individuals.read_character(foe, |p, _, _| p);
    let mut trail = vec![at(&w)];
    for _ in 0..64 * 8 {
        tick(&mut w);
        trail.push(at(&w));
    }
    assert!(trail.iter().any(|p| *p != trail[0]), "it never came");
    clear_of(&trail, chest);
}
