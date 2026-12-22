//! Nobody walks through a living opponent it can see, and everybody can
//! still walk away, round it, or over the fallen.
use super::*;

/// Two walking bodies side by side.
const APART: i32 = 2 * BODY_RADIUS_UNITS;

/// A traveller's full step in one tick, rounded up: 2.4 m a second here.
const STRIDE: i32 = 39;

/// How far the traveller is ahead of the creature along `aim` and to its side.
fn placed(w: &World, aim: MoveIntent) -> (i64, i64) {
    let (me, it) = (w.observe().player.position, w.combatants()[1].position);
    let (dx, dy) = (i64::from(me.x - it.x), i64::from(me.y - it.y));
    let (x, y) = (i64::from(aim.x()), i64::from(aim.y()));
    let long = (x * x + y * y).isqrt();
    ((dx * x + dy * y) / long, (dx * y - dy * x) / long)
}

fn apart(w: &World, gap: i32) -> bool {
    let (me, it) = (w.observe().player.position, w.combatants()[1].position);
    !within(me, it, gap - 1)
}

/// Full speed against `aim`.
fn toward(aim: MoveIntent) -> MoveIntent {
    MoveIntent::new(-1000 * i64::from(aim.x()), -1000 * i64::from(aim.y()))
}

/// `way` turned by the angle of (cos, sin) per mille.
fn turned(way: MoveIntent, (cos, sin): (i64, i64)) -> MoveIntent {
    let (x, y) = (i64::from(way.x()), i64::from(way.y()));
    MoveIntent::new((x * cos - y * sin) / 1000, (x * sin + y * cos) / 1000)
}

/// Hold `way` for the first `held` ticks of a fresh windup, then stand. A
/// copy rebuilt at tick `cut` must report the same. Returns the blow's fate.
fn push(w: &World, way: MoveIntent, held: u64, cut: u64) -> (World, bool) {
    let foe = w.combatants()[1].clone();
    assert_eq!(foe.phase_end_tick - w.tick, 48);
    let (mut a, mut b) = (w.clone(), w.clone());
    let mut seen = Vec::new();
    for i in 1..=48 {
        if i == cut {
            b = b.save_state().rebuild().unwrap();
        }
        for trial in [&mut a, &mut b] {
            if i == 1 {
                trial.apply(Command::SetMove(way)).unwrap();
            }
            if i == held + 1 {
                trial.apply(Command::Stop).unwrap();
            }
        }
        seen = tick(&mut a);
        assert_eq!(seen, tick(&mut b), "tick {i}");
        assert_eq!(a.observe(), b.observe(), "tick {i}");
        assert_eq!(a.objects(), b.objects(), "tick {i}");
        assert!(apart(&a, APART), "tick {i}: inside the living creature");
        assert_eq!(a.combatants()[1].facing, foe.facing, "the aim is committed");
        assert_eq!(a.combatants()[1].position, foe.position);
    }
    let hit = cue(&seen, 0, Cue::Hurt);
    assert_eq!(hit, cue(&seen, foe.observed_id, Cue::Hit));
    assert_ne!(hit, cue(&seen, foe.observed_id, Cue::Miss));
    (a, hit)
}

/// The blow the reviewer of the horn walked out of: 24 ticks in were struck,
/// 30 had already passed through the creature.
#[test]
fn walking_on_at_a_raised_horn_ends_against_it_and_is_struck() {
    let mut w = start();
    approach(&mut w);
    let aim = w.combatants()[1].facing;
    for held in [24, 30, 48] {
        for cut in [6, 20, 40] {
            let (end, hit) = push(&w, toward(aim), held, cut);
            let (ahead, across) = placed(&end, aim);
            println!("held {held}: ahead {ahead}, across {across}, hit {hit}");
            assert!(hit && (ahead - i64::from(APART)).abs() <= 1);
            let me = end.observe().player;
            assert_eq!(me.velocity, Velocity::default(), "no footsteps");
        }
    }
}

/// A step far enough off the middle still goes round to its side, where no
/// blow falls, without ever crossing it.
#[test]
fn only_a_way_past_its_side_leads_round_it() {
    let mut w = start();
    approach(&mut w);
    let aim = w.combatants()[1].facing;
    for (turn, hit) in [
        ((995, 98), true),
        ((995, -98), true),
        // The worst of eight held keys for an opponent straight ahead.
        ((924, 383), true),
        ((924, -383), true),
        ((819, 574), false),
        ((819, -574), false),
    ] {
        let (end, struck) = push(&w, turned(toward(aim), turn), 48, 20);
        let (ahead, across) = placed(&end, aim);
        println!("turned {turn:?}: ahead {ahead}, across {across}, hit {struck}");
        assert_eq!(struck, hit, "{turn:?}");
        assert!(hit || ahead < 0 && across.abs() > 600, "{turn:?}");
    }
}

/// A charge and a traveller walking into it stop against each other.
#[test]
fn a_charge_stops_at_the_traveller_it_meets() {
    let w = horn::baited();
    let foe = w.combatants()[1].clone();
    let aim = foe.facing;
    for (held, reset) in [(20, 30), (24, 40), (48, 36), (48, 46)] {
        let (mut a, mut b) = (w.clone(), w.clone());
        let mut seen = Vec::new();
        let mut rushed = false;
        for i in 1..=48 {
            if i == reset {
                b = b.save_state().rebuild().unwrap();
            }
            for trial in [&mut a, &mut b] {
                if i == 1 {
                    trial.apply(Command::SetMove(toward(aim))).unwrap();
                }
                if i == held + 1 {
                    trial.apply(Command::Stop).unwrap();
                }
            }
            seen = tick(&mut a);
            assert_eq!(seen, tick(&mut b));
            assert_eq!(a.observe(), b.observe());
            assert_eq!(a.objects(), b.objects());
            let it = &a.combatants()[1];
            rushed |= it.position != foe.position;
            assert_eq!(it.facing, aim);
            // Each steps from what it saw last, so two that close in on the
            // same tick may overlap by one of the traveller's own strides.
            assert!(apart(&a, APART - STRIDE), "tick {i}");
            assert!(placed(&a, aim).0 > 0, "tick {i}: through each other");
        }
        let still = a.individuals.fighters().into_iter().all(|id| {
            a.individuals
                .read_character(id, |_, m, _| m.velocity == Velocity::default())
        });
        println!("held {held}: {:?}", placed(&a, aim));
        assert!(rushed && still && cue(&seen, 0, Cue::Hurt), "{held}");
    }
}

/// Both bodies move in the same tick, head on or brushing past: they never
/// change sides through each other, whatever angle the traveller holds.
#[test]
fn a_charge_and_a_walker_never_swap_through_each_other() {
    let w = horn::baited();
    let aim = w.combatants()[1].facing;
    let between = |w: &World| {
        let (me, it) = (w.observe().player.position, w.combatants()[1].position);
        (i64::from(me.x - it.x), i64::from(me.y - it.y))
    };
    let mut met = 0;
    for (cos, sin) in [
        (1000, 0),
        (998, 52),
        (985, 174),
        (970, 242),
        (951, 309),
        (924, 383),
    ] {
        for side in [1, -1] {
            let mut w = w.clone();
            let way = turned(toward(aim), (cos, sin * side));
            w.apply(Command::SetMove(way)).unwrap();
            let mut was = between(&w);
            for i in 1..=48 {
                tick(&mut w);
                let now = between(&w);
                assert!(was.0 * now.0 + was.1 * now.1 > 0, "{cos} {side} tick {i}");
                assert!(apart(&w, APART - STRIDE), "{cos} {side} tick {i}");
                met += i32::from(!apart(&w, APART + 4));
                was = now;
            }
        }
    }
    assert!(met > 40, "{met}");
}

/// Put the creature where it overlaps the traveller, as both last saw it.
fn overlapped(w: &World, at: (i32, i32)) -> World {
    let mut w = w.clone();
    let me = w.observe().player.position;
    let creature = w.individuals.fighters()[1];
    w.individuals.move_character(creature, |p, _, _| {
        *p = Pos {
            x: me.x + at.0,
            y: me.y + at.1,
        };
    });
    w.refresh_objects();
    w
}

fn without_creature(w: &World) -> World {
    let mut w = w.clone();
    let creature = w.individuals.fighters()[1];
    w.individuals.forget_entity(creature);
    w.refresh_objects();
    w
}

#[test]
fn an_overlap_can_be_left_at_full_speed_but_not_crossed() {
    let mut w = start();
    approach(&mut w);
    let free = without_creature(&w);
    for at in [(0, 0), (90, 0), (-200, 250), (0, -650)] {
        let w = overlapped(&w, at);
        for (x, y) in [
            (1000, 0),
            (707, 707),
            (0, 1000),
            (-707, 707),
            (-1000, 0),
            (-707, -707),
            (0, -1000),
            (707, -707),
        ] {
            let (mut a, mut b) = (w.clone(), free.clone());
            let closing = x * i64::from(at.0) + y * i64::from(at.1) > 0;
            for i in 1..=12 {
                for trial in [&mut a, &mut b] {
                    let way = Command::SetMove(MoveIntent::new(x, y));
                    trial.apply(way).unwrap();
                }
                let before = a.observe().player.position;
                let it = a.combatants()[1].position;
                tick(&mut a);
                tick(&mut b);
                let (now, unhindered) = (a.observe().player, b.observe().player);
                if !closing {
                    assert_eq!(now.position, unhindered.position, "{at:?} {x} {y} tick {i}");
                    assert_eq!(now.velocity, unhindered.velocity);
                }
                let gap = |p: Pos| i64::from(p.x - it.x).pow(2) + i64::from(p.y - it.y).pow(2);
                let least = gap(before).min(i64::from(APART).pow(2));
                assert!(gap(now.position) >= least, "{at:?} {x} {y} tick {i}");
            }
        }
    }
}

/// Where the traveller gets in 40 ticks of walking along `way`.
fn path(mut w: World, way: MoveIntent) -> Vec<Pos> {
    w.apply(Command::SetMove(way)).unwrap();
    (0..40)
        .map(|_| {
            tick(&mut w);
            w.observe().player.position
        })
        .collect()
}

#[test]
fn the_fallen_are_walked_over() {
    let mut w = start();
    approach(&mut w);
    let way = toward(w.combatants()[1].facing);
    let held = path(w.clone(), way);
    let free = path(without_creature(&w), way);
    assert_ne!(held, free);
    let creature = w.individuals.fighters()[1];
    w.injure(creature, u32::MAX, &mut Vec::new());
    assert_eq!(w.combatants()[1].phase, Phase::Fallen);
    assert_eq!(path(w, way), free);
}

/// A creature the traveller does not see, on this floor or another, changes
/// nothing about the walk: the walk would tell where it is.
#[test]
fn an_unseen_creature_never_shows_in_the_walk() {
    let mut w = start();
    approach(&mut w);
    let way = toward(w.combatants()[1].facing);
    let me = w.observe().player.position;
    let people = w.individuals.fighters();
    let ahead = |by: i32| Pos {
        x: me.x + way.x() * by / 1000,
        y: me.y + way.y() * by / 1000,
    };
    let step = |mut w: World| {
        w.apply(Command::SetMove(way)).unwrap();
        tick(&mut w);
        w.observe().player
    };
    // Out of sight, then in the way before either has looked again.
    let mut hidden = w.clone();
    let far = Pos {
        x: me.x + 40 * UNITS_PER_TILE,
        y: me.y,
    };
    hidden
        .individuals
        .move_character(people[1], |p, _, _| *p = far);
    hidden.refresh_objects();
    assert_eq!(hidden.combatants().len(), 1);
    let free = step(hidden.clone());
    hidden
        .individuals
        .move_character(people[1], |p, _, _| *p = ahead(APART + 9));
    assert_eq!(step(hidden.clone()), free);
    hidden.refresh_objects();
    assert_ne!(step(hidden), free, "the same body in view holds");

    // Another floor's creature at the same place.
    let mut below = without_creature(&w);
    let free = path(below.clone(), way);
    assert_ne!(
        below.individuals.plane(people[2]),
        below.individuals.plane(people[0])
    );
    below
        .individuals
        .move_character(people[2], |p, _, _| *p = ahead(700));
    below.refresh_objects();
    assert_eq!(path(below, way), free);
}

/// An ordered walk ends at the body with the ordinary notice and can be
/// ordered away again; one that passes its side goes round and arrives.
#[test]
fn an_ordered_walk_ends_against_it_or_goes_round() {
    let mut w = start();
    approach(&mut w);
    let aim = w.combatants()[1].facing;
    // `ahead` of where the creature stands now, and `across` from there.
    let spot = |w: &World, ahead: i32, across: i32| {
        let it = &w.combatants()[1];
        let (x, y) = (it.facing.x(), it.facing.y());
        Pos {
            x: it.position.x + (x * ahead + y * across) / 1000,
            y: it.position.y + (y * ahead - x * across) / 1000,
        }
    };
    let order = |w: &World, to: Pos| {
        let mut w = w.clone();
        w.apply(Command::MoveTo(to)).unwrap();
        let (mut told, mut touched) = (Vec::new(), false);
        for _ in 0..120 {
            told.extend(
                tick(&mut w)
                    .into_iter()
                    .filter(|e| matches!(e, Event::Reached { .. } | Event::Unreachable { .. })),
            );
            assert!(apart(&w, APART - STRIDE));
            touched |= !apart(&w, APART + 4);
            if !told.is_empty() {
                break;
            }
        }
        (w, told, touched)
    };
    let (held, told, _) = order(&w, spot(&w, -900, 0));
    assert!(matches!(told[..], [Event::Unreachable { .. }]), "{told:?}");
    let me = held.observe().player;
    assert_eq!((me.destination, me.velocity), (None, Velocity::default()));
    assert!(placed(&held, aim).0 > 0);
    let (_, told, _) = order(&held, spot(&w, 900, 0));
    assert!(matches!(told[..], [Event::Reached { .. }]), "{told:?}");
    // A click on the creature itself, and orders into a charge, end as well.
    let charge = horn::baited();
    for (w, beyond) in [(&w, 0), (&charge, 0), (&charge, -900)] {
        let (_, told, _) = order(w, spot(w, beyond, 0));
        assert!(matches!(told[..], [Event::Unreachable { .. }]), "{told:?}");
    }
    let (round, told, touched) = order(&w, spot(&w, -600, 1080));
    assert!(matches!(told[..], [Event::Reached { .. }]), "{told:?}");
    assert!(touched && placed(&round, aim).0 < 0);
}
