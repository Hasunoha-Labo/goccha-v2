use super::*;
use crate::explore::Dungeons;
use crate::explore::items::shipped::{
    OWN, cached, def_departure_weight, def_item_weight, edited, gather, kitted,
};
use crate::explore::time::TICKS_PER_HOUR;

use crate::explore::{
    BagAction, BagRefusal, BurdenTier, HungerTier, ItemAction, Kind, MOVE_FULL, Query, RegionInput,
    TICK_MICROS,
};
use goccha_vitals::{LawsError, Pace};

const LAWS: &str = include_str!("../../../../../../content/vitals/metabolism.tsv");
const RULES: &str = include_str!("../../../../../../client/combat.tsv");
const APPRAISAL: &str = include_str!("../../../../../../content/knowledge/appraisal.tsv");
const M: u64 = TICKS_PER_GAME_MINUTE;
const MEAL: u64 = 6 * M;
const REGEN: u64 = 2 * TICKS_PER_SECOND;

fn region() -> RegionInput {
    RegionInput::from_seed(7, SurfaceTuning::for_radius(64))
}

/// The one new-game path, with the given body laws.
fn fighting(laws: &str) -> Option<World> {
    World::expedition(
        7,
        &region(),
        &OWN,
        APPRAISAL,
        RULES,
        laws,
        Dungeons::built_in(),
    )
    .ok()
}

fn start() -> World {
    fighting(LAWS).unwrap()
}

fn overburdened_permille() -> u32 {
    LAWS.lines()
        .find_map(|line| {
            line.strip_prefix("burden\toverburdened\t")?
                .split('\t')
                .next()?
                .parse()
                .ok()
        })
        .unwrap()
}

/// The cache holds a golden sword instead of the lighter silver one, with a heavier stone beside it:
/// the golden sword's real weight pushes the kit over the overburdened threshold, while an iron
/// sword's would not.
fn heavy_content() -> Content {
    let gold = cached(&OWN, "gold");
    let max_g = gold.ability_effects().ordinary_load_g.get();
    let threshold_g = (u64::from(max_g) * u64::from(overburdened_permille())).div_ceil(1000) as u32;
    let scroll_g = def_item_weight(&gold, "scroll_identify");
    let departure_g = def_departure_weight(&gold, None);
    let stone_g = threshold_g + scroll_g + 150 - departure_g;
    edited(
        &gold,
        Kind::Item,
        Some("stone_chunk"),
        [("/base_weight_grams", stone_g)],
    )
}

fn start_heavy() -> World {
    let items = heavy_content();
    World::expedition(
        7,
        &region(),
        &items,
        APPRAISAL,
        RULES,
        LAWS,
        Dungeons::built_in(),
    )
    .unwrap()
}

fn tick(w: &mut World) -> Vec<Event> {
    w.advance(TICK_MICROS)
}

/// Moves the clock to just before `to`, then runs that tick, so perception
/// is current again (a saved world must be one a tick produced).
fn jump(w: &mut World, to: u64) -> Vec<Event> {
    w.tick = to - 1;
    tick(w)
}

/// Just past the next meal boundary, so a short test sees no decay.
fn after_meal(w: &mut World) {
    let to = w.tick.next_multiple_of(MEAL) + 1;
    jump(w, to);
}

/// What a resumed game must reproduce. `World` equality also counts
/// test-only route plans, which a rebuild starts again from zero.
fn same(a: &World, b: &World) {
    assert_eq!(a.tick, b.tick);
    assert_eq!(a.observe(), b.observe());
    assert_eq!(a.objects(), b.objects());
    assert_eq!(body(a), body(b));
    assert_eq!(a.vitals(), b.vitals());
}

/// Runs whole ticks until the world's tick is `to`.
fn run_to(w: &mut World, to: u64) -> Vec<Event> {
    let mut events = Vec::new();
    while w.tick < to {
        events.extend(tick(w));
    }
    events
}

fn body(w: &World) -> Vitals {
    w.individuals.metabolism(w.control.0).unwrap().state
}

fn set(w: &mut World, f: impl FnOnce(&mut Vitals)) {
    let actor = w.control.0;
    w.individuals.with_metabolism(actor, |_, v| f(v));
}

fn health(w: &World) -> (u16, u16) {
    w.objects()
        .combatants
        .iter()
        .find_map(|c| c.health)
        .unwrap()
}

fn wound(w: &mut World, amount: u32) {
    let actor = w.control.0;
    assert_eq!(
        w.injure(actor, amount, &mut Vec::new()),
        super::combat::Injury::Wounded
    );
}

/// Satiety less the walked fraction, in carry units: what is left to spend.
fn reserve(w: &World) -> u128 {
    let v = body(w);
    let den = u128::from(laws(w).burden_denominator());
    u128::from(v.satiety) * den - u128::from(v.burden_carry)
}

fn laws(w: &World) -> Arc<Laws> {
    Arc::clone(w.individuals.metabolism(w.control.0).unwrap().laws())
}

fn take_all(w: &mut World) {
    for item in w.objects().items {
        if w.query(Query::PickUp(item.observed_id)).is_err() {
            w.apply(Command::MoveTo(item.position)).unwrap();
            for _ in 0..TICKS_PER_SECOND * 60 {
                tick(w);
                if w.query(Query::PickUp(item.observed_id)).is_ok() {
                    break;
                }
            }
            w.apply(Command::Stop).unwrap();
        }
        gather(w, item.observed_id).unwrap();
    }
}

fn carried(w: &World, name: &str) -> crate::explore::CarriedItem {
    w.objects()
        .bag
        .items
        .into_iter()
        .find(|r| r.name == name)
        .unwrap()
}

#[test]
fn laws_are_checked_whole_before_any_body_exists() {
    let units = UNITS;
    assert!(Laws::parse(LAWS, units).is_ok());
    for (from, to) in [
        ("vitals\t1\t1", "vitals\t2\t1"),
        ("vitals\t1\t1", "vitals\t1\t0"),
        ("species\thuman\t32", "species\thuman\t032"),
        ("species\thuman\t32", "species\tHuman\t32"),
        ("\t1000\t750\t", "\t1000\t1001\t"),
        ("tier\tnormal\t350", "tier\tnormal\t900"),
        ("tier\tstarving\t0", "tier\tstarving\t1"),
        ("tier\thungry\t120\t0", "tier\thungry\t120\t2"),
        ("protagonist\thuman", "protagonist\televen"),
        ("burden\toverburdened\t850", "burden\toverburdened\t1000"),
        ("burden\tnormal\t0", "burden\tnormal\t1"),
        ("burden\toverloaded", "burden\theavy"),
        ("sp_regen\t2\t1", "sp_regen\t0\t1"),
        ("deprivation\t60", "deprivation\t-60"),
    ] {
        assert!(LAWS.contains(from), "{from}");
        let changed = LAWS.replacen(from, to, 1);
        assert!(Laws::parse(&changed, units).is_err(), "{to}");
        assert!(fighting(&changed).is_none(), "{to}");
    }
    let doubled = format!("{LAWS}sp_regen\t2\t1\n");
    assert!(matches!(
        Laws::parse(&doubled, units),
        Err(LawsError::Duplicate(_))
    ));
    let missing = LAWS.replacen("hp_regen\t1\t1\n", "", 1);
    assert_eq!(Laws::parse(&missing, units), Err(LawsError::Incomplete));
}

#[test]
fn a_new_traveller_gets_the_protagonist_body_once() {
    let w = start();
    assert_eq!(
        w.vitals(),
        Some(VitalsView {
            sp: 32,
            max_sp: 32,
            hunger: 750,
            max_hunger: 1000,
            hunger_tier: HungerTier::Normal,
            needs_food: true,
            burden_tier: BurdenTier::Normal,
            burden_threshold_permille: 850,
        })
    );
    // Restoring or re-running start never issues a second body.
    assert!(w.clone().with_vitals(LAWS).is_none());
    // Starvation must reach an HP owner.
    let unarmed = World::prepared(7, &region(), &OWN, APPRAISAL).unwrap();
    assert!(unarmed.vitals().is_none());
    assert!(unarmed.with_vitals(LAWS).is_none());
    let mut late = World::prepared(7, &region(), &OWN, APPRAISAL)
        .unwrap()
        .with_encounter(RULES, &OWN)
        .unwrap();
    tick(&mut late);
    assert!(late.with_vitals(LAWS).is_none());
    // Only the traveller metabolises.
    assert_eq!(w.individuals.metabolisers(), vec![w.control.0]);
}

#[test]
fn satiety_falls_on_meal_boundaries_and_tiers_follow_the_thresholds() {
    let mut w = start();
    w.tick = 10 * MEAL - 2;
    tick(&mut w);
    assert_eq!(body(&w).satiety, 750);
    tick(&mut w);
    assert_eq!(body(&w).satiety, 749);
    for (satiety, tier) in [
        (1000, HungerTier::Full),
        (850, HungerTier::Full),
        (849, HungerTier::Normal),
        (350, HungerTier::Normal),
        (349, HungerTier::Hungry),
        (120, HungerTier::Hungry),
        (119, HungerTier::Starving),
        (0, HungerTier::Starving),
    ] {
        set(&mut w, |v| v.satiety = satiety);
        assert_eq!(w.vitals().unwrap().hunger_tier, tier, "{satiety}");
    }
    // v1 species_life_tests: 120 minutes cost a human 20, and 17 + 103
    // minutes equal 120, from any start.
    let laws = laws(&w);
    for offset in [0, 1, MEAL - 1, 7 * M + 5] {
        let mut v = laws.spawn("human").unwrap();
        v.satiety = 1000;
        for t in offset + 1..=offset + 120 * M {
            laws.elapse(&mut v, t, true, Pace::ORDINARY);
        }
        assert_eq!(v.satiety, 980);
    }
}

#[test]
fn split_batched_and_restored_ticks_agree_across_every_boundary() {
    let mut w = start();
    wound(&mut w, 3);
    // Cross an hour that is also a meal, minute and regeneration boundary,
    // from normal into hungry.
    jump(&mut w, TICKS_PER_HOUR - 40);
    set(&mut w, |v| {
        v.satiety = 350;
        v.sp = 10;
    });
    let mut batched = w.clone();
    let mut restored = w.save_state().rebuild().unwrap();
    for _ in 0..80 {
        tick(&mut w);
    }
    for _ in 0..5 {
        batched.advance(16 * TICK_MICROS);
    }
    for _ in 0..40 {
        tick(&mut restored);
    }
    let mut restored = restored.save_state().rebuild().unwrap();
    for _ in 0..40 {
        tick(&mut restored);
    }
    assert_eq!(w.tick, TICKS_PER_HOUR + 40);
    assert_eq!(batched, w);
    same(&restored, &w);
    assert_eq!(body(&w).satiety, 349);
}

#[test]
fn simultaneous_boundaries_recover_by_the_old_tier_and_deprive_by_the_new_one() {
    // v1 order: _tick_regen, then advance_time (decay, then hourly loss).
    let mut w = start();
    wound(&mut w, 5);
    let (hp, max) = health(&w);
    w.tick = TICKS_PER_HOUR - 1;
    set(&mut w, |v| {
        v.satiety = 350;
        v.sp = 10;
    });
    tick(&mut w);
    for every in [REGEN, M, MEAL, TICKS_PER_HOUR] {
        assert!(w.tick.is_multiple_of(every), "all boundaries coincide");
    }
    let v = body(&w);
    assert_eq!((v.satiety, v.sp), (349, 10), "+1 regen, then -1 hungry");
    assert_eq!(health(&w), (hp + 1, max));
}

#[test]
fn hunger_stops_recovery_and_starvation_injures_until_the_body_falls() {
    let mut w = start();
    wound(&mut w, 5);
    let (hp, max) = health(&w);
    set(&mut w, |v| v.sp = 10);
    w.tick = 3 * M - REGEN;
    run_to(&mut w, 3 * M);
    assert_eq!(body(&w).sp, 11);
    assert_eq!(health(&w), (hp + 1, max));

    set(&mut w, |v| v.satiety = 300);
    run_to(&mut w, 4 * M);
    assert_eq!(body(&w).sp, 11, "no SP regeneration when hungry");
    assert_eq!(health(&w), (hp + 1, max), "no HP regeneration when hungry");
    w.tick = TICKS_PER_HOUR - 1;
    tick(&mut w);
    assert_eq!(body(&w).sp, 10, "hourly SP loss when hungry");
    assert_eq!(health(&w), (hp + 1, max), "hungry does not injure");

    set(&mut w, |v| v.satiety = 100);
    w.tick = 2 * TICKS_PER_HOUR - 1;
    tick(&mut w);
    assert_eq!(body(&w).sp, 9);
    assert_eq!(health(&w), (hp, max), "starvation injures through HP");

    wound(&mut w, u32::from(hp) - 1);
    w.tick = 3 * TICKS_PER_HOUR - 1;
    tick(&mut w);
    assert_eq!(health(&w), (0, max));
    assert!(w.fallen());
    let frozen = body(&w);
    w.tick = 4 * TICKS_PER_HOUR - 1;
    tick(&mut w);
    assert_eq!(
        body(&w),
        frozen,
        "a fallen body neither decays nor recovers"
    );
}

#[test]
fn eating_a_ration_recovers_until_nothing_would_change() {
    let mut w = start();
    take_all(&mut w);
    let ration = carried(&w, "携帯食");
    assert_eq!(ration.count, 2);
    assert!(ration.actions.contains(&ItemAction::Use));
    assert_eq!(ration.description, "満腹度を 320、体力を 4 回復");
    let weight = w.objects().bag.weight_g;

    // 850..999 is full but still eats; the gain clamps at the maximum.
    set(&mut w, |v| v.satiety = 999);
    w.bag_action(BagAction::Use(ration.observed_id)).unwrap();
    assert_eq!(body(&w).satiety, 1000);
    assert_eq!(carried(&w, "携帯食").count, 1);
    assert_eq!(w.objects().bag.weight_g, weight - 300);

    // A pure food gain of zero is no effect: nothing is spent or changed.
    let ration = carried(&w, "携帯食");
    let before = w.clone();
    assert_eq!(
        w.bag_action(BagAction::Use(ration.observed_id)),
        Err(BagRefusal::NoEffect)
    );
    assert_eq!(w, before);

    // The same ration still heals a wound once, at full satiety.
    wound(&mut w, 6);
    let (hp, max) = health(&w);
    w.bag_action(BagAction::Use(ration.observed_id)).unwrap();
    assert_eq!(health(&w), (hp + 4, max));
    assert_eq!(body(&w).satiety, 1000);
    assert!(w.objects().bag.items.iter().all(|r| r.name != "携帯食"));
}

/// The closed list of what a bag action is. A new one must be tried here.
fn code(action: BagAction) -> &'static str {
    match action {
        BagAction::Equip(_) => "equip",
        BagAction::Unequip(_) => "unequip",
        BagAction::Use(_) => "use",
        BagAction::Move(..) => "move",
        BagAction::Rotate(_) => "rotate",
        BagAction::Pack => "pack",
        BagAction::SortWeight => "sort_weight",
        BagAction::Identify(_) => "identify",
        BagAction::IdentifyScroll(_) => "identify_scroll",
        BagAction::Repair(_) => "repair",
        BagAction::Drop(_) => "drop",
    }
}

/// #167, #169: at 0 HP the bag could still be eaten from, worn and mended.
/// Each action below really changes the same world while its traveller lives.
#[test]
fn a_fallen_traveller_changes_nothing_in_the_bag() {
    let mut alive = World::expedition(
        7,
        &region(),
        &kitted(1),
        APPRAISAL,
        RULES,
        LAWS,
        Dungeons::built_in(),
    )
    .unwrap();
    take_all(&mut alive);
    for worn in ["鉄製の剣", "鉄製の胸当て"] {
        let id = carried(&alive, worn).observed_id;
        alive.bag_action(BagAction::Equip(id)).unwrap();
    }
    // Lay a sword where it has room to turn, so rotating works too.
    let cells = || (0..16).flat_map(|x| (0..8).map(move |y| (x, y)));
    let sword = carried(&alive, "未鑑定の剣").observed_id;
    let (x, y) = cells()
        .find(|&(x, y)| {
            let mut w = alive.clone();
            w.bag_action(BagAction::Move(sword, x, y)).is_ok()
                && w.bag_action(BagAction::Rotate(sword)).is_ok()
        })
        .unwrap();
    alive.bag_action(BagAction::Move(sword, x, y)).unwrap();
    wound(&mut alive, 6);
    assert_eq!(body(&alive).satiety, 750);

    let mut fallen = alive.clone();
    let actor = fallen.control.0;
    assert_eq!(
        fallen.injure(actor, u32::MAX, &mut Vec::new()),
        super::combat::Injury::Fell
    );
    let before = fallen.clone();

    let mut tried = vec![BagAction::Pack, BagAction::SortWeight];
    for id in alive.objects().bag.items.iter().map(|r| r.observed_id) {
        tried.extend([
            BagAction::Equip(id),
            BagAction::Unequip(id),
            BagAction::Use(id),
            BagAction::Rotate(id),
            BagAction::Identify(id),
            BagAction::IdentifyScroll(id),
            BagAction::Repair(id),
            BagAction::Drop(id),
        ]);
    }
    tried.extend(cells().map(|(x, y)| BagAction::Move(sword, x, y)));
    let mut works = Vec::new();
    for action in tried {
        let mut living = alive.clone();
        if living.bag_action(action).is_ok() && living != alive {
            works.push(action);
        }
        // The refusal comes first, so it tells nothing about the bag either.
        assert_eq!(
            fallen.bag_action(action),
            Err(BagRefusal::Fallen),
            "{action:?}"
        );
        assert!(fallen == before, "{action:?} changed a fallen traveller");
    }
    let codes: std::collections::BTreeSet<_> = works.iter().map(|&a| code(a)).collect();
    let every = ItemAction::ALL.iter().map(|a| a.code());
    assert_eq!(
        codes,
        every.chain(BagAction::BAG_CODES).collect(),
        "every kind of action works for the living"
    );
    for name in ["携帯食", "薬草軟膏", "砥石"] {
        let used = BagAction::Use(carried(&alive, name).observed_id);
        assert!(works.contains(&used), "{name} works for the living");
    }

    // The bag stays open to look at, and pausing still answers.
    assert_eq!(fallen.objects().bag, alive.objects().bag);
    assert_eq!(fallen.apply(Command::SetPaused(true)), Ok(()));
    assert_eq!(fallen.apply(Command::SetPaused(false)), Ok(()));
    assert!(fallen == before);
}

#[test]
fn a_ration_at_849_reaches_the_cap() {
    let mut w = start();
    take_all(&mut w);
    set(&mut w, |v| v.satiety = 849);
    let ration = carried(&w, "携帯食").observed_id;
    w.bag_action(BagAction::Use(ration)).unwrap();
    assert_eq!(body(&w).satiety, 1000);
    assert_eq!(w.vitals().unwrap().hunger_tier, HungerTier::Full);
}

#[test]
fn the_load_tier_reads_the_real_weight_known_or_not() {
    let heavy = heavy_content();
    let expected_g = def_departure_weight(&heavy, None) + def_item_weight(&heavy, "stone_chunk");
    let max_g = heavy.ability_effects().ordinary_load_g.get();
    let scroll_g = def_item_weight(&heavy, "scroll_identify");
    let mut w = start_heavy();
    take_all(&mut w);
    let bag = w.objects().bag;
    // The unidentified golden sword is felt as its real weight, not an iron one's, crossing the
    // overburdened threshold.
    assert_eq!((bag.weight_g, bag.max_weight_g), (expected_g, max_g));
    assert_eq!(w.individuals.burden(w.control.0), (expected_g, max_g));
    assert_eq!(w.vitals().unwrap().burden_tier, BurdenTier::Overburdened);

    // Learning what it is changes neither its weight nor the body.
    let spent = (reserve(&w), body(&w));
    let unknown = carried(&w, "未鑑定の剣").observed_id;
    w.bag_action(BagAction::IdentifyScroll(unknown)).unwrap();
    let bag = w.objects().bag;
    assert_eq!(bag.weight_g, expected_g - scroll_g);
    assert_eq!(w.individuals.burden(w.control.0).0, bag.weight_g);
    assert_eq!(w.vitals().unwrap().burden_tier, BurdenTier::Overburdened);
    w.bag_action(BagAction::Equip(unknown)).unwrap();
    assert_eq!(
        w.objects().bag.weight_g,
        bag.weight_g,
        "worn gear still weighs"
    );
    assert_eq!((reserve(&w), body(&w)), spent);
}

#[test]
fn the_published_burden_threshold_is_where_the_cost_begins() {
    let kit_g = def_departure_weight(&OWN, None) + def_item_weight(&OWN, "stone_chunk");
    let max_g = OWN.ability_effects().ordinary_load_g.get();
    let at = (u64::from(kit_g) * 1000 / u64::from(max_g)) as u32;
    for (from, tier) in [
        (at, BurdenTier::Overburdened),
        (at + 1, BurdenTier::Normal),
        (1, BurdenTier::Overburdened),
        (9_999, BurdenTier::Normal),
    ] {
        let over = format!("burden\toverburdened\t{from}\t20");
        let mut text = LAWS.replacen("burden\toverburdened\t850\t20", &over, 1);
        if from == 9_999 {
            text = text.replacen("burden\toverloaded\t1000", "burden\toverloaded\t10000", 1);
        }
        let mut w = fighting(&text).unwrap();
        assert_eq!(w.vitals().unwrap().burden_threshold_permille, from);
        take_all(&mut w);
        after_meal(&mut w);
        let view = w.vitals().unwrap();
        assert_eq!(
            (view.burden_threshold_permille, view.burden_tier),
            (from, tier)
        );

        let before = reserve(&w);
        let distance = steps(&mut w, MoveIntent::new(i64::from(MOVE_FULL), 0), 100);
        assert!(distance > 0);
        let rate = if tier == BurdenTier::Normal { 0 } else { 20 };
        assert_eq!(before - reserve(&w), u128::from(distance) * rate, "{from}");
    }
}

#[test]
fn the_published_burden_threshold_tells_nothing_about_the_load() {
    let threshold = |w: &World| w.vitals().unwrap().burden_threshold_permille;
    let mut w = start_heavy();
    let empty = threshold(&w);
    take_all(&mut w);
    assert_eq!(threshold(&w), empty);
    // Carrying and identifying the heavy sword moves the tier, not the published rule.
    let unknown = carried(&w, "未鑑定の剣").observed_id;
    w.bag_action(BagAction::IdentifyScroll(unknown)).unwrap();
    assert_eq!(w.vitals().unwrap().burden_tier, BurdenTier::Overburdened);
    assert_eq!(threshold(&w), empty);
}

/// A traveller carrying everything, identified or not, ready to walk east.
fn loaded(identify: bool) -> World {
    let mut w = start_heavy();
    take_all(&mut w);
    if identify {
        let unknown = carried(&w, "未鑑定の剣").observed_id;
        w.bag_action(BagAction::IdentifyScroll(unknown)).unwrap();
    }
    after_meal(&mut w);
    w
}

fn steps(w: &mut World, intent: MoveIntent, ticks: u64) -> u64 {
    w.apply(Command::SetMove(intent)).unwrap();
    let mut walked_total = 0;
    for _ in 0..ticks {
        tick(w);
        walked_total += walked(w.observe().player.velocity);
    }
    w.apply(Command::Stop).unwrap();
    walked_total
}

#[test]
fn a_heavy_load_costs_satiety_per_metre_actually_walked() {
    let east = MoveIntent::new(i64::from(MOVE_FULL), 0);
    let mut light = fighting(LAWS).unwrap();
    take_all(&mut light);
    after_meal(&mut light);
    assert_eq!(light.vitals().unwrap().burden_tier, BurdenTier::Normal);
    let mut heavy = loaded(true);
    let mut unknown = loaded(false);
    let unknown0 = reserve(&unknown);
    let (light0, heavy0) = (reserve(&light), reserve(&heavy));
    let sp = body(&heavy).sp;
    let distance = steps(&mut light, east, 300);
    assert_eq!(steps(&mut heavy, east, 300), distance);
    assert_eq!(
        light.observe().player.position,
        heavy.observe().player.position
    );
    assert!(distance > 0);
    // Same time decay; only the heavy body pays 20 milli-satiety per metre.
    assert_eq!(
        light0 - reserve(&light),
        heavy0 - reserve(&heavy) - u128::from(distance) * 20
    );
    // Not knowing why it is heavy makes the walk no cheaper.
    assert_eq!(steps(&mut unknown, east, 300), distance);
    assert_eq!(unknown0 - reserve(&unknown), heavy0 - reserve(&heavy));
    assert_eq!(body(&light).burden_carry, 0);
    assert_eq!(body(&heavy).sp, sp, "burden never spends SP");

    // Split or batched advances leave the same carry.
    let mut split = loaded(true);
    let mut batched = split.clone();
    split.apply(Command::SetMove(east)).unwrap();
    batched.apply(Command::SetMove(east)).unwrap();
    for _ in 0..320 {
        tick(&mut split);
    }
    for _ in 0..20 {
        batched.advance(16 * TICK_MICROS);
    }
    assert_eq!(split, batched);
    // A save mid-walk continues with the same fraction.
    let mut resumed = split.save_state().rebuild().unwrap();
    for _ in 0..50 {
        tick(&mut split);
        tick(&mut resumed);
    }
    same(&split, &resumed);
}

#[test]
fn auto_walk_is_metered_like_held_walking() {
    let mut w = loaded(true);
    let start = w.observe().player.position;
    let goal = Pos {
        x: start.x + 6 * UNITS_PER_TILE,
        y: start.y,
    };
    let before = reserve(&w);
    let idle = {
        let mut still = w.clone();
        run_to(&mut still, w.tick + 400);
        before - reserve(&still)
    };
    w.apply(Command::MoveTo(goal)).unwrap();
    let mut distance = 0;
    for _ in 0..400 {
        tick(&mut w);
        distance += walked(w.observe().player.velocity);
    }
    assert!(distance > 0);
    assert_eq!(before - reserve(&w), idle + u128::from(distance) * 20);
}

#[test]
fn pushing_into_a_wall_costs_nothing_and_sliding_costs_its_slide() {
    let mut w = loaded(true);
    let west = MoveIntent::new(-i64::from(MOVE_FULL), 0);
    // Walk west until something stops the body.
    let mut stopped = 0;
    w.apply(Command::SetMove(west)).unwrap();
    for _ in 0..TICKS_PER_SECOND * 60 {
        tick(&mut w);
        if w.observe().player.velocity == Velocity::default() {
            stopped += 1;
            if stopped == 3 {
                break;
            }
        }
    }
    assert_eq!(stopped, 3, "something blocks the way west");
    let pushed = reserve(&w);
    let carry = body(&w).burden_carry;
    after_meal(&mut w);
    let pushed_at = w.tick;
    for _ in 0..200 {
        tick(&mut w);
        assert_eq!(w.observe().player.velocity, Velocity::default());
    }
    assert!(w.tick < pushed_at + MEAL);
    assert_eq!(reserve(&w), pushed);
    assert_eq!(body(&w).burden_carry, carry);

    // Diagonally into the obstacle the body slides: the cost follows the
    // accepted displacement, shorter than a free diagonal step.
    let north_west = MoveIntent::new(-i64::from(MOVE_FULL), -i64::from(MOVE_FULL));
    let full = w.tuning.walk_mm_per_second as u64 * DISTANCE_PER_METRE / 1000 / TICKS_PER_SECOND;
    w.apply(Command::SetMove(north_west)).unwrap();
    for _ in 0..30 {
        let before = reserve(&w);
        let at = w.observe().player.position;
        tick(&mut w);
        let v = w.observe().player.velocity;
        assert_ne!(w.observe().player.position, at);
        let slide = walked(v);
        assert!(slide > 0 && slide < full);
        assert_eq!(before - reserve(&w), u128::from(slide) * 20);
    }
}

#[test]
fn stairs_pause_and_unloading_charge_no_distance() {
    // A table where the shipped full kit is already heavy: a ration unloads below it.
    let kit_g = def_departure_weight(&OWN, None) + def_item_weight(&OWN, "stone_chunk");
    let max_g = OWN.ability_effects().ordinary_load_g.get();
    let at = u64::from(kit_g) * 1000 / u64::from(max_g);
    let from = format!("burden\toverburdened\t{}", overburdened_permille());
    let to = format!("burden\toverburdened\t{at}");
    let laws = LAWS.replacen(&from, &to, 1);
    let mut w = fighting(&laws).unwrap();
    take_all(&mut w);
    assert_eq!(w.vitals().unwrap().burden_tier, BurdenTier::Overburdened);
    after_meal(&mut w);
    let east = MoveIntent::new(i64::from(MOVE_FULL), 0);
    let mut eaten = w.clone();
    let ration = carried(&eaten, "携帯食").observed_id;
    set(&mut eaten, |v| v.satiety = 500);
    set(&mut w, |v| v.satiety = 500);
    eaten.bag_action(BagAction::Use(ration)).unwrap();
    assert_eq!(eaten.vitals().unwrap().burden_tier, BurdenTier::Normal);
    let before = reserve(&eaten);
    assert!(steps(&mut eaten, east, 100) > 0);
    assert_eq!(reserve(&eaten), before, "unloaded: walking is free again");
    assert!(steps(&mut w, east, 100) > 0);
    assert!(reserve(&w) < u128::from(500u16) * u128::from(laws_of(&w).burden_denominator()));

    // Pausing stops time and the meter, whatever is held.
    w.apply(Command::SetMove(east)).unwrap();
    w.apply(Command::SetPaused(true)).unwrap();
    let paused = w.clone();
    for _ in 0..100 {
        assert!(w.advance(16 * TICK_MICROS).is_empty());
    }
    assert_eq!(w, paused);
    w.apply(Command::SetPaused(false)).unwrap();
    w.apply(Command::Stop).unwrap();

    // Changing floors moves the body without walking.
    let gate = crate::explore::dungeon::nearest_rooms(&w.area);
    w.set_down(gate);
    let before = body(&w);
    w.apply(Command::UseStairs).unwrap();
    assert_eq!(body(&w), before);
    // The first tick below starts from rest: nothing walked, nothing spent.
    let tick_before = w.tick;
    let reserve_before = reserve(&w);
    w.tick = tick_before.next_multiple_of(MEAL) + 1;
    tick(&mut w);
    assert_eq!(reserve(&w), reserve_before);
}

fn laws_of(w: &World) -> Arc<Laws> {
    laws(w)
}

#[test]
fn rebuild_refuses_an_unreachable_body() {
    let w = start();
    assert!(w.save_state().rebuild().is_some());
    let den = laws(&w).burden_denominator();
    for change in [
        (|v: &mut Vitals| v.satiety = 1001) as fn(&mut Vitals),
        |v| v.sp = 33,
        |v| v.species = "elf".into(),
    ] {
        let mut bad = w.clone();
        set(&mut bad, change);
        assert!(bad.save_state().rebuild().is_none());
    }
    let mut bad = w.clone();
    set(&mut bad, |v| v.burden_carry = den);
    assert!(bad.save_state().rebuild().is_none());
    let mut edge = w.clone();
    set(&mut edge, |v| v.burden_carry = den - 1);
    assert!(edge.save_state().rebuild().is_some());
}

#[test]
fn the_view_is_the_traveller_s_own_body_only() {
    let w = start();
    let objects = w.objects();
    // Another body's state appears nowhere; the opponent has no metabolism.
    assert!(
        objects
            .combatants
            .iter()
            .filter(|c| c.health.is_some())
            .count()
            == 1
    );
    assert_eq!(w.individuals.metabolisers(), vec![w.control.0]);
    assert!(
        World::seeded(7, &region(), Some(&OWN))
            .unwrap()
            .vitals()
            .is_none()
    );
}

fn tier_events(events: &[Event]) -> Vec<(u64, HungerTier)> {
    events
        .iter()
        .filter_map(|e| match e {
            Event::HungerTier { tick, tier } => Some((*tick, *tier)),
            _ => None,
        })
        .collect()
}

#[test]
fn a_tier_change_is_announced_once_by_time_or_by_walking() {
    let mut w = start();
    jump(&mut w, 3 * MEAL - 10);
    set(&mut w, |v| v.satiety = 350);
    let mut resumed = w.save_state().rebuild().unwrap();
    let events = run_to(&mut w, 3 * MEAL + 10);
    assert_eq!(tier_events(&events), vec![(3 * MEAL, HungerTier::Hungry)]);
    assert_eq!(
        tier_events(&run_to(&mut resumed, 3 * MEAL + 10)),
        tier_events(&events)
    );
    // Neither a rebuild nor more ticks repeat it.
    let mut again = w.save_state().rebuild().unwrap();
    assert!(tier_events(&run_to(&mut again, 3 * MEAL + 200)).is_empty());

    // Walking heavy at the edge of full drops it to normal mid-meal.
    let mut heavy = loaded(true);
    let den = laws(&heavy).burden_denominator();
    set(&mut heavy, |v| {
        v.satiety = 850;
        v.burden_carry = den - 1;
    });
    heavy
        .apply(Command::SetMove(MoveIntent::new(i64::from(MOVE_FULL), 0)))
        .unwrap();
    let events = tick(&mut heavy);
    assert_eq!(tier_events(&events), vec![(heavy.tick, HungerTier::Normal)]);
    assert!(!heavy.tick.is_multiple_of(MEAL));

    // Eating changes the snapshot, not the event stream.
    let mut fed = loaded(false);
    set(&mut fed, |v| v.satiety = 300);
    let ration = carried(&fed, "携帯食").observed_id;
    fed.bag_action(BagAction::Use(ration)).unwrap();
    assert_eq!(fed.vitals().unwrap().hunger_tier, HungerTier::Normal);
    assert!(tier_events(&tick(&mut fed)).is_empty());
    // A world without laws never speaks of hunger.
    let mut plain = World::seeded(7, &region(), Some(&OWN)).unwrap();
    assert!(tier_events(&plain.advance(16 * TICK_MICROS)).is_empty());
}
