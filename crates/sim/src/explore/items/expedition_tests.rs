use super::*;
use crate::explore::ItemAction::{
    Drop as Drop_, Equip as Equip_, Identify as Identify_, IdentifyScroll as IdentifyScroll_,
    Move as Move_, Repair as Repair_, Rotate as Rotate_, Use as Use_,
};
use crate::explore::{
    BagAction::*,
    BagRefusal::*,
    CarriedItem, Change, Content, Durability, Kind, ObservedId, Query, RegionInput,
    appraisal::{AppraisalRules, KnowledgeSource},
    catalog,
    items::shipped::{
        OWN, RARE, cached, circulating, def_gear_weight, def_hardness, def_item_weight,
        def_plate_depth, def_weapon_strike, edited, kitted, stocked, unweighed,
    },
    supply_name,
};
use goccha_items::{ARM, GearStats};

use crate::explore::definitions::{Value, departure::Good, json, to_value};

mod ground_tests;

fn rules() -> String {
    std::fs::read_to_string(
        std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../content/knowledge/appraisal.tsv"),
    )
    .unwrap()
}

fn region() -> RegionInput {
    RegionInput::from_seed(7, SurfaceTuning::for_radius(64))
}
fn camp() -> World {
    World::prepared(7, &region(), &RARE, &rules()).unwrap()
}

fn take(world: &mut World, name: &str) -> ObservedId {
    let id = world
        .objects()
        .items
        .iter()
        .find(|i| i.name == name)
        .unwrap()
        .observed_id;
    assert_eq!(world.query(Query::PickUp(id)), Ok(()));
    world.apply(Command::PickUp(id)).unwrap();
    id
}

fn row(w: &World, id: ObservedId) -> Option<CarriedItem> {
    w.objects()
        .bag
        .items
        .into_iter()
        .find(|r| r.observed_id == id)
}

fn rejected(w: &mut World, action: crate::explore::BagAction, reason: crate::explore::BagRefusal) {
    let before = w.clone();
    assert_eq!(w.bag_action(action), Err(reason));
    assert_eq!(*w, before);
}

#[test]
fn same_beetle_different_weapon_window_and_armor_without_stacking() {
    let mut w = camp();
    let sword = take(&mut w, "鉄製の剣");
    let spear = take(&mut w, "鉄製の槍");
    // The departure cache is unlabelled: its material is not on the ground.
    let rare = take(&mut w, "未鑑定の剣");
    let vest = take(&mut w, "鉄製の胸当て");
    let mail = take(&mut w, "鉄製の鱗鎧");
    let weight = w.objects().bag.weight_g;
    let mithril_sword_g = def_gear_weight(&RARE, "sword", "mithril");
    assert_eq!(row(&w, rare).unwrap().weight_g, mithril_sword_g);
    // Compare the two actual profiles against the same target position.
    // Hit resolution belongs to the combat system.
    let gap = 2000;
    let identity = |w: &World| {
        w.individuals
            .read_observer(w.control.0, |s, _| s.unwrap().records[&sword].target)
    };
    let original = identity(&w);
    assert_eq!(w.equipment(), Default::default());
    w.bag_action(Equip(sword)).unwrap();
    w.bag_action(Equip(vest)).unwrap();
    let numbers = |w: &World| {
        let worn = w.equipment();
        let (strike, plate) = (worn.strike.unwrap(), worn.plate.unwrap());
        let times = (strike.windup, strike.recovery);
        (strike.force, strike.reach, times, plate.depth)
    };
    let (sw_f, sw_r, sw_t) = def_weapon_strike(&RARE, "sword", "iron");
    let (sp_f, sp_r, sp_t) = def_weapon_strike(&RARE, "spear", "iron");
    let (ra_f, ra_r, ra_t) = def_weapon_strike(&RARE, "sword", "mithril");
    let vest_depth = def_plate_depth(&RARE, "vest");
    let mail_depth = def_plate_depth(&RARE, "scale_armor");
    let first = numbers(&w);
    assert_eq!(first, (sw_f, sw_r, sw_t, vest_depth));
    rejected(&mut w, Equip(sword), Unavailable);
    w.bag_action(Equip(spear)).unwrap();
    w.bag_action(Equip(mail)).unwrap();
    let second = numbers(&w);
    assert_eq!(second, (sp_f, sp_r, sp_t, mail_depth));
    assert!(first.1 < gap && second.1 >= gap);
    w.bag_action(Equip(rare)).unwrap();
    // 1.3 times the force of iron, and 0.6 of its weight to swing.
    assert_eq!(numbers(&w), (ra_f, ra_r, ra_t, mail_depth));
    assert_eq!(w.equipment().weapon, "sword");
    // Equipping revealed it to this observer only after the move was accepted.
    let shown = row(&w, rare).unwrap();
    assert_eq!(
        (shown.name.as_str(), shown.weight_g),
        ("ミスリル製の剣", mithril_sword_g)
    );
    assert_eq!(
        w.appraisal(rare).unwrap().source,
        Some(KnowledgeSource::Equip)
    );
    assert_eq!(w.objects().bag.weight_g, weight, "it was felt all along");
    w.bag_action(Equip(sword)).unwrap();
    assert_eq!(identity(&w), original);
    assert_eq!(numbers(&w), (first.0, first.1, first.2, second.3));
    assert_eq!(w.objects().bag.weight_g, weight);
    let mut fresh = w.save_state().rebuild().unwrap();
    assert_eq!(fresh, w);
    assert_eq!(fresh.equipment(), w.equipment());
    fresh.bag_action(Unequip(sword)).unwrap();
    fresh.bag_action(Unequip(mail)).unwrap();
    assert_eq!(fresh.equipment(), Default::default());
    assert_eq!(fresh.objects().bag.weight_g, weight);
    rejected(&mut fresh, Unequip(sword), Unavailable);
}

/// Points of durability left, of 40 or whatever the row has as its whole.
fn left(row: &CarriedItem) -> Option<u32> {
    row.durability.map(|d| d.points()[0])
}

#[test]
fn one_charge_per_repair_stale_handles_and_rejected_use_change_nothing() {
    let mut w = camp();
    let sword = take(&mut w, "鉄製の剣");
    let stone = take(&mut w, "砥石");
    let second = take(&mut w, "砥石");
    let salve = take(&mut w, "薬草軟膏");
    rejected(&mut w, Use(stone), NoEffect);
    rejected(&mut w, Use(salve), NoEffect);
    rejected(&mut w, Use(sword), Unavailable);
    rejected(&mut w, Equip(stone), Unavailable);
    rejected(&mut w, Use(second), Unavailable);
    w.bag_action(Equip(sword)).unwrap();
    let before = w.objects().bag;
    assert_eq!(
        (
            before.used_slots,
            before.items[1].count,
            before.items[1].weight_g
        ),
        (2, 2, 300)
    );
    assert_eq!(left(&before.items[0]), Some(28));
    w.bag_action(Use(stone)).unwrap();
    let after = w.objects().bag;
    assert_eq!(after.items[1].observed_id, stone);
    assert_eq!(
        (after.used_slots, after.items[1].count, after.weight_g),
        (2, 1, before.weight_g - 150)
    );
    assert_eq!(left(&after.items[0]), Some(36));
    let mut resumed = w.save_state().rebuild().unwrap();
    for world in [&mut w, &mut resumed] {
        world.bag_action(Use(stone)).unwrap();
        let end = world.objects().bag;
        assert_eq!((end.used_slots, end.weight_g), (1, before.weight_g - 300));
        assert_eq!(left(&end.items[0]), Some(40));
        rejected(world, Use(stone), Unavailable);
    }
    assert_eq!(resumed, w);
}

/// A kit mends any one known piece to three quarters, worn or in the bag, broken or not, and only
/// a piece that is below that.
#[test]
fn a_kit_mends_one_chosen_piece_to_three_quarters() {
    let mut w = World::prepared(7, &region(), &kitted(3), &rules()).unwrap();
    let [sword, vest, spear, rare, stone] =
        ["鉄製の剣", "鉄製の胸当て", "鉄製の槍", "未鑑定の剣", "砥石"]
            .map(|name| take(&mut w, name));
    let offered = |w: &World, id| row(w, id).unwrap().actions.contains(&Repair_);
    let known = [sword, vest, spear];
    assert!(known.iter().all(|&id| !offered(&w, id)), "there is no kit");
    rejected(&mut w, Repair(sword), NoKit);
    let kit = take(&mut w, "修理キット");
    take(&mut w, "修理キット");
    let shown = row(&w, kit).unwrap();
    assert_eq!((shown.count, shown.weight_g), (2, 1000));
    assert_eq!(shown.description, "選んだ装備一つの耐久を 75% まで直す");
    assert!(!shown.actions.contains(&Use_), "it needs a piece to mend");
    rejected(&mut w, Use(kit), Unavailable);

    // The vest and the spear are whole, the other sword is not known, the stone is not gear.
    assert_eq!(known.map(|id| offered(&w, id)), [true, false, false]);
    assert!(!offered(&w, rare) && row(&w, rare).unwrap().durability.is_none());
    for (id, why) in [
        (vest, NoEffect),
        (spear, NoEffect),
        (rare, Unavailable),
        (stone, Unavailable),
        (kit, Unavailable),
    ] {
        rejected(&mut w, Repair(id), why);
    }

    w.bag_action(Equip(vest)).unwrap();
    let actor = w.control.0;
    let broken = w.individuals.held_target(actor, vest).unwrap();
    w.individuals.wear_item(broken, u32::MAX);
    assert_eq!(left(&row(&w, vest).unwrap()), Some(0));
    assert_eq!(w.equipment().plate, None);
    let plate = |thickness, hardness| {
        Some(GearStats::Armor {
            thickness,
            hardness,
        })
    };
    assert_eq!(gear_stats(&w, vest), plate(0, 0));
    let weight = w.objects().bag.weight_g;
    w.bag_action(Repair(vest)).unwrap();
    // 75% of 35 is 26 and a quarter: a point begun is shown as a whole one.
    assert_eq!(left(&row(&w, vest).unwrap()), Some(27));
    let vest_depth = def_plate_depth(&OWN, "vest");
    let iron_hard = def_hardness(&OWN, "iron");
    assert_eq!(w.equipment().plate.unwrap().depth, vest_depth);
    assert_eq!(gear_stats(&w, vest), plate(vest_depth, iron_hard));
    assert_eq!(w.objects().bag.weight_g, weight - 500);
    assert_eq!(row(&w, kit).unwrap().count, 1);
    rejected(&mut w, Repair(vest), NoEffect);

    // In the bag: the sword, from 28 to 30 of 40.
    let mut resumed = w.save_state().rebuild().unwrap();
    for w in [&mut w, &mut resumed] {
        w.bag_action(Repair(sword)).unwrap();
        assert_eq!(left(&row(w, sword).unwrap()), Some(30));
        assert!(row(w, kit).is_none(), "the last one is spent");
        rejected(w, Repair(sword), NoKit);
    }
    assert_eq!(resumed, w);
}

#[test]
fn layout_is_atomic_and_observer_local() {
    let mut w = camp();
    let sword = take(&mut w, "鉄製の剣");
    let spear = take(&mut w, "鉄製の槍");
    w.bag_action(Move(spear, 1, 0)).unwrap();
    rejected(&mut w, Rotate(sword), NoSpace);
    rejected(&mut w, Move(spear, 255, 0), NoSpace);
    w.bag_action(Move(spear, 3, 3)).unwrap();
    w.bag_action(Rotate(sword)).unwrap();
    let bag = w.objects().bag;
    assert_eq!(
        (bag.items[0].width, bag.items[0].height, bag.used_slots),
        (3, 1, 8)
    );
    rejected(&mut w, Move(sword, 6, 0), NoSpace);
    w.bag_action(SortWeight).unwrap();
    assert_eq!(w.objects().bag.items[1].x, 0);
    w.bag_action(Pack).unwrap();
    assert_eq!(w, w.save_state().rebuild().unwrap());
    let resident = w.individuals.residents()[0];
    w.control = Control(resident);
    assert!(w.objects().bag.items.is_empty());
    rejected(&mut w, Equip(sword), Unavailable);
}

#[test]
fn tuning_is_runtime_data_and_unknown_loot_never_exposes_its_material() {
    let other = [
        ("/kind/weapon/strikes_at_units", 247),
        ("/kind/weapon/reach_units", 1610),
    ];
    let other = edited(&OWN, Kind::Item, Some("sword"), other);
    let mut w = World::prepared(7, &region(), &other, &rules()).unwrap();
    let sword = take(&mut w, "鉄製の剣");
    w.bag_action(Equip(sword)).unwrap();
    let strike = w.equipment().strike.unwrap();
    let (expected_force, expected_reach, _) = def_weapon_strike(&other, "sword", "iron");
    assert_eq!(
        (strike.force, strike.reach),
        (expected_force, expected_reach)
    );
    let catalog = catalog(&OWN);
    let loot = catalog.equipment("sword", "adamantite").unwrap();
    let at = w.observe().player.position;
    crate::explore::step::populate(
        &mut w.individuals,
        &w.area,
        w.tuning,
        [(1, (at, loot))].into(),
        Default::default(),
    );
    w.refresh_objects();
    let id = take(&mut w, "未鑑定の剣");
    let bag = w.objects().bag;
    let row = bag.items.iter().find(|r| r.observed_id == id).unwrap();
    assert!(!row.identified && row.description.starts_with("未鑑定："));
    assert_eq!(
        (row.name.as_str(), row.appearance.as_str()),
        ("未鑑定の剣", "sword")
    );
    assert!(World::prepared(7, &region(), &OWN, &rules().replace("focus", "x")).is_none());
}

/// A slot refills by this key alone, so it may say nothing the row does not.
#[test]
fn only_labelled_supplies_have_a_refill_key_and_it_is_their_look() {
    let key = |w: &World, id| row(w, id).unwrap().refill_key;
    for material in circulating() {
        let text = cached(&OWN, &material);
        let mut w = World::prepared(7, &region(), &text, &rules()).unwrap();
        let mut gear = Vec::new();
        for name in ["鉄製の剣", "未鑑定の剣", "石材"] {
            let id = take(&mut w, name);
            assert_eq!(key(&w, id), None, "{name} of {material}");
            gear.push(id);
        }
        for (name, kind) in [
            ("砥石", "whetstone"),
            ("薬草軟膏", "salve"),
            ("鑑定の巻物", "scroll_identify"),
            ("携帯食", "travel_ration"),
        ] {
            let id = take(&mut w, name);
            let shown = row(&w, id).unwrap();
            assert_eq!(shown.refill_key.as_deref(), Some(kind));
            assert_eq!(shown.appearance, kind);
            assert_eq!(
                supply_name(&text, kind).as_deref(),
                Some(shown.name.as_str())
            );
        }
        // Knowing a piece makes it no more like another.
        w.bag_action(Equip(gear[1])).unwrap();
        assert!(row(&w, gear[1]).unwrap().identified);
        assert_eq!(key(&w, gear[1]), None);
    }
    for other in ["sword", "stone_chunk", "iron", ""] {
        assert_eq!(supply_name(&OWN, other), None);
    }
}

/// The last piece takes its handle along, and the next of the kind has a new
/// one under the same key, in whatever order the bag is kept.
#[test]
fn the_next_of_a_used_up_kind_has_the_same_key_and_another_handle() {
    let mut w = camp();
    let sword = take(&mut w, "鉄製の剣");
    w.bag_action(Equip(sword)).unwrap();
    let first = take(&mut w, "砥石");
    let kind = row(&w, first).unwrap().refill_key;
    assert!(kind.is_some());
    w.bag_action(Use(first)).unwrap();
    assert!(row(&w, first).is_none());
    rejected(&mut w, Use(first), Unavailable);
    take(&mut w, "鉄製の鱗鎧");
    let of_kind = |w: &World| {
        let rows = w.objects().bag.items;
        rows.into_iter()
            .filter(|r| r.refill_key == kind)
            .map(|r| (r.observed_id, r.count))
            .collect::<Vec<_>>()
    };
    assert!(of_kind(&w).is_empty());
    let next = take(&mut w, "砥石");
    assert_ne!(next, first);
    for action in [Pack, SortWeight] {
        w.bag_action(action).unwrap();
        assert_eq!(of_kind(&w), [(next, 1)]);
    }
}

/// An unknown piece weighs what it weighs, in its row, in the total and when
/// sorted by weight. Whatever else is shown is the same in every material, so
/// two materials of one weight cannot be told apart at all.
#[test]
fn unknown_material_shows_in_nothing_but_its_weight() {
    let observe = |material: &str| {
        let text = cached(&OWN, material);
        let mut w = World::prepared(7, &region(), &text, &rules()).unwrap();
        let ground = w.objects().items;
        let sword = take(&mut w, "未鑑定の剣");
        take(&mut w, "鉄製の槍");
        take(&mut w, "鑑定の巻物");
        let stone = take(&mut w, "砥石");
        take(&mut w, "砥石");
        w.bag_action(SortWeight).unwrap();
        let sorted = w.objects();
        assert_eq!(w.save_state().rebuild().unwrap().objects(), sorted);
        w.bag_action(Pack).unwrap();
        let packed = w.objects();
        let stack = row(&w, stone).unwrap();
        assert_eq!((stack.count, stack.weight_g), (2, 300));
        assert_eq!(w.save_state().rebuild().unwrap().objects(), packed);
        (ground, packed, sorted, row(&w, sword).unwrap().weight_g)
    };
    let a = observe("iron");
    let catalog = catalog(&OWN);
    let mut by_weight = std::collections::BTreeMap::new();
    let materials = circulating();
    let sword_base_g = def_item_weight(&OWN, "sword");
    let spear_iron_g = def_gear_weight(&OWN, "spear", "iron");
    let scroll_g = def_item_weight(&OWN, "scroll_identify");
    let whetstones_g = def_item_weight(&OWN, "whetstone") * 2;
    for id in &materials {
        let (ground, packed, sorted, weight) = observe(id);
        let ratio = catalog.material(id).unwrap().weight.get();
        assert_eq!(
            weight,
            (u64::from(sword_base_g) * u64::from(ratio) / 1000).max(1) as u32,
            "{id}"
        );
        assert_eq!(
            packed.bag.weight_g,
            weight + spear_iron_g + scroll_g + whetstones_g,
            "{id}"
        );
        assert_eq!(ground, a.0, "{id}");
        assert_eq!(unweighed(packed), unweighed(a.1.clone()), "{id}");
        let alike = by_weight.entry(weight).or_insert_with(|| sorted.clone());
        assert_eq!(sorted, *alike, "{id}");
    }
    assert!(by_weight.len() > 5 && by_weight.len() < materials.len());
    let row =
        a.1.bag
            .items
            .iter()
            .find(|r| r.name == "未鑑定の剣")
            .unwrap();
    assert_eq!(
        row.actions,
        [Equip_, Identify_, IdentifyScroll_, Move_, Rotate_, Drop_]
    );
    let keys: Vec<_> =
        a.0.iter()
            .map(|i| (i.name.as_str(), i.appearance.as_str()))
            .collect();
    // A plain find hides nothing: never tagged unidentified in the bag.
    let mut w = camp();
    let stone = take(&mut w, "石材");
    let plain = self::row(&w, stone).unwrap();
    assert!(plain.identified, "{plain:?}");
    assert_eq!(
        (plain.name.as_str(), plain.appearance.as_str()),
        ("石材", "stone_chunk")
    );
    for expected in [
        ("鉄製の剣", "sword"),
        ("未鑑定の剣", "sword"),
        ("砥石", "whetstone"),
        ("鑑定の巻物", "scroll_identify"),
        ("石材", "stone_chunk"),
    ] {
        assert!(keys.contains(&expected), "{expected:?} in {keys:?}");
    }
}

#[test]
fn a_full_bag_can_take_another_dose_but_cannot_remove_worn_gear() {
    let heal = json!({"heal": {"hp_points": 1}});
    let text = stocked(&OWN, "whetstone", 3);
    let text = with_supply(&text, "seed", "種", 1, heal, 31);
    let mut w = World::prepared(7, &region(), &text, &rules()).unwrap();
    let sword = take(&mut w, "鉄製の剣");
    w.bag_action(Equip(sword)).unwrap();
    let stone = take(&mut w, "砥石");
    for _ in 0..31 {
        take(&mut w, "種");
    }
    assert_eq!(w.objects().bag.used_slots, 32);
    take(&mut w, "砥石");
    take(&mut w, "砥石");
    rejected(&mut w, Unequip(sword), NoSpace);
    w.bag_action(Use(stone)).unwrap();
    w.bag_action(Use(stone)).unwrap();
    rejected(&mut w, Use(stone), NoEffect);
    assert_eq!(w.objects().bag.items[1].count, 1);
}

#[test]
fn a_scroll_reveals_one_piece_and_every_refusal_spends_nothing() {
    let text = stocked(&RARE, "scroll_identify", 2);
    let mut w = World::prepared(7, &region(), &text, &rules()).unwrap();
    let sword = take(&mut w, "鉄製の剣");
    let rare = take(&mut w, "未鑑定の剣");
    rejected(&mut w, IdentifyScroll(rare), NoScroll);
    let scroll = take(&mut w, "鑑定の巻物");
    take(&mut w, "鑑定の巻物");
    rejected(&mut w, IdentifyScroll(sword), Known);
    rejected(&mut w, Identify(sword), Known);
    rejected(&mut w, IdentifyScroll(scroll), Unavailable);
    rejected(&mut w, Use(scroll), Unavailable);
    let mithril_sword_g = def_gear_weight(&RARE, "sword", "mithril");
    let (ra_f, _, _) = def_weapon_strike(&RARE, "sword", "mithril");
    let mithril_hard = def_hardness(&RARE, "mithril");
    let before = row(&w, rare).unwrap();
    assert!(!before.identified);
    assert_eq!(
        (before.name.as_str(), before.weight_g),
        ("未鑑定の剣", mithril_sword_g)
    );
    assert_eq!(row(&w, scroll).unwrap().count, 2);
    let total = w.objects().bag.weight_g;
    w.bag_action(IdentifyScroll(rare)).unwrap();
    let after = row(&w, rare).unwrap();
    let expected_desc = format!("勢い {}　硬さ {}", ARM + ra_f / 100, mithril_hard);
    assert!(after.identified && after.description.contains(&expected_desc));
    assert_eq!(
        (after.name.as_str(), after.weight_g),
        ("ミスリル製の剣", mithril_sword_g)
    );
    assert!(!after.actions.contains(&IdentifyScroll_));
    assert_eq!(row(&w, scroll).unwrap().count, 1);
    assert_eq!(w.objects().bag.weight_g, total - 100);
    assert_eq!(
        w.appraisal(rare).unwrap().source,
        Some(KnowledgeSource::Scroll)
    );
    // Known now: neither a second scroll nor a roll is spent.
    rejected(&mut w, IdentifyScroll(rare), Known);
    rejected(&mut w, Identify(rare), Known);
    assert_eq!(w.save_state().rebuild().unwrap(), w);
}

#[test]
fn a_failed_self_appraisal_is_accepted_and_a_scroll_still_works_during_the_wait() {
    let never = rules().replace("5\t95", "0\t0");
    let mut w = World::prepared(7, &region(), &OWN, &never).unwrap();
    let rare = take(&mut w, "未鑑定の剣");
    let scroll = take(&mut w, "鑑定の巻物");
    let retry = w.observe().tick + 1920;
    w.bag_action(Identify(rare)).unwrap();
    let waiting = row(&w, rare).unwrap();
    assert!(!waiting.identified);
    assert_eq!(waiting.retry_tick, Some(retry));
    assert_eq!(
        waiting.actions,
        [Equip_, IdentifyScroll_, Move_, Rotate_, Drop_]
    );
    rejected(&mut w, Identify(rare), Cooldown(retry));
    w.bag_action(IdentifyScroll(rare)).unwrap();
    let known = row(&w, rare).unwrap();
    assert!(known.identified && known.retry_tick.is_none());
    assert!(row(&w, scroll).is_none());

    let always = rules().replace("5\t95", "100\t100");
    let mut w = World::prepared(7, &region(), &OWN, &always).unwrap();
    let rare = take(&mut w, "未鑑定の剣");
    let scroll = take(&mut w, "鑑定の巻物");
    w.bag_action(Identify(rare)).unwrap();
    assert!(row(&w, rare).unwrap().identified);
    assert_eq!(
        w.appraisal(rare).unwrap().source,
        Some(KnowledgeSource::Skill)
    );
    assert_eq!(row(&w, scroll).unwrap().count, 1);
}

fn always_succeeds() -> String {
    rules().replace("5\t95", "100\t100")
}

/// A new game whose self-appraisals always succeed, with a second person who
/// can appraise standing on the traveller's spot.
fn beside_another_appraiser(items: &Content) -> (World, crate::explore::identity::PersistentId) {
    let always = always_succeeds();
    let mut w = World::prepared(7, &region(), items, &always).unwrap();
    let at = w.observe().player.position;
    crate::explore::step::populate(
        &mut w.individuals,
        &w.area,
        w.tuning,
        Default::default(),
        [(
            1,
            (
                at,
                crate::explore::residents::placed(&crate::explore::fixture::resident(
                    1,
                    (0, 0),
                    "旅人",
                )),
            ),
        )]
        .into(),
    );
    w.refresh_objects();
    let mut w = w
        .with_appraisal(AppraisalRules::parse(&always).unwrap())
        .unwrap();
    let other = w
        .individuals
        .residents()
        .into_iter()
        .find(|&id| w.individuals.read_character(id, |p, _, _| p) == at)
        .unwrap();
    w.individuals.able_as(other, "grown", items);
    (w, other)
}

#[test]
fn each_holder_sees_the_same_piece_through_their_own_knowledge() {
    let (mut w, traveller) = beside_another_appraiser(&RARE);
    let first = w.control;
    let mithril_sword_g = def_gear_weight(&RARE, "sword", "mithril");
    let rare = take(&mut w, "未鑑定の剣");
    w.bag_action(Identify(rare)).unwrap();
    let mine = row(&w, rare).unwrap();
    assert_eq!(
        (mine.name.as_str(), mine.weight_g),
        ("ミスリル製の剣", mithril_sword_g)
    );
    let target = w.individuals.held_target(first.0, rare).unwrap();
    w.individuals.drop_for_appraisal_test(first.0, target);
    w.refresh_objects();
    w.control = Control(traveller);
    let theirs = take(&mut w, "未鑑定の剣");
    let shown = row(&w, theirs).unwrap();
    assert!(!shown.identified);
    assert_eq!(
        (shown.name.as_str(), shown.weight_g),
        ("未鑑定の剣", mithril_sword_g)
    );
    assert_eq!(w.objects().bag.weight_g, mithril_sword_g);
    assert_eq!(
        w.individuals.held_target(traveller, theirs).unwrap(),
        target
    );
    w.bag_action(Equip(theirs)).unwrap();
    assert_eq!(
        w.appraisal(theirs).unwrap().source,
        Some(KnowledgeSource::Equip)
    );
    w.individuals.drop_for_appraisal_test(traveller, target);
    w.refresh_objects();
    w.control = first;
    let again = take(&mut w, "ミスリル製の剣");
    assert_eq!(again, rare);
    assert_eq!(
        w.appraisal(rare).unwrap().source,
        Some(KnowledgeSource::Skill)
    );
    assert_eq!(row(&w, rare).unwrap().weight_g, mithril_sword_g);
}

/// Of iron.
const fn weapon(force: u32, reach: i32, windup_ticks: u32, recovery_ticks: u32) -> GearStats {
    GearStats::Weapon {
        force,
        hardness: 60,
        reach,
        windup_ticks,
        recovery_ticks,
    }
}

fn gear_stats(w: &World, id: ObservedId) -> Option<GearStats> {
    row(w, id).unwrap().gear_stats
}

/// `content` with one more kind of supply, `count` of it at the departure.
fn with_supply(
    content: &Content,
    id: &str,
    name: &str,
    grams: u32,
    effect: Value,
    count: usize,
) -> Content {
    let item = json!({
        "id": id,
        "name": name,
        "base_weight_grams": grams,
        // Two of them are too much for a cell.
        "size": {"width_units": 192, "height_units": 192, "thickness_units": 97},
        "kind": {"supply": {"effect": effect}},
    });
    let mut goods = to_value(content.departure()).unwrap();
    let good = json!({"supply": {"item": id, "count": 1}});
    let more = std::iter::repeat_n(good, count);
    goods.as_array_mut().unwrap().extend(more);
    content
        .with(&[
            Change::new(Kind::Item, Some(id), "", item),
            Change::new(Kind::Departure, None, "/goods", goods),
        ])
        .unwrap()
}

/// Through the real save file: the bag, and so every row's stats or their
/// absence, must read the same after resuming.
fn assert_same_bag_after_resuming(w: &World, items: &Content, appraisal: &str) {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    let definitions = crate::explore::Definitions {
        content: Some(items),
        appraisal: Some(appraisal),
        combat: None,
        vitals: None,
        dungeons: None,
    };
    w.save_with(&path, definitions).unwrap();
    let resumed = World::resume_with(&path, definitions).unwrap();
    assert_eq!(resumed.objects(), w.objects());
    // Each piece is still of its own material, known or not.
    let pieces = |w: &World| w.individuals.save_rows(w.control);
    assert_eq!(pieces(&resumed), pieces(w));
    assert_worn_rows_match_combat(&resumed);
}

/// The worn rows tell exactly what combat reads. A broken one tells nothing of it.
fn assert_worn_rows_match_combat(w: &World) {
    let (mut weapon, mut armor) = (None, None);
    let whole = |r: &&CarriedItem| r.equipped && r.durability.is_none_or(|d| !d.broken());
    for row in w.objects().bag.items.iter().filter(whole) {
        match row.gear_stats {
            Some(told @ GearStats::Weapon { .. }) => weapon = Some(told),
            Some(told @ GearStats::Armor { .. }) => armor = Some(told),
            None => {}
        }
    }
    let p = w.equipment();
    let struck = p.strike.map(|s| GearStats::Weapon {
        force: ARM + s.force / 100,
        hardness: s.stuff.hardness(),
        reach: s.reach,
        windup_ticks: s.windup,
        recovery_ticks: s.recovery,
    });
    let plate = p.plate.map(|p| GearStats::Armor {
        thickness: p.depth,
        hardness: p.stuff.hardness(),
    });
    assert_eq!((weapon, armor), (struck, plate));
}

#[test]
fn known_gear_rows_carry_what_combat_uses_and_keep_it_when_worn_pieces_swap() {
    let mut w = camp();
    let sword = take(&mut w, "鉄製の剣");
    let spear = take(&mut w, "鉄製の槍");
    let rare = take(&mut w, "未鑑定の剣");
    let vest = take(&mut w, "鉄製の胸当て");
    let mail = take(&mut w, "鉄製の鱗鎧");
    let others = [take(&mut w, "砥石"), take(&mut w, "石材")];
    let iron_hard = def_hardness(&RARE, "iron");
    let mithril_hard = def_hardness(&RARE, "mithril");
    let plate = |thickness| GearStats::Armor {
        thickness,
        hardness: iron_hard,
    };
    let of_weapon = |id: &str, mat: &str| {
        let (f, reach, (wu, rec)) = def_weapon_strike(&RARE, id, mat);
        GearStats::Weapon {
            force: ARM + f / 100,
            hardness: def_hardness(&RARE, mat),
            reach,
            windup_ticks: wu,
            recovery_ticks: rec,
        }
    };
    let vest_depth = def_plate_depth(&RARE, "vest");
    let mail_depth = def_plate_depth(&RARE, "scale_armor");
    let known = [
        (sword, of_weapon("sword", "iron")),
        (spear, of_weapon("spear", "iron")),
        (vest, plate(vest_depth)),
        (mail, plate(mail_depth)),
    ];
    let check = |w: &World, cache: Option<GearStats>| {
        for (id, stats) in known {
            assert_eq!(gear_stats(w, id), Some(stats));
        }
        for id in others {
            assert_eq!(gear_stats(w, id), None, "not gear");
        }
        assert_eq!(gear_stats(w, rare), cache);
        assert_worn_rows_match_combat(w);
    };
    check(&w, None);
    for id in [sword, vest, spear, mail] {
        w.bag_action(Equip(id)).unwrap();
        check(&w, None);
    }
    // Wearing the cache sword reveals it and puts the spear back, still comparable.
    w.bag_action(Equip(rare)).unwrap();
    let rare_stats = of_weapon("sword", "mithril");
    let GearStats::Weapon {
        force: rare_force, ..
    } = rare_stats
    else {
        unreachable!();
    };
    let cache = Some(rare_stats);
    check(&w, cache);
    let shown = row(&w, rare).unwrap();
    let rare_prefix = format!("勢い {rare_force}　硬さ {mithril_hard}　");
    assert!(shown.equipped && shown.description.starts_with(&rare_prefix));
    let mail_desc = format!(
        "厚さ {}.{:02} mm　硬さ {iron_hard}",
        mail_depth / 100,
        mail_depth % 100
    );
    assert_eq!(row(&w, mail).unwrap().description, mail_desc);
    w.bag_action(Equip(sword)).unwrap();
    check(&w, cache);
    assert_same_bag_after_resuming(&w, &RARE, &rules());
}

#[test]
fn unknown_material_and_wear_look_alike_to_each_observer_until_each_learns() {
    let play = |material: &str, wear: u32| {
        let text = cached(&OWN, material);
        let resume = |w: &World| assert_same_bag_after_resuming(w, &text, &always_succeeds());
        let (mut w, other) = beside_another_appraiser(&text);
        let first = w.control.0;
        let mine = take(&mut w, "未鑑定の剣");
        let target = w.individuals.held_target(first, mine).unwrap();
        w.individuals.wear_item(target, wear);
        let unknown = w.objects();
        assert_eq!(gear_stats(&w, mine), None);
        resume(&w);
        w.bag_action(Identify(mine)).unwrap();
        let learned = row(&w, mine).unwrap();
        assert!(learned.identified);
        resume(&w);
        w.individuals.drop_for_appraisal_test(first, target);
        w.refresh_objects();
        w.control = Control(other);
        let theirs = take(&mut w, "未鑑定の剣");
        // The first holder's knowledge gives the second no numbers.
        assert_eq!(gear_stats(&w, theirs), None);
        resume(&w);
        let still_unknown = w.objects();
        // Learning the piece never changes what it weighs, for either of them.
        for shown in [&unknown, &still_unknown] {
            assert_eq!(shown.bag.weight_g, learned.weight_g);
        }
        let seen = (unweighed(unknown), unweighed(still_unknown));
        w.bag_action(Identify(theirs)).unwrap();
        assert_eq!(gear_stats(&w, theirs), learned.gear_stats);
        (seen, learned)
    };
    let (iron, _) = play("iron", 0);
    let catalog = catalog(&OWN);
    for id in circulating() {
        let material = catalog.material(&id).unwrap();
        let (whole, learned) = play(&id, 0);
        assert_eq!(whole, iron, "{id}");
        // Learned, each is itself: named 「〜製の〜」 with its own numbers.
        assert!(material.name.ends_with('製'), "{}", material.name);
        assert_eq!(learned.name, format!("{}の剣", material.name));
        let whole = catalog.equipment("sword", &id).unwrap();
        assert_eq!(learned.gear_stats, whole.gear_stats());
        assert!(learned.gear_stats.is_some());
        assert_eq!(learned.material.as_deref(), Some(&*id));
        let weight = def_gear_weight(&OWN, "sword", &id);
        assert_eq!(learned.weight_g, weight);
        let (broken, learned) = play(&id, u32::MAX);
        assert_eq!(broken, iron, "{id}");
        // Nobody fights in this world, so there is no bare hand to compare known broken gear by.
        assert_eq!(learned.gear_stats, None);
        assert_eq!(learned.material.as_deref(), Some(&*id));
        assert_eq!(
            learned.durability,
            Some(Durability {
                left: 0,
                whole: 4000,
                hardest: 0
            })
        );
    }
}

/// The data alone decides how far up the materials go that a new game hands
/// out. One above it stays defined, for a piece made some other way.
#[test]
fn the_circulating_tier_is_data_and_a_higher_material_refuses_the_start() {
    let tier = |tier: u32| Change::new(Kind::Loot, None, "/circulating_tier", tier);
    let material = |id: &str| {
        let is = |good: &Good| matches!(good, Good::Gear(gear) if !gear.labelled);
        let at = OWN.departure().iter().position(is).unwrap();
        Change::new(
            Kind::Departure,
            None,
            &format!("/goods/{at}/gear/material"),
            id,
        )
    };
    let above = OWN.with(&[material("adamantite")]).unwrap_err();
    assert_eq!(above.file, "content/departure/departure.json");
    assert!(above.reason.contains("above circulating_tier 3"), "{above}");
    let raised = OWN.with(&[material("adamantite"), tier(4)]).unwrap();
    let mut w = World::prepared(7, &region(), &raised, &rules()).unwrap();
    let rare = take(&mut w, "未鑑定の剣");
    w.bag_action(Equip(rare)).unwrap();
    assert_eq!(row(&w, rare).unwrap().name, "アダマンタイト製の剣");
    let lowered = |id| OWN.with(&[tier(2), material(id)]);
    assert!(lowered("mithril").is_err() && lowered("gold").is_ok());
}

#[test]
fn a_worn_weapon_that_breaks_loses_its_stats_until_it_is_mended() {
    let mut w = camp();
    let sword = take(&mut w, "鉄製の剣");
    let stone = take(&mut w, "砥石");
    w.bag_action(Equip(sword)).unwrap();
    let whole = Some(weapon(30, 1536, 10, 16));
    assert_eq!(gear_stats(&w, sword), whole);
    let target = w.individuals.held_target(w.control.0, sword).unwrap();
    w.individuals.wear_item(target, u32::MAX);
    let shown = row(&w, sword).unwrap();
    assert!(shown.equipped && shown.identified && shown.gear_stats.is_none());
    assert!(shown.description.starts_with("勢い 30　"));
    assert_worn_rows_match_combat(&w);
    assert_same_bag_after_resuming(&w, &RARE, &rules());
    w.bag_action(Use(stone)).unwrap();
    assert_eq!(gear_stats(&w, sword), whole);
    assert_worn_rows_match_combat(&w);
}

#[test]
fn the_weight_shown_the_answer_beforehand_and_the_lifting_agree() {
    let heal = json!({"heal": {"hp_points": 1}});
    let max_g = OWN.ability_effects().ordinary_load_g.get();
    let vest_g = def_gear_weight(&OWN, "vest", "iron");
    let iron_sword_g = def_gear_weight(&OWN, "sword", "iron");
    let gold_sword_g = def_gear_weight(&OWN, "sword", "gold");
    let mithril_sword_g = def_gear_weight(&OWN, "sword", "mithril");
    assert!(mithril_sword_g <= iron_sword_g && iron_sword_g < gold_sword_g);
    let lead_g = max_g - vest_g - iron_sword_g;
    let carried_g = lead_g + vest_g;
    let text = with_supply(&OWN, "lead", "鉛", lead_g, heal, 1);
    for (material, allowed) in [("gold", false), ("iron", true), ("mithril", true)] {
        let text = cached(&text, material);
        let mut w = World::prepared(7, &region(), &text, &rules()).unwrap();
        take(&mut w, "鉛");
        take(&mut w, "鉄製の胸当て");
        assert_eq!(w.objects().bag.weight_g, carried_g);
        let id = w
            .objects()
            .items
            .iter()
            .find(|i| i.name == "未鑑定の剣")
            .unwrap()
            .observed_id;
        let ground = w.query_ground().unwrap().items;
        let shown = ground.iter().find(|r| r.item.observed_id == id).unwrap();
        assert_eq!(
            carried_g + shown.item.weight_g <= max_g,
            allowed,
            "{material}"
        );
        let answer = w.query(Query::PickUp(id));
        let result = w.apply(Command::PickUp(id));
        assert_eq!(result, answer, "{material}");
        assert_eq!(result.is_ok(), allowed, "{material}");
        if !allowed {
            assert_eq!(
                result,
                Err(Rejected::Pickup(crate::explore::PickupRefusal::TooHeavy))
            );
        }
    }
}

fn walk(w: &mut World, to: Pos) {
    w.apply(Command::MoveTo(to)).unwrap();
    for _ in 0..crate::explore::TICKS_PER_SECOND * 90 {
        w.advance(crate::explore::TICK_MICROS);
        if w.observe().player.destination.is_none() {
            break;
        }
    }
}

/// Towards the landmark until the entrance comes into sight, then onto it.
fn walk_to_the_gate(w: &mut World) {
    let entity = |w: &World, kind| {
        w.observe()
            .entities
            .into_iter()
            .filter(|e| {
                e.kind == kind && (e.visible || kind == crate::explore::EntityKind::Landmark)
            })
            .min_by_key(|e| e.cell.distance_squared(w.observe().player.cell))
    };
    let light = entity(w, crate::explore::EntityKind::Landmark).unwrap();
    w.apply(Command::MoveTo(light.position)).unwrap();
    let mut gate = None;
    for _ in 0..crate::explore::TICKS_PER_SECOND * 60 {
        w.advance(crate::explore::TICK_MICROS);
        gate = entity(w, crate::explore::EntityKind::DungeonEntrance);
        if gate.is_some() {
            break;
        }
    }
    walk(w, gate.unwrap().position);
}

#[test]
fn worn_and_known_gear_survive_both_stairs_unchanged() {
    let input = RegionInput::from_seed(7, SurfaceTuning::STANDARD);
    let mut w = World::prepared(7, &input, &OWN, &rules()).unwrap();
    let sword = take(&mut w, "鉄製の剣");
    let rare = take(&mut w, "未鑑定の剣");
    take(&mut w, "鑑定の巻物");
    take(&mut w, "砥石");
    w.bag_action(Equip(sword)).unwrap();
    w.bag_action(IdentifyScroll(rare)).unwrap();
    let bag = w.objects().bag;
    let known = w.appraisal(rare).unwrap();
    let profile = w.equipment();
    let home = w.observe().player.position;
    walk_to_the_gate(&mut w);
    w.apply(Command::UseStairs).unwrap();
    assert!(w.return_stair().is_some());
    // The relic lies out of sight of the landing, on the last floor. Go by the stairs to the one
    // that has it, and walk up to it there.
    let relic = loop {
        assert_eq!(w.objects().bag, bag);
        assert_eq!(w.appraisal(rare), Ok(known.clone()));
        assert_eq!(w.equipment(), profile);
        let plane = w.individuals.plane(w.control.0);
        let here = w
            .individuals
            .projection()
            .1
            .find(|(_, c)| c.plane == Some(plane) && c.item.is_some());
        if let Some((_, relic)) = here {
            break relic.position.unwrap();
        }
        let ways = plane.ways(&w.area).iter();
        let down = ways.filter(|way| way.leads == crate::explore::Leads::Down);
        let down = down.map(|way| way.at.center()).next().unwrap();
        walk(&mut w, down);
        w.apply(Command::UseStairs).unwrap();
    };
    walk(&mut w, relic);
    let ring = w
        .objects()
        .items
        .into_iter()
        .find(|i| i.name == "銀の指輪")
        .unwrap();
    assert_eq!(ring.appearance, "silver_ring");
    let resumed = w.save_state().rebuild().unwrap();
    assert_eq!(resumed.objects().bag, bag);
    while let Some(back) = w.return_stair() {
        walk(&mut w, back);
        w.apply(Command::UseStairs).unwrap();
    }
    assert_eq!(w.objects().bag, bag);
    assert_eq!(w.appraisal(rare), Ok(known));
    assert_eq!(w.equipment(), profile);
    assert_ne!(w.observe().player.position, home);
}

#[test]
fn only_well_formed_outside_commands_parse() {
    use crate::explore::BagAction;
    let id = ObservedId(3.try_into().unwrap());
    for (handle, code, x, y, expected) in [
        (0, "pack", -1, -1, Some(Pack)),
        (0, "sort_weight", -1, -1, Some(SortWeight)),
        (3, "equip", -1, -1, Some(Equip(id))),
        (3, "identify_scroll", -1, -1, Some(IdentifyScroll(id))),
        (3, "move", 7, 3, Some(Move(id, 7, 3))),
        // A row action never takes 0, a whole-bag action only 0.
        (0, "equip", -1, -1, None),
        (3, "pack", -1, -1, None),
        (0, "pack", 0, 0, None),
        // Only move takes a cell; a cell must fit a u8.
        (3, "equip", 0, 0, None),
        (3, "move", -1, -1, None),
        (3, "move", 256, 0, None),
        (3, "move", 0, -2, None),
        (-1, "use", -1, -1, None),
        (1 << 32, "use", -1, -1, None),
        (3, "Equip", -1, -1, None),
        (3, "", -1, -1, None),
    ] {
        assert_eq!(
            BagAction::parse(handle, code, x, y),
            expected,
            "{handle} {code} {x} {y}"
        );
    }
    for action in crate::explore::ItemAction::ALL {
        let parsed =
            BagAction::parse(3, action.code(), 0, 0).or(BagAction::parse(3, action.code(), -1, -1));
        assert!(parsed.is_some(), "{action:?}");
    }
}

/// Where `id` lies for this observer, if it is on the ground.
fn lying(w: &World, id: ObservedId) -> Option<crate::explore::ItemView> {
    w.objects().items.into_iter().find(|i| i.observed_id == id)
}

fn individual(w: &World, id: ObservedId) -> crate::explore::identity::PersistentId {
    w.individuals
        .read_observer(w.control.0, |s, _| s.unwrap().records[&id].target)
}

/// v1 足元に置く: a whole unworn row goes onto the ground where the traveller
/// stands, as the same pieces under the same handles, and is picked up again
/// by the ordinary pickup. Nothing is destroyed; worn gear must come off first.
#[test]
fn a_row_set_down_lies_at_the_feet_as_the_same_pieces_and_is_picked_up_again() {
    let mut w = camp();
    let sword = take(&mut w, "鉄製の剣");
    let rare = take(&mut w, "未鑑定の剣");
    let salve = take(&mut w, "薬草軟膏");
    let more = take(&mut w, "薬草軟膏");
    assert_eq!(row(&w, salve).unwrap().count, 2);
    w.bag_action(Equip(sword)).unwrap();
    // Worn gear is not set down; it offers no such thing.
    assert!(!row(&w, sword).unwrap().actions.contains(&Drop_));
    rejected(&mut w, Drop(sword), Unavailable);
    // Nor is an unknown handle, or one inside a row that goes by another.
    rejected(
        &mut w,
        Drop(ObservedId(999.try_into().unwrap())),
        Unavailable,
    );
    rejected(&mut w, Drop(more), Unavailable);
    assert!(row(&w, rare).unwrap().actions.contains(&Drop_));

    let here = w.observe().player.position;
    let (before, body) = (w.objects().bag, individual(&w, rare));
    let shown = row(&w, rare).unwrap();
    w.bag_action(Drop(rare)).unwrap();
    let bag = w.objects().bag;
    assert!(row(&w, rare).is_none());
    assert_eq!(bag.weight_g, before.weight_g - shown.weight_g);
    assert!(bag.used_slots < before.used_slots);
    // Still unknown to its owner, lying at its feet, within reach, under the same handle.
    let ground = lying(&w, rare).unwrap();
    assert_eq!(
        (ground.name.as_str(), ground.position, ground.visible),
        ("未鑑定の剣", here, true)
    );
    assert_eq!(individual(&w, rare), body);
    assert_eq!(w.query(Query::PickUp(rare)), Ok(()));
    // What already lies there is not carried, so it cannot be put down again.
    rejected(&mut w, Drop(rare), Unavailable);
    // Kept on disk and resumed, it lies where it was put.
    assert_eq!(w.save_state().rebuild().unwrap(), w);
    assert_same_bag_after_resuming(&w, &RARE, &rules());

    // The whole row of salves goes down, each piece under its own handle.
    w.bag_action(Drop(salve)).unwrap();
    assert!(row(&w, salve).is_none() && row(&w, more).is_none());
    for id in [salve, more] {
        assert_eq!(lying(&w, id).unwrap().position, here);
    }
    // Picked up again: the same pieces, unknown as before.
    w.apply(Command::PickUp(rare)).unwrap();
    w.apply(Command::PickUp(more)).unwrap();
    let back = row(&w, rare).unwrap();
    assert_eq!((back.name.as_str(), back.identified), ("未鑑定の剣", false));
    assert_eq!(individual(&w, rare), body);
    assert_eq!(row(&w, more).unwrap().count, 1);
    assert!(lying(&w, rare).is_none() && lying(&w, salve).is_some());
    assert_eq!(w.save_state().rebuild().unwrap(), w);
}

/// What the owner learnt goes down with the piece, and stays with what it remembers of it; nobody
/// else learns it.
#[test]
fn a_known_piece_set_down_keeps_its_name_and_material_for_its_owner_only() {
    let (mut w, other) = beside_another_appraiser(&RARE);
    let rare = take(&mut w, "未鑑定の剣");
    w.bag_action(Equip(rare)).unwrap();
    w.bag_action(Unequip(rare)).unwrap();
    let target = individual(&w, rare);
    w.bag_action(Drop(rare)).unwrap();
    let shown = |w: &World| {
        let seen = lying(w, rare).unwrap();
        (seen.name, seen.material, seen.visible)
    };
    let known = |visible| ("ミスリル製の剣".into(), Some("mithril".into()), visible);
    assert_eq!(shown(&w), known(true));
    assert_eq!(
        w.individuals.read_appraiser(other, |a| a.knows(target)),
        Some(false)
    );
    let theirs = crate::explore::step::observe(&w.individuals, other, w.tick, w.seed).items;
    let theirs = theirs.iter().find(|i| i.name == "未鑑定の剣").unwrap();
    assert_eq!(theirs.material, None);
    assert_eq!(w.save_state().rebuild().unwrap(), w);

    // Still in sight by its size, and then out of it.
    let there = w.observe().player.position;
    for (away, visible) in [(12, true), (38, false)] {
        let y = there.y + away * crate::explore::UNITS_PER_TILE;
        walk(&mut w, Pos { y, ..there });
        assert_eq!(shown(&w), known(visible), "{away} m");
        assert_eq!(w.save_state().rebuild().unwrap().objects(), w.objects());
    }
}

/// Neither the owner nor a bystander can tell from a piece put down what
/// neither of them knows: but for the weight in the bag, the same scene plays
/// out for every material.
#[test]
fn an_unknown_piece_set_down_tells_nobody_its_material() {
    let play = |material: &str| {
        let text = cached(&OWN, material);
        let (mut w, other) = beside_another_appraiser(&text);
        let rare = take(&mut w, "未鑑定の剣");
        let carried = w.objects();
        w.bag_action(Drop(rare)).unwrap();
        let theirs = crate::explore::step::observe(&w.individuals, other, w.tick, w.seed);
        assert_eq!(lying(&w, rare).unwrap().name, "未鑑定の剣");
        assert!(theirs.items.iter().any(|i| i.name == "未鑑定の剣"));
        (unweighed(carried), w.objects(), theirs)
    };
    let iron = play("iron");
    for material in circulating() {
        assert_eq!(play(&material), iron, "{material}");
    }
}

/// Wherever the traveller can stand, what it puts down it can take again,
/// also from a record and after leaving the floor.
#[test]
fn what_is_set_down_can_be_taken_again_everywhere() {
    let input = RegionInput::from_seed(7, SurfaceTuning::STANDARD);
    let mut w = World::prepared(7, &input, &OWN, &rules()).unwrap();
    let rare = take(&mut w, "未鑑定の剣");
    let salve = take(&mut w, "薬草軟膏");
    let body = individual(&w, rare);
    let there_and_back = |w: &mut World| {
        let (here, bag) = (w.observe().player.position, w.objects().bag);
        w.bag_action(Drop(rare)).unwrap();
        assert_eq!(lying(w, rare).unwrap().position, here);
        w.advance(crate::explore::TICK_MICROS * 5);
        *w = w.save_state().rebuild().unwrap();
        w.apply(Command::PickUp(rare)).unwrap();
        assert_eq!(individual(w, rare), body);
        assert_eq!(w.objects().bag.weight_g, bag.weight_g);
        assert_eq!(w.objects().bag.used_slots, bag.used_slots);
    };
    // In the open, with time stopped, on the entrance and at the foot of its stairs.
    there_and_back(&mut w);
    w.apply(Command::SetPaused(true)).unwrap();
    there_and_back(&mut w);
    w.apply(Command::SetPaused(false)).unwrap();
    walk_to_the_gate(&mut w);
    there_and_back(&mut w);
    w.bag_action(Drop(salve)).unwrap();
    w.apply(Command::UseStairs).unwrap();
    assert!(w.return_stair().is_some());
    there_and_back(&mut w);
    // What was left above is not seen from below, and waits there.
    assert!(lying(&w, salve).is_none());
    w.apply(Command::UseStairs).unwrap();
    w.apply(Command::PickUp(salve)).unwrap();
    assert_eq!(row(&w, salve).unwrap().count, 1);
}
