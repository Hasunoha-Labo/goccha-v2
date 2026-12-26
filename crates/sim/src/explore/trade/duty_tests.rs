//! Invariants of shop duty handover (`#124` unit 2), tested over generated seeds, event orders,
//! storage permutations, candidate states, death timings, save/load boundaries (SHOP-2), no-leak
//! and dead-keeper clothing guarantees (SHOP-1), and `changes.alter()` notification (SHOP-3).
use super::*;
use crate::explore::ecs::audit::Flaw;
use crate::explore::identity::PersistentId;
use crate::explore::step::Seen;
use crate::explore::time::{
    TICKS_PER_GAME_DAY as DAY, TICKS_PER_GAME_MINUTE as MINUTE, TICKS_PER_HOUR as HOUR,
};
use crate::explore::trade::{Purse, Shift, StockedBy, VACANCY_TICKS};
use crate::explore::world::combat::Injury;
use crate::explore::world::under_way::{Given, UnderWay};
use crate::explore::{Calling, Cell, LootRefusal, Phase, UNITS_PER_TILE};
use goccha_deeds::Ties;
use std::collections::{BTreeMap, BTreeSet};

fn calm_market() -> Content {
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

fn pos_of(world: &World, id: PersistentId) -> Pos {
    world.individuals.read_character(id, |at, _, _| at)
}

fn ledger(world: &World) -> (BTreeSet<PersistentId>, u64) {
    let mut items = BTreeSet::new();
    let mut money = 0u64;
    for (id, parts) in world.individuals.projection().1 {
        if let Some(Purse(held)) = parts.purse {
            money = money.checked_add(held).unwrap();
            assert!(money <= Purse::LIMIT);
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
            assert_eq!(places, 1, "item {id:?} in {places} places");
            assert!(items.insert(id));
        }
    }
    (items, money)
}

fn holders_of(world: &World, shop: PersistentId) -> Vec<PersistentId> {
    world
        .individuals
        .projection()
        .1
        .filter(|(_, parts)| parts.keeps_shop.is_some_and(|k| k.0 == shop))
        .map(|(id, _)| id)
        .collect()
}

fn shop_stock(world: &World, shop: PersistentId) -> BTreeMap<PersistentId, u64> {
    world
        .individuals
        .projection()
        .1
        .filter_map(|(id, parts)| {
            let StockedBy { shop: s, since } = parts.stocked_by?;
            (s == shop).then_some((id, since))
        })
        .collect()
}

fn resident_handle(world: &World, target: PersistentId) -> Option<ObservedId> {
    let me = world.control.0;
    world.individuals.read_observer(me, |seen, _| {
        seen?.records.iter().find_map(|(&id, k)| {
            (k.target == target && matches!(&k.state, Seen::Resident(s) if s.visible)).then_some(id)
        })
    })
}

fn visible_shop_stock(world: &World, shop: PersistentId) -> Vec<PersistentId> {
    let me = world.control.0;
    world.individuals.read_observer(me, |seen, _| {
        seen.unwrap()
            .records
            .values()
            .filter(|k| {
                matches!(&k.state, Seen::Held(s) if s.visible)
                    && world.individuals.stocked(shop, k.target).is_some()
            })
            .map(|k| k.target)
            .collect()
    })
}

/// Spawns an extra living resident with fighter body, routine and `ties` at `at`.
fn add_resident(world: &mut World, key: u32, at: Pos, name: &str, ties: Ties) -> PersistentId {
    let sample = world.individuals.residents()[0];
    let fighter = world.individuals.fighter(sample).unwrap();
    let drive = world.individuals.drive(sample).unwrap();
    let placement = crate::explore::fixture::resident(key, (at.x, at.y), name);
    let routine = crate::explore::residents::placed(&placement);
    crate::explore::step::populate(
        &mut world.individuals,
        &world.area,
        world.tuning,
        BTreeMap::new(),
        [(key, (at, routine))].into(),
    );
    let id = *world.individuals.residents().last().unwrap();
    world.individuals.make_fighter(id, fighter);
    world.individuals.give_drive(id, drive);
    world.individuals.set_ties(id, ties);
    world.refresh_objects();
    id
}

/// Advances ticks cleanly by setting the clock just before `target` when skipping days without
/// drawing, then ticking normally through the boundary.
fn advance_to(world: &mut World, target: u64) {
    assert!(target > world.tick);
    world.tick = target - 1;
    world.advance(TICK_MICROS);
}

/// Advances until `successor` stands at the store in `Calling::Shopkeeper`, checking audit every
/// tick: nobody dresses on the way there.
fn walk_to_post(world: &mut World, audit: &mut Audit, successor: PersistentId) -> u64 {
    for step in 1..=60 * TICKS_PER_SECOND {
        world.advance(TICK_MICROS);
        audit.check(world).unwrap();
        if world.individuals.calling(successor) == Some(Calling::Shopkeeper) {
            assert_stands_at_the_store(world, successor);
            return step;
        }
    }
    panic!("successor never reached shop post");
}

fn assert_stands_at_the_store(world: &World, keeper: PersistentId) {
    let store = post(world, world.individuals.kept_shop(keeper).unwrap()).place;
    let (at, moves) = world
        .individuals
        .read_character(keeper, |at, motion, _| (at, motion.velocity));
    assert!(crate::explore::spatial::within(at, store, TRADE_REACH));
    assert_eq!(moves, Default::default(), "dressed while walking");
}

fn post(world: &World, shop: PersistentId) -> Shift {
    let mut rows = world.individuals.projection().1;
    let (_, parts) = rows.find(|&(id, _)| id == shop).unwrap();
    parts.shop.unwrap().shift.unwrap()
}

/// Everything the game is told without asking about somebody.
fn told(w: &World) -> impl PartialEq + std::fmt::Debug + use<> {
    (
        w.observe(),
        w.objects(),
        w.things_after(None),
        w.own_reach(),
        w.money(),
    )
}

/// Over generated seeds, a duty vacant for less than [`VACANCY_TICKS`], if only by a tick, stays
/// where it is, and on that very tick passes to the townsperson without a duty. They walk to the store, dress once there, and open
/// trade with the shop's intact purse and stock (including caravan deliveries while vacant).
#[test]
fn vacancy_boundary_is_exact_and_successor_opens_shop_intact() {
    let content = calm_market();
    for seed in [1, 3, 7, 13, 29, 42] {
        let world = journey(seed, &content).opening_at(5, 50);
        let mut visit = Visit::begun(world);
        let (initial_items, initial_money) = ledger(&visit.world);
        let [keeper, neighbor] = visit.world.individuals.residents()[..] else {
            panic!("seed {seed}: expected keeper and duty-less townsperson");
        };
        let shop = visit.shop();
        assert_eq!(visit.world.individuals.kept_shop(keeper), Some(shop));
        assert_eq!(visit.world.individuals.kept_shop(neighbor), None);
        assert_eq!(visit.world.individuals.calling(neighbor), None);
        assert_eq!(holders_of(&visit.world, shop), [keeper]);

        // Keeper dies at death_tick.
        let death_tick = visit.world.tick;
        visit.world.injure(keeper, u32::MAX, &mut Vec::new());
        visit.audit.check(&visit.world).unwrap();
        assert_eq!(visit.world.query_trade(visit.keeper), Err(Unavailable));

        // An hour short: still vacant, neighbor has not taken over.
        advance_to(&mut visit.world, death_tick + VACANCY_TICKS - HOUR);
        visit.audit.check_later(&visit.world).unwrap();
        assert_eq!(visit.world.individuals.kept_shop(neighbor), None);
        assert_eq!(visit.world.individuals.calling(neighbor), None);
        assert!(holders_of(&visit.world, shop).len() <= 1);
        assert!(visible_shop_stock(&visit.world, shop).is_empty());

        // A tick short: still nothing.
        advance_to(&mut visit.world, death_tick + VACANCY_TICKS - 1);
        visit.audit.check_later(&visit.world).unwrap();
        assert_eq!(visit.world.individuals.kept_shop(neighbor), None);

        // The handover happens on this tick; dead keeper loses duty but keeps clothes.
        visit.world.advance(TICK_MICROS);
        visit.audit.check(&visit.world).unwrap();
        assert_eq!(visit.world.tick, death_tick + VACANCY_TICKS);
        assert_eq!(holders_of(&visit.world, shop), [neighbor]);
        assert_eq!(visit.world.individuals.kept_shop(keeper), None);
        assert_eq!(
            visit.world.individuals.calling(keeper),
            Some(Calling::Shopkeeper),
            "seed {seed}: SHOP-1 dead keeper must keep shopkeeper clothes"
        );
        let expected_purse = visit.world.individuals.purse(shop).unwrap();
        let expected_stock = shop_stock(&visit.world, shop);

        // Successor walks to the counter and dresses on arrival.
        walk_to_post(&mut visit.world, &mut visit.audit, neighbor);
        assert_eq!(
            visit.world.individuals.calling(neighbor),
            Some(Calling::Shopkeeper)
        );
        // Move traveller beside the store and verify trade works with intact purse & stock.
        let at_neighbor = pos_of(&visit.world, neighbor);
        visit
            .world
            .individuals
            .move_character(visit.world.control.0, |p, _, _| *p = at_neighbor);
        visit.world.refresh_objects();
        let handle = resident_handle(&visit.world, neighbor).unwrap();
        let view = visit.world.query_trade(handle).unwrap();
        assert_eq!(view.shop_money, expected_purse);
        assert_eq!(view.shop.len(), expected_stock.len());
        // Perform a real sale to confirm full trade operation and conservation.
        let sellable = view
            .bag
            .iter()
            .find(|r| r.refusal.is_none())
            .unwrap()
            .item
            .observed_id;
        visit.world.trade(handle, Sell(sellable)).unwrap();
        visit.audit.check(&visit.world).unwrap();
        assert_eq!(ledger(&visit.world), (initial_items, initial_money));

        // Non-death vacancy (relieve_shop): counts from when nobody holds it, not from a death.
        let mut vacant = journey(seed, &content);
        let [k2, n2] = vacant.individuals.residents()[..] else {
            panic!("seed {seed}");
        };
        let s2 = vacant.individuals.kept_shop(k2).unwrap();
        vacant.individuals.relieve_shop(k2);
        vacant.refresh_objects();
        vacant.advance(TICK_MICROS);
        let t0 = vacant.tick;
        advance_to(&mut vacant, t0 + VACANCY_TICKS - HOUR);
        assert_eq!(vacant.individuals.kept_shop(n2), None);
        advance_to(&mut vacant, t0 + VACANCY_TICKS - 1);
        assert_eq!(vacant.individuals.kept_shop(n2), None);
        vacant.advance(TICK_MICROS);
        // Either k2 (same household, smaller ID!) or n2 took over — specifically k2 since k2 is alive,
        // duty-less and in the shop's own household!
        assert_eq!(holders_of(&vacant, s2), [k2]);
    }
}

/// Same household beats same settlement regardless of ID; smallest PersistentId breaks ties;
/// storage order never changes the choice; dead/other-settlement/player-controlled candidates
/// are excluded; hurt, resting and far-away candidates are eligible.
#[test]
fn candidate_priority_filtering_and_storage_order_independence() {
    let content = calm_market();
    let base = journey(7, &content);
    let [keeper, town_neighbor] = base.individuals.residents()[..] else {
        panic!("expected two residents");
    };
    let shop = base.individuals.kept_shop(keeper).unwrap();
    let keeper_ties = base.individuals.ties(keeper);
    let neighbor_ties = base.individuals.ties(town_neighbor);
    assert_eq!(keeper_ties.settlement, neighbor_ties.settlement);
    assert_ne!(keeper_ties.home, neighbor_ties.home);
    let at_home = pos_of(&base, town_neighbor);

    // 1. Household priority: a higher-ID household member beats lower-ID town_neighbor.
    {
        let mut w = base.clone();
        let family_a = add_resident(&mut w, 10, at_home, "家族甲", keeper_ties);
        let family_b = add_resident(&mut w, 11, at_home, "家族乙", keeper_ties);
        assert!(town_neighbor < family_a && family_a < family_b);
        // Give control matching household ties too: control must NEVER become keeper!
        w.individuals.set_ties(w.control.0, keeper_ties);
        assert!(w.control.0 < family_a);

        // Permute storage row order via save/rebuild: result must be identical.
        let mut permuted = w.clone();
        let mut state = permuted.save_state();
        state.population.rows.reverse();
        permuted = state.rebuild().unwrap();

        for (label, world) in [("normal", &mut w), ("reversed storage", &mut permuted)] {
            world.injure(keeper, u32::MAX, &mut Vec::new());
            let dead_at = world.tick;
            advance_to(world, dead_at + VACANCY_TICKS);
            assert_eq!(holders_of(world, shop), [family_a], "{label}");
            assert_eq!(world.individuals.kept_shop(world.control.0), None);
        }
    }

    // 2. Dead household candidate skipped -> living higher-ID household candidate wins.
    //    If all household candidates are dead -> smallest-ID living settlement candidate wins.
    {
        let mut w = base.clone();
        let family_a = add_resident(&mut w, 10, at_home, "家族甲", keeper_ties);
        let family_b = add_resident(&mut w, 11, at_home, "家族乙", keeper_ties);
        let stranger = add_resident(
            &mut w,
            12,
            at_home,
            "旅人風",
            Ties {
                home: Some(9999),
                settlement: Some(99),
            },
        );
        w.injure(family_a, u32::MAX, &mut Vec::new());
        // Hurt family_b (wounded): still alive -> must be eligible!
        assert_eq!(w.injure(family_b, 10, &mut Vec::new()), Injury::Wounded);
        assert!(w.individuals.fighter(family_b).unwrap().alive());
        w.injure(keeper, u32::MAX, &mut Vec::new());
        let dead_at = w.tick;
        advance_to(&mut w, dead_at + VACANCY_TICKS);
        assert_eq!(
            holders_of(&w, shop),
            [family_b],
            "hurt household member must win"
        );
        assert_eq!(w.individuals.kept_shop(stranger), None);
    }

    // 2c. Traveller falls and sleeps through rescue while the vacancy ends: even if the
    //     traveller carries the same household ties, the traveller NEVER becomes keeper; the
    //     townsperson takes over cleanly during those hours of sleep.
    {
        let mut w = journey(7, &content);
        let [k, n] = w.individuals.residents()[..] else {
            panic!("expected two residents");
        };
        let s = w.individuals.kept_shop(k).unwrap();
        let k_ties = w.individuals.ties(k);
        w.individuals.set_ties(w.control.0, k_ties);
        w.injure(k, u32::MAX, &mut Vec::new());
        let dead_at = w.tick;
        advance_to(&mut w, dead_at + VACANCY_TICKS - HOUR);
        w.injure(w.control.0, u32::MAX, &mut Vec::new());
        let rescue_content = content
            .with(&[Change::new(
                Kind::Rescue,
                None,
                "/asleep_minutes",
                json!(180),
            )])
            .unwrap();
        w.rescue(&rescue_content).unwrap();
        assert_eq!(holders_of(&w, s), [n]);
        assert_eq!(w.individuals.kept_shop(w.control.0), None);
    }

    // 2b. Candidate resting at home at night (closed hours): takes duty as the vacancy ends, stays
    //     in everyday clothes while resting at home, then walks to the store at opening hour and
    //     dresses as shopkeeper once behind the counter.
    {
        let mut w = journey(7, &content).opening_at(1, 0);
        let [k, n] = w.individuals.residents()[..] else {
            panic!("expected two residents");
        };
        let s = w.individuals.kept_shop(k).unwrap();
        let mut audit = w.audit().unwrap();
        w.injure(k, u32::MAX, &mut Vec::new());
        let dead_at = w.tick;
        advance_to(&mut w, dead_at + VACANCY_TICKS);
        audit.check_later(&w).unwrap();
        assert_eq!(holders_of(&w, s), [n]);
        assert_eq!(
            w.individuals.calling(n),
            None,
            "resting night successor must not dress at home"
        );
        // Fast-forward to opening hour (06:00 -> +5h from 01:00) and walk to counter.
        advance_to(&mut w, dead_at + VACANCY_TICKS + 5 * HOUR);
        audit.check_later(&w).unwrap();
        walk_to_post(&mut w, &mut audit, n);
        assert_eq!(w.individuals.calling(n), Some(Calling::Shopkeeper));
    }

    // 3. Far-away candidate (placed far across the map) is eligible, takes duty, stays in
    //    everyday clothes while walking, and dresses + opens trade once at the store.
    {
        let mut w = base.clone();
        let far = (0..w.area.height())
            .flat_map(|y| (0..w.area.width()).map(move |x| Cell::new(x, y)))
            .filter(|&c| w.area.walkable(c))
            .max_by_key(|c| c.distance_squared(pos_of(&w, keeper).cell()))
            .unwrap()
            .center();
        w.individuals.move_character(town_neighbor, |p, _, k| {
            *p = far;
            k.perceive(&w.area, far.cell(), 0);
        });
        w.refresh_objects();
        w.injure(keeper, u32::MAX, &mut Vec::new());
        let dead_at = w.tick;
        advance_to(&mut w, dead_at + VACANCY_TICKS);
        assert_eq!(holders_of(&w, shop), [town_neighbor]);
        assert_eq!(
            w.individuals.calling(town_neighbor),
            None,
            "far successor must not change clothes before reaching the shop"
        );
    }

    // 4. All eligible candidates dead (only different-settlement stranger + player remain):
    //    shop stays closed forever, no panic, audit clean.
    {
        let mut w = base.clone();
        let _stranger = add_resident(
            &mut w,
            12,
            at_home,
            "他村人",
            Ties {
                home: Some(8888),
                settlement: Some(88),
            },
        );
        w.individuals.set_ties(w.control.0, keeper_ties);
        let mut audit = w.audit().unwrap();
        w.injure(keeper, u32::MAX, &mut Vec::new());
        w.injure(town_neighbor, u32::MAX, &mut Vec::new());
        let dead_at = w.tick;
        advance_to(&mut w, dead_at + VACANCY_TICKS + DAY);
        audit.check_later(&w).unwrap();
        assert_eq!(w.individuals.kept_shop(w.control.0), None);
        assert_eq!(w.individuals.kept_shop(_stranger), None);
        // Only the dead former keeper (or nobody) holds it; no living keeper exists.
        assert!(
            holders_of(&w, shop)
                .into_iter()
                .all(|id| !w.individuals.fighter(id).unwrap().alive())
        );
    }
}

/// Successor dies too (both after opening the shop and on the way there before ever dressing) ->
/// after another vacancy the next eligible person takes over, until none remain and the shop stays closed.
#[test]
fn chained_handover_when_successor_dies_too() {
    let content = calm_market();
    let mut w = journey(7, &content);
    let [keeper1, keeper2] = w.individuals.residents()[..] else {
        panic!("expected two residents");
    };
    let shop = w.individuals.kept_shop(keeper1).unwrap();
    let ties = w.individuals.ties(keeper2);
    let home = pos_of(&w, keeper2);
    let keeper3 = add_resident(&mut w, 10, home, "三人目", ties);
    let mut audit = w.audit().unwrap();
    let (items0, money0) = ledger(&w);

    // Keeper 1 dies -> vacancy -> Keeper 2 takes over, walks to counter, dresses, trades.
    w.injure(keeper1, u32::MAX, &mut Vec::new());
    let t1 = w.tick;
    advance_to(&mut w, t1 + VACANCY_TICKS);
    audit.check_later(&w).unwrap();
    assert_eq!(holders_of(&w, shop), [keeper2]);
    walk_to_post(&mut w, &mut audit, keeper2);
    assert_eq!(w.individuals.calling(keeper2), Some(Calling::Shopkeeper));

    // Keeper 2 dies -> vacancy -> Keeper 3 takes over; Keeper 2 keeps shopkeeper clothes (SHOP-1).
    w.injure(keeper2, u32::MAX, &mut Vec::new());
    let t2 = w.tick;
    advance_to(&mut w, t2 + VACANCY_TICKS);
    audit.check_later(&w).unwrap();
    assert_eq!(holders_of(&w, shop), [keeper3]);
    assert_eq!(w.individuals.calling(keeper2), Some(Calling::Shopkeeper));
    walk_to_post(&mut w, &mut audit, keeper3);
    assert_eq!(w.individuals.calling(keeper3), Some(Calling::Shopkeeper));

    // Keeper 3 dies -> vacancy -> nobody left, shop stays closed, ledger conserved.
    w.injure(keeper3, u32::MAX, &mut Vec::new());
    let t3 = w.tick;
    advance_to(&mut w, t3 + VACANCY_TICKS + HOUR);
    audit.check_later(&w).unwrap();
    assert_eq!(ledger(&w), (items0, money0));
    assert!(
        holders_of(&w, shop)
            .into_iter()
            .all(|id| !w.individuals.fighter(id).unwrap().alive())
    );

    // Also: successor dies on the way BEFORE reaching the store -> dies in everyday clothes,
    // after another vacancy the third person inherits cleanly.
    let mut w2 = journey(11, &content);
    let [a, b] = w2.individuals.residents()[..] else {
        panic!("expected two residents");
    };
    let s = w2.individuals.kept_shop(a).unwrap();
    let (at_b, ties_b) = (pos_of(&w2, b), w2.individuals.ties(b));
    let c = add_resident(&mut w2, 10, at_b, "後継者", ties_b);
    w2.injure(a, u32::MAX, &mut Vec::new());
    let ta = w2.tick;
    advance_to(&mut w2, ta + VACANCY_TICKS);
    assert_eq!(holders_of(&w2, s), [b]);
    assert_eq!(w2.individuals.calling(b), None);
    w2.injure(b, u32::MAX, &mut Vec::new());
    assert_eq!(w2.individuals.calling(b), None);
    let tb = w2.tick;
    advance_to(&mut w2, tb + VACANCY_TICKS);
    assert_eq!(holders_of(&w2, s), [c]);
}

/// Keeper dies during a trade, during a caravan hour, and before the traveller's first visit
/// (including during `UnderWay` before arrival).
#[test]
fn keeper_dies_during_trade_during_caravan_and_before_first_visit() {
    let content = calm_market();

    // 1. Dies during a trade (mid-visit after buy + sell).
    {
        let mut visit = Visit::begun(journey(7, &content).opening_at(5, 50));
        visit.earn(200);
        let (items0, money0) = ledger(&visit.world);
        let salve = visit
            .view()
            .shop
            .iter()
            .find(|r| r.item.name == "薬草軟膏")
            .unwrap()
            .item
            .observed_id;
        visit.trade(Buy(salve)).unwrap();
        let purse_after_buy = visit.world.individuals.purse(visit.shop()).unwrap();
        let [keeper, neighbor] = visit.world.individuals.residents()[..] else {
            panic!("two residents");
        };
        visit.world.injure(keeper, u32::MAX, &mut Vec::new());
        assert_eq!(visit.world.query_trade(visit.keeper), Err(Unavailable));
        let t = visit.world.tick;
        advance_to(&mut visit.world, t + VACANCY_TICKS);
        visit.audit.check_later(&visit.world).unwrap();
        walk_to_post(&mut visit.world, &mut visit.audit, neighbor);
        let at = pos_of(&visit.world, neighbor);
        visit
            .world
            .individuals
            .move_character(visit.world.control.0, |p, _, _| *p = at);
        visit.world.refresh_objects();
        let h = resident_handle(&visit.world, neighbor).unwrap();
        assert_eq!(
            visit.world.query_trade(h).unwrap().shop_money,
            purse_after_buy
        );
        assert_eq!(ledger(&visit.world), (items0, money0));
    }

    // 2. Dies right at a caravan hour: caravan delivers to the shop, and after the vacancy the
    //    successor inherits the restocked shelf & post-caravan purse.
    {
        let mut visit = Visit::begun(journey(13, &content).opening_at(5, 50));
        visit.earn(200);
        let salve = visit
            .view()
            .shop
            .iter()
            .find(|r| r.item.name == "薬草軟膏")
            .unwrap()
            .item
            .observed_id;
        visit.trade(Buy(salve)).unwrap();
        let shop = visit.shop();
        let [keeper, neighbor] = visit.world.individuals.residents()[..] else {
            panic!("two residents");
        };
        let purse_before = visit.world.individuals.purse(shop).unwrap();
        // Advance to 1 tick before 06:00 caravan, kill keeper, then step across 06:00.
        let caravan_tick = 6 * HOUR - (visit.world.start_minute as u64) * MINUTE;
        visit.world.tick = caravan_tick - 1;
        visit.world.injure(keeper, u32::MAX, &mut Vec::new());
        visit.world.advance(TICK_MICROS);
        visit.audit.check_later(&visit.world).unwrap();
        let purse_after_caravan = visit.world.individuals.purse(shop).unwrap();
        assert!(purse_after_caravan < purse_before, "caravan should restock");
        advance_to(&mut visit.world, caravan_tick - 1 + VACANCY_TICKS);
        visit.audit.check_later(&visit.world).unwrap();
        walk_to_post(&mut visit.world, &mut visit.audit, neighbor);
        let at = pos_of(&visit.world, neighbor);
        visit
            .world
            .individuals
            .move_character(visit.world.control.0, |p, _, _| *p = at);
        visit.world.refresh_objects();
        let h = resident_handle(&visit.world, neighbor).unwrap();
        let view = visit.world.query_trade(h).unwrap();
        assert_eq!(view.shop_money, purse_after_caravan);
        assert_eq!(
            view.shop
                .iter()
                .filter(|r| r.item.name == "薬草軟膏")
                .count(),
            3
        );
    }

    // 3. Dies before the traveller's first visit (traveller still at the town gate).
    {
        let mut w = journey(29, &content);
        let mut audit = w.audit().unwrap();
        let [keeper, neighbor] = w.individuals.residents()[..] else {
            panic!("two residents");
        };
        let shop = w.individuals.kept_shop(keeper).unwrap();
        w.injure(keeper, u32::MAX, &mut Vec::new());
        let t = w.tick;
        advance_to(&mut w, t + VACANCY_TICKS);
        audit.check_later(&w).unwrap();
        assert_eq!(holders_of(&w, shop), [neighbor]);
        walk_to_post(&mut w, &mut audit, neighbor);
        let at = pos_of(&w, neighbor);
        w.individuals.move_character(w.control.0, |p, _, k| {
            *p = at;
            k.perceive(&w.area, at.cell(), w.tick);
        });
        w.refresh_objects();
        let h = resident_handle(&w, neighbor).unwrap();
        assert!(w.query_trade(h).is_ok());

        // Also check UnderWay starts and arrives cleanly with both residents.
        let given = Given::at_midnight(&content, APPRAISAL, COMBAT, VITALS, Dungeons::built_in());
        let region = RegionInput::from_seed(7, SurfaceTuning::for_radius(64));
        let arrived = UnderWay::on_region(7, &region, &given)
            .unwrap()
            .arrive()
            .unwrap();
        assert_eq!(arrived.individuals.residents().len(), 2);
    }
}

/// SHOP-1: whoever is far from the store and from the successor, beside the dead keeper, is told
/// on every tick exactly what they are told in the same world where nobody can take the duty over:
/// events, sounds, clothes, order of rows, handles, land and every answer about the dead keeper.
#[test]
fn shop_1_nothing_from_afar_tells_that_the_duty_moved() {
    let content = calm_market();
    for seed in [3, 7, 13, 29] {
        let mut moved = journey(seed, &content);
        let [keeper, neighbor] = moved.individuals.residents()[..] else {
            panic!("expected two residents");
        };
        let me = moved.control.0;
        let shop = moved.individuals.kept_shop(keeper).unwrap();
        let store = post(&moved, shop).place.cell();
        let far = (0..moved.area.height())
            .flat_map(|y| (0..moved.area.width()).map(move |x| Cell::new(x, y)))
            .filter(|&c| moved.area.walkable(c))
            .max_by_key(|c| c.distance_squared(store))
            .unwrap();
        moved.individuals.move_character(me, |p, _, k| {
            *p = far.center();
            k.perceive(&moved.area, far, moved.tick);
        });
        moved
            .individuals
            .move_character(keeper, |p, _, _| *p = far.center());
        moved.refresh_objects();
        // The same world, but for the successor's bonds, which nobody is told of.
        let mut stays = moved.clone();
        stays.individuals.set_ties(neighbor, Ties::default());

        let died = moved.tick;
        for w in [&mut moved, &mut stays] {
            w.injure(keeper, u32::MAX, &mut Vec::new());
            advance_to(w, died + VACANCY_TICKS - 1);
        }
        let body = resident_handle(&moved, keeper).unwrap();
        let mut after = None;
        for _ in 0..90 * TICKS_PER_SECOND {
            let events = moved.advance(TICK_MICROS);
            assert_eq!(events, stays.advance(TICK_MICROS), "seed {seed}");
            assert_eq!(told(&moved), told(&stays), "seed {seed}");
            for w in [&moved, &stays] {
                let rows = w.objects().residents;
                let [row] = &rows[..] else {
                    panic!("seed {seed}: only the dead keeper is in sight: {rows:?}");
                };
                assert_eq!(row.observed_id, body);
                assert_eq!(row.look.unwrap().calling, Some(Calling::Shopkeeper));
                assert_eq!(row.pose.unwrap().phase, Phase::Fallen);
                assert_eq!(w.query_trade(body), Err(Unavailable));
                assert_eq!(w.query_loot(body), Err(LootRefusal::Unavailable));
            }
            if after.is_none() && moved.individuals.calling(neighbor) == Some(Calling::Shopkeeper) {
                after = Some(moved.tick + TICKS_PER_SECOND);
            }
            if after.is_some_and(|end| moved.tick >= end) {
                break;
            }
        }
        assert!(after.is_some(), "seed {seed}: nobody opened the store");
        assert_eq!(moved.land_since(0), stays.land_since(0));
        assert_eq!(holders_of(&moved, shop), [neighbor]);
        assert_eq!(holders_of(&stays, shop), [keeper]);
    }
}

/// SHOP-1: whoever walks beside the successor sees no other clothes and no trade before they
/// stand at the store.
#[test]
fn shop_1_the_successor_shows_nothing_before_they_stand_at_the_store() {
    let content = calm_market();
    let w = journey(7, &content);
    let [keeper, neighbor] = w.individuals.residents()[..] else {
        panic!("expected two residents");
    };
    let shop = w.individuals.kept_shop(keeper).unwrap();

    {
        let mut b = w.clone();
        let home = pos_of(&b, neighbor);
        b.individuals.move_character(b.control.0, |p, _, k| {
            *p = home;
            k.perceive(&b.area, home.cell(), 0);
        });
        b.refresh_objects();
        b.injure(keeper, u32::MAX, &mut Vec::new());
        let t = b.tick;
        advance_to(&mut b, t + VACANCY_TICKS - 1);
        // Put traveller right beside neighbor's current position (away from store).
        let at_n = pos_of(&b, neighbor);
        b.individuals.move_character(b.control.0, |p, _, k| {
            *p = at_n;
            k.perceive(&b.area, at_n.cell(), b.tick);
        });
        b.refresh_objects();
        let handle = resident_handle(&b, neighbor).unwrap();
        let order_before: Vec<_> = b
            .objects()
            .residents
            .iter()
            .map(|r| r.observed_id)
            .collect();
        let ev = b.advance(TICK_MICROS);
        assert!(ev.is_empty());
        assert_eq!(holders_of(&b, shop), [neighbor]);
        let row = b
            .objects()
            .residents
            .into_iter()
            .find(|r| r.observed_id == handle)
            .unwrap();
        assert_eq!(row.look.unwrap().calling, None, "dressed away from shop");
        assert_eq!(b.query_trade(handle), Err(Unavailable));
        assert!(visible_shop_stock(&b, shop).is_empty());
        let order_after: Vec<_> = b
            .objects()
            .residents
            .iter()
            .map(|r| r.observed_id)
            .collect();
        assert_eq!(order_after, order_before);

        // Along the whole way, at their side.
        let clothes = |w: &World| {
            let rows = w.objects().residents;
            let row = rows.into_iter().find(|r| r.observed_id == handle);
            row.unwrap().look.unwrap().calling
        };
        let store = post(&b, shop).place;
        for _ in 0..60 * TICKS_PER_SECOND {
            let at = pos_of(&b, neighbor);
            let me = b.control.0;
            let beside = Pos {
                x: at.x
                    + if store.x > at.x {
                        -UNITS_PER_TILE
                    } else {
                        UNITS_PER_TILE
                    },
                y: at.y,
            };
            b.individuals.move_character(me, |p, _, k| {
                *p = if b.area.walkable(beside.cell()) {
                    beside
                } else {
                    at
                };
                k.perceive(&b.area, p.cell(), b.tick);
            });
            b.advance(TICK_MICROS);
            if clothes(&b).is_some() {
                break;
            }
            assert_eq!(b.query_trade(handle), Err(Unavailable));
            assert!(visible_shop_stock(&b, shop).is_empty());
        }
        assert_eq!(clothes(&b), Some(Calling::Shopkeeper));
        assert_stands_at_the_store(&b, neighbor);
        assert!(b.query_trade(handle).is_ok());
    }
}

/// SHOP-2: a save at each of the ticks around the handover and around the successor's coming to the
/// store opens again, as the same world with the same future, whether the store was open or closed
/// when the duty moved, and with the traveller at the counter.
#[test]
fn shop_2_save_and_load_at_every_tick_around_handover_and_arrival() {
    const NEAR: u64 = 3;
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("handover.goccha");
    let hours =
        |seconds: u32| Change::new(Kind::Shopkeeper, None, "/schedule/dwell_seconds", seconds);
    let half_day = calm_market().with(&[hours(4320)]).unwrap();
    // When the duty moves, of the day, which begins with the departure: open, about to close, just
    // closed, and at night.
    let moments = [(7, 100), (13, 4318), (29, 4322), (7, 8600)];
    let mut open = BTreeSet::new();
    for (seed, second) in moments {
        let mut world = Visit::begun(journey(seed, &half_day)).world;
        let [keeper, neighbor] = world.individuals.residents()[..] else {
            panic!("expected two residents");
        };
        let shop = world.individuals.kept_shop(keeper).unwrap();
        let handover = 2 * DAY + second * TICKS_PER_SECOND;
        advance_to(&mut world, handover - VACANCY_TICKS);
        world.injure(keeper, u32::MAX, &mut Vec::new());
        advance_to(&mut world, handover - NEAR - 1);
        let stands = |w: &World| w.individuals.calling(neighbor) == Some(Calling::Shopkeeper);
        let next_opening = |w: &mut World| {
            let round = w.individuals.resident_mut(neighbor).1.round.clone();
            round.unwrap().daily.unwrap().departure_tick
        };

        // When they come to the store, found on a copy.
        let mut scout = world.clone();
        let jump = loop {
            if scout.tick == handover {
                let round = scout.individuals.resident_mut(neighbor).1.round.clone();
                open.insert(round.unwrap().at == 0);
            }
            if stands(&scout) {
                break None;
            }
            if scout.tick > handover + 60 * TICKS_PER_SECOND {
                break Some(next_opening(&mut scout));
            }
            scout.advance(TICK_MICROS);
        };
        if let Some(opening) = jump {
            advance_to(&mut scout, opening);
            for _ in 0..60 * TICKS_PER_SECOND {
                if stands(&scout) {
                    break;
                }
                scout.advance(TICK_MICROS);
            }
        }
        assert!(stands(&scout), "seed {seed} {second}: nobody came");
        let arrival = scout.tick;

        let mut kept: Option<World> = None;
        let mut saved = 0;
        while world.tick < arrival + NEAR {
            let turn = |w: &mut World| match jump {
                Some(to) if w.tick == handover + 60 * TICKS_PER_SECOND + 1 => {
                    advance_to(w, to);
                    Vec::new()
                }
                _ => w.advance(TICK_MICROS),
            };
            let events = turn(&mut world);
            if let Some(kept) = &mut kept {
                assert_eq!(turn(kept), events);
            }
            if world.tick.abs_diff(handover) > NEAR && world.tick.abs_diff(arrival) > NEAR {
                continue;
            }
            let mut resumed = reopen(&world, &half_day, &path);
            saved += 1;
            if world.tick == handover {
                kept = Some(resumed.clone());
            }
            let mut live = world.clone();
            for _ in 0..NEAR {
                assert_eq!(resumed.advance(TICK_MICROS), live.advance(TICK_MICROS));
            }
            assert!(same(&resumed, &live), "after tick {}", world.tick);
        }
        assert_eq!(saved, 2 * (2 * NEAR + 1), "seed {seed} {second}");
        assert!(stands(&world));
        // Opened at the handover and never again since.
        assert!(same(&kept.unwrap(), &world), "seed {seed} {second}");
        assert_eq!(holders_of(&world, shop), [neighbor]);
    }
    assert_eq!(open.len(), 2, "both while open and while closed");
}

/// Whatever hours the definitions allow, a new game of them can be saved and opened.
#[test]
fn every_allowed_schedule_makes_a_shop_that_can_be_saved() {
    let days = [2u32, 3, 49, 90, 8640];
    for (i, day) in days.into_iter().enumerate() {
        for part in [[1, 1, 1], [day - 1, day - 1, day - 1]] {
            let field = |name: &str, value: u32| {
                Change::new(Kind::Shopkeeper, None, &format!("/schedule/{name}"), value)
            };
            let content = OWN
                .with(&[
                    field("day_seconds", day),
                    field("departure_seconds", part[0]),
                    field("dwell_seconds", part[1]),
                    field("retry_seconds", part[2]),
                ])
                .unwrap();
            let w = journey(i as u64 + 1, &content);
            assert_eq!(w.individuals.residents().len(), 2);
            w.audit().unwrap();
            assert!(w.save_state().rebuild().is_some(), "{day} {part:?}");
        }
    }
}

/// SHOP-3: removing `changes.alter()` in `assign_shop` or `dress` must fail loudly when a
/// near-sighted observer with a purse stands still beside the counter.
#[test]
fn shop_3_assign_shop_and_dress_notify_near_sighted_observers() {
    let content = calm_market();
    let visit = Visit::begun(journey(7, &content));
    let shop = visit.shop();
    let [keeper, neighbor] = visit.world.individuals.residents()[..] else {
        panic!("expected two residents");
    };
    let counter = pos_of(&visit.world, keeper);
    // Switch the traveller to near-sighted (so `spared()` applies unless `changes.alter()` ran).
    let mut w = visit.world.near_sighted();
    w.individuals.move_character(w.control.0, |p, _, k| {
        *p = counter;
        k.perceive(&w.area, counter.cell(), w.tick);
    });
    w.individuals.move_character(neighbor, |p, _, k| {
        *p = counter;
        k.perceive(&w.area, counter.cell(), w.tick);
    });
    w.individuals.relieve_shop(keeper);
    // Settle Changes so the next refresh spares near-sighted observers unless altered!
    for _ in 0..2 {
        w.refresh_objects();
    }
    assert!(visible_shop_stock(&w, shop).is_empty());

    // 1. Pre-assign `neighbor` to an empty shop (already has `KeepsShop` + `Calling`), settle so
    //    `assign_shop` updates `KeepsShop` in place with NO archetype move, then assign `shop`:
    //    near-sighted observer MUST wake and see the shop's shelves!
    let empty = w.individuals.open_shop(
        0,
        crate::explore::trade::Prices::new(&content),
        Vec::new(),
        None,
        Ties::default(),
    );
    w.individuals.assign_shop(neighbor, empty);
    w.individuals.dress(neighbor, Calling::Shopkeeper);
    for _ in 0..2 {
        w.refresh_objects();
    }
    assert!(visible_shop_stock(&w, shop).is_empty());
    w.individuals.assign_shop(neighbor, shop);
    w.refresh_objects();
    assert!(
        !visible_shop_stock(&w, shop).is_empty(),
        "assign_shop failed to wake near-sighted observer"
    );

    // 2. Spawn a new resident at the tail of storage (so inserting `Calling` keeps body iteration
    //    order unchanged!), assign `shop` while away so they are undressed, place them at counter,
    //    settle, then call `dress`: shelf sightings MUST appear!
    w.individuals.relieve_shop(neighbor);
    let far = Pos {
        x: counter.x + 10 * UNITS_PER_TILE,
        y: counter.y,
    };
    let tail = add_resident(&mut w, 20, far, "末番", Ties::default());
    w.individuals.assign_shop(tail, shop);
    assert_eq!(w.individuals.calling(tail), None);
    w.individuals.move_character(tail, |p, _, _| *p = counter);
    for _ in 0..2 {
        w.refresh_objects();
    }
    assert!(visible_shop_stock(&w, shop).is_empty());
    w.individuals.dress(tail, Calling::Shopkeeper);
    w.refresh_objects();
    assert!(
        !visible_shop_stock(&w, shop).is_empty(),
        "dress failed to wake near-sighted observer"
    );
}

/// Broken vacancy, ties, calling, control-duty and shift records are refused by both audit and
/// load reconstruction.
#[test]
fn malformed_duty_vacancy_ties_calling_and_shift_are_refused() {
    let content = calm_market();
    let visit = Visit::new(&content);
    let shop = visit.shop();
    let [keeper, _] = visit.world.individuals.residents()[..] else {
        panic!("expected two residents");
    };
    let creature = visit.world.individuals.creatures()[0];
    let ground_item = visit
        .world
        .individuals
        .projection()
        .1
        .find(|(_, parts)| parts.item.is_some() && parts.position.is_some())
        .unwrap()
        .0;

    // 1. vacant_since set while living keeper holds duty -> rejected by both audit and rebuild.
    {
        let mut w = visit.world.clone();
        w.individuals.note_vacant(shop, w.tick);
        assert_eq!(w.audit().err().unwrap().flaw, Flaw::Duty);
        assert!(w.save_state().rebuild().is_none());
    }
    // 2. vacant_since > tick -> rejected by both audit and rebuild.
    {
        let mut w = visit.world.clone();
        w.injure(keeper, u32::MAX, &mut Vec::new());
        w.individuals.note_vacant(shop, w.tick);
        // Move tick backwards below vacant_since via direct save tamper + direct note on fresh vacant.
        let mut w2 = visit.world.clone();
        w2.individuals.relieve_shop(keeper);
        w2.individuals.note_vacant(shop, w2.tick + 10);
        assert_eq!(w2.audit().err().unwrap().flaw, Flaw::Duty);
        assert!(w2.save_state().rebuild().is_none());
    }
    // 3. KeepsShop on player-controlled body (`control`) -> rejected on rebuild.
    {
        let mut w = visit.world.clone();
        w.individuals.relieve_shop(keeper);
        w.individuals.assign_shop(w.control.0, shop);
        assert!(w.save_state().rebuild().is_none());
    }
    // 4. Calling or Ties on non-persons (creature, item, shop) -> rejected by audit and rebuild.
    for (label, target) in [
        ("creature", creature),
        ("item", ground_item),
        ("shop", shop),
    ] {
        let mut w_call = visit.world.clone();
        w_call.individuals.dress(target, Calling::Shopkeeper);
        assert_eq!(
            w_call.audit().err().unwrap().flaw,
            Flaw::Duty,
            "audit calling on {label}"
        );
        assert!(
            w_call.save_state().rebuild().is_none(),
            "rebuild calling on {label}"
        );

        let mut w_ties = visit.world.clone();
        w_ties.individuals.set_ties(
            target,
            Ties {
                home: Some(1),
                settlement: Some(1),
            },
        );
        assert_eq!(
            w_ties.audit().err().unwrap().flaw,
            Flaw::Duty,
            "audit ties on {label}"
        );
        assert!(
            w_ties.save_state().rebuild().is_none(),
            "rebuild ties on {label}"
        );
    }
    // 5. Invalid Shift bounds are refused by Shift::valid and on load.
    let valid_shift = Shift {
        place: pos_of(&visit.world, keeper),
        stay_ticks: 10,
        departure_tick: 1,
        day_ticks: 100.try_into().unwrap(),
        retry_ticks: 5,
    };
    assert!(valid_shift.valid(&visit.world.area));
    for bad in [
        Shift {
            place: Pos { x: -1, y: -1 },
            ..valid_shift
        },
        Shift {
            departure_tick: 0,
            ..valid_shift
        },
        Shift {
            stay_ticks: 0,
            ..valid_shift
        },
        Shift {
            stay_ticks: 100,
            ..valid_shift
        },
        Shift {
            retry_ticks: 0,
            ..valid_shift
        },
        Shift {
            retry_ticks: 100,
            ..valid_shift
        },
    ] {
        assert!(!bad.valid(&visit.world.area), "{bad:?}");
    }
}

/// Every generated town settles a shopkeeper plus one duty-less townsperson with distinct homes,
/// matching settlement ties, valid daily rounds, distinct names and non-overlapping starts.
#[test]
fn every_generated_town_has_a_duty_less_townsperson() {
    for seed in 1..=24 {
        let w = journey(seed, &MARKET);
        let residents = w.individuals.residents();
        assert_eq!(residents.len(), 2, "seed {seed}");
        let [keeper, neighbor] = residents[..] else {
            unreachable!()
        };
        let shop = w.individuals.kept_shop(keeper).unwrap();
        assert_eq!(w.individuals.kept_shop(neighbor), None);
        assert_eq!(w.individuals.calling(keeper), Some(Calling::Shopkeeper));
        assert_eq!(w.individuals.calling(neighbor), None);
        assert_ne!(pos_of(&w, keeper), pos_of(&w, neighbor), "seed {seed}");
        let kt = w.individuals.ties(keeper);
        let nt = w.individuals.ties(neighbor);
        assert!(kt.home.is_some() && nt.home.is_some() && kt.home != nt.home);
        assert!(kt.settlement.is_some() && kt.settlement == nt.settlement);
        assert_ne!(
            w.individuals.look(keeper, w.seed).number,
            w.individuals.look(neighbor, w.seed).number
        );
        // Must have a real body & valid audit.
        assert!(w.individuals.fighter(neighbor).unwrap().alive());
        assert_eq!(holders_of(&w, shop), [keeper]);
        w.audit().unwrap();
    }
}

/// Whoever cannot get to the store does not dress where they are held up.
#[test]
fn a_successor_held_up_on_the_way_does_not_dress_there() {
    for seed in [3, 7, 13, 29] {
        let mut w = journey(seed, &calm_market());
        let [keeper, neighbor] = w.individuals.residents()[..] else {
            panic!("expected two residents");
        };
        w.injure(keeper, u32::MAX, &mut Vec::new());
        let handover = w.tick + VACANCY_TICKS;
        advance_to(&mut w, handover);
        assert!(w.individuals.kept_shop(neighbor).is_some());
        let since = w.tick;
        let round = w.individuals.resident_mut(neighbor).1.round.as_mut();
        let round = round.unwrap();
        (round.at, round.arrived_at) = (0, None);
        round.phase = goccha_residents::Phase::Blocked { since };
        for _ in 0..TICKS_PER_SECOND {
            w.advance(TICK_MICROS);
            assert_eq!(w.individuals.calling(neighbor), None, "seed {seed}");
        }
    }
}

/// On land of the size that is played, the store is open again within two minutes.
#[test]
fn the_store_opens_again_on_land_of_full_size() {
    for seed in 5..=8 {
        let region = RegionInput::from_seed(seed, SurfaceTuning::STANDARD);
        let dungeons = Dungeons::built_in();
        let world = World::expedition(seed, &region, &MARKET, APPRAISAL, COMBAT, VITALS, dungeons);
        let mut w = world.unwrap();
        let [keeper, neighbor] = w.individuals.residents()[..] else {
            panic!("expected two residents");
        };
        w.injure(keeper, u32::MAX, &mut Vec::new());
        let handover = w.tick + VACANCY_TICKS;
        advance_to(&mut w, handover);
        let opened = (0..120 * TICKS_PER_SECOND).any(|_| {
            w.advance(TICK_MICROS);
            w.individuals.calling(neighbor).is_some()
        });
        assert!(opened, "seed {seed}");
        assert_stands_at_the_store(&w, neighbor);
    }
}

/// Whenever of the day the keeper dies, whoever takes over opens the store within a minute after
/// half an hour of play. Only when it is closed by then, or closes before they are there, does the
/// traveller wait on, for the next opening. The hours stay what they were: it closes when it would
/// have closed.
#[test]
fn the_store_is_open_half_an_hour_after_a_death_at_any_time_of_the_day() {
    const MINUTE_OF_PLAY: u64 = 60 * TICKS_PER_SECOND;
    let content = calm_market();
    let mut opened_later = 0;
    // Evenly over the day, and close together where the store closes in between.
    let even = (0..24).map(|n| n * DAY / 24);
    let night = (0..12).map(|n| DAY - 30 * MINUTE_OF_PLAY - (n * 15 + 1) * TICKS_PER_SECOND);
    for (n, second) in even.chain(night).enumerate() {
        let seed = n as u64 % 6 + 1;
        let mut w = journey(seed, &content);
        let [keeper, neighbor] = w.individuals.residents()[..] else {
            panic!("expected two residents");
        };
        let shift = post(&w, w.individuals.kept_shop(keeper).unwrap());
        let died = DAY + second;
        advance_to(&mut w, died);
        w.injure(keeper, u32::MAX, &mut Vec::new());
        // The clock jumps ahead to the last round of the successor before the vacancy ends.
        advance_to(&mut w, died + 27 * MINUTE_OF_PLAY);
        let opened = (0..7 * MINUTE_OF_PLAY).find_map(|_| {
            w.advance(TICK_MICROS);
            let opened = w.individuals.calling(neighbor).is_some();
            opened.then_some(w.tick)
        });
        let case = format!("seed {seed}, died {second} ticks into the day");
        let opened = opened.unwrap_or_else(|| panic!("{case}: still closed"));
        let due = died + 30 * MINUTE_OF_PLAY;
        let day = shift.day_ticks.get();
        let today = due - (due - shift.departure_tick) % day;
        let closes = today + shift.stay_ticks;
        let in_time = opened < closes;
        let from = if in_time { due } else { today + day };
        assert!((from..from + MINUTE_OF_PLAY).contains(&opened), "{case}");
        assert!(in_time || due + MINUTE_OF_PLAY > closes, "{case}");
        opened_later += u32::from(!in_time);
        // It closes at its own time.
        let at_work = |w: &mut World| {
            let round = w.individuals.resident_mut(neighbor).1.round.clone();
            round.unwrap().at == 0
        };
        if in_time {
            if w.tick + 1 < closes {
                advance_to(&mut w, closes - 1);
            }
            assert!(at_work(&mut w), "{case}: closed early");
            advance_to(&mut w, closes);
            assert!(!at_work(&mut w), "{case}: did not close");
        }
    }
    assert!(opened_later > 3, "{opened_later} waited for the opening");
}

/// A save in which the vacancy is already over, as when there was nobody to take the duty over, is
/// a good save, and once there is somebody the duty passes on with the first tick after opening it.
#[test]
fn a_saved_vacancy_that_is_over_passes_on_at_once() {
    let content = calm_market();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("vacant.goccha");
    for (seed, over) in [(3, 0), (7, HOUR), (13, 3 * DAY)] {
        let mut w = journey(seed, &content);
        let [keeper, neighbor] = w.individuals.residents()[..] else {
            panic!("expected two residents");
        };
        let shop = w.individuals.kept_shop(keeper).unwrap();
        let ties = w.individuals.ties(neighbor);
        w.individuals.set_ties(neighbor, Ties::default());
        w.injure(keeper, u32::MAX, &mut Vec::new());
        let died = w.tick;
        advance_to(&mut w, died + VACANCY_TICKS + over);
        assert_eq!(holders_of(&w, shop), [keeper]);
        w.individuals.set_ties(neighbor, ties);
        let mut resumed = reopen(&w, &content, &path);
        assert_eq!(holders_of(&resumed, shop), [keeper], "seed {seed}");
        resumed.advance(TICK_MICROS);
        assert_eq!(holders_of(&resumed, shop), [neighbor], "seed {seed}");
        let mut audit = resumed.audit().unwrap();
        walk_to_post(&mut resumed, &mut audit, neighbor);
    }
}
