//! What a fallen body offers: which pieces, to whom, and what taking one does.
use super::drops::{GRASS, body_handle, clad_arena, fell, item_handle, place, twin};
use super::*;
use crate::explore::Dungeons;
use crate::explore::{
    BurdenTier, Definitions, Ground, LootAction, LootItem, LootRefusal, LootVerb, LootView,
    PickupRefusal,
    ecs::{CarriedBy, Components},
    items::{
        inventory::Placement,
        shipped::{cached, cells_for, circulating, every_shape, gather, holds_only},
    },
    observation::PICKUP_REACH,
};
use LootRefusal::{NoEffect, NoSpace, OutOfReach, TooHeavy, Unavailable};
use LootVerb::{Take, TakeEquip, TakeUse};
use goccha_items::{Bag, Item, Slot};

pub(super) const NEAR: i32 = 700;

pub(super) fn gear(id: &str, material: &str) -> Item {
    let catalog = crate::explore::catalog(&OWN);
    catalog.equipment(id, material).unwrap()
}

pub(super) fn supply(id: &str) -> Item {
    let catalog = crate::explore::catalog(&OWN);
    catalog.supply(id).unwrap().with_label(true)
}

pub(super) fn cell(x: u8) -> Placement {
    Placement::Grid {
        x,
        y: 0,
        rotated: false,
    }
}

/// One more possession for a living body. No creature of the shipped game
/// owns such things yet, so this stands in for one that does.
pub(super) fn stock(
    w: &mut World,
    body: PersistentId,
    item: Item,
    place: Placement,
) -> PersistentId {
    let mut bag = w
        .individuals
        .read_observer(body, |_, bag| bag.unwrap().clone());
    bag.weight_g += item.weight_g();
    let id = w.individuals.spawn_one(Components {
        item: Some(item),
        carried_by: Some(CarriedBy(body, place)),
        ..Components::default()
    });
    w.individuals.remember_carried(body, id);
    bag.used_slots = w.individuals.used_slots(body);
    w.individuals.store_bag(body, bag, std::iter::empty());
    id
}

/// A worn sword, two doses in one cell and a whetstone.
fn outfit(w: &mut World, body: PersistentId, material: &str) -> PersistentId {
    stock(w, body, supply("salve"), cell(0));
    stock(w, body, supply("salve"), cell(0));
    stock(w, body, supply("whetstone"), cell(1));
    stock(
        w,
        body,
        gear("sword", material),
        Placement::Worn(Slot::Hand),
    )
}

fn offset(at: Pos, x: i32, y: i32) -> Pos {
    Pos {
        x: at.x + x,
        y: at.y + y,
    }
}

fn here(w: &World) -> Pos {
    w.observe().player.position
}

fn handle(raw: u32) -> ObservedId {
    ObservedId(raw.try_into().unwrap())
}

/// The first creature, outfitted and fallen just north of the traveller.
fn corpse(material: &str) -> (World, PersistentId, ObservedId) {
    let mut w = clad_arena(|_| GRASS);
    let body = w.individuals.creatures()[0];
    outfit(&mut w, body, material);
    let at = offset(here(&w), 0, -NEAR);
    place(&mut w, body, at, (0, 1000));
    fell(&mut w, body);
    let id = handle(body_handle(&w, body).unwrap());
    (w, body, id)
}

fn emptied() -> LootView {
    LootView {
        items: vec![],
        take_all_blocked: None,
    }
}

fn blocked(w: &World, source: ObservedId) -> Option<LootRefusal> {
    w.query_loot(source).unwrap().take_all_blocked
}

fn brief(rows: &[LootItem]) -> Vec<(&str, u32)> {
    rows.iter()
        .map(|r| (r.item.appearance.as_str(), r.item.count))
        .collect()
}

pub(super) fn row(w: &World, source: ObservedId, appearance: &str) -> ObservedId {
    let rows = w.query_loot(source).unwrap().items;
    let found = rows.iter().find(|r| r.item.appearance == appearance);
    found.unwrap_or_else(|| panic!("{rows:?}")).item.observed_id
}

pub(super) fn carried(w: &World) -> Vec<(String, u32, bool)> {
    let items = w.objects().bag.items;
    let mut items: Vec<_> = items
        .into_iter()
        .map(|i| (i.appearance, i.count, i.equipped))
        .collect();
    items.sort();
    items
}

pub(super) fn limit(w: &mut World, max_slots: u32, max_weight_g: u32) {
    let owner = w.control.0;
    let bag = w
        .individuals
        .read_observer(owner, |_, bag| bag.cloned().unwrap_or_default());
    let bag = Bag { max_slots, ..bag };
    w.individuals.store_bag(owner, bag, std::iter::empty());
    w.individuals.carry_at_most(owner, max_weight_g);
}

/// Every stage must be a legal save, and look the same after it.
fn rebuilds(w: &World, source: ObservedId) {
    let back = w.save_state().rebuild().expect("a legal save");
    let rows = |w: &World| w.individuals.save_rows(w.control);
    assert_eq!(rows(&back), rows(w));
    assert_eq!(back.objects(), w.objects());
    assert_eq!(back.query_loot(source), w.query_loot(source));
}

fn loot(w: &mut World, source: ObservedId, id: ObservedId, verb: LootVerb) {
    assert_eq!(w.loot_action(source, LootAction::Row(id, verb)), Ok(()));
    rebuilds(w, source);
}

/// A refusal changes nothing at all.
fn denied(w: &mut World, source: ObservedId, action: LootAction, reason: LootRefusal) {
    let before = w.clone();
    assert_eq!(w.loot_action(source, action), Err(reason), "{action:?}");
    assert_eq!(*w, before, "{action:?}");
}

/// Fight the first creature down with blows, open it, and put on what it
/// wore. The piece is the one on the ground, and the
/// next creature's blow shows the difference.
#[test]
fn armor_worn_off_a_creature_beaten_in_ordinary_combat_serves_in_the_next_fight() {
    let wounds = |wear: bool| {
        let mut w = expedition_of(&CLAD);
        let (armor, _) = defeat(&mut w);
        let source = enemy(&w);
        let rows = w.query_loot(source).unwrap().items;
        assert_eq!(brief(&rows), [("scale_armor", 1)]);
        let id = rows[0].item.observed_id;
        assert_eq!(Some(id.0.get()), item_handle(&w, armor), "one piece");
        assert_eq!(rows[0].actions, [Take, TakeEquip]);
        assert!(!rows[0].item.identified);
        assert_eq!(rows[0].item.name, "未鑑定の鱗鎧");
        rebuilds(&w, source);
        if wear {
            loot(&mut w, source, id, TakeEquip);
            assert_eq!(w.query_loot(source), Ok(emptied()));
            denied(&mut w, source, LootAction::TakeAll, Unavailable);
            assert!(
                item_handle(&w, armor).is_none(),
                "nothing left on the floor"
            );
            assert_eq!(w.combatants()[0].armor, "scale_armor");
            let worn = w.objects().bag.items.remove(0);
            assert!(worn.equipped && worn.identified && worn.name == "鉄製の鱗鎧");
        }
        let actor = w.control.0;
        w.individuals.heal(actor, u32::MAX);
        let gate = gate(&w);
        walk(&mut w, gate);
        w.apply(Command::UseStairs).unwrap();
        w.met_below();
        approach(&mut w);
        for _ in 0..48 {
            tick(&mut w);
        }
        let (hp, max) = w.objects().combatants[0].health.unwrap();
        max - hp
    };
    assert_eq!([wounds(false), wounds(true)], [11, 8]);
}

fn gate(w: &World) -> Pos {
    crate::explore::dungeon::nearest_rooms(&w.area)
}

/// Two bodies side by side, each with gear the floor never shows. Each opens
/// on its own things only, and a neighbouring loose stone belongs to neither.
#[test]
fn adjacent_bodies_and_loose_goods_never_mix() {
    let mut w = clad_arena(|_| GRASS);
    let first = w.individuals.creatures()[0];
    let second = twin(&mut w, first);
    let swords = [first, second].map(|body| outfit(&mut w, body, "iron"));
    let at = here(&w);
    let loose = w.individuals.spawn_one(Components {
        position: Some(offset(at, 0, -NEAR)),
        plane: Some(Default::default()),
        item: Some(gear("vest", "iron")),
        ..Components::default()
    });
    for (body, x) in [(first, -150), (second, 150)] {
        place(&mut w, body, offset(at, x, -NEAR), (0, 1000));
    }
    let floor = w.objects().items;
    // The living show nothing of what they carry.
    let sources = [first, second].map(|body| handle(body_handle(&w, body).unwrap()));
    for source in sources {
        assert_eq!(w.query_loot(source), Err(Unavailable));
        denied(&mut w, source, LootAction::TakeAll, Unavailable);
    }
    fell(&mut w, first);
    // The second, still alive beside the body, sees it too. Its memory of a
    // piece someone took must not break the save.
    assert_eq!(w.query_loot(sources[1]), Err(Unavailable));
    let taken = row(&w, sources[0], "sword");
    loot(&mut w, sources[0], taken, Take);
    assert!(w.individuals.carried(w.control.0, swords[0]).is_some());
    fell(&mut w, second);
    rebuilds(&w, sources[1]);

    let left = w.query_loot(sources[0]).unwrap().items;
    let other = w.query_loot(sources[1]).unwrap().items;
    assert_eq!(
        brief(&left),
        [("salve", 2), ("whetstone", 1), ("scale_armor", 1)]
    );
    assert_eq!(
        brief(&other),
        [
            ("salve", 2),
            ("whetstone", 1),
            ("sword", 1),
            ("scale_armor", 1)
        ]
    );
    let ids = |rows: &[LootItem]| rows.iter().map(|r| r.item.observed_id).collect::<Vec<_>>();
    assert!(ids(&left).iter().all(|id| !ids(&other).contains(id)));
    // On the floor: the loose vest and the two pieces that fell, no more.
    assert_eq!(w.objects().items.len(), floor.len() + 2);
    denied(
        &mut w,
        sources[0],
        LootAction::Row(ids(&other)[0], Take),
        Unavailable,
    );
    let loose_id = handle(item_handle(&w, loose).unwrap());
    for source in sources {
        denied(&mut w, source, LootAction::Row(loose_id, Take), Unavailable);
    }
    // What a body holds is not on the floor for the pickup command.
    let held = ids(&other)[2];
    refused_pickup(&mut w, held);

    w.loot_action(sources[0], LootAction::TakeAll).unwrap();
    rebuilds(&w, sources[0]);
    assert_eq!(w.query_loot(sources[0]), Ok(emptied()));
    assert_eq!(w.query_loot(sources[1]).unwrap().items, other);
    assert!(item_handle(&w, loose).is_some());
    assert!(w.individuals.shed_from(loose).is_none());
}

fn refused_pickup(w: &mut World, id: ObservedId) {
    let before = w.clone();
    assert_eq!(
        w.apply(Command::PickUp(id)),
        Err(Rejected::Pickup(PickupRefusal::Unavailable))
    );
    assert_eq!(*w, before);
}

/// Cells and weight refuse independently, and `take_all` leaves exactly
/// what did not fit, here one dose of a pair.
#[test]
fn take_all_leaves_what_does_not_fit_by_cells_or_by_weight() {
    let free = 1_000_000;
    let salve_g = shipped::def_item_weight(&OWN, "salve");
    let whetstone_g = shipped::def_item_weight(&OWN, "whetstone");
    let sword_g = shipped::def_gear_weight(&OWN, "sword", "iron");
    let armor_g = shipped::def_gear_weight(&OWN, "scale_armor", "iron");
    // Room for both salves and the whetstone, but neither gear piece.
    let small_only = salve_g * 2 + whetstone_g + sword_g.min(armor_g) - 1;
    // Room for one salve and the whetstone, not two salves.
    let one_salve = salve_g + whetstone_g;
    assert!(one_salve < salve_g * 2 && one_salve < sword_g.min(armor_g));
    for (cells, weight, taken, left, again) in [
        (
            32,
            free,
            vec![
                ("salve", 2),
                ("scale_armor", 1),
                ("sword", 1),
                ("whetstone", 1),
            ],
            vec![],
            Unavailable,
        ),
        (
            32,
            small_only,
            vec![("salve", 2), ("whetstone", 1)],
            vec![("sword", 1), ("scale_armor", 1)],
            TooHeavy,
        ),
        (
            32,
            one_salve,
            vec![("salve", 1), ("whetstone", 1)],
            vec![("salve", 1), ("sword", 1), ("scale_armor", 1)],
            TooHeavy,
        ),
        (
            4,
            free,
            vec![("salve", 2), ("whetstone", 1)],
            vec![("sword", 1), ("scale_armor", 1)],
            NoSpace,
        ),
        (
            1,
            free,
            vec![("salve", 2)],
            vec![("whetstone", 1), ("sword", 1), ("scale_armor", 1)],
            NoSpace,
        ),
    ] {
        let (mut w, _, source) = corpse("iron");
        limit(&mut w, cells, weight);
        assert_eq!(blocked(&w, source), None, "something fits");
        w.loot_action(source, LootAction::TakeAll).unwrap();
        rebuilds(&w, source);
        let mine = carried(&w);
        let mine: Vec<_> = mine.iter().map(|(a, n, _)| (a.as_str(), *n)).collect();
        assert_eq!(mine, taken, "{cells} {weight}");
        assert_eq!(brief(&w.query_loot(source).unwrap().items), left);
        denied(&mut w, source, LootAction::TakeAll, again);
        // An emptied body has nothing to refuse.
        let why = (again != Unavailable).then_some(again);
        assert_eq!(blocked(&w, source), why);
    }
    // A row is taken whole or not at all.
    let (mut w, _, source) = corpse("iron");
    limit(&mut w, 32, 500);
    let pair = row(&w, source, "salve");
    denied(&mut w, source, LootAction::Row(pair, Take), TooHeavy);
    denied(&mut w, source, LootAction::Row(pair, TakeUse), TooHeavy);
    limit(&mut w, 2, free);
    let sword = row(&w, source, "sword");
    denied(&mut w, source, LootAction::Row(sword, Take), NoSpace);
}

/// A fallen creature with a sword of this material and its armor, and a
/// traveller whose grid is full of whetstones but for the `free` cells.
fn crowded(material: &str, free: &[(u8, u8)], spare_g: u32) -> (World, ObservedId) {
    let sword = gear("sword", material);
    let mut w = clad_arena(|_| GRASS);
    let body = w.individuals.creatures()[0];
    stock(&mut w, body, sword, Placement::Worn(Slot::Hand));
    limit(&mut w, 32, 1_000_000);
    let traveller = w.control.0;
    for (x, y) in (0..4).flat_map(|y| (0..8).map(move |x| (x, y))) {
        if !free.contains(&(x, y)) {
            let rotated = false;
            let place = Placement::Grid { x, y, rotated };
            stock(&mut w, traveller, supply("whetstone"), place);
        }
    }
    let load = w.objects().bag.weight_g;
    limit(&mut w, 32, load + spare_g);
    let at = offset(here(&w), 0, -NEAR);
    place(&mut w, body, at, (0, 1000));
    fell(&mut w, body);
    let source = handle(body_handle(&w, body).unwrap());
    rebuilds(&w, source);
    (w, source)
}

/// The answer is the one `take_all` would give, found without moving a
/// thing: too few free cells, weight, or whichever the first
/// piece meets when they differ.
#[test]
fn a_body_says_beforehand_why_none_of_it_fits() {
    let scattered: Vec<_> = (0..4)
        .flat_map(|y| (0..8).map(move |x| (x, y)))
        .filter(|(x, y)| (x + y) % 2 == 0)
        .collect();
    let pair = [(0, 0), (1, 0)];
    let block = [(0, 0), (1, 0), (2, 0), (0, 1), (1, 1), (2, 1)];
    let column = [(0, 0), (0, 1), (0, 2)];
    let sword_g = shipped::def_gear_weight(&OWN, "sword", "iron");
    let armor_g = shipped::def_gear_weight(&OWN, "scale_armor", "iron");
    let heavy = sword_g.min(armor_g) - 1;
    for (free, spare, expected) in [
        (&pair[..], 100_000, Some(NoSpace)),
        (&pair[..], heavy, Some(NoSpace)),
        // Cells apart from each other are as good as cells side by side: the rest moves.
        (&scattered, 100_000, None),
        (&scattered, heavy, Some(TooHeavy)),
        // Either shape fits, then only the sword's.
        (&block, heavy, Some(TooHeavy)),
        (&column, heavy, Some(TooHeavy)),
        (&block, armor_g, None),
        (&column, sword_g, None),
        (&column, sword_g - 1, Some(TooHeavy)),
    ] {
        let (mut w, source) = crowded("iron", free, spare);
        let before = w.clone();
        assert_eq!(blocked(&w, source), expected, "{free:?} {spare}");
        assert_eq!(w, before, "asking changes nothing");
        match expected {
            Some(reason) => denied(&mut w, source, LootAction::TakeAll, reason),
            None => assert_eq!(w.loot_action(source, LootAction::TakeAll), Ok(())),
        }
    }
}

/// The answer weighs an unknown piece as the taking does, so it is never said
/// not to go in and then does, nor the other way about.
#[test]
fn the_answer_beforehand_weighs_an_unknown_material_as_the_taking_does() {
    let column = [(0, 0), (0, 1), (0, 2)];
    let weight = |material: &str| gear("sword", material).weight_g();
    let iron = weight("iron");
    assert_eq!(
        (iron, weight("gold"), weight("mithril")),
        (
            shipped::def_gear_weight(&OWN, "sword", "iron"),
            shipped::def_gear_weight(&OWN, "sword", "gold"),
            shipped::def_gear_weight(&OWN, "sword", "mithril"),
        )
    );
    assert!(weight("mithril") < iron && iron < weight("gold"));
    for material in circulating() {
        let real = weight(&material);
        for spare in [iron - 1, iron, real - 1, real] {
            let (mut w, source) = crowded(&material, &column, spare);
            let expected = (spare < real).then_some(TooHeavy);
            assert_eq!(blocked(&w, source), expected, "{material} {spare}");
            if spare >= real {
                assert_eq!(w.loot_action(source, LootAction::TakeAll), Ok(()));
            } else {
                denied(&mut w, source, LootAction::TakeAll, TooHeavy);
            }
        }
    }
}

/// Here the unknown sword of the cache is light and is shown so. With the
/// whole kit carried the armor is said to go in and does, and the load shown
/// stays within the limit, the sword known or not.
#[test]
fn a_light_kit_shows_room_for_the_armor_before_its_sword_is_known() {
    let base_light = cached(&CLAD, "mithril");
    let kit_g = shipped::def_departure_weight(&base_light, None);
    let armor_g = shipped::def_gear_weight(&base_light, "scale_armor", "iron");
    let scroll_g = shipped::def_item_weight(&base_light, "scroll_identify");
    let iron_sword_g = shipped::def_gear_weight(&base_light, "sword", "iron");
    let mithril_sword_g = shipped::def_gear_weight(&base_light, "sword", "mithril");
    // Leave room for the armor with the light mithril sword, not with a heavier iron one.
    let margin = (iron_sword_g - mithril_sword_g) / 2;
    let max_g = kit_g + armor_g + margin;
    let light = shipped::edited(
        &base_light,
        Kind::Abilities,
        None,
        [("/effects/ordinary_load_g", max_g)],
    );
    let definitions = Definitions {
        content: Some(&light),
        appraisal: Some(APPRAISAL),
        combat: Some(RULES),
        vitals: Some(VITALS),
        dungeons: Some(Dungeons::built_in()),
    };
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    let mut w = expedition_of(&light);
    for item in w.objects().items {
        if item.name == "石材" {
            continue;
        }
        if w.query(Query::PickUp(item.observed_id)).is_err() {
            walk(&mut w, item.position);
        }
        gather(&mut w, item.observed_id).unwrap();
    }
    // The bag has no room for a second armor with all of it inside.
    for name in ["鉄製の剣", "鉄製の胸当て"] {
        let bag = w.objects().bag.items;
        let id = bag.iter().find(|i| i.name == name).unwrap().observed_id;
        w.bag_action(BagAction::Equip(id)).unwrap();
    }
    w.bag_action(BagAction::Pack).unwrap();
    approach(&mut w);
    let source = enemy(&w);
    let body = w.attack_plan(source).unwrap();
    fell(&mut w, body);
    let load = |w: &World| {
        let bag = w.objects().bag;
        let tier = w.vitals().unwrap().burden_tier;
        (bag.weight_g, bag.max_weight_g, tier)
    };
    assert_eq!(load(&w), (kit_g, max_g, BurdenTier::Normal));
    assert_eq!(blocked(&w, source), None);
    let armor = row(&w, source, "scale_armor");
    loot(&mut w, source, armor, Take);
    assert_eq!(load(&w), (kit_g + armor_g, max_g, BurdenTier::Overburdened));
    w.save_with(&path, definitions).unwrap();
    let mut back = World::resume_with(&path, definitions).unwrap();
    for w in [&mut w, &mut back] {
        assert_eq!(load(w), (kit_g + armor_g, max_g, BurdenTier::Overburdened));
        let bag = w.objects().bag.items;
        let sword = bag.iter().find(|i| i.name == "未鑑定の剣").unwrap();
        w.bag_action(BagAction::IdentifyScroll(sword.observed_id))
            .unwrap();
        // Only the scroll's weight is gone.
        assert_eq!(
            load(w),
            (kit_g + armor_g - scroll_g, max_g, BurdenTier::Overburdened)
        );
    }
    assert_eq!(back.objects(), w.objects());
}

/// Straight onto the body: a full grid does not matter until something worn
/// has to go back into it.
#[test]
fn take_equip_is_all_or_nothing_and_needs_room_only_for_what_it_replaces() {
    let (mut w, first, source) = corpse("iron");
    let second = twin_of_the_fallen(&mut w, first);
    let other = handle(body_handle(&w, second).unwrap());
    limit(&mut w, 1, 1_000_000);
    let stone = row(&w, source, "whetstone");
    loot(&mut w, source, stone, Take);
    let (armor, sword) = (row(&w, source, "scale_armor"), row(&w, source, "sword"));
    denied(&mut w, source, LootAction::Row(armor, Take), NoSpace);
    loot(&mut w, source, armor, TakeEquip);
    loot(&mut w, source, sword, TakeEquip);
    let worn = w.combatants().remove(0);
    assert_eq!((&*worn.weapon, &*worn.armor), ("sword", "scale_armor"));
    let spear = row(&w, other, "spear");
    denied(&mut w, other, LootAction::Row(spear, TakeEquip), NoSpace);
    let armor_g = shipped::def_gear_weight(&OWN, "scale_armor", "iron");
    let sword_g = shipped::def_gear_weight(&OWN, "sword", "iron");
    let stone_g = shipped::def_item_weight(&OWN, "whetstone");
    let spear_g = shipped::def_gear_weight(&OWN, "spear", "iron");
    limit(&mut w, 4, armor_g + sword_g + stone_g + spear_g - 1);
    denied(&mut w, other, LootAction::Row(spear, TakeEquip), TooHeavy);
    limit(&mut w, 4, armor_g + sword_g + stone_g + spear_g);
    loot(&mut w, other, spear, TakeEquip);
    assert_eq!(w.combatants()[0].weapon, "spear");
    assert_eq!(
        carried(&w),
        [
            ("scale_armor".into(), 1, true),
            ("spear".into(), 1, true),
            ("sword".into(), 1, false),
            ("whetstone".into(), 1, false),
        ]
    );
    // Neither verb reaches a piece it makes no sense for.
    let salve = row(&w, source, "salve");
    denied(
        &mut w,
        source,
        LootAction::Row(salve, TakeEquip),
        Unavailable,
    );
    let vest = row(&w, other, "vest");
    denied(&mut w, other, LootAction::Row(vest, TakeUse), Unavailable);
}

/// Another fallen creature beside the first, with a spear and a vest.
fn twin_of_the_fallen(w: &mut World, first: PersistentId) -> PersistentId {
    let alive = clad_arena(|_| GRASS);
    let source = alive.individuals.creatures()[0];
    let parts = |w: &World, id| {
        let mut rows = w.individuals.projection().1;
        rows.find(|row| row.0 == id).unwrap().1
    };
    let mut body = parts(&alive, source);
    let mut worn = parts(&alive, body.fighter.as_ref().unwrap().armor.unwrap());
    body.sightings = Some(Default::default());
    let id = w.individuals.spawn_one(body);
    worn.carried_by = Some(CarriedBy(id, Placement::Worn(Slot::Body)));
    let armor = w.individuals.spawn_one(worn);
    w.individuals.fighter_mut(id).armor = Some(armor);
    w.individuals.remember_carried(id, armor);
    stock(w, id, gear("spear", "iron"), Placement::Worn(Slot::Hand));
    stock(w, id, gear("vest", "iron"), cell(0));
    let at = w.individuals.read_character(first, |p, _, _| p);
    place(w, id, offset(at, 200, 0), (0, 1000));
    fell(w, id);
    id
}

#[test]
fn take_use_spends_one_dose_of_the_row_and_only_when_it_helps() {
    let (mut w, _, source) = corpse("iron");
    let salve = row(&w, source, "salve");
    let before = brief(&w.query_loot(source).unwrap().items).len();
    denied(&mut w, source, LootAction::Row(salve, TakeUse), NoEffect);
    let actor = w.control.0;
    w.injure(actor, 5, &mut Vec::new());
    loot(&mut w, source, salve, TakeUse);
    assert_eq!(w.objects().combatants[0].health, Some((36, 36)));
    assert_eq!(carried(&w), [("salve".into(), 1, false)]);
    assert_eq!(w.query_loot(source).unwrap().items.len(), before - 1);
    denied(&mut w, source, LootAction::Row(salve, Take), Unavailable);
}

/// The body's distance decides, in both directions: its armor may have
/// fallen out of arm's reach, or within it while the body is not.
#[test]
fn only_a_visible_body_within_reach_opens() {
    let (mut w, body, source) = corpse("iron");
    let at = here(&w);
    let armor = row(&w, source, "scale_armor");
    for (y, ok) in [(-PICKUP_REACH, true), (-PICKUP_REACH - 1, false)] {
        place(&mut w, body, offset(at, 0, y), (0, 1000));
        assert_eq!(w.query_loot(source).is_ok(), ok, "{y}");
    }
    assert_eq!(w.query_loot(source), Err(OutOfReach));
    denied(&mut w, source, LootAction::TakeAll, OutOfReach);
    denied(&mut w, source, LootAction::Row(armor, Take), OutOfReach);
    for unknown in [armor, handle(9999)] {
        assert_eq!(w.query_loot(unknown), Err(Unavailable));
    }

    // It fell facing away: the armor lies beyond the body.
    let mut w = clad_arena(|_| GRASS);
    let body = w.individuals.creatures()[0];
    place(&mut w, body, offset(at, 0, -1000), (0, -1000));
    fell(&mut w, body);
    let source = handle(body_handle(&w, body).unwrap());
    let armor = row(&w, source, "scale_armor");
    assert_eq!(
        w.query(Query::PickUp(armor)),
        Err(Rejected::Pickup(PickupRefusal::OutOfReach))
    );
    loot(&mut w, source, armor, Take);

    // It fell facing the traveller, who reaches the armor but not the body.
    let mut w = clad_arena(|_| GRASS);
    let body = w.individuals.creatures()[0];
    place(&mut w, body, offset(at, 0, -1200), (0, 1000));
    let armor = w.individuals.fighter(body).unwrap().armor.unwrap();
    fell(&mut w, body);
    let source = handle(body_handle(&w, body).unwrap());
    assert_eq!(w.query_loot(source), Err(OutOfReach));
    let floor = handle(item_handle(&w, armor).unwrap());
    w.apply(Command::PickUp(floor)).unwrap();
    place(&mut w, body, offset(at, 0, -NEAR), (0, 1000));
    assert_eq!(
        w.query_loot(source),
        Ok(emptied()),
        "taken by the quick pickup"
    );
    denied(&mut w, source, LootAction::Row(floor, Take), Unavailable);
    assert!(w.individuals.shed_from(armor).is_none());
    rebuilds(&w, source);
}

/// Handles count upwards, so a number skipped from afar would already tell
/// how much a body holds. Nothing on it is noticed before it can be searched.
#[test]
fn a_distant_body_gives_no_handle_to_what_it_holds() {
    let mut w = clad_arena(|_| GRASS);
    let body = w.individuals.creatures()[0];
    outfit(&mut w, body, "iron");
    let at = here(&w);
    place(&mut w, body, offset(at, 0, -PICKUP_REACH - 1), (0, 1000));
    let next = |w: &World| {
        let high = |s: Option<&crate::explore::step::Sightings>| s?.records.keys().last().copied();
        w.individuals.read_observer(w.control.0, |s, _| high(s))
    };
    fell(&mut w, body);
    let armor = w.objects().items.last().unwrap().observed_id;
    assert_eq!(next(&w), Some(armor), "only the armor that fell in sight");
    place(&mut w, body, offset(at, 0, -PICKUP_REACH), (0, 1000));
    assert!(next(&w) > Some(armor), "the rest at arm's length");
}

/// Round the corner of a rock, close enough to touch but not to see.
#[test]
fn a_body_out_of_sight_does_not_open() {
    let mut w = clad_arena(|c| {
        if c == Cell::new(21, 20) {
            (Ground::Rock, None)
        } else {
            GRASS
        }
    });
    let body = w.individuals.creatures()[0];
    outfit(&mut w, body, "iron");
    let corner = Pos {
        x: 21 * UNITS_PER_TILE,
        y: 20 * UNITS_PER_TILE,
    };
    let (at, traveller) = (offset(corner, 300, -100), w.control.0);
    place(&mut w, body, at, (0, 1000));
    let seen = offset(corner, -100, -400);
    place(&mut w, traveller, seen, (0, 1000));
    fell(&mut w, body);
    let source = handle(body_handle(&w, body).unwrap());
    let held = row(&w, source, "sword");
    place(&mut w, traveller, offset(corner, -100, 300), (0, 1000));
    assert!(within(here(&w), at, PICKUP_REACH));
    assert_eq!(w.query_loot(source), Err(Unavailable));
    denied(&mut w, source, LootAction::TakeAll, Unavailable);
    denied(&mut w, source, LootAction::Row(held, Take), Unavailable);
    rebuilds(&w, source);
    place(&mut w, traveller, seen, (0, 1000));
    assert_eq!(row(&w, source, "sword"), held, "the same handle again");
}

#[test]
fn a_fallen_traveller_neither_looks_nor_takes() {
    let (mut w, _, source) = corpse("iron");
    let sword = row(&w, source, "sword");
    let actor = w.control.0;
    w.injure(actor, u32::MAX, &mut Vec::new());
    assert_eq!(w.query_loot(source), Err(LootRefusal::Fallen));
    assert_eq!(w.query_ground(), Err(LootRefusal::Fallen));
    for action in [LootAction::TakeAll, LootAction::Row(sword, Take)] {
        denied(&mut w, source, action, LootRefusal::Fallen);
    }
}

/// Names, stats and offers are those of the type until the piece is known. Its
/// weight alone is its own, in the row as in the taking.
#[test]
fn rows_tell_nothing_of_an_unknown_material_but_its_weight() {
    let (iron, _, a) = corpse("iron");
    let shown = iron.query_loot(a).unwrap();
    for material in circulating() {
        let (w, _, source) = corpse(&material);
        let told = w.query_loot(source).unwrap();
        let sword = told.items.iter().find(|r| r.item.slot == "hand").unwrap();
        let real = gear("sword", &material).weight_g();
        assert_eq!(sword.item.weight_g, real, "{material}");
        let same = shipped::unweighed_loot(shown.clone());
        assert_eq!(shipped::unweighed_loot(told), same, "{material}");
    }
    let (mut dense, _, b) = corpse("gold");
    let rows = shown.items;
    let sword = rows.iter().find(|r| r.item.slot == "hand").unwrap();
    assert_eq!(sword.item.name, "未鑑定の剣");
    let iron_sword_g = shipped::def_gear_weight(&OWN, "sword", "iron");
    let gold_sword_g = shipped::def_gear_weight(&OWN, "sword", "gold");
    assert_eq!(
        (sword.item.weight_g, sword.item.identified),
        (iron_sword_g, false)
    );
    assert_eq!(
        (sword.item.x, sword.item.y, sword.item.equipped),
        (-1, -1, false)
    );
    assert!(rows.iter().all(|r| r.item.actions.is_empty()));
    let salve = rows.iter().find(|r| r.item.slot.is_empty()).unwrap();
    assert_eq!(salve.actions, [Take, TakeUse]);
    let id = sword.item.observed_id;
    limit(&mut dense, 32, iron_sword_g);
    denied(&mut dense, b, LootAction::Row(id, Take), TooHeavy);
    denied(&mut dense, b, LootAction::Row(id, TakeEquip), TooHeavy);
    limit(&mut dense, 32, gold_sword_g);
    loot(&mut dense, b, id, Take);
}

/// Leave some below ground, go up, save to disk, resume, come back: the same
/// body under the same handle with exactly what was left.
#[test]
fn what_is_left_survives_the_stairs_and_the_disk() {
    let definitions = Definitions {
        content: Some(&CLAD),
        appraisal: Some(APPRAISAL),
        combat: Some(RULES),
        vitals: Some(VITALS),
        dungeons: Some(Dungeons::built_in()),
    };
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    let reopen = |w: &World| {
        w.save_with(&path, definitions).unwrap();
        let back = World::resume_with(&path, definitions).unwrap();
        assert_eq!(back.objects(), w.objects());
        back
    };
    let mut w = expedition_of(&CLAD);
    let gate = gate(&w);
    walk(&mut w, gate);
    w.apply(Command::UseStairs).unwrap();
    w.met_below();
    approach(&mut w);
    let source = enemy(&w);
    let body = w.attack_plan(source).unwrap();
    outfit(&mut w, body, "mithril");
    fell(&mut w, body);
    let spot = here(&w);
    let sword = row(&w, source, "sword");
    loot(&mut w, source, sword, TakeEquip);
    let left = w.query_loot(source).unwrap().items;
    assert_eq!(
        brief(&left),
        [("salve", 2), ("whetstone", 1), ("scale_armor", 1)]
    );
    w = reopen(&w);
    assert_eq!(w.query_loot(source).unwrap().items, left);
    let stairs = w.return_stair().unwrap();
    walk(&mut w, stairs);
    w.apply(Command::UseStairs).unwrap();
    assert_eq!(w.query_loot(source), Err(Unavailable), "another floor");
    denied(&mut w, source, LootAction::TakeAll, Unavailable);
    w = reopen(&w);
    w.apply(Command::UseStairs).unwrap();
    w = reopen(&w);
    walk(&mut w, spot);
    assert_eq!(w.query_loot(source).unwrap().items, left);
    w.loot_action(source, LootAction::TakeAll).unwrap();
    w = reopen(&w);
    assert_eq!(w.query_loot(source), Ok(emptied()), "nothing comes back");
    assert_eq!(w.combatants()[0].weapon, "sword");
}

#[test]
fn only_a_whole_command_parses() {
    let id = handle(3);
    for (raw, code, x, y, expected) in [
        (3, "take", -1, -1, Some(LootAction::Row(id, Take))),
        (
            3,
            "take_equip",
            -1,
            -1,
            Some(LootAction::Row(id, TakeEquip)),
        ),
        (3, "take_use", -1, -1, Some(LootAction::Row(id, TakeUse))),
        (0, "take_all", -1, -1, Some(LootAction::TakeAll)),
        (3, "take", 7, 3, Some(LootAction::TakeTo(id, 7, 3))),
        (3, "take_all", -1, -1, None),
        (0, "take", -1, -1, None),
        (-1, "take", -1, -1, None),
        (1 << 32, "take", -1, -1, None),
        (3, "equip", -1, -1, None),
        (3, "", -1, -1, None),
        (3, "take ", -1, -1, None),
        // Only take names a cell, and a cell must fit a u8.
        (3, "take_equip", 0, 0, None),
        (3, "take_use", 0, 0, None),
        (0, "take_all", 0, 0, None),
        (3, "take", -1, 0, None),
        (3, "take", 256, 0, None),
    ] {
        assert_eq!(
            LootAction::parse(raw, code, x, y),
            expected,
            "{raw} {code:?} {x} {y}"
        );
    }
}

/// A chosen cell takes the whole row at once, or nothing changes.
#[test]
fn a_row_goes_to_the_chosen_cell_whole_or_not_at_all() {
    let (mut w, _, source) = corpse("iron");
    let cells = |w: &World| {
        let mut rows: Vec<_> = (w.objects().bag.items.into_iter())
            .map(|i| (i.appearance, i.count, i.x, i.y))
            .collect();
        rows.sort();
        rows
    };
    let salve = row(&w, source, "salve");
    let sword = row(&w, source, "sword");
    let stone = row(&w, source, "whetstone");
    for (x, y) in [(8, 0), (0, 4), (7, 255)] {
        denied(&mut w, source, LootAction::TakeTo(salve, x, y), NoSpace);
    }
    // The sword is longer than the cells left below the third row.
    denied(&mut w, source, LootAction::TakeTo(sword, 0, 3), NoSpace);
    w.loot_action(source, LootAction::TakeTo(salve, 5, 1))
        .unwrap();
    rebuilds(&w, source);
    assert_eq!(cells(&w), [("salve".into(), 2, 5, 1)]);
    // Onto something else, and gone from the body.
    denied(&mut w, source, LootAction::TakeTo(stone, 5, 1), NoSpace);
    denied(&mut w, source, LootAction::TakeTo(salve, 0, 0), Unavailable);
    limit(&mut w, 32, 1000);
    denied(&mut w, source, LootAction::TakeTo(sword, 0, 0), TooHeavy);
}

/// Off `source` into an empty bag, by itself and to every cell. `row` is all of what lies there.
pub(super) fn goes_in(w: &World, source: ObservedId, id: ObservedId, item: &Item, cells: (u8, u8)) {
    let mut by_itself = w.clone();
    by_itself
        .loot_action(source, LootAction::Row(id, Take))
        .unwrap();
    holds_only(&by_itself, id, item, cells, None);
    let [free, not] = cells_for(cells);
    for (x, y) in free {
        let mut w = w.clone();
        w.loot_action(source, LootAction::TakeTo(id, x, y)).unwrap();
        holds_only(&w, id, item, cells, Some((x, y)));
    }
    for (x, y) in not {
        denied(
            &mut w.clone(),
            source,
            LootAction::TakeTo(id, x, y),
            NoSpace,
        );
    }
}

#[test]
fn whatever_an_empty_bag_holds_goes_into_it_off_a_body() {
    let mut bare = clad_arena(|_| GRASS);
    let body = bare.individuals.creatures()[0];
    let at = offset(here(&bare), 0, -NEAR);
    place(&mut bare, body, at, (0, 1000));
    fell(&mut bare, body);
    let source = handle(body_handle(&bare, body).unwrap());
    limit(&mut bare, 32, 29_000);
    for (item, cells) in every_shape() {
        let mut w = bare.clone();
        stock(&mut w, body, item.clone(), Placement::Worn(Slot::Hand));
        w.refresh_objects();
        let id = row(&w, source, "spear");
        goes_in(&w, source, id, &item, cells);
    }
}

/// The two salves do not fit onto a stack one short of full, and neither goes
/// to the free cells beside it instead.
#[test]
fn a_row_too_large_for_the_chosen_stack_leaves_none_of_it_elsewhere() {
    let (mut w, _, source) = corpse("iron");
    let traveller = w.control.0;
    limit(&mut w, 32, 29_000);
    let most = supply("salve").stack_limit();
    for _ in 1..most {
        stock(&mut w, traveller, supply("salve"), cell(0));
    }
    w.refresh_objects();
    let salve = row(&w, source, "salve");
    denied(&mut w, source, LootAction::TakeTo(salve, 0, 0), NoSpace);
    let doses: Vec<_> = carried(&w).into_iter().map(|(_, count, _)| count).collect();
    assert_eq!(doses, [most - 1]);
    w.loot_action(source, LootAction::TakeTo(salve, 1, 0))
        .unwrap();
    rebuilds(&w, source);
}

/// A body's rows name a supply's kind exactly as the bag row would: labelled
/// supplies by their look, gear and anything unlabelled not at all. Taken,
/// a supply keeps its key, so a quick slot waiting for that kind takes it.
#[test]
fn a_body_names_supplies_as_the_bag_does_and_hides_what_is_unlabelled() {
    let mut w = clad_arena(|_| GRASS);
    let body = w.individuals.creatures()[0];
    outfit(&mut w, body, "iron");
    let unlabelled = crate::explore::catalog(&OWN).supply("whetstone").unwrap();
    stock(&mut w, body, unlabelled, cell(3));
    let at = offset(here(&w), 0, -NEAR);
    place(&mut w, body, at, (0, 1000));
    fell(&mut w, body);
    let source = handle(body_handle(&w, body).unwrap());
    let keys = |w: &World| -> Vec<(String, Option<String>)> {
        let mut rows: Vec<_> = w
            .query_loot(source)
            .unwrap()
            .items
            .into_iter()
            .map(|r| (r.item.appearance, r.item.refill_key))
            .collect();
        rows.sort();
        rows
    };
    let some = |key: &str| Some(key.to_string());
    assert_eq!(
        keys(&w),
        [
            ("salve".into(), some("salve")),
            ("scale_armor".into(), None),
            ("sword".into(), None),
            ("whetstone".into(), None),
            ("whetstone".into(), some("whetstone")),
        ]
    );
    let salve = row(&w, source, "salve");
    loot(&mut w, source, salve, Take);
    let bag = w.objects().bag.items;
    assert_eq!(bag.len(), 1);
    assert_eq!(
        (bag[0].count, bag[0].refill_key.as_deref()),
        (2, Some("salve"))
    );
}
