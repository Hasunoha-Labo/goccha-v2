//! Step-2a hunt measurements against the design (#74):
//! 250+ hunts per mode by a simple scripted hero (upright, crouched, waiting for head down,
//! persistent chase to breath exhaustion, notice distance, shortest escape distance).
//! (Shipped 1-tick cost is measured in `crates/sim/tests/animal_measure.rs`.)
//!
//! Run in release mode for meaningful timings:
//! `GOCCHA_QUEUE_SAY=9 9>&2 cargo test --release --locked -p goccha-sim --lib explore::world::animal::measure -- --ignored --nocapture --test-threads=1`
use super::*;
use crate::explore::items::shipped::CONTENT;
use crate::explore::tests::support::build;
use crate::explore::{BagAction, Command, ObservedId, Phase, SurfaceTuning, TICK_MICROS, World};

const COMBAT: &str = include_str!("../../../../../../client/combat.tsv");

fn open_arena(side: i32) -> Area {
    let n = side as usize;
    let mut grid = vec![vec!['.'; n]; n];
    grid[0].fill('#');
    grid[n - 1].fill('#');
    for row in &mut grid {
        row[0] = '#';
        row[n - 1] = '#';
    }
    let mid = (side / 2) as usize;
    grid[mid][mid] = 'S';
    let owned: Vec<String> = grid
        .into_iter()
        .map(|row| row.into_iter().collect())
        .collect();
    let refs: Vec<&str> = owned.iter().map(String::as_str).collect();
    build(&refs)
}

fn stage_hunt(
    seed: u64,
    gap_units: i32,
    with_sword: bool,
    crouched: bool,
    warmup_ticks: u64,
) -> (World, PersistentId) {
    let encounter = Encounter::new(COMBAT, &CONTENT).unwrap();
    let area = open_arena(192);
    let start = area.start().center();
    let mut w = World::from_surface(area, seed, SurfaceTuning::STANDARD);
    let (body, tread) = encounter.traveller();
    w.individuals.make_fighter(w.control.0, body);
    w.individuals.make_tread(w.control.0, tread);
    w.individuals.able_as(
        w.control.0,
        goccha_definitions::ability::TRAVELLER,
        &CONTENT,
    );

    if with_sword {
        let sword = encounter
            .beasts()
            .catalog()
            .equipment("sword", "iron")
            .unwrap();
        let _ = w.individuals.spawn_one(Components {
            position: Some(start),
            plane: Some(Plane::default()),
            item: Some(sword),
            ..Default::default()
        });
        w.refresh_objects();
        let obs = w
            .objects()
            .items
            .into_iter()
            .find(|i| i.visible && i.appearance == "sword")
            .expect("iron sword at start")
            .observed_id;
        w.apply(Command::PickUp(obs)).unwrap();
        w.bag_action(BagAction::Equip(obs)).unwrap();
    }
    if crouched {
        w.apply(Command::Crouch(true)).unwrap();
    }

    let (law, animal_law) = encounter.beasts().animal("rabbit").unwrap();
    let rabbit_pos = Pos {
        x: start.x + gap_units,
        y: start.y,
    };
    let rabbit = w.spawn_animal(
        Plane::default(),
        rabbit_pos,
        (seed % 16) as usize,
        law,
        animal_law,
        encounter.beasts(),
    );
    w.refresh_objects();

    for _ in 0..warmup_ticks {
        let _ = w.advance(TICK_MICROS);
    }
    (w, rabbit)
}

fn dir_toward(from: Pos, to: Pos) -> MoveIntent {
    MoveIntent::new(i64::from(to.x - from.x), i64::from(to.y - from.y))
}

fn dist_m(a: Pos, b: Pos) -> f64 {
    let dx = f64::from(a.x - b.x);
    let dy = f64::from(a.y - b.y);
    dx.hypot(dy) / f64::from(UNITS_PER_TILE)
}

fn rabbit_observed(w: &World) -> Option<ObservedId> {
    w.objects()
        .combatants
        .into_iter()
        .find(|c| matches!(c.kind, CombatantKind::Animal(_)) && c.phase != Phase::Fallen)
        .and_then(|c| c.observed_id.try_into().ok().map(ObservedId))
}

fn rabbit_alive(w: &World, rabbit: PersistentId) -> bool {
    w.individuals.fighter(rabbit).is_some_and(|f| f.alive())
}

fn rabbit_fleeing(w: &World, rabbit: PersistentId) -> bool {
    w.individuals.animal(rabbit).is_some_and(|a| a.fleeing)
}

fn rabbit_act(w: &World, rabbit: PersistentId) -> AnimalAct {
    w.individuals
        .animal(rabbit)
        .map_or(AnimalAct::None, |a| a.act)
}

#[derive(Default)]
struct ApproachStats {
    trials: usize,
    reached_sword: usize,
    reached_bare: usize,
    killed: usize,
}

impl ApproachStats {
    fn pct(n: usize, d: usize) -> f64 {
        100.0 * (n as f64) / (d.max(1) as f64)
    }

    fn print(&self, label: &str) {
        println!(
            "[hunt] {label:<44}: n={:3}, reach<=1.5m={:5.1}% ({:3}/{}), reach<=1.0m={:5.1}% ({:3}/{}), killed={:5.1}% ({:3}/{})",
            self.trials,
            Self::pct(self.reached_sword, self.trials),
            self.reached_sword,
            self.trials,
            Self::pct(self.reached_bare, self.trials),
            self.reached_bare,
            self.trials,
            Self::pct(self.killed, self.trials),
            self.killed,
            self.trials,
        );
    }
}

fn run_approach(
    trials: usize,
    start_gap_units: i32,
    crouched_approach: bool,
    wait_for_feeding: bool,
    stand_when_feeding: bool,
    with_sword: bool,
) -> ApproachStats {
    let mut stats = ApproachStats {
        trials,
        ..Default::default()
    };
    let strike_reach_m = if with_sword { 1.50 } else { 1.00 };

    for i in 0..trials {
        let seed = 1000 + i as u64;
        let warmup = (mix(seed ^ 0x55aa) % 704) + 16;
        let (mut w, rabbit) =
            stage_hunt(seed, start_gap_units, with_sword, crouched_approach, warmup);

        if wait_for_feeding {
            // Wait for the transition into Feeding (fresh head-down window), as a player waiting
            // for the rabbit to lower its head does ("下を向くのを待って歩き出せば").
            let mut saw_looking = rabbit_act(&w, rabbit) != AnimalAct::Feeding;
            for _ in 0..(20 * TICKS_PER_SECOND) {
                let act = rabbit_act(&w, rabbit);
                if act != AnimalAct::Feeding {
                    saw_looking = true;
                } else if saw_looking {
                    break;
                }
                let _ = w.advance(TICK_MICROS);
            }
            if stand_when_feeding && crouched_approach {
                w.apply(Command::Crouch(false)).unwrap();
            }
        }

        let mut hit_15 = false;
        let mut hit_10 = false;
        let mut killed = false;
        let max_ticks = if crouched_approach && !stand_when_feeding {
            40 * TICKS_PER_SECOND
        } else {
            12 * TICKS_PER_SECOND
        };

        for _ in 0..max_ticks {
            let hp = w.position(w.control.0);
            let rp = w.position(rabbit);
            let d = dist_m(hp, rp);
            if d <= 1.50 {
                hit_15 = true;
            }
            if d <= 1.00 {
                hit_10 = true;
            }
            if !rabbit_alive(&w, rabbit) {
                killed = true;
                break;
            }
            if rabbit_fleeing(&w, rabbit) && d > 11.0 {
                break;
            }
            if d <= strike_reach_m {
                if w.individuals.read_body(w.control.0, |_, m| m.crouched) {
                    let _ = w.apply(Command::Crouch(false));
                }
                let _ = w.apply(Command::SetMove(MoveIntent::STOP));
                if let Some(obs) = rabbit_observed(&w) {
                    let _ = w.apply(Command::Attack(obs));
                }
            } else {
                let _ = w.apply(Command::SetMove(dir_toward(hp, rp)));
            }
            let _ = w.advance(TICK_MICROS);
        }
        if !rabbit_alive(&w, rabbit) {
            killed = true;
        }
        stats.reached_sword += usize::from(hit_15);
        stats.reached_bare += usize::from(hit_10);
        stats.killed += usize::from(killed);
    }
    stats
}

/// Measure 250+ hunts per mode, notice distances, shortest escape distance, and chase to exhaustion.
#[test]
#[ignore = "balance: count 250+ hero hunts against the design table (#74)"]
fn hero_hunts_against_design() {
    const N: usize = 250;

    let measure_notice_static = |crouched: bool| -> f64 {
        for mm in (10_500..=10_500)
            .step_by(10)
            .chain((4_000..=10_500).rev().step_by(10))
        {
            let gap_units = (i64::from(mm) * i64::from(UNITS_PER_TILE) / 1000) as i32;
            let (mut w, rabbit) = stage_hunt(42, gap_units, false, crouched, 0);
            let mut a = w.individuals.animal(rabbit).unwrap();
            a.act = AnimalAct::Looking;
            a.act_end_tick = w.tick + 1000;
            a.next_think_tick = w.tick + 1;
            w.individuals.set_animal(rabbit, a);
            let _ = w.advance(TICK_MICROS);
            if rabbit_fleeing(&w, rabbit) {
                return f64::from(mm) / 1000.0;
            }
        }
        f64::NAN
    };
    let upright_notice = measure_notice_static(false);
    let crouched_notice = measure_notice_static(true);
    println!(
        "[notice] static threshold: rabbit upright={upright_notice:.2} m (design 9.72 m), crouched={crouched_notice:.2} m (design 5.25 m)"
    );

    let escapes_from = |gap_mm: i32, delay_ticks: u64, running_start: bool| -> bool {
        let lead_units = if running_start { 4 * UNITS_PER_TILE } else { 0 };
        let gap_units = (i64::from(gap_mm) * i64::from(UNITS_PER_TILE) / 1000) as i32;
        let (mut w, rabbit) = stage_hunt(77, gap_units + lead_units, false, false, 0);
        if running_start {
            // Walk hero up to full 2.4 m/s while rabbit has head down, then raise head at target gap.
            let mut a = w.individuals.animal(rabbit).unwrap();
            a.act = AnimalAct::Feeding;
            a.act_end_tick = w.tick + 10_000;
            w.individuals.set_animal(rabbit, a);
            let rp = w.position(rabbit);
            for _ in 0..(5 * TICKS_PER_SECOND) {
                let hp = w.position(w.control.0);
                if rp.x - hp.x <= gap_units {
                    break;
                }
                let _ = w.apply(Command::SetMove(dir_toward(hp, rp)));
                let _ = w.advance(TICK_MICROS);
            }
        }
        let mut a = w.individuals.animal(rabbit).unwrap();
        a.act = AnimalAct::Looking;
        a.act_end_tick = w.tick + 1000;
        a.next_think_tick = w.tick + delay_ticks;
        w.individuals.set_animal(rabbit, a);
        for _ in 0..(3 * TICKS_PER_SECOND) {
            let hp = w.position(w.control.0);
            let rp = w.position(rabbit);
            if dist_m(hp, rp) <= 1.50 {
                return false;
            }
            let _ = w.apply(Command::SetMove(dir_toward(hp, rp)));
            let _ = w.advance(TICK_MICROS);
        }
        true
    };
    let find_min_escape = |delay: u64, running_start: bool| -> f64 {
        for mm in (1500..=3200).step_by(20) {
            if escapes_from(mm, delay, running_start) {
                return f64::from(mm) / 1000.0;
            }
        }
        f64::NAN
    };
    let min_esc_0 = find_min_escape(0, true);
    let min_esc_15 = find_min_escape(THINK_PERIOD - 1, true);
    let min_esc_0_still = find_min_escape(0, false);
    println!(
        "[escape] shortest gap staying >1.5 m vs 2.4 m/s walk (in stride): 0-tick={min_esc_0:.2} m (design 1.64 m), \
         15-tick={min_esc_15:.2} m (design 2.24 m); from standstill 0-tick={min_esc_0_still:.2} m"
    );

    run_approach(N, 12 * UNITS_PER_TILE, false, false, false, true)
        .print("upright straight in (iron sword 1.5 m)");
    run_approach(N, 12 * UNITS_PER_TILE, false, false, false, false)
        .print("upright straight in (bare hands 1.0 m)");
    run_approach(N, 7 * UNITS_PER_TILE, true, false, false, true)
        .print("crouched straight in 0.48m/s (iron sword)");
    run_approach(N, 7 * UNITS_PER_TILE, true, false, false, false)
        .print("crouched straight in 0.48m/s (bare hands)");
    run_approach(N, 10_450, false, true, false, true)
        .print("wait @10.2m for head down -> upright (sword)");
    run_approach(N, 10_450, false, true, false, false)
        .print("wait @10.2m for head down -> upright (bare)");
    run_approach(N, 5_840, true, true, true, true)
        .print("crouch @5.7m wait -> stand & walk (sword)");
    run_approach(N, 5_840, true, true, true, false)
        .print("crouch @5.7m wait -> stand & walk (bare)");
    run_approach(N, 5_840, true, true, false, true)
        .print("crouch @5.7m wait -> stay crouched (sword)");

    // Post-flight follow-up hunts: after spooking the rabbit into one flight and pause,
    // a hunter who waits outside 9.72 m or crouches to 5.7 m still gets a Feeding opening.
    for (label, crouch_after, target_gap_m) in [
        ("after flight: wait @10.2m -> upright (sword)", false, 10.2),
        ("after flight: crouch @5.7m -> stand (sword)", true, 5.7),
    ] {
        let mut stats = ApproachStats {
            trials: N,
            ..Default::default()
        };
        let mut calm_wait_ticks = Vec::with_capacity(N);
        for i in 0..N {
            let seed = 8000 + i as u64;
            let (mut w, rabbit) = stage_hunt(seed, 8 * UNITS_PER_TILE, true, false, 16);
            let mut a = w.individuals.animal(rabbit).unwrap();
            a.act = AnimalAct::Looking;
            a.act_end_tick = w.tick + 128;
            w.individuals.set_animal(rabbit, a);

            // Wait for the rabbit to flee and come to a stop.
            let mut fled = false;
            let mut stop_tick = 0u64;
            for _ in 0..(12 * TICKS_PER_SECOND) {
                let _ = w.advance(TICK_MICROS);
                if rabbit_fleeing(&w, rabbit) {
                    fled = true;
                } else if fled {
                    stop_tick = w.tick;
                    break;
                }
            }
            assert!(
                fled && stop_tick > 0,
                "seed {seed}: expected initial flight"
            );
            if crouch_after {
                w.apply(Command::Crouch(true)).unwrap();
            }
            // Move into staging distance (10.2 m upright or 5.7 m crouched) while staying outside
            // current notice range, then wait for a fresh Feeding window once in position.
            let mut saw_looking = false;
            let mut feeding_at = None;
            for _ in 0..(45 * TICKS_PER_SECOND) {
                let hp = w.position(w.control.0);
                let rp = w.position(rabbit);
                let d = dist_m(hp, rp);
                if d > target_gap_m + 0.15 {
                    let _ = w.apply(Command::SetMove(dir_toward(hp, rp)));
                } else {
                    let _ = w.apply(Command::SetMove(MoveIntent::STOP));
                    let act = rabbit_act(&w, rabbit);
                    if act != AnimalAct::Feeding {
                        saw_looking = true;
                    } else if saw_looking {
                        feeding_at = Some(w.tick);
                        break;
                    }
                }
                let _ = w.advance(TICK_MICROS);
            }
            if let Some(t_feed) = feeding_at {
                calm_wait_ticks.push(t_feed - stop_tick);
                if crouch_after {
                    w.apply(Command::Crouch(false)).unwrap();
                }
                let mut hit_15 = false;
                let mut hit_10 = false;
                for _ in 0..(12 * TICKS_PER_SECOND) {
                    let hp = w.position(w.control.0);
                    let rp = w.position(rabbit);
                    let d = dist_m(hp, rp);
                    if d <= 1.50 {
                        hit_15 = true;
                    }
                    if d <= 1.00 {
                        hit_10 = true;
                    }
                    if !rabbit_alive(&w, rabbit) {
                        break;
                    }
                    if rabbit_fleeing(&w, rabbit) && d > 11.0 {
                        break;
                    }
                    if d <= 1.50 {
                        let _ = w.apply(Command::SetMove(MoveIntent::STOP));
                        if let Some(obs) = rabbit_observed(&w) {
                            let _ = w.apply(Command::Attack(obs));
                        }
                    } else {
                        let _ = w.apply(Command::SetMove(dir_toward(hp, rp)));
                    }
                    let _ = w.advance(TICK_MICROS);
                }
                stats.reached_sword += usize::from(hit_15);
                stats.reached_bare += usize::from(hit_10);
                stats.killed += usize::from(!rabbit_alive(&w, rabbit));
            }
        }
        calm_wait_ticks.sort_unstable();
        let med_wait_s = calm_wait_ticks
            .get(calm_wait_ticks.len() / 2)
            .copied()
            .unwrap_or(0) as f64
            / TICKS_PER_SECOND as f64;
        stats.print(label);
        println!(
            "       (post-flight calm opening reached in {}/{} trials, median {:.1}s after stop)",
            calm_wait_ticks.len(),
            N,
            med_wait_s
        );
    }

    for (chase_label, keep_alert) in [
        ("real rules (post-flight vigilance)", false),
        ("alert between bursts (pure breath exhaustion)", true),
    ] {
        let mut times_s = Vec::with_capacity(200);
        let mut dists_m = Vec::with_capacity(200);
        let mut reach_times_s = Vec::with_capacity(200);
        let mut reach_dists_m = Vec::with_capacity(200);
        let mut caught = 0usize;
        for i in 0..200usize {
            let seed = 5000 + i as u64;
            let (mut w, rabbit) = stage_hunt(seed, 10 * UNITS_PER_TILE, true, false, 16);
            let mut a = w.individuals.animal(rabbit).unwrap();
            a.act = AnimalAct::Looking;
            a.act_end_tick = w.tick + 128;
            w.individuals.set_animal(rabbit, a);

            let mut walked = 0.0f64;
            let mut prev = w.position(w.control.0);
            let mut flee_started_tick: Option<u64> = None;
            let mut flee_started_walk = 0.0f64;
            let mut first_reached = false;

            for _ in 0..(120 * TICKS_PER_SECOND) {
                if !rabbit_alive(&w, rabbit) {
                    caught += 1;
                    if let Some(t0) = flee_started_tick {
                        times_s.push((w.tick - t0) as f64 / (TICKS_PER_SECOND as f64));
                        dists_m.push(walked - flee_started_walk);
                    }
                    break;
                }
                if keep_alert
                    && let Some(mut a) = w.individuals.animal(rabbit)
                    && !a.fleeing
                {
                    a.act = AnimalAct::Looking;
                    a.act_end_tick = w.tick + 256;
                    w.individuals.set_animal(rabbit, a);
                }
                if flee_started_tick.is_none() && rabbit_fleeing(&w, rabbit) {
                    flee_started_tick = Some(w.tick);
                    flee_started_walk = walked;
                }
                let hp = w.position(w.control.0);
                let rp = w.position(rabbit);
                let d = dist_m(hp, rp);
                if !first_reached
                    && d <= 1.50
                    && let Some(t0) = flee_started_tick
                {
                    first_reached = true;
                    reach_times_s.push((w.tick - t0) as f64 / (TICKS_PER_SECOND as f64));
                    reach_dists_m.push(walked - flee_started_walk);
                }
                // Close to 1.15 m before stopping to swing so a 1.6 m/s tired rabbit stays inside
                // 1.50 m sword reach during the 10-tick windup.
                if d <= 1.15 {
                    let _ = w.apply(Command::SetMove(MoveIntent::STOP));
                    if let Some(obs) = rabbit_observed(&w) {
                        let _ = w.apply(Command::Attack(obs));
                    }
                } else {
                    let _ = w.apply(Command::SetMove(dir_toward(hp, rp)));
                }
                let _ = w.advance(TICK_MICROS);
                let now = w.position(w.control.0);
                walked += dist_m(prev, now);
                prev = now;
            }
        }
        times_s.sort_by(f64::total_cmp);
        dists_m.sort_by(f64::total_cmp);
        reach_times_s.sort_by(f64::total_cmp);
        reach_dists_m.sort_by(f64::total_cmp);
        let mean_t = times_s.iter().sum::<f64>() / (times_s.len().max(1) as f64);
        let med_t = times_s.get(times_s.len() / 2).copied().unwrap_or(f64::NAN);
        let mean_d = dists_m.iter().sum::<f64>() / (dists_m.len().max(1) as f64);
        let med_d = dists_m.get(dists_m.len() / 2).copied().unwrap_or(f64::NAN);
        let min_d = dists_m.first().copied().unwrap_or(f64::NAN);
        let max_d = dists_m.last().copied().unwrap_or(f64::NAN);
        let med_rt = reach_times_s
            .get(reach_times_s.len() / 2)
            .copied()
            .unwrap_or(f64::NAN);
        let med_rd = reach_dists_m
            .get(reach_dists_m.len() / 2)
            .copied()
            .unwrap_or(f64::NAN);
        println!(
            "[chase] {chase_label} (n=200, iron sword): caught={caught}/200, \
             reach<=1.5m median={med_rt:.1}s/{med_rd:.1}m, \
             kill time mean={mean_t:.1}s median={med_t:.1}s (design 45s), \
             hero_walk mean={mean_d:.1}m median={med_d:.1}m range={min_d:.1}..{max_d:.1}m (design 106m)"
        );
        assert!(
            caught >= 195,
            "{chase_label}: nearly all persistent chases should end in a kill"
        );
    }
}
