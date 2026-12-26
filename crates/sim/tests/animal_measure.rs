//! Shipped-build one-tick cost measurement for wild animals (#74 step 2a).
//!
//! Lives as an integration test so `goccha-sim` compiles WITHOUT `#[cfg(test)]`
//! (no `oracle::look_everywhere` double-perception overhead), measuring the real
//! shipped tick cost with the initial rabbits near the start against the same world
//! with no animals (limit: 1.05x).
//!
//! Run in release mode:
//! `GOCCHA_QUEUE_SAY=9 9>&2 cargo test --release --locked -p goccha-sim --test animal_measure -- --ignored --nocapture --test-threads=1`

mod shipped;

use goccha_sim::explore::{
    CombatantKind, Command, Content, Dungeons, MoveIntent, RegionInput, SurfaceTuning, TICK_MICROS,
    World,
};
use shipped::CONTENT;
use std::path::Path;
use std::time::Instant;

const APPRAISAL: &str = include_str!("../../../content/knowledge/appraisal.tsv");
const COMBAT: &str = include_str!("../../../client/combat.tsv");
const VITALS: &str = include_str!("../../../content/vitals/metabolism.tsv");

fn content_without_animals() -> Content {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    Content::read(|file| {
        if file == "content/animals/animals.json" {
            Ok(
                r#"{"$schema":"../schemas/animals.schema.json","version":1,"records":[]}"#
                    .to_string(),
            )
        } else {
            std::fs::read_to_string(root.join(file))
        }
    })
    .unwrap()
}

#[test]
#[ignore = "balance: shipped 1-tick cost with the rabbits near the start is at most 1.05x baseline (#74)"]
fn shipped_tick_cost_with_rabbits() {
    let shipped: &Content = &CONTENT;
    let baseline = content_without_animals();

    let seeds = [1u64, 3, 7, 11, 23];
    let blocks = 10usize;
    let ticks_per_block = 400usize; // 5 seeds * 10 * 400 = 20,000 ticks per side per scenario

    let mut failures = Vec::new();
    for (label, walk_near_start) in [
        ("standing (grazing & looking)", false),
        ("walking near start (sight + flight + recovery)", true),
    ] {
        let mut total_with_ns = 0u128;
        let mut total_without_ns = 0u128;
        let mut block_ratios = Vec::with_capacity(seeds.len() * blocks);
        let mut total_ticks = 0usize;

        for &seed in &seeds {
            let input = RegionInput::from_seed(seed, SurfaceTuning::STANDARD);
            let mut with_rabbits = World::expedition(
                seed,
                &input,
                shipped,
                APPRAISAL,
                COMBAT,
                VITALS,
                Dungeons::built_in(),
            )
            .unwrap();
            let mut without_rabbits = World::expedition(
                seed,
                &input,
                &baseline,
                APPRAISAL,
                COMBAT,
                VITALS,
                Dungeons::built_in(),
            )
            .unwrap();

            // Aim toward a visible animal if any, else east, so walking exercises sight & flight.
            let hero = with_rabbits.objects().combatants[0].position;
            let dir = with_rabbits
                .objects()
                .combatants
                .iter()
                .find(|c| c.observed_id != 0 && matches!(c.kind, CombatantKind::Animal(_)))
                .map(|r| {
                    MoveIntent::new(
                        i64::from(r.position.x - hero.x),
                        i64::from(r.position.y - hero.y),
                    )
                })
                .unwrap_or_else(|| MoveIntent::new(1000, 0));
            let back = MoveIntent::new(-i64::from(dir.x()), -i64::from(dir.y()));

            // Warm up caches and initial far-sight buckets.
            for _ in 0..256 {
                let _ = with_rabbits.advance(TICK_MICROS);
                let _ = without_rabbits.advance(TICK_MICROS);
            }

            let mut seed_with = 0u128;
            let mut seed_without = 0u128;
            let mut vis_sum = 0usize;
            let mut move_sum = 0usize;

            for block in 0..blocks {
                if walk_near_start {
                    let intent = if block % 2 == 0 { dir } else { back };
                    let _ = with_rabbits.apply(Command::SetMove(intent));
                    let _ = without_rabbits.apply(Command::SetMove(intent));
                }
                let run_one = |w: &mut World| -> u128 {
                    let t0 = Instant::now();
                    for _ in 0..ticks_per_block {
                        let _ = w.advance(TICK_MICROS);
                    }
                    t0.elapsed().as_nanos()
                };

                let (dt_with, dt_without) = if block % 2 == 0 {
                    let w = run_one(&mut with_rabbits);
                    let o = run_one(&mut without_rabbits);
                    (w, o)
                } else {
                    let o = run_one(&mut without_rabbits);
                    let w = run_one(&mut with_rabbits);
                    (w, o)
                };
                seed_with += dt_with;
                seed_without += dt_without;
                block_ratios.push((dt_with as f64) / (dt_without.max(1) as f64));
                for c in with_rabbits.objects().combatants {
                    if matches!(c.kind, CombatantKind::Animal(_)) {
                        vis_sum += 1;
                        if c.velocity.x != 0 || c.velocity.y != 0 {
                            move_sum += 1;
                        }
                    }
                }
                total_ticks += ticks_per_block;
            }
            total_with_ns += seed_with;
            total_without_ns += seed_without;
            let sw = (seed_with as f64) / ((blocks * ticks_per_block) as f64) / 1000.0;
            let so = (seed_without as f64) / ((blocks * ticks_per_block) as f64) / 1000.0;
            println!(
                "  seed {seed:2}: without={so:.3} us, with={sw:.3} us, delta={:+.3} us ({:.4}x), vis_samples={vis_sum}, moving={move_sum}",
                sw - so,
                sw / so
            );
        }

        block_ratios.sort_by(f64::total_cmp);
        let median_ratio = block_ratios[block_ratios.len() / 2];
        let us_without = (total_without_ns as f64) / (total_ticks as f64) / 1000.0;
        let us_with = (total_with_ns as f64) / (total_ticks as f64) / 1000.0;
        let delta_us = us_with - us_without;
        let ratio = us_with / us_without;
        println!(
            "[shipped_tick_cost] {label}: ticks={total_ticks}, without={us_without:.3} us/tick, \
             with_rabbits={us_with:.3} us/tick, delta={delta_us:+.3} us/tick, mean_ratio={ratio:.4}x, median_block_ratio={median_ratio:.4}x"
        );
        if median_ratio > 1.05 {
            failures.push(format!(
                "{label}: shipped tick cost median ratio {median_ratio:.4}x (mean {ratio:.4}x) exceeded 1.05x limit"
            ));
        }
    }
    assert!(failures.is_empty(), "{}", failures.join("; "));
}
