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
        include_str!("../../../content/dungeons/layouts.tsv"),
    )
    .unwrap();
    let snapshot = GocchaExplore::live(world).snapshot();
    assert_eq!(snapshot.len(), 8);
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

pub(super) fn run() {
    vitals_contract();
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
            let mut w = timed!("new", World::new(input, SEED));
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
            assert_eq!(snapshot.len(), 8);
            assert!(snapshot.get("vitals").unwrap().is_nil(), "no laws, no body");
            assert_eq!(bridge!("objects", client.object_snapshot(), 0).len(), 5);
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
                    34
                );
                timed!("late_all", late.world.land_since(0));
                bridge!("late_land_delta", late.land(previous as i64), 34);
                bridge!("late_land_all", late.land(0), 35219);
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
    let make = |twin| GocchaExplore::live(World::new(region(field, twin), SEED));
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
