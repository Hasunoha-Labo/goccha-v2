//! Invariants of the independent shop entity and its duty (`#124` unit 1), checked over generated
//! seeds, order sequences, save/load moments, keeper deaths and caravan visits:
//!
//! 1. Goods and money are never lost, doubled or in two places across orders, keeper death,
//!    vacancy and caravan visits (with or without a keeper).
//! 2. Saving and loading at any tick (mid-trade, around keeper death, vacancy or caravan visits)
//!    produces the exact same world, observations and subsequent execution; old-build saves are
//!    refused with `SaveError::UnsupportedVersion` leaving their bytes untouched.
//! 3. No trade or shelf sighting happens without a living keeper holding the shop's duty; a
//!    second person without duty cannot trade, and assigning the duty to a successor restores
//!    trade with the shop's intact purse and stock (including deliveries received while vacant).
//! 4. Malformed shop/duty/money states on real seeded worlds (two keepers for one shop, dangling
//!    or non-shop duty, duty on a creature/item/shop, shop with a place, stock on a non-shop,
//!    money over `Purse::LIMIT`) are refused both by `audit` and on load (`rebuild`).
use super::*;
use crate::explore::dungeon::mix;
use crate::explore::ecs::audit::{Flaw, Spoil};
use crate::explore::identity::PersistentId;
use crate::explore::step::Seen;
use crate::explore::time::{TICKS_PER_GAME_MINUTE as MINUTE, TICKS_PER_HOUR as HOUR};
use crate::explore::trade::{Purse, StockedBy};
use crate::explore::{Calling, LootRefusal, Phase, UNITS_PER_TILE};
use std::collections::{BTreeMap, BTreeSet};

/// `MARKET` with peaceful enemies and brisk caravan hours so tests control exact death and visit
/// ticks across generated seeds.
fn test_market() -> Content {
    let calm = |enemy: &str| {
        let change = |field, value| Change::new(Kind::Enemy, Some(enemy), field, value);
        [
            change("/ram", json!(null)),
            change("/pursuit/sight_units", json!(UNITS_PER_TILE)),
            change("/attack/power_points", json!(1)),
        ]
    };
    let mut changes: Vec<_> = MARKET
        .enemies()
        .iter()
        .flat_map(|e| calm(e.id.as_str()))
        .collect();
    changes.push(Change::new(
        Kind::Caravan,
        None,
        "/visit_hours",
        json!([6, 18]),
    ));
    changes.push(Change::new(
        Kind::Caravan,
        None,
        "/least_stay_minutes",
        json!(1),
    ));
    MARKET.with(&changes).unwrap()
}

/// Deterministic splitmix-style stream from `(seed, salt)`.
struct Gen(u64);

impl Gen {
    fn new(seed: u64, salt: u64) -> Self {
        Self(mix(seed ^ salt))
    }

    fn next(&mut self) -> u64 {
        self.0 = mix(self.0.wrapping_add(0x9e37_79b9_7f4a_7c15));
        self.0
    }

    fn pick(&mut self, len: usize) -> usize {
        (self.next() as usize) % len
    }
}

/// Exact item-location census and coin total independent of `Audit`.
fn ledger(world: &World) -> (BTreeSet<PersistentId>, u64) {
    let mut items = BTreeSet::new();
    let mut total_money = 0u64;
    for (id, parts) in world.individuals.projection().1 {
        if let Some(Purse(held)) = parts.purse {
            total_money = total_money
                .checked_add(held)
                .expect("total money must not overflow");
            assert!(total_money <= Purse::LIMIT, "money exceeded Purse::LIMIT");
        }
        if parts.item.is_some() {
            let places = [
                parts.position.is_some() && parts.plane.is_some(),
                parts.carried_by.is_some(),
                parts.stocked_by.is_some(),
                parts.inside.is_some(),
            ]
            .into_iter()
            .filter(|&here| here)
            .count();
            assert_eq!(places, 1, "item {id:?} must be in exactly one place");
            assert!(items.insert(id), "duplicate item {id:?}");
        }
    }
    (items, total_money)
}

/// Snapshot of shop & house stock and purses for comparing caravan deliveries across keeper states.
#[allow(clippy::type_complexity)]
fn shop_books(
    world: &World,
) -> (
    PersistentId,
    PersistentId,
    BTreeMap<PersistentId, (PersistentId, u64)>,
    BTreeMap<PersistentId, u64>,
) {
    let (mut pieces, mut money) = (BTreeMap::new(), BTreeMap::new());
    let (mut shop, mut house) = (None, None);
    for (id, parts) in world.individuals.projection().1 {
        if let Some(StockedBy {
            shop: holder,
            since,
        }) = parts.stocked_by
        {
            pieces.insert(id, (holder, since));
        }
        if parts.shop.is_some() {
            assert!(shop.replace(id).is_none(), "expected one shop");
        }
        if parts.trading_house.is_some() {
            assert!(house.replace(id).is_none(), "expected one house");
        }
        if let Some(Purse(held)) = parts.purse.filter(|_| id != world.control.0) {
            money.insert(id, held);
        }
    }
    (shop.unwrap(), house.unwrap(), pieces, money)
}

/// Issues one generated trade, exchange, bag or tick order while the keeper is alive.
fn step_order(visit: &mut Visit, rng: &mut Gen) {
    let view = visit.view();
    match rng.pick(6) {
        0 if !view.bag.is_empty() => {
            let row = &view.bag[rng.pick(view.bag.len())];
            let _ = visit.trade(Sell(row.item.observed_id));
        }
        1 if !view.shop.is_empty() => {
            let row = &view.shop[rng.pick(view.shop.len())];
            let _ = visit.trade(Buy(row.item.observed_id));
        }
        2 if !view.shop.is_empty() => {
            let row = &view.shop[rng.pick(view.shop.len())];
            let x = rng.pick(8) as u8;
            let y = rng.pick(5) as u8;
            let _ = visit.trade(BuyTo(row.item.observed_id, x, y));
        }
        3 if !view.bag.is_empty() && !view.shop.is_empty() => {
            let sold = view.bag[rng.pick(view.bag.len())].item.observed_id;
            let want = 1 + rng.pick(view.shop.len().min(3));
            let mut goods = Vec::with_capacity(want);
            for _ in 0..want {
                let id = view.shop[rng.pick(view.shop.len())].item.observed_id;
                if !goods.contains(&id) {
                    goods.push(id);
                }
            }
            let _ = visit.exchange(sold, &goods);
        }
        4 => {
            let _ = visit.world.bag_action(BagAction::Pack);
            visit.audit.check(&visit.world).unwrap();
        }
        _ => {
            let ticks = 1 + rng.pick(8) as u64;
            for _ in 0..ticks {
                visit.world.advance(TICK_MICROS);
                visit.audit.check(&visit.world).unwrap();
            }
        }
    }
}

/// Steps a world to the next caravan visit hour (6 or 18) and checks that every item and coin is
/// conserved.
fn cross_caravan(
    world: &mut World,
    audit: &mut Audit,
    expected_items: &BTreeSet<PersistentId>,
    expected_money: u64,
) {
    let hour = world.calendar().hour;
    let target_hour: u64 = if hour < 6 {
        6
    } else if hour < 18 {
        18
    } else {
        30
    };
    let target_tick = target_hour * HOUR - (world.start_minute as u64) * MINUTE;
    assert!(target_tick > world.tick);
    world.tick = target_tick - 1;
    world.advance(TICK_MICROS);
    audit.check_later(world).unwrap();
    let (items, money) = ledger(world);
    assert_eq!(&items, expected_items);
    assert_eq!(money, expected_money);
}

/// Every item and coin stays conserved across generated seeds, generated trade/exchange/bag
/// orders, keeper death at generated moments, and caravan visits with an alive, fallen or absent
/// keeper. All three keeper states receive the exact same caravan delivery.
#[test]
fn goods_and_money_are_conserved_through_generated_orders_death_and_caravans() {
    let content = test_market();
    for seed in [1, 3, 7, 13, 29, 42] {
        let mut rng = Gen::new(seed, 0x510b_0001);
        let world = journey(seed, &content).opening_at(5, 50);
        let mut visit = Visit::begun(world);
        let (initial_items, initial_money) = ledger(&visit.world);
        let keeper_id = visit.target(visit.keeper);
        let shop_id = visit.shop();

        // Generated orders before the keeper dies.
        let steps_before = 8 + rng.pick(10);
        for _ in 0..steps_before {
            step_order(&mut visit, &mut rng);
            let (items, money) = ledger(&visit.world);
            assert_eq!(items, initial_items, "seed {seed}");
            assert_eq!(money, initial_money, "seed {seed}");
        }
        // Guarantee at least one stock change so the caravan has work to do.
        visit.earn(visit.world.money().unwrap() + 200);
        let (_, adjusted_money) = ledger(&visit.world);
        let view = visit.view();
        if let Some(salve) = view.shop.iter().find(|r| r.item.name == "薬草軟膏") {
            let _ = visit.trade(Buy(salve.item.observed_id));
        }
        if let Some(sellable) = visit.view().bag.iter().find(|r| r.refusal.is_none()) {
            let _ = visit.trade(Sell(sellable.item.observed_id));
        }
        assert_eq!(
            ledger(&visit.world),
            (initial_items.clone(), adjusted_money)
        );

        // Branch into three worlds at the exact same moment: living keeper, fallen keeper, vacant.
        let mut alive = visit.world.clone();
        let mut fallen = visit.world.clone();
        let mut vacant = visit.world.clone();
        fallen.injure(keeper_id, u32::MAX, &mut Vec::new());
        vacant.individuals.relieve_shop(keeper_id);
        vacant.refresh_objects();

        // Death and vacancy leave the shop's purse and stocked goods untouched on the shop entity.
        assert_eq!(shop_books(&fallen), shop_books(&alive), "seed {seed}");
        assert_eq!(shop_books(&vacant), shop_books(&alive), "seed {seed}");
        assert_eq!(
            fallen.individuals.purse(shop_id),
            alive.individuals.purse(shop_id)
        );
        assert_eq!(
            vacant.individuals.purse(shop_id),
            alive.individuals.purse(shop_id)
        );

        for (label, branch) in [
            ("alive", &mut alive),
            ("fallen", &mut fallen),
            ("vacant", &mut vacant),
        ] {
            let mut audit = branch.audit().unwrap();
            cross_caravan(branch, &mut audit, &initial_items, adjusted_money);
            // A second caravan (18:00) also conserves everything.
            cross_caravan(branch, &mut audit, &initial_items, adjusted_money);
            assert_eq!(
                ledger(branch),
                (initial_items.clone(), adjusted_money),
                "seed {seed} {label}"
            );
        }
        // Caravans deliver to the shop itself, independent of keeper liveness or vacancy.
        assert_eq!(shop_books(&fallen), shop_books(&alive), "seed {seed}");
        assert_eq!(shop_books(&vacant), shop_books(&alive), "seed {seed}");
    }
}

/// Saving and loading at generated moments across seeds — during trades, after keeper death,
/// while vacant, and across caravan visits — gives the exact same state and future. Old-build
/// records are refused with `SaveError::UnsupportedVersion` leaving their bytes unchanged.
#[test]
fn saving_and_loading_at_any_moment_gives_the_same_world_and_future() {
    let content = test_market();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey.goccha");

    for seed in [2, 7, 19, 31] {
        let mut rng = Gen::new(seed, 0x510b_0002);
        let world = journey(seed, &content).opening_at(5, 50);
        let mut visit = Visit::begun(world);
        let keeper_id = visit.target(visit.keeper);

        // Check save/load at multiple generated ticks during active trading.
        for step in 0..8 {
            step_order(&mut visit, &mut rng);
            let mut resumed = reopen(&visit.world, &content, &path);
            let mut live = visit.world.clone();
            assert_eq!(
                resumed.query_trade(visit.keeper),
                live.query_trade(visit.keeper)
            );
            assert_eq!(shop_books(&resumed), shop_books(&live));
            for _ in 0..4 {
                assert_eq!(resumed.advance(TICK_MICROS), live.advance(TICK_MICROS));
            }
            assert!(same(&resumed, &live), "seed {seed} step {step}");
        }

        // Save/load right after keeper falls, then advance across a caravan visit and compare.
        let mut fallen_live = visit.world.clone();
        fallen_live.injure(keeper_id, u32::MAX, &mut Vec::new());
        let mut fallen_resumed = reopen(&fallen_live, &content, &path);
        assert_eq!(
            fallen_resumed.query_trade(visit.keeper),
            Err(Unavailable),
            "seed {seed}"
        );
        let (items, money) = ledger(&fallen_live);
        let mut a1 = fallen_live.audit().unwrap();
        let mut a2 = fallen_resumed.audit().unwrap();
        cross_caravan(&mut fallen_live, &mut a1, &items, money);
        cross_caravan(&mut fallen_resumed, &mut a2, &items, money);
        assert!(
            same(&fallen_live, &fallen_resumed),
            "seed {seed} fallen caravan"
        );
        // Re-saving after a caravan with a fallen keeper also round-trips identically.
        let _ = reopen(&fallen_live, &content, &path);

        // Save/load on a vacant shop across a caravan visit.
        let mut vacant_live = visit.world.clone();
        vacant_live.individuals.relieve_shop(keeper_id);
        vacant_live.refresh_objects();
        let mut vacant_resumed = reopen(&vacant_live, &content, &path);
        let mut a1 = vacant_live.audit().unwrap();
        let mut a2 = vacant_resumed.audit().unwrap();
        cross_caravan(&mut vacant_live, &mut a1, &items, money);
        cross_caravan(&mut vacant_resumed, &mut a2, &items, money);
        assert!(
            same(&vacant_live, &vacant_resumed),
            "seed {seed} vacant caravan"
        );
        let _ = reopen(&vacant_live, &content, &path);
    }

    // An old/different-build record (different SAVE_STAMP after 6-byte magic) is refused and kept.
    let visit = Visit::new(&content);
    visit.world.save_with(&path, defs(&content)).unwrap();
    let mut old_bytes = std::fs::read(&path).unwrap();
    old_bytes[6] ^= 1;
    std::fs::write(&path, &old_bytes).unwrap();
    let read = World::resume_with(&path, defs(&content));
    assert!(matches!(read, Err(SaveError::UnsupportedVersion)));
    let write = visit.world.save_with(&path, defs(&content));
    assert!(matches!(write, Err(SaveError::UnsupportedVersion)));
    assert_eq!(std::fs::read(&path).unwrap(), old_bytes);
}

/// Checks that no trade or exchange command succeeds or mutates `world`, and no shop stock is
/// visible as `Seen::Held` to the traveller.
fn assert_no_trade_or_shelf(
    world: &mut World,
    partner: ObservedId,
    shop_id: PersistentId,
    shelf_sample: ObservedId,
    bag_sample: ObservedId,
) {
    let before = world.clone();
    assert_eq!(world.query_trade(partner), Err(Unavailable));
    assert_eq!(world.trade(partner, Buy(shelf_sample)), Err(Unavailable));
    assert_eq!(
        world.trade(partner, BuyTo(shelf_sample, 0, 0)),
        Err(Unavailable)
    );
    assert_eq!(world.trade(partner, Sell(bag_sample)), Err(Unavailable));
    assert_eq!(
        world.query_exchange(partner, bag_sample, &[shelf_sample]),
        Err(Unavailable)
    );
    assert_eq!(
        world.exchange(partner, bag_sample, &[shelf_sample]),
        Err(Unavailable)
    );
    assert!(same(world, &before), "refused trade mutated world");

    // No shop-stocked item may remain visible as `Seen::Held` to the traveller.
    let me = world.control.0;
    let visible_stock: Vec<_> = world.individuals.read_observer(me, |seen, _| {
        seen.unwrap()
            .records
            .values()
            .filter(|k| {
                matches!(&k.state, Seen::Held(s) if s.visible)
                    && world.individuals.stocked(shop_id, k.target).is_some()
            })
            .map(|k| k.target)
            .collect()
    });
    assert!(
        visible_stock.is_empty(),
        "shop shelf leaked without a living keeper: {visible_stock:?}"
    );
}

/// Trade requires a living person who holds the shop's duty; fallen keepers, duty-less residents
/// and vacant shops cannot trade and leak no shelf sightings. Assigning the duty to a successor
/// restores trade with the shop's intact purse and stock (including deliveries while vacant).
#[test]
fn no_trade_or_shelf_sighting_without_a_living_keeper_on_duty() {
    let content = test_market();
    for seed in [5, 7, 11, 23] {
        let mut rng = Gen::new(seed, 0x510b_0003);
        let world = journey(seed, &content).opening_at(5, 50);
        let visit = Visit::begun(world);
        let keeper_id = visit.target(visit.keeper);
        let shop_id = visit.shop();
        let before_view = visit.view();
        let shelf_sample = before_view.shop[rng.pick(before_view.shop.len())]
            .item
            .observed_id;
        let bag_sample = before_view.bag[rng.pick(before_view.bag.len())]
            .item
            .observed_id;

        // 1. Fallen keeper: outfit stays Shopkeeper, body is not lootable, trade & shelf blocked
        //    both immediately and after a caravan delivers to the shop.
        let mut fallen = visit.world.clone();
        fallen.injure(keeper_id, u32::MAX, &mut Vec::new());
        let resident = fallen
            .objects()
            .residents
            .into_iter()
            .find(|r| r.observed_id == visit.keeper)
            .unwrap();
        assert_eq!(resident.pose.unwrap().phase, Phase::Fallen);
        assert_eq!(resident.look.unwrap().calling, Some(Calling::Shopkeeper));
        assert_eq!(
            fallen.query_loot(visit.keeper),
            Err(LootRefusal::Unavailable)
        );
        assert_no_trade_or_shelf(&mut fallen, visit.keeper, shop_id, shelf_sample, bag_sample);
        // Caravan arrives while keeper is fallen: still no trade and no leaked shelf sighting.
        let (items, money) = ledger(&fallen);
        let mut audit = fallen.audit().unwrap();
        cross_caravan(&mut fallen, &mut audit, &items, money);
        assert_no_trade_or_shelf(&mut fallen, visit.keeper, shop_id, shelf_sample, bag_sample);

        // 2. Living resident without duty (vacant shop): Calling is None, no trade, no shelf.
        let mut vacant = visit.world.clone();
        // Buy one salve first so the caravan will visibly restock during vacancy.
        vacant.individuals.fund(vacant.control.0, 200);
        let salve = vacant
            .query_trade(visit.keeper)
            .unwrap()
            .shop
            .into_iter()
            .find(|r| r.item.name == "薬草軟膏")
            .unwrap()
            .item
            .observed_id;
        vacant.trade(visit.keeper, Buy(salve)).unwrap();
        let purse_before_vacancy = vacant.individuals.purse(shop_id).unwrap();
        vacant.individuals.relieve_shop(keeper_id);
        vacant.refresh_objects();
        let plain = vacant
            .objects()
            .residents
            .into_iter()
            .find(|r| r.observed_id == visit.keeper)
            .unwrap();
        assert_eq!(plain.look.unwrap().calling, None);
        assert_no_trade_or_shelf(&mut vacant, visit.keeper, shop_id, shelf_sample, bag_sample);

        // Caravan restocks the vacant shop while nobody holds duty.
        let (items, money) = ledger(&vacant);
        let mut audit = vacant.audit().unwrap();
        cross_caravan(&mut vacant, &mut audit, &items, money);
        assert_no_trade_or_shelf(&mut vacant, visit.keeper, shop_id, shelf_sample, bag_sample);
        assert!(
            vacant.individuals.purse(shop_id).unwrap() < purse_before_vacancy,
            "caravan should have restocked the vacant shop"
        );

        // 3. A second living resident without duty stands right beside the traveller: cannot trade.
        //    Assigning the shop's duty to them hands over the shop intact (preparing unit 2).
        let at = vacant.observe().player.position;
        let second = crate::explore::residents::placed(&crate::explore::fixture::resident(
            3,
            (at.x, at.y),
            "町の住人",
        ));
        crate::explore::step::populate(
            &mut vacant.individuals,
            &vacant.area,
            SurfaceTuning::STANDARD,
            BTreeMap::new(),
            [(3, (at, second))].into(),
        );
        vacant.refresh_objects();
        let successor_id = *vacant.individuals.residents().last().unwrap();
        let successor_handle = vacant
            .objects()
            .residents
            .into_iter()
            .find(|r| r.name == "町の住人")
            .unwrap()
            .observed_id;
        assert_no_trade_or_shelf(
            &mut vacant,
            successor_handle,
            shop_id,
            shelf_sample,
            bag_sample,
        );

        vacant.individuals.assign_shop(successor_id, shop_id);
        vacant.individuals.dress(successor_id, Calling::Shopkeeper);
        vacant.refresh_objects();
        let view = vacant.query_trade(successor_handle).unwrap();
        assert_eq!(view.shop_money, vacant.individuals.purse(shop_id).unwrap());
        // Restocked by the caravan while vacant: back to 3 salves.
        let salves = view
            .shop
            .iter()
            .filter(|r| r.item.name == "薬草軟膏")
            .count();
        assert_eq!(
            salves, 3,
            "seed {seed}: successor should see restocked shelf"
        );
        assert_eq!(vacant.query_trade(visit.keeper), Err(Unavailable));
        // Audit and save/load both accept the handed-over shop.
        vacant.audit().unwrap();
        let dir = tempfile::tempdir().unwrap();
        let _ = reopen(&vacant, &content, &dir.path().join("handed_over"));
    }
}

/// Malformed shop, duty and money configurations on real seeded worlds are refused by both
/// `audit` and save reconstruction (`rebuild`).
#[test]
fn malformed_shop_and_duty_links_are_refused_on_load_and_audit() {
    let content = test_market();
    let mut visit = Visit::new(&content);
    let me = visit.world.control.0;
    let keeper_id = visit.target(visit.keeper);
    let shop_id = visit.shop();
    let house_id = shop_books(&visit.world).1;
    let rescuer_id = visit.world.individuals.rescuer().unwrap();

    // Add a second living resident so duplicate-keeper checks use two real residents.
    let at = visit.world.observe().player.position;
    let second = crate::explore::residents::placed(&crate::explore::fixture::resident(
        2,
        (at.x, at.y),
        "町の住人",
    ));
    crate::explore::step::populate(
        &mut visit.world.individuals,
        &visit.world.area,
        SurfaceTuning::STANDARD,
        BTreeMap::new(),
        [(2, (at, second))].into(),
    );
    visit.world.refresh_objects();
    let other_resident = visit
        .world
        .individuals
        .residents()
        .into_iter()
        .find(|&id| id != keeper_id)
        .unwrap();
    let creature = visit.world.individuals.creatures()[0];
    let stocked_item = shop_books(&visit.world)
        .2
        .into_iter()
        .find(|(_, (holder, _))| *holder == shop_id)
        .unwrap()
        .0;

    let check_rejected = |label: &str, expected: Flaw, mutate: &dyn Fn(&mut World)| {
        let mut w = visit.world.clone();
        mutate(&mut w);
        assert_eq!(
            w.audit().err().unwrap().flaw,
            expected,
            "audit missed: {label}"
        );
        assert!(
            w.save_state().rebuild().is_none(),
            "rebuild accepted: {label}"
        );
    };

    // 1. Two keepers for one shop.
    check_rejected("two keepers for one shop", Flaw::Duty, &|w| {
        w.individuals.assign_shop(other_resident, shop_id);
    });

    // 2. Duty pointing at non-shop (trading house, rescuer, resident, item, dangling).
    for (label, target) in [
        ("duty -> trading house", house_id),
        ("duty -> rescuer", rescuer_id),
        ("duty -> resident", keeper_id),
        ("duty -> item", stocked_item),
    ] {
        check_rejected(label, Flaw::Duty, &|w| {
            w.individuals.assign_shop(other_resident, target);
        });
    }
    check_rejected("dangling duty", Flaw::Duty, &|w| {
        w.individuals.spoil(Spoil::DutyDangling, stocked_item, me);
    });

    // 3. Duty on non-person (creature, item, shop itself), with no other keeper holding the shop.
    for (label, holder) in [
        ("duty on creature", creature),
        ("duty on item", stocked_item),
        ("duty on shop", shop_id),
    ] {
        check_rejected(label, Flaw::Duty, &|w| {
            w.individuals.relieve_shop(keeper_id);
            w.individuals.assign_shop(holder, shop_id);
        });
    }

    let ground_item = visit
        .world
        .individuals
        .projection()
        .1
        .find(|(_, parts)| parts.item.is_some() && parts.position.is_some())
        .unwrap()
        .0;

    // 4. Shop with a ground place, and stocked item pointing at keeper body (old form).
    check_rejected("shop with ground place", Flaw::Changed, &|w| {
        w.individuals.spoil(Spoil::ShopSettled, stocked_item, me);
    });
    check_rejected("stocked at keeper body", Flaw::NoKeeper, &|w| {
        w.individuals.spoil(Spoil::NoKeeper, ground_item, keeper_id);
    });

    // 5. Money exceeding Purse::LIMIT.
    check_rejected("money over Purse::LIMIT", Flaw::Money, &|w| {
        w.individuals.fund(shop_id, Purse::LIMIT);
    });
}
