//! What a windup shows of its blow (#120): only for a creature in sight and
//! only while it winds up, and the blow keeps to it up to its very edges.
use super::*;

fn raised() -> World {
    let mut w = start().at_once();
    approach(&mut w);
    w
}

/// A creature out of sight shows no row, so no tell, though it still winds
/// up; back in sight it shows the same tell. A creature felled in its windup
/// shows none.
#[test]
fn a_tell_goes_with_sight_and_ends_with_a_fall() {
    let w = raised();
    let view = w.combatants();
    assert_eq!(view.len(), 2, "the creature out of sight has no row");
    let tell = view[1].tell.expect("a windup in sight");
    let beetle = w.individuals.creatures()[0];
    let home = view[1].position;

    let mut hidden = w.clone();
    let far = Pos {
        x: home.x + 90 * UNITS_PER_TILE,
        y: home.y,
    };
    hidden
        .individuals
        .move_character(beetle, |p, _, _| *p = far);
    hidden.refresh_objects();
    assert_eq!(
        hidden.individuals.fighter(beetle).unwrap().phase,
        Phase::Windup
    );
    assert_eq!(hidden.combatants().len(), 1);
    assert!(hidden.objects().combatants.iter().all(|v| v.tell.is_none()));
    hidden
        .individuals
        .move_character(beetle, |p, _, _| *p = home);
    hidden.refresh_objects();
    let back = &hidden.combatants()[1];
    assert_eq!((back.tell, back.facing), (Some(tell), view[1].facing));

    let mut felled = w.clone();
    let mut events = Vec::new();
    assert_eq!(felled.injure(beetle, u32::MAX, &mut events), Injury::Fell);
    let body = &felled.combatants()[1];
    assert_eq!((body.phase, body.tell), (Phase::Fallen, None));
}

/// Stood still at each edge of the tell, just inside and just outside, from
/// the start of a windup: the blow strikes inside and misses outside, on both
/// sides, along the straight edge, the tip's width and the reach. The edges
/// found are where the tell's own numbers put them.
#[test]
fn the_blow_keeps_to_the_tell_at_its_edges() {
    let w = raised();
    let foe = w.combatants()[1].clone();
    let tell = foe.tell.unwrap();
    let (x, y) = (i64::from(foe.facing.x()), i64::from(foe.facing.y()));
    let long = (x * x + y * y).isqrt();
    // From the creature's frame, `ahead` along its heading and `across` to
    // one side, to an offset between the two centres.
    let offset = |ahead: i64, across: i64| Pos {
        x: ((ahead * x + across * y) / long) as i32,
        y: ((ahead * y - across * x) / long) as i32,
    };
    let strikes = |at: Pos| {
        let mut w = w.clone();
        let me = w.control.0;
        w.individuals.move_character(me, |p, _, _| {
            *p = Pos {
                x: foe.position.x + at.x,
                y: foe.position.y + at.y,
            }
        });
        w.refresh_objects();
        let mut seen = Vec::new();
        for _ in 0..48 {
            seen.extend(tick(&mut w));
        }
        assert!(cue(&seen, foe.observed_id, Cue::Swing));
        assert_eq!(w.combatants()[1].position, foe.position);
        cue(&seen, 0, Cue::Hurt)
    };
    // The last offset the tell covers going outward from `inside`, by `step`.
    let edge = |inside: (i64, i64), step: (i64, i64)| {
        let at = |k: i64| offset(inside.0 + k * step.0, inside.1 + k * step.1);
        assert!(tell.covers(foe.facing, at(0)));
        let k = (0..40)
            .find(|&k| !tell.covers(foe.facing, at(k + 1)))
            .unwrap();
        (k, at(k), at(k + 1))
    };
    let [near, near_half, far, far_half, reach] = [
        tell.near,
        tell.near_half,
        tell.far,
        tell.far_half,
        tell.reach,
    ]
    .map(i64::from);
    assert!(near < 600 && 600 < far && far < 656, "{tell:?}");
    // How far across the straight edge lies 600 ahead.
    let slant = near_half - (600 - near) * (near_half - far_half) / (far - near);
    for side in [1, -1] {
        for (name, inside, step, expected) in [
            ("straight edge", (600, side * 280), (0, side), slant - 280),
            ("tip's width", (656, side * 260), (0, side), far_half - 260),
            (
                "tip's width far out",
                (900, side * 260),
                (0, side),
                far_half - 260,
            ),
            ("reach", (960, 0), (1, 0), reach - 960),
        ] {
            let (k, last, past) = edge(inside, step);
            println!("{name} ({side}): {k} out, {last:?} struck, {past:?} not");
            assert!((k - expected).abs() <= 1, "{name}: {k} for {expected}");
            assert!(strikes(last), "{name}: the edge itself");
            assert!(!strikes(past), "{name}: just past it");
        }
    }
}

/// A charging windup reports its rush length in `tell.rush_ticks`, matching the final ticks over
/// which the body actually moves; a standing windup reports 0; and changing `windup_ticks` or
/// `ram.duration_ticks` in the enemy definition moves both the reported tell and the rush itself.
#[test]
fn a_charge_tell_gives_the_rush_length_and_follows_the_definition() {
    let standing = raised();
    assert_eq!(standing.combatants()[1].tell.unwrap().rush_ticks, 0);
    assert_eq!(standing.combatants()[0].tell, None);

    for (windup, ram_ticks) in [(48u64, 16u64), (64, 12), (40, 24)] {
        let changes = [
            ("/attack/windup_ticks", windup),
            ("/ram/duration_ticks", ram_ticks),
        ]
        .map(|(field, ticks)| Change::new(Kind::Enemy, Some("iron_beetle"), field, ticks));
        let content = OWN.with(&changes).unwrap();
        let mut w = facing(&content).at_once();
        let view = w.combatants();
        let forward = direction(view[0].position, view[1].position);
        w.apply(Command::SetMove(forward)).unwrap();
        for _ in 0..70 {
            tick(&mut w);
        }
        w.apply(Command::Stop).unwrap();
        assert!((0..100).any(|_| cue(&tick(&mut w), view[1].observed_id, Cue::Windup)));
        let foe = w.combatants()[1].clone();
        let tell = foe.tell.expect("charging windup has a tell");
        assert_eq!(foe.phase_end_tick - foe.phase_start_tick, windup);
        assert_eq!(tell.rush_ticks, ram_ticks);

        // Step the traveller aside so the charge runs unhindered for all of its ticks.
        let me = w.control.0;
        let aim = foe.aim.unwrap();
        w.individuals.move_character(me, |p, _, _| {
            p.x += aim.y();
            p.y -= aim.x();
        });
        let mut moved_ticks = Vec::new();
        for _ in 0..windup {
            let before = w.combatants()[1].position;
            tick(&mut w);
            let after = w.combatants()[1].position;
            if after != before {
                moved_ticks.push(w.tick - foe.phase_start_tick);
            }
        }
        let first_rush = windup - ram_ticks + 1;
        let expected: Vec<u64> = (first_rush..=windup).collect();
        assert_eq!(moved_ticks, expected, "windup={windup}, ram={ram_ticks}");
    }
}
