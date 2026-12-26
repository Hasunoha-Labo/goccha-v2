//! Property and generated-input tests for wild animal rules:
//! data-driven species, direct-land eyes, grazing/looking cycles, danger and
//! hysteresis, single-vector grip, breath, jinking, obstacle avoidance,
//! save/load identity at every tick, and zero hidden leakage.
use super::*;
use crate::explore::definitions::{Value, json};
use crate::explore::items::shipped::CONTENT;
use crate::explore::tests::support::build;
use crate::explore::{
    Command, Content, Definitions, Dungeons, RegionInput, SurfaceTuning, TICK_MICROS, World,
};
use goccha_definitions::content::{Change, Kind};

mod at_caves;

const APPRAISAL: &str = include_str!("../../../../../../content/knowledge/appraisal.tsv");
const COMBAT: &str = include_str!("../../../../../../client/combat.tsv");
const VITALS: &str = include_str!("../../../../../../content/vitals/metabolism.tsv");

fn defs(content: &Content) -> Definitions<'_> {
    Definitions {
        content: Some(content),
        appraisal: Some(APPRAISAL),
        combat: Some(COMBAT),
        vitals: Some(VITALS),
        dungeons: Some(Dungeons::built_in()),
    }
}

/// SplitMix64 local test PRNG.
struct Draw(u64);

impl Draw {
    fn next_u64(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        z ^ (z >> 31)
    }

    fn range(&mut self, low: i32, high: i32) -> i32 {
        low + (self.next_u64() % (high - low + 1) as u64) as i32
    }
}

/// Build an open grass arena of size `side x side` with start at the centre and optional obstacles.
fn arena(side: i32, obstacles: &[(i32, i32, char)]) -> Area {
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
    for &(x, y, ch) in obstacles {
        if (1..side - 1).contains(&x)
            && (1..side - 1).contains(&y)
            && (x as usize, y as usize) != (mid, mid)
        {
            grid[y as usize][x as usize] = ch;
        }
    }
    let owned: Vec<String> = grid
        .into_iter()
        .map(|row| row.into_iter().collect())
        .collect();
    let refs: Vec<&str> = owned.iter().map(String::as_str).collect();
    build(&refs)
}

/// Create a test world with the traveller and a set of spawned animals from `content`.
fn staged(
    area: Area,
    seed: u64,
    content: &Content,
    animals: &[(&str, Pos)],
) -> (World, Vec<PersistentId>) {
    let encounter = Encounter::new(COMBAT, content).unwrap();
    let mut w = World::from_surface(area, seed, SurfaceTuning::STANDARD);
    let (body, tread) = encounter.traveller();
    w.individuals.make_fighter(w.control.0, body);
    w.individuals.make_tread(w.control.0, tread);
    w.individuals
        .able_as(w.control.0, goccha_definitions::ability::TRAVELLER, content);
    let mut ids = Vec::new();
    for (nth, &(species, at)) in animals.iter().enumerate() {
        let (law, animal_law) = encounter.beasts().animal(species).expect("defined species");
        let id = w.spawn_animal(
            Plane::default(),
            at,
            nth,
            law,
            animal_law,
            encounter.beasts(),
        );
        ids.push(id);
    }
    w.refresh_objects();
    (w, ids)
}

struct SpeciesSpec<'a> {
    id: &'a str,
    hp: u32,
    nerve: u32,
    sight: u32,
    run_mm_s: u32,
    breath_s: u32,
    grip_mm_s2: u32,
    diet: &'a str,
    layer_of: &'a str,
    layer_depth: u32,
}

fn made_up_species(s: SpeciesSpec<'_>) -> Value {
    json!({
        "id": s.id,
        "name": "架空獣",
        "body": {
            "walk_radius_units": 180,
            "struck_radius_units": 240,
            "height_units": 500,
            "longest_units": 500,
            "solid": true
        },
        "hp_points": s.hp,
        "layers": [
            { "of": s.layer_of, "depth_hundredths_mm": s.layer_depth }
        ],
        "attack": {
            "power_points": 6,
            "form": { "width_mm": 20, "thickness_mm": 6 },
            "of": "bone"
        },
        "diet": s.diet,
        "nerve_points": s.nerve,
        "sight_units": s.sight,
        "run_mm_per_second": s.run_mm_s,
        "breath_seconds": s.breath_s,
        "grip_mm_per_second_squared": s.grip_mm_s2,
        "remains": null
    })
}

/// Another species added ONLY via data behaves strictly by its properties:
/// nerve, sight, layers, run speed, breath, grip, and diet.
#[test]
fn made_up_species_added_only_in_data_follows_every_property() {
    let timid = made_up_species(SpeciesSpec {
        id: "veldt_jerboa",
        hp: 4,
        nerve: 50,
        sight: 12_288,
        run_mm_s: 7_200,
        breath_s: 4,
        grip_mm_s2: 24_000,
        diet: "grass",
        layer_of: "flesh",
        layer_depth: 120,
    });
    let bold = made_up_species(SpeciesSpec {
        id: "iron_tortoise",
        hp: 80,
        nerve: 1_500,
        sight: 12_288,
        run_mm_s: 2_000,
        breath_s: 10,
        grip_mm_s2: 8_000,
        diet: "grass",
        layer_of: "chitin",
        layer_depth: 400,
    });
    let predator = made_up_species(SpeciesSpec {
        id: "sand_lynx",
        hp: 20,
        nerve: 900,
        sight: 12_288,
        run_mm_s: 5_000,
        breath_s: 8,
        grip_mm_s2: 12_000,
        diet: "meat",
        layer_of: "flesh",
        layer_depth: 120,
    });
    let content = CONTENT
        .with(&[
            Change::new(Kind::Animal, Some("veldt_jerboa"), "", timid),
            Change::new(Kind::Animal, Some("iron_tortoise"), "", bold),
            Change::new(Kind::Animal, Some("sand_lynx"), "", predator),
        ])
        .unwrap();

    // 1. Timid vs bold facing the traveller at 8 m (wide open arena so jerboa never hits a wall).
    let area = arena(96, &[]);
    let mid = area.start().center();
    let east8 = Pos {
        x: mid.x + 8 * UNITS_PER_TILE,
        y: mid.y,
    };
    let west8 = Pos {
        x: mid.x - 8 * UNITS_PER_TILE,
        y: mid.y,
    };
    let (mut w, ids) = staged(
        area.clone(),
        17,
        &content,
        &[("veldt_jerboa", east8), ("iron_tortoise", west8)],
    );
    let (jerboa, tortoise) = (ids[0], ids[1]);
    // Force both heads up so they scan immediately.
    for id in [jerboa, tortoise] {
        let mut a = w.individuals.animal(id).unwrap();
        a.act = AnimalAct::Looking;
        a.act_end_tick = 1000;
        w.individuals.set_animal(id, a);
    }

    let mut max_jerboa_speed = 0u128;
    let mut jerboa_tired_speed = u128::MAX;
    let grip = w.individuals.animal(jerboa).unwrap().law.grip_subunits();
    let mut prev_v = Velocity::default();
    for _ in 0..420 {
        w.advance(TICK_MICROS);
        let v = w.individuals.read_body(jerboa, |_, m| m.velocity);
        let dv = motion::length_up(v.x - prev_v.x, v.y - prev_v.y);
        assert!(dv <= grip + 1, "velocity jump {dv} > grip {grip}");
        prev_v = v;
        let speed = motion::length_up(v.x, v.y);
        max_jerboa_speed = max_jerboa_speed.max(speed);
        let a = w.individuals.animal(jerboa).unwrap();
        if a.fleeing && a.breath == 0 {
            jerboa_tired_speed = jerboa_tired_speed.min(speed);
        }
        // Keep traveller chasing the jerboa so breath runs all the way out.
        let jp = w.position(jerboa);
        w.individuals.move_character(w.control.0, |p, _, _| {
            *p = Pos {
                x: jp.x - 5 * UNITS_PER_TILE,
                y: jp.y,
            };
        });
    }
    let expected_run = AnimalLaw::speed_subunits(7_200);
    let expected_tired = AnimalLaw::speed_subunits(TIRED_MM_PER_SECOND);
    assert!(
        max_jerboa_speed >= expected_run * 95 / 100 && max_jerboa_speed <= expected_run + 1,
        "run speed {max_jerboa_speed} vs {expected_run}"
    );
    assert!(
        jerboa_tired_speed <= expected_tired + grip,
        "tired speed {jerboa_tired_speed} vs {expected_tired}"
    );
    // Bold tortoise (danger <= nerve) never flees from the traveller.
    assert!(!w.individuals.animal(tortoise).unwrap().fleeing);
    assert_eq!(w.position(tortoise), west8);

    // 2. Diet rule: grass-eating jerboa flees from meat-eating sand_lynx (no human nearby),
    // but does NOT flee from grass-eating iron_tortoise.
    let far = Pos {
        x: 2 * UNITS_PER_TILE,
        y: 2 * UNITS_PER_TILE,
    };
    let p_a = Pos {
        x: 24 * UNITS_PER_TILE,
        y: 24 * UNITS_PER_TILE,
    };
    let p_b = Pos {
        x: 28 * UNITS_PER_TILE,
        y: 24 * UNITS_PER_TILE,
    };
    let (mut w_grass, ids_grass) = staged(
        arena(48, &[]),
        19,
        &content,
        &[("veldt_jerboa", p_a), ("iron_tortoise", p_b)],
    );
    w_grass
        .individuals
        .move_character(w_grass.control.0, |p, _, _| *p = far);
    let mut a = w_grass.individuals.animal(ids_grass[0]).unwrap();
    a.act = AnimalAct::Looking;
    a.act_end_tick = 1000;
    w_grass.individuals.set_animal(ids_grass[0], a);
    for _ in 0..32 {
        w_grass.advance(TICK_MICROS);
    }
    assert!(!w_grass.individuals.animal(ids_grass[0]).unwrap().fleeing);

    let (mut w_pred, ids_pred) = staged(
        arena(48, &[]),
        19,
        &content,
        &[("veldt_jerboa", p_a), ("sand_lynx", p_b)],
    );
    w_pred
        .individuals
        .move_character(w_pred.control.0, |p, _, _| *p = far);
    let mut a = w_pred.individuals.animal(ids_pred[0]).unwrap();
    a.act = AnimalAct::Looking;
    a.act_end_tick = 1000;
    w_pred.individuals.set_animal(ids_pred[0], a);
    for _ in 0..32 {
        w_pred.advance(TICK_MICROS);
    }
    assert!(w_pred.individuals.animal(ids_pred[0]).unwrap().fleeing);
}

fn flee_start_dist(sight_units: i32, other_height: i64, total_danger: u64, nerve: u32) -> i32 {
    if total_danger <= u64::from(nerve) || total_danger == 0 {
        return 0;
    }
    let person = i64::from(noticing::PERSON);
    let see_reach = i128::from(sight_units) * i128::from(other_height) / i128::from(person);
    let excess = i128::from(total_danger - u64::from(nerve));
    let dist = see_reach * excess / i128::from(total_danger);
    i32::try_from(dist.clamp(0, i128::from(i32::MAX))).unwrap_or(i32::MAX)
}

/// Generated inputs: standing vs crouched flee threshold (0.54x), head-down blindness,
/// and 1.5x hysteresis stop distance across many distances and directions.
#[test]
fn sight_crouching_grazing_and_hysteresis_hold_over_generated_distances() {
    let mut draw = Draw(7401);
    let area = arena(48, &[]);
    let mid = area.start().center();
    let species = CONTENT.animals()[0].id.as_str();
    let def = &CONTENT.animals()[0];
    let hp = u64::from(def.hp_points.get());
    let nerve = def.nerve_points.get();
    let sight = def.sight_units.get() as i32;
    // Bare fist = 18 pain on rabbit flesh.
    let danger = 18 * 1000 / hp;
    let upright_start = flee_start_dist(sight, i64::from(noticing::PERSON), danger, nerve);
    let crouched_start = flee_start_dist(
        sight,
        i64::from(noticing::PERSON) * CROUCH_HEIGHT_PERMILLE / 1000,
        danger,
        nerve,
    );
    assert!(
        crouched_start * 100 / upright_start >= 53 && crouched_start * 100 / upright_start <= 55
    );

    let (mut fled_up, mut calm_up, mut fled_cr, mut calm_cr, mut ignored_feeding) = (0, 0, 0, 0, 0);
    for case in 0..64 {
        let angle = f64::from(draw.range(0, 359)).to_radians();
        let crouched = case % 2 == 1;
        let threshold = if crouched {
            crouched_start
        } else {
            upright_start
        };
        // Sample inside and outside the threshold with a 128-unit margin.
        let inside = (case / 2) % 2 == 0;
        let dist = if inside {
            draw.range(2 * UNITS_PER_TILE, threshold - 128)
        } else {
            draw.range(threshold + 128, threshold + 4 * UNITS_PER_TILE)
        };
        let at = Pos {
            x: mid.x + (f64::from(dist) * angle.cos()).round() as i32,
            y: mid.y + (f64::from(dist) * angle.sin()).round() as i32,
        };
        let (mut w, ids) = staged(area.clone(), 100 + case as u64, &CONTENT, &[(species, at)]);
        let id = ids[0];
        w.apply(Command::Crouch(crouched)).unwrap();

        // While head-down (Feeding), even inside threshold, animal must NOT spook.
        if inside {
            let mut a = w.individuals.animal(id).unwrap();
            a.act = AnimalAct::Feeding;
            a.act_end_tick = 1000;
            a.next_think_tick = 1;
            w.individuals.set_animal(id, a);
            for _ in 0..THINK_PERIOD {
                w.advance(TICK_MICROS);
            }
            assert!(
                !w.individuals.animal(id).unwrap().fleeing,
                "spotted while head down"
            );
            ignored_feeding += 1;
        }

        // Lift head: must flee iff inside threshold.
        let mut a = w.individuals.animal(id).unwrap();
        a.act = AnimalAct::Looking;
        a.act_end_tick = 2000;
        a.next_think_tick = w.tick + 1;
        w.individuals.set_animal(id, a);
        w.advance(TICK_MICROS);
        let fleeing = w.individuals.animal(id).unwrap().fleeing;
        assert_eq!(
            fleeing, inside,
            "case {case} crouched={crouched} dist={dist} threshold={threshold}"
        );
        match (crouched, fleeing) {
            (false, true) => fled_up += 1,
            (false, false) => calm_up += 1,
            (true, true) => fled_cr += 1,
            (true, false) => calm_cr += 1,
        }
    }
    assert!(
        fled_up >= 10 && calm_up >= 10 && fled_cr >= 10 && calm_cr >= 10 && ignored_feeding >= 20
    );

    // Hysteresis: while fleeing, stays fleeing between 1.0x and 1.5x, stops past 1.5x.
    let stop_dist = upright_start * 3 / 2;
    let at_mid = Pos {
        x: mid.x + upright_start - 512,
        y: mid.y,
    };
    let (mut w, ids) = staged(area, 55, &CONTENT, &[(species, at_mid)]);
    let id = ids[0];
    let mut a = w.individuals.animal(id).unwrap();
    a.act = AnimalAct::Looking;
    a.act_end_tick = 2000;
    a.next_think_tick = 1;
    w.individuals.set_animal(id, a);
    w.advance(TICK_MICROS);
    assert!(w.individuals.animal(id).unwrap().fleeing);

    // Move animal to 1.25x start_dist: must stay fleeing.
    let mid_band = Pos {
        x: mid.x + upright_start * 5 / 4,
        y: mid.y,
    };
    w.individuals.move_body(id, |p, _| *p = mid_band);
    for _ in 0..THINK_PERIOD {
        w.advance(TICK_MICROS);
    }
    assert!(w.individuals.animal(id).unwrap().fleeing);

    // Move animal past 1.5x start_dist + margin: must stop fleeing and enter Looking.
    let far = Pos {
        x: mid.x + stop_dist + 512,
        y: mid.y,
    };
    w.individuals.move_body(id, |p, _| *p = far);
    for _ in 0..THINK_PERIOD {
        w.advance(TICK_MICROS);
    }
    let after = w.individuals.animal(id).unwrap();
    assert!(!after.fleeing && after.act == AnimalAct::Looking);
}

/// Generated obstacle courses (walls, water ponds, corners): fleeing animals never enter
/// walls or water, never exceed grip, and do not get permanently stuck.
#[test]
fn fleeing_animals_never_enter_walls_or_water_and_steer_around_obstacles() {
    let mut draw = Draw(7402);
    let species = CONTENT.animals()[0].id.as_str();
    let mut jinks_seen = 0u32;
    let mut total_steps = 0u32;

    for seed in 0..20u64 {
        let mut obstacles = Vec::new();
        for _ in 0..40 {
            let x = draw.range(3, 28);
            let y = draw.range(3, 28);
            let ch = if draw.range(0, 1) == 0 { '#' } else { '~' };
            obstacles.push((x, y, ch));
        }
        let area = arena(32, &obstacles);
        let mid = area.start().center();
        // Find a clear grass tile 1.4..4 m from start.
        let mut spawn = None;
        for _ in 0..100 {
            let cx = area.start().x + draw.range(-3, 3);
            let cy = area.start().y + draw.range(-3, 3);
            let cell = Cell::new(cx, cy);
            if cell != area.start() && area.walkable(cell) {
                let p = cell.center();
                if motion::sweep_clear(|c| area.walkable(c), 160, p, p) {
                    spawn = Some(p);
                    break;
                }
            }
        }
        let Some(at) = spawn else { continue };
        let (mut w, ids) = staged(area.clone(), seed + 1, &CONTENT, &[(species, at)]);
        let id = ids[0];
        let mut a = w.individuals.animal(id).unwrap();
        a.act = AnimalAct::Looking;
        a.act_end_tick = 2000;
        a.next_think_tick = 1;
        w.individuals.set_animal(id, a);
        let walk_radius = w.individuals.fighter(id).unwrap().walk_radius();
        let grip = w.individuals.animal(id).unwrap().law.grip_subunits();
        let mut prev_v = Velocity::default();
        let mut audit = w.audit().unwrap();

        let start_pos = at;
        for _ in 0..180 {
            let before = w.position(id);
            w.advance(TICK_MICROS);
            audit.check(&w).unwrap();
            let after = w.position(id);
            assert!(
                motion::sweep_clear(|c| w.area.walkable(c), walk_radius, before, after),
                "seed {seed}: entered wall/water from {before:?} to {after:?}"
            );
            let (pace, v) = w.individuals.read_body(id, |_, m| (m.pace, m.velocity));
            let dv = motion::length_up(pace.x - prev_v.x, pace.y - prev_v.y);
            assert!(dv <= grip + 2, "seed {seed}: dv {dv} > grip {grip}");
            prev_v = v;
            let a = w.individuals.animal(id).unwrap();
            if a.jink_dir != 0 {
                jinks_seen += 1;
            }
            total_steps += 1;
        }
        let end_pos = w.position(id);
        assert!(
            dist_sq(start_pos, end_pos) > i64::from(2 * UNITS_PER_TILE).pow(2),
            "seed {seed}: stuck near start {start_pos:?} -> {end_pos:?} (hero at {mid:?})"
        );
    }
    assert!(
        total_steps > 2000 && jinks_seen > 0,
        "steps={total_steps} jinks={jinks_seen}"
    );
}

/// Saving and loading at every tick of grazing, looking, fleeing, jinking and stopping
/// produces bit-for-bit identical world state and observations, and invalid records are refused.
#[test]
fn save_and_load_at_any_tick_of_a_flight_continues_identically() {
    let dir = tempfile::tempdir().unwrap();
    let slot = dir.path().join("flight");
    let area = arena(48, &[(28, 24, '#'), (29, 25, '~')]);
    let mid = area.start().center();
    let species = CONTENT.animals()[0].id.as_str();
    let near = Pos {
        x: mid.x + 1500,
        y: mid.y,
    };
    let (mut a, ids) = staged(area, 42, &CONTENT, &[(species, near)]);
    let id = ids[0];
    let mut anim = a.individuals.animal(id).unwrap();
    anim.act = AnimalAct::Looking;
    anim.act_end_tick = 500;
    anim.next_think_tick = 1;
    a.individuals.set_animal(id, anim);

    // Same seed twin checks determinism without saving.
    let mut same_seed = a.clone();

    let mut b = {
        a.save_with(&slot, defs(&CONTENT)).unwrap();
        World::resume_with(&slot, defs(&CONTENT)).unwrap()
    };
    let mut saw_fleeing = false;
    let mut saw_jink = false;
    let mut saw_calm = false;
    for step in 0..240 {
        let ev_a = a.advance(TICK_MICROS);
        let ev_b = b.advance(TICK_MICROS);
        let ev_s = same_seed.advance(TICK_MICROS);
        assert_eq!(ev_a, ev_b, "tick {step}");
        assert_eq!(ev_a, ev_s, "tick {step}");
        assert_eq!(a.observe(), b.observe(), "tick {step}");
        assert_eq!(a.objects(), b.objects(), "tick {step}");
        assert_eq!(
            a.individuals.save_rows(a.control),
            b.individuals.save_rows(b.control),
            "tick {step}"
        );
        let state = a.individuals.animal(id).unwrap();
        saw_fleeing |= state.fleeing;
        saw_jink |= state.jink_dir != 0;
        saw_calm |= !state.fleeing && step > 60;
        // Cut at dense ticks during flight/jink and after stopping.
        if step < 45 || step % 15 == 0 {
            b.save_with(&slot, defs(&CONTENT)).unwrap();
            let resumed = World::resume_with(&slot, defs(&CONTENT)).unwrap();
            assert_eq!(resumed, b, "tick {step} resumed world differs from live");
            b = resumed;
            let mut reversed = b.save_state();
            reversed.population.rows.reverse();
            assert!(reversed.rebuild().is_some(), "tick {step} reversed rebuild");
        }
    }
    assert!(
        saw_fleeing && saw_jink && saw_calm,
        "flee={saw_fleeing} jink={saw_jink} calm={saw_calm}"
    );

    // Tampered animal save states must be rejected by rebuild().
    assert!(a.save_state().rebuild().is_some());
    // Breath over max, invalid jink_dir, fleeing without threat, bad last_seen_tick.
    let mutations: [fn(&World, PersistentId) -> Animal; 4] = [
        |w, id| {
            let mut x = w.individuals.animal(id).unwrap();
            x.breath = x.law.max_breath + 1;
            x
        },
        |w, id| {
            let mut x = w.individuals.animal(id).unwrap();
            x.jink_dir = 2;
            x
        },
        |w, id| {
            let mut x = w.individuals.animal(id).unwrap();
            x.fleeing = true;
            x.last_threat = None;
            x
        },
        |w, id| {
            let mut x = w.individuals.animal(id).unwrap();
            x.last_seen_tick = w.tick + 1;
            x
        },
    ];
    for mutate in mutations {
        let mut bad = a.clone();
        let mutated = mutate(&bad, id);
        bad.individuals.set_animal(id, mutated);
        assert!(bad.save_state().rebuild().is_none());
    }
}

/// An unseen animal (behind an opaque wall or beyond noticing reach) leaks nothing:
/// never appears in `objects().combatants`, never alters hero orders or events.
#[test]
fn unseen_animals_leak_nothing_and_disturb_no_hero_order() {
    // Solid rock wall along x = 18 separating hero (x = 16) from animal (x = 22).
    let wall: Vec<_> = (1..31).map(|y| (18, y, '#')).collect();
    let area = arena(32, &wall);
    let species = CONTENT.animals()[0].id.as_str();
    let hidden = Pos {
        x: 22 * UNITS_PER_TILE,
        y: 16 * UNITS_PER_TILE,
    };
    let (mut with_animal, ids) = staged(area.clone(), 9, &CONTENT, &[(species, hidden)]);
    let (mut without_animal, _) = staged(area, 9, &CONTENT, &[]);
    assert!(with_animal.individuals.animal(ids[0]).is_some());

    let goal = Pos {
        x: 10 * UNITS_PER_TILE,
        y: 16 * UNITS_PER_TILE,
    };
    assert_eq!(
        with_animal.apply(Command::MoveTo(goal)),
        without_animal.apply(Command::MoveTo(goal))
    );
    for _ in 0..300 {
        let ev_a = with_animal.advance(TICK_MICROS);
        let ev_b = without_animal.advance(TICK_MICROS);
        assert_eq!(ev_a, ev_b);
        assert_eq!(with_animal.observe(), without_animal.observe());
        assert_eq!(with_animal.objects(), without_animal.objects());
        assert_eq!(with_animal.objects().combatants.len(), 1);
    }
    assert_eq!(with_animal.observe().player.position, goal);
}

/// Real shipped regions place a small number of animals by rule: on walkable grass,
/// off roads/buildings/water/doors/entrances, outside the hero's first metres, and without Knowledge.
#[test]
fn shipped_regions_place_animals_by_rule_off_roads_buildings_water_and_start() {
    for seed in [1u64, 3, 7, 11, 23] {
        let region = RegionInput::from_seed(seed, SurfaceTuning::for_radius(64));
        let w = World::expedition(
            seed,
            &region,
            &CONTENT,
            APPRAISAL,
            COMBAT,
            VITALS,
            Dungeons::built_in(),
        )
        .unwrap();
        let animals = w.individuals.animals();
        assert!(
            !animals.is_empty() && animals.len() <= INITIAL_NEAR_START,
            "seed {seed}: placed {}",
            animals.len()
        );
        let start = w.area.start().center();
        for &id in &animals {
            let at = w.position(id);
            let cell = at.cell();
            let tile = w.area.tile(cell).unwrap();
            assert_eq!(tile.ground, Ground::Grass, "seed {seed}: {cell:?}");
            assert_eq!(tile.feature, None, "seed {seed}: {cell:?}");
            assert!(w.area.walkable(cell), "seed {seed}: {cell:?}");
            assert!(
                !within(start, at, START_MIN_UNITS - 1),
                "seed {seed}: too close to start ({at:?} vs {start:?})"
            );
            // Adjacent cells are not road, footway, water, or house.
            for dy in -1..=1 {
                for dx in -1..=1 {
                    let nb = w.area.tile(Cell::new(cell.x + dx, cell.y + dy)).unwrap();
                    assert!(!nb.ground.is_road(), "seed {seed}: next to road");
                    assert_ne!(nb.ground, Ground::Footway, "seed {seed}: next to footway");
                    assert_ne!(nb.ground, Ground::Water, "seed {seed}: next to water");
                    assert_ne!(
                        nb.feature,
                        Some(Feature::House),
                        "seed {seed}: next to house"
                    );
                }
            }
            // No Knowledge component on animals.
            let (_, mut rows) = w.individuals.projection();
            let parts = rows.find(|(eid, _)| *eid == id).unwrap().1;
            assert!(
                parts.knowledge.is_none(),
                "seed {seed}: animal must not carry Knowledge"
            );
            assert!(parts.animal.is_some());
            assert!(parts.fighter.is_some());
        }
        w.audit().unwrap();
    }
}

/// Striking down an unnoticed grazing animal drops 1 raw_meat only after death,
/// which the hero can pick up, eat (+320 satiety, +0 HP) and sell for 2 money;
/// a made-up species added only in data drops its own remains too.
#[test]
fn unnoticed_grazing_animal_can_be_struck_down_looted_eaten_and_sold() {
    use crate::explore::{
        BagAction, Cue, Event, LootAction, LootRefusal, ObservedId, Phase, TradeAction,
    };
    let region = RegionInput::from_seed(7, SurfaceTuning::for_radius(64));
    let mut w = World::expedition(
        7,
        &region,
        &CONTENT,
        APPRAISAL,
        COMBAT,
        VITALS,
        Dungeons::built_in(),
    )
    .unwrap();
    let rabbits = w.individuals.animals();
    assert!(rabbits.len() >= 2);

    // Move hero next to two grazing head-down rabbits one by one, strike them down unnoticed.
    let mut meat_handles = Vec::new();
    for &rabbit in &rabbits[..2] {
        let mut a = w.individuals.animal(rabbit).unwrap();
        a.act = AnimalAct::Feeding;
        a.act_end_tick = w.tick + 10_000;
        a.fleeing = false;
        w.individuals.set_animal(rabbit, a);
        let at = w.position(rabbit);
        // Stand beside the grazing rabbit on a walkable neighbour cell within bare reach (~0.7 m).
        let stand = Pos {
            x: at.x - 640,
            y: at.y,
        };
        let area = w.area.clone();
        let tick = w.tick;
        w.individuals.move_character(w.control.0, |p, m, k| {
            *p = stand;
            m.reset();
            k.perceive(&area, stand.cell(), tick);
        });
        w.refresh_objects();

        let handle = ObservedId(
            w.objects()
                .combatants
                .iter()
                .find(|c| c.position == at && matches!(c.kind, CombatantKind::Animal(_)))
                .expect("rabbit in sight")
                .observed_id
                .try_into()
                .unwrap(),
        );
        // Nothing tells of its meat before death.
        assert_eq!(w.query_loot(handle), Err(LootRefusal::Unavailable));
        assert!(!w.individuals.animal(rabbit).unwrap().fleeing);

        // Strike while the rabbit has NOT noticed the hero (head down, no Knowledge).
        w.apply(Command::Attack(handle)).unwrap();
        let mut fell = false;
        for _ in 0..40 {
            let events = w.advance(TICK_MICROS);
            if events
                .iter()
                .any(|e| matches!(e, Event::Combat { cue: Cue::Fall, .. }))
            {
                fell = true;
                break;
            }
        }
        assert!(fell, "unnoticed grazing rabbit must fall to hero's blow");
        let body = w
            .objects()
            .combatants
            .into_iter()
            .find(|c| c.observed_id == handle.0.get())
            .unwrap();
        assert_eq!(body.phase, Phase::Fallen);

        // Loot its remains: 1 raw_meat (1000 g, 1x1 cell).
        let loot = w.query_loot(handle).unwrap();
        assert_eq!(loot.items.len(), 1);
        let piece = &loot.items[0].item;
        assert_eq!(piece.appearance, "raw_meat");
        assert_eq!(piece.count, 1);
        assert_eq!(piece.weight_g, 1000);
        assert_eq!((piece.width, piece.height), (1, 1));
        w.loot_action(handle, LootAction::TakeAll).unwrap();
        assert!(w.query_loot(handle).unwrap().items.is_empty());
        meat_handles.push(piece.observed_id);
        // Wait out bare-hand recovery before the next blow.
        for _ in 0..64 {
            w.advance(TICK_MICROS);
        }
    }

    // Wound hero and drain satiety below cap, then eat one piece of raw_meat: +320 satiety, +0 HP.
    w.injure(w.control.0, 10, &mut Vec::new());
    let hp_before = w.individuals.fighter(w.control.0).unwrap().hp();
    for _ in 0..200 {
        w.advance(TICK_MICROS);
    }
    let before_eat = w.vitals().unwrap();
    let hp_at_eat = w.individuals.fighter(w.control.0).unwrap().hp();
    assert!(hp_at_eat <= hp_before);
    w.bag_action(BagAction::Use(meat_handles[0])).unwrap();
    let after_eat = w.vitals().unwrap();
    assert_eq!(
        after_eat.hunger,
        (before_eat.hunger + 320).min(after_eat.max_hunger)
    );
    assert_eq!(w.individuals.fighter(w.control.0).unwrap().hp(), hp_at_eat);

    // Sell the second piece of raw_meat to the shopkeeper for 2 money (500 permille of 5).
    let keeper = w
        .individuals
        .residents()
        .into_iter()
        .find(|&id| {
            let (_, r) = w.individuals.resident_mut(id);
            residents::keeps_store(&w.area, r)
        })
        .expect("shopkeeper");
    let keeper_pos = w.position(keeper);
    let area = w.area.clone();
    let tick = w.tick;
    w.individuals.move_character(w.control.0, |p, m, k| {
        *p = Pos {
            x: keeper_pos.x,
            y: keeper_pos.y + 512,
        };
        m.reset();
        k.perceive(&area, p.cell(), tick);
    });
    w.refresh_objects();
    let partner = w
        .objects()
        .residents
        .iter()
        .find(|r| r.visible && !r.name.is_empty())
        .expect("visible shopkeeper")
        .observed_id;
    let money_before = w.money().unwrap();
    let trade_view = w.query_trade(partner).unwrap();
    let offer = trade_view
        .bag
        .iter()
        .find(|row| row.item.observed_id == meat_handles[1])
        .expect("raw_meat sellable");
    assert_eq!(offer.price_money, Some(2));
    w.trade(partner, TradeAction::Sell(meat_handles[1]))
        .unwrap();
    assert_eq!(w.money().unwrap(), money_before + 2);
    w.audit().unwrap();

    // Made-up species added only in data drops its own remains item.
    let mut custom = made_up_species(SpeciesSpec {
        id: "meadow_hare",
        hp: 4,
        nerve: 100,
        sight: 8192,
        run_mm_s: 5000,
        breath_s: 6,
        grip_mm_s2: 15_000,
        diet: "grass",
        layer_of: "flesh",
        layer_depth: 100,
    });
    custom["remains"] = json!({"item": "raw_meat", "least_count": 1, "most_count": 1});
    let content = CONTENT
        .with(&[Change::new(Kind::Animal, Some("meadow_hare"), "", custom)])
        .unwrap();
    let arena = arena(32, &[]);
    let mid = arena.start().center();
    let at = Pos {
        x: mid.x + 640,
        y: mid.y,
    };
    let (mut cw, ids) = staged(arena, 77, &content, &[("meadow_hare", at)]);
    let mut a = cw.individuals.animal(ids[0]).unwrap();
    a.act = AnimalAct::Feeding;
    a.act_end_tick = 10_000;
    cw.individuals.set_animal(ids[0], a);
    let h = ObservedId(cw.objects().combatants[1].observed_id.try_into().unwrap());
    cw.apply(Command::Attack(h)).unwrap();
    for _ in 0..40 {
        cw.advance(TICK_MICROS);
    }
    assert_eq!(
        cw.query_loot(h).unwrap().items[0].item.appearance,
        "raw_meat"
    );
}

/// The rescue window names who felled the hero ONLY if the hero saw them;
/// an unseen attacker fells the hero with `FallCause::UnseenBlow` and leaks no cue.
#[test]
fn unseen_attacker_felling_hero_hides_its_kind_while_seen_names_it() {
    use crate::explore::{Event, FallCause};
    // Tiny-longest long-reach creature in data: sees & strikes at 9 m, while hero notices it only at <= 8 m.
    let content = CONTENT
        .with(&[
            Change::new(
                Kind::Enemy,
                Some("cave_bat"),
                "/body/longest_units",
                json!(100),
            ),
            Change::new(
                Kind::Enemy,
                Some("cave_bat"),
                "/pursuit/sight_units",
                json!(12_288),
            ),
            Change::new(
                Kind::Enemy,
                Some("cave_bat"),
                "/pursuit/territory_units",
                json!(12_288),
            ),
            Change::new(
                Kind::Enemy,
                Some("cave_bat"),
                "/attack/reach_units",
                json!(10_240),
            ),
            Change::new(
                Kind::Enemy,
                Some("cave_bat"),
                "/attack/power_points",
                json!(200),
            ),
        ])
        .unwrap();

    let run_case = |distance_tiles: i32| -> (Option<FallCause>, bool) {
        let region = RegionInput::from_seed(7, SurfaceTuning::for_radius(64));
        let mut w = World::expedition(
            7,
            &region,
            &content,
            APPRAISAL,
            COMBAT,
            VITALS,
            Dungeons::built_in(),
        )
        .unwrap()
        .with_foe_ahead();
        let beetle = w.individuals.creatures()[0];
        w.individuals.forget_entity(beetle);
        let laws = super::combat::Laws::new(COMBAT, &content).unwrap();
        let law = laws.creature("cave_bat").unwrap();
        let hunt = laws.hunt("cave_bat").unwrap();
        let start = w.position(w.control.0);
        // Find a clear open line of length `distance_tiles` from start.
        let at = [(1, 0), (-1, 0), (0, 1), (0, -1)]
            .into_iter()
            .find_map(|(dx, dy)| {
                let target = Pos {
                    x: start.x + dx * distance_tiles * UNITS_PER_TILE,
                    y: start.y + dy * distance_tiles * UNITS_PER_TILE,
                };
                let clear = clear_segment(start, target, |c| {
                    !w.area.contains(c) || !w.area.walkable(c) || w.area.opaque(c)
                });
                clear.then_some(target)
            })
            .expect("open line from start");
        let foe_tuning = SurfaceTuning {
            sight_radius: 12,
            ..w.tuning
        };
        let mut knowledge = Knowledge::new(&w.area, foe_tuning);
        knowledge.perceive(&w.area, at.cell(), 0);
        let [((), foe)] = w.individuals.spawn_characters([(
            (),
            at,
            Motion::new(MoveIntent::new(
                i64::from(start.x - at.x),
                i64::from(start.y - at.y),
            )),
            knowledge,
        )]);
        w.individuals
            .make_fighter(foe, Fighter::new(law, Plane::default()));
        w.individuals.give_drive(
            foe,
            super::combat::Drive {
                hunt,
                want: super::combat::Want::Intruders(at),
            },
        );
        w.individuals.remember(w.control.0, Default::default());
        w.refresh_objects();

        let mut saw_enemy_cue = false;
        for _ in 0..240 {
            let events = w.advance(TICK_MICROS);
            if events.iter().any(|e| {
                matches!(
                    e,
                    Event::Combat { observed_id, .. } if *observed_id != 0
                )
            }) {
                saw_enemy_cue = true;
            }
            if w.fallen() {
                break;
            }
        }
        assert!(
            w.fallen(),
            "hero must be felled at distance {distance_tiles}"
        );
        let defeat = w.query_rescue(&content).unwrap();
        (defeat.cause, saw_enemy_cue)
    };

    // At 9 m (> 8 m hero sight for longest=100, <= 10 m enemy reach): unseen blow!
    let (unseen_cause, unseen_cue) = run_case(9);
    assert_eq!(unseen_cause, Some(FallCause::UnseenBlow));
    assert!(!unseen_cue, "unseen attacker must emit no combat cue");

    // At 5 m (hero sees enemy): cause names the enemy species!
    let (seen_cause, seen_cue) = run_case(5);
    assert_eq!(
        seen_cause,
        Some(FallCause::Blow(CombatantKind::Creature("cave_bat".into())))
    );
    assert!(seen_cue);
}

/// After fleeing and stopping at 1.5x notice distance, an animal keeps its head up long enough
/// that a persistent upright walker is spotted again before it lowers its head to feed — scaled
/// purely by each species' own distances/speed/grip, while leaving calm grazing/looking untouched
/// and still letting a waiting or crouched hunter get a feeding opening afterward.
#[test]
fn post_flight_vigilance_scales_with_properties_and_still_calms_down() {
    use crate::explore::Command;

    let wide = made_up_species(SpeciesSpec {
        id: "steppe_gazelle",
        hp: 6,
        nerve: 300,
        sight: 22_528,
        run_mm_s: 9_000,
        breath_s: 20,
        grip_mm_s2: 16_000,
        diet: "grass",
        layer_of: "flesh",
        layer_depth: 120,
    });
    let wide_content = CONTENT
        .with(&[Change::new(Kind::Animal, Some("steppe_gazelle"), "", wide)])
        .unwrap();

    // 1. Both shipped rabbit and a made-up wider-sight/faster species scale vigilance by properties.
    let mut alert_spans = Vec::new();
    for (species, content) in [("rabbit", &*CONTENT), ("steppe_gazelle", &wide_content)] {
        let map = arena(96, &[]);
        let start = map.start().center();
        let at = Pos {
            x: start.x + 6 * UNITS_PER_TILE,
            y: start.y,
        };
        let (mut w, ids) = staged(map, 71, content, &[(species, at)]);
        let id = ids[0];
        let mut a = w.individuals.animal(id).unwrap();
        a.act = AnimalAct::Looking;
        a.act_end_tick = w.tick + 128;
        w.individuals.set_animal(id, a);
        let mut fled = false;
        let mut stopped_at = None;
        for _ in 0..(20 * TICKS_PER_SECOND) {
            let _ = w.advance(TICK_MICROS);
            let cur = w.individuals.animal(id).unwrap();
            if cur.fleeing {
                fled = true;
            } else if fled {
                assert_eq!(cur.act, AnimalAct::Looking);
                let span = cur.act_end_tick - w.tick;
                assert!(
                    span > LOOK_MAX_TICKS,
                    "{species}: post-flight look {span} ticks must exceed calm look max {LOOK_MAX_TICKS}"
                );
                stopped_at = Some((w.tick, cur.act_end_tick));
                break;
            }
        }
        let (stop_tick, end_tick) = stopped_at.expect("animal fled and stopped");
        alert_spans.push(end_tick - stop_tick);

        // Waiting hunter: once post-flight vigilance expires, animal lowers its head to feed
        // and resumes calm 3..8 s feeding / 1..3 s looking rhythm.
        let mut fed = false;
        for _ in 0..(20 * TICKS_PER_SECOND) {
            let _ = w.advance(TICK_MICROS);
            let cur = w.individuals.animal(id).unwrap();
            if cur.act == AnimalAct::Feeding {
                let feed_span = cur.act_end_tick - w.tick;
                assert!(
                    (GRAZE_MIN_TICKS..=GRAZE_MAX_TICKS).contains(&feed_span),
                    "{species}: calm feed span {feed_span} out of range after post-flight vigilance"
                );
                fed = true;
                break;
            }
        }
        assert!(
            fed,
            "{species}: never returned to Feeding for a waiting hunter"
        );
    }
    assert!(
        alert_spans[1] > alert_spans[0],
        "wider-sight/faster made-up species ({}) should stay vigilant longer than rabbit ({})",
        alert_spans[1],
        alert_spans[0]
    );

    // 2. Persistent upright walker after a rabbit's first flight is seen again before Feeding.
    for seed in [11u64, 29, 43, 89, 107] {
        let map = arena(96, &[]);
        let start = map.start().center();
        let (mut w, ids) = staged(
            map,
            seed,
            &CONTENT,
            &[(
                "rabbit",
                Pos {
                    x: start.x + 8 * UNITS_PER_TILE,
                    y: start.y,
                },
            )],
        );
        let id = ids[0];
        let mut a = w.individuals.animal(id).unwrap();
        a.act = AnimalAct::Looking;
        a.act_end_tick = w.tick + 128;
        w.individuals.set_animal(id, a);

        let mut phase = 0u8; // 0: waiting first flee, 1: first flee, 2: post-flight pause
        let mut second_flee = false;
        for _ in 0..(20 * TICKS_PER_SECOND) {
            let hp = w.position(w.control.0);
            let rp = w.position(id);
            let _ = w.apply(Command::SetMove(MoveIntent::new(
                i64::from(rp.x - hp.x),
                i64::from(rp.y - hp.y),
            )));
            let _ = w.advance(TICK_MICROS);
            let cur = w.individuals.animal(id).unwrap();
            match phase {
                0 if cur.fleeing => phase = 1,
                1 if !cur.fleeing => {
                    assert_eq!(cur.act, AnimalAct::Looking);
                    phase = 2;
                }
                2 => {
                    assert_ne!(
                        cur.act,
                        AnimalAct::Feeding,
                        "seed {seed}: rabbit dropped head to feed while upright walker kept pursuing"
                    );
                    if cur.fleeing {
                        second_flee = true;
                        break;
                    }
                }
                _ => {}
            }
        }
        assert!(
            second_flee,
            "seed {seed}: pursuing upright walker should trigger second flight before Feeding"
        );
    }
}
