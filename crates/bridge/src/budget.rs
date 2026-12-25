//! Run with uv run --locked python crates/bridge/region.py. Only this extension is built
//! with cfg(test); timings include no simulation counters.
use super::*;
use goccha_sim::explore;
#[path = "../../sim/src/explore/tests/region.rs"]
mod region;

use explore::Command::*;
use region::*;
use std::collections::BTreeMap;
use std::hint::black_box;
use std::time::Instant;

thread_local! {
    pub(super) static COPIES: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

/// The body is the traveller's own and only exists under vitals laws.
fn vitals_contract() {
    let region = RegionInput::from_seed(SEED, SurfaceTuning::for_radius(64));
    let world = World::expedition(
        SEED,
        &region,
        &shipped().unwrap(),
        include_str!("../../../content/knowledge/appraisal.tsv"),
        include_str!("../../../client/combat.tsv"),
        include_str!("../../../content/vitals/metabolism.tsv"),
        goccha_sim::explore::Dungeons::built_in(),
    )
    .unwrap();
    let snapshot = GocchaExplore::live(world).snapshot();
    assert_eq!(snapshot.len(), 9);
    let vitals: VarDictionary = snapshot.get("vitals").unwrap().to();
    let keys = [
        "sp",
        "max_sp",
        "hunger",
        "max_hunger",
        "hunger_tier",
        "needs_food",
        "burden_tier",
        "burden_threshold_permille",
    ];
    assert_eq!(vitals.len(), keys.len());
    assert!(keys.iter().all(|k| vitals.contains_key(*k)));
    assert_eq!(vitals.get("hunger_tier").unwrap().to::<GString>(), "normal");
    assert_eq!(vitals.get("burden_tier").unwrap().to::<GString>(), "normal");
    let threshold = vitals.get("burden_threshold_permille").unwrap();
    assert_eq!(threshold.to::<i64>(), 850);
}

/// A traveller who sets out at once, as the simulation's own budget has it (explore/tests/budget.rs).
fn at_once(area: explore::Area) -> World {
    let tuning = SurfaceTuning {
        ramp_milliseconds: 0,
        ..SurfaceTuning::STANDARD
    };
    World::with_tuning(area, SEED, tuning).unwrap()
}

/// What a view reads in every frame is always what a fresh look tells, and only what changed is
/// copied for it: nothing at all in a frame without a tick, and the bag only when it is another.
fn observation_contract() {
    let world = World::expedition(
        SEED,
        &RegionInput::from_seed(SEED, SurfaceTuning::for_radius(64)),
        &shipped().unwrap(),
        include_str!("../../../content/knowledge/appraisal.tsv"),
        include_str!("../../../client/combat.tsv"),
        include_str!("../../../content/vitals/metabolism.tsv"),
        explore::Dungeons::built_in(),
    );
    let mut client = GocchaExplore::live(world.unwrap());
    for item in client.world.objects().items {
        client.world.apply(PickUp(item.observed_id)).unwrap();
    }
    let mut last = client.world.objects().bag;
    assert!(last.items.len() > 5);
    client.observation();
    let mut samples = [const { Vec::new() }; 3];
    for turn in 0..400u64 {
        match turn % 8 {
            0 => client.world.apply(SetPaused(true)).unwrap(),
            1 => {
                use goccha_sim::explore::BagAction::{Drop, Rotate};
                let row = &last.items[turn as usize / 8 % last.items.len()];
                // Refused or not: the look is the same as a fresh one.
                let action = [Drop(row.observed_id), Rotate(row.observed_id)];
                let _ = client.world.bag_action(action[usize::from(turn > 32)]);
            }
            2 => client.world.apply(SetPaused(false)).unwrap(),
            3 => client
                .world
                .apply(SetMove(MoveIntent::new(turn as i64 - 200, 300)))
                .unwrap(),
            _ => (),
        }
        client.advance((TICK_MICROS * (turn % 3)) as i64);
        let seen = client.world.objects();
        let start = Instant::now();
        let fresh = vdict! {
            "snapshot" => &client.snapshot(),
            "objects" => &client.object_snapshot(),
            "stairs" => &client.stairs_snapshot(),
            "money" => &client.money(),
        };
        samples[0].push(start.elapsed().as_nanos());
        COPIES.set(0);
        let look = client.observation();
        assert_eq!(look, fresh, "turn {turn}");
        let copied = COPIES.get();
        let rows = client.world.observe().entities.len()
            + [
                seen.combatants.len(),
                seen.items.len(),
                seen.residents.len(),
            ]
            .into_iter()
            .chain([seen.chests.len(), seen.sacks.len(), seen.carts.len()])
            .sum::<usize>();
        let bag = if seen.bag == last {
            0
        } else {
            seen.bag.items.len()
        };
        // No command and no tick: the look is still the last one.
        let still = turn % 8 > 3 && turn % 3 == 0;
        assert_eq!(copied, if still { 0 } else { rows + bag }, "turn {turn}");
        last = seen.bag;
        // So that there is one to time in every turn.
        std::ops::DerefMut::deref_mut(&mut client.world);
        COPIES.set(0);
        let start = Instant::now();
        let again = client.observation();
        samples[1].push(start.elapsed().as_nanos());
        assert_eq!(again, look, "turn {turn}");
        assert_eq!(COPIES.get(), rows, "turn {turn}: the bag is the same");
        COPIES.set(0);
        assert!(client.advance(0).is_empty());
        let start = Instant::now();
        let same = client.observation();
        samples[2].push(start.elapsed().as_nanos());
        assert_eq!(same, look, "turn {turn}");
        assert_eq!(COPIES.get(), 0, "turn {turn}: nothing changed");
        assert_eq!(client.kept_ground(), client.query_ground());
        assert_eq!(client.kept_person(), client.person());
        COPIES.set(0);
        client.kept_ground();
        assert_eq!(COPIES.get(), 0, "turn {turn}: the same ground");
    }
    for (name, mut ns) in ["fresh", "changed", "unchanged"].into_iter().zip(samples) {
        ns.sort_unstable();
        println!("observation {name} {} ns", ns[ns.len() / 2]);
    }
}

pub(super) fn run() {
    vitals_contract();
    observation_contract();
    let mut late = GocchaExplore::live(crossed());
    let previous = late.world.observe().land_revision - 1;
    let remote = landmarks();
    for field in FIELDS {
        let area = region(field, false);
        let mut samples = BTreeMap::new();
        for run in 0..14 {
            macro_rules! timed {
                ($name:literal, $op:expr) => {{
                    let start = Instant::now();
                    let value = black_box($op);
                    let ns = start.elapsed().as_nanos();
                    if run >= 3 {
                        samples.entry($name).or_insert_with(Vec::new).push(ns);
                    }
                    value
                }};
            }
            // Batch short operations below the timer resolution.
            macro_rules! batch {
                ($name:literal,$n:literal,$op:expr) => {{
                    let start = Instant::now();
                    for _ in 0..$n {
                        black_box($op);
                    }
                    let ns = start.elapsed().as_nanos() / $n;
                    if run >= 3 {
                        samples.entry($name).or_default().push(ns);
                    }
                }};
            }
            macro_rules! bridge {
                ($name:literal,$op:expr,$entries:expr) => {{
                    COPIES.set(0);
                    let value = timed!($name, $op);
                    assert_eq!(COPIES.get(), $entries, "{field:?} {}", $name);
                    value
                }};
            }
            let input = area.clone();
            let mut w = timed!("new", at_once(input));
            let rev = w.observe().land_revision;
            batch!("pause", 1024, w.apply(SetPaused(true)).unwrap());
            batch!(
                "scale",
                1024,
                w.apply(SetTimeScale { num: 1, den: 2 }).unwrap()
            );
            batch!(
                "held",
                1024,
                w.apply(SetMove(MoveIntent::new(1000, 0))).unwrap()
            );
            w.advance(TICK_MICROS);
            w.apply(SetPaused(false)).unwrap();
            batch!("same", 13, w.advance(2 * TICK_MICROS));
            let mut client = GocchaExplore::live(w.clone());
            assert_eq!(
                bridge!("advance", client.advance((2 * TICK_MICROS) as i64), 1).len(),
                1
            );
            let snapshot = bridge!("snapshot", client.snapshot(), 1);
            assert_eq!(snapshot.len(), 9);
            assert!(snapshot.get("vitals").unwrap().is_nil(), "no laws, no body");
            let objects = bridge!("objects", client.object_snapshot(), 0);
            let keys = [
                "combatants",
                "items",
                "residents",
                "chests",
                "sacks",
                "carts",
                "bag",
            ];
            assert_eq!(objects.len(), keys.len());
            assert!(keys.iter().all(|k| objects.contains_key(*k)));
            assert_eq!(bridge!("land_delta", client.land(rev as i64), 34).len(), 34);
            assert_eq!(bridge!("land_all", client.land(0), 214).len(), 214);
            assert_eq!(timed!("tick", w.advance(2 * TICK_MICROS)).len(), 1);
            batch!("observe", 1024, w.observe());
            let view = w.observe();
            timed!("delta", w.land_since(rev));
            timed!("all", w.land_since(0));
            batch!("unchanged", 16, w.land_since(view.land_revision));
            batch!("stop", 1024, w.apply(Stop).unwrap());
            timed!("outside", w.apply(MoveTo(OUTSIDE.center()))).unwrap();
            timed!("near", w.apply(MoveTo(TARGET.center()))).unwrap();
            for _ in 0..25 {
                w.advance(2 * TICK_MICROS);
            }
            timed!("reveal", w.advance(2 * TICK_MICROS));
            timed!("far", w.apply(MoveTo(FAR.center()))).unwrap();
            timed!("east", w.apply(MoveTo(Cell::new(FAR.x, START.y).center()))).unwrap();
            let mut worst = 0;
            for _ in 0..80 {
                let start = Instant::now();
                black_box(w.advance(2 * TICK_MICROS));
                worst = worst.max(start.elapsed().as_nanos());
            }
            if run >= 3 {
                samples.entry("travel").or_default().push(worst);
            }
            if field == Field::Open {
                let remote_input = remote.clone();
                timed!("landmarks", World::new(remote_input, SEED));
                timed!(
                    "crossed",
                    late.world.apply(MoveTo(Cell::new(1600, 1600).center()))
                )
                .unwrap();
                assert_eq!(
                    timed!("late_delta", late.world.land_since(previous)).len(),
                    46
                );
                timed!("late_all", late.world.land_since(0));
                bridge!("late_land_delta", late.land(previous as i64), 46);
                bridge!("late_land_all", late.land(0), 35217);
                // This open route has no trees or cell features. The same journey must
                // not copy its 35k bare tiles back into the view, only those in sight.
                let seen = late
                    .world
                    .land_since(0)
                    .iter()
                    .filter(|l| l.visible)
                    .count();
                assert!((1..1000).contains(&seen), "{seen} tiles in sight");
                assert_eq!(
                    bridge!("late_to_draw", late.land_to_draw(), seen).len(),
                    seen
                );
            }
        }
        twins(field);
        for (name, mut ns) in samples {
            ns.sort_unstable();
            println!("{field:?} {name} {} ns", ns[ns.len() / 2]);
        }
    }
}

fn twins(field: Field) {
    let make = |twin| GocchaExplore::live(at_once(region(field, twin)));
    let (mut a, mut b) = (make(false), make(true));
    assert_eq!(a.snapshot(), b.snapshot());
    assert_eq!(a.land(0), b.land(0));
    for goal in [FAR, OUTSIDE, TARGET] {
        let click = pos(goal.center());
        assert_eq!(a.move_to(click), b.move_to(click));
        assert_eq!(a.snapshot(), b.snapshot());
    }
    let mut rev = 0;
    for _ in 1..40 {
        assert_eq!(a.advance(TICK_MICROS as i64), b.advance(TICK_MICROS as i64));
        assert_eq!(a.snapshot(), b.snapshot());
        let next = a.world.observe().land_revision;
        if next != rev {
            assert_eq!(a.land(rev as i64), b.land(rev as i64));
        }
        rev = next;
    }
    assert_eq!(a.advance(TICK_MICROS as i64), b.advance(TICK_MICROS as i64));
    assert_ne!(a.land(rev as i64), b.land(rev as i64));
    assert_ne!(a.snapshot(), b.snapshot());
}
