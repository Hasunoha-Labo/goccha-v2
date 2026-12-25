//! Nobody walks through a living opponent it can see, and everybody can
//! still walk away, round it, or over the fallen.
use super::*;
use crate::explore::tests::support::Lcg;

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
    // One who runs on from the approach stands nearer to it: it has to turn further aside, and is
    // beside the creature, not yet behind it, when the blow falls.
    for (mut w, round) in [(start().at_once(), (819, 574)), (start(), (643, 766))] {
        approach(&mut w);
        let aim = w.combatants()[1].facing;
        for (turn, hit) in [
            ((995, 98), true),
            ((995, -98), true),
            // The worst of eight held keys for an opponent straight ahead.
            ((924, 383), true),
            ((924, -383), true),
            (round, false),
            ((round.0, -round.1), false),
        ] {
            let (end, struck) = push(&w, turned(toward(aim), turn), 48, 20);
            let (ahead, across) = placed(&end, aim);
            println!("turned {turn:?}: ahead {ahead}, across {across}, hit {struck}");
            assert_eq!(struck, hit, "{turn:?}");
            assert!(hit || ahead < 300 && across.abs() > 600, "{turn:?}");
        }
    }
}

/// Up against a creature that stands there, from any side, at rest or still running into it, one
/// who takes 0.40 s to set out comes to a stand only where one who sets out at once stands too, by
/// held keys and by orders. Where both get round, it costs no more time than setting out does.
#[test]
fn setting_out_slowly_never_pins_it_to_a_creature() {
    let mut base = start();
    let (me, it) = (base.control.0, base.individuals.creatures()[0]);
    base.individuals.fighter_mut(it).ready = u64::MAX / 2;
    let creature = base.position(it);
    let at = |w: &World| w.observe().player.position;
    let far = |a: Pos, b: Pos| f64::from(a.x - b.x).hypot(f64::from(a.y - b.y));
    let polar = |from: Pos, long: f64, degrees: f64| {
        let (sin, cos) = degrees.to_radians().sin_cos();
        Pos {
            x: from.x + (long * cos).round() as i32,
            y: from.y + (long * sin).round() as i32,
        }
    };
    let way = |degrees: f64| {
        let far = polar(Pos { x: 0, y: 0 }, 1000.0, degrees);
        Command::SetMove(MoveIntent::new(far.x.into(), far.y.into()))
    };
    let (mut round, mut stood, mut reached, mut ended) = (0, 0, 0, 0);
    // Near the angle that divides the two, the way it came decides.
    let mut only_quick = 0;
    let mut rng = Lcg(309);
    for case in 0..400 {
        let side = rng.below(3600) as f64 / 10.0;
        let mut w = base.clone();
        let spot = polar(creature, f64::from(APART + 60), side);
        w.individuals.move_character(me, |p, _, _| *p = spot);
        w.refresh_objects();
        if w.combatants().len() < 2 || !w.area.walkable(spot.cell()) {
            continue;
        }
        // 60 units short of it: against it after a dozen ticks.
        w.apply(way(side + 180.0)).unwrap();
        for _ in 0..rng.below(24) {
            tick(&mut w);
        }
        let from = at(&w);
        let aside = side + 90.0 + rng.below(1800) as f64 / 10.0;
        let case = format!("{case}: {from:?} beside {creature:?}, {aside} degrees");
        let held = |mut w: World| {
            w.apply(way(aside)).unwrap();
            let mut before = from;
            for i in 0..100 {
                before = if i == 70 { at(&w) } else { before };
                tick(&mut w);
                assert!(!within(at(&w), creature, APART - 1), "{case}: inside it");
            }
            let stands = far(at(&w), before) < 20.0;
            (w, stands)
        };
        let ((slow, stands), (quick, quick_stands)) = (held(w.clone()), held(w.clone().at_once()));
        if stands {
            // Against a tree it stands as it always has.
            if within(at(&slow), creature, APART + 4) {
                assert!(held(slow.at_once()).1, "{case}: pinned");
                stood += 1;
                only_quick += u32::from(!quick_stands);
            }
        } else if !quick_stands {
            // What 26 ticks of setting out cost, and 26 of turning about.
            let (slow, quick) = (far(at(&slow), from), far(at(&quick), from));
            assert!(slow > quick - 1100.0, "{case}: {slow} for {quick}");
            round += 1;
        }
        let goal = polar(from, 2200.0, aside);
        let ordered = |mut w: World| {
            w.apply(Command::MoveTo(goal)).unwrap();
            for i in 1..400 {
                for event in tick(&mut w) {
                    match event {
                        Event::Reached { .. } => return (w, Some(i)),
                        Event::Unreachable { .. } => return (w, None),
                        _ => {}
                    }
                }
            }
            panic!("{case}: no end")
        };
        let ((slow, late), (_, soon)) = (ordered(w.clone()), ordered(w.at_once()));
        match (late, soon) {
            (None, _) if within(at(&slow), creature, APART + 4) => {
                assert_eq!(ordered(slow.at_once()).1, None, "{case}: given up");
                ended += 1;
                only_quick += u32::from(soon.is_some());
            }
            (Some(late), Some(soon)) => {
                assert!(late <= soon + 60, "{case}: {late} for {soon} ticks");
                reached += 1;
            }
            _ => {}
        }
    }
    println!(
        "{round} round it, {stood} stood; {reached} orders reached, {ended} ended; {only_quick} got round at once alone"
    );
    assert!(round > 100 && stood > 50 && reached > 100 && ended > 50 && only_quick < 20);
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
    let creature = w.individuals.creatures()[0];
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
    let creature = w.individuals.creatures()[0];
    w.individuals.forget_entity(creature);
    w.refresh_objects();
    w
}

#[test]
fn an_overlap_can_be_left_at_full_speed_but_not_crossed() {
    let mut w = start().at_once();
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
    let creature = w.individuals.creatures()[0];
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
        x: me.x + 90 * UNITS_PER_TILE,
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

/// How the creatures walk is settled: the traveller is led along the same made-up paths, near them
/// and into them, and every step they take adds to one number. A change to how bodies pass each
/// other, or to how they set out and stop, shows here. When it is meant, take the new numbers.
#[test]
fn the_creatures_walk_as_they_did() {
    for (kind, told) in [
        ("iron_beetle", (1819, 62, 0xd71b_86da_4d1a_9da8)),
        ("cave_bat", (2098, 0, 0xffd6_54ff_cc54_80d6)),
    ] {
        let rules = RULES.replace("iron_beetle", kind);
        let base = region().with_encounter(&rules, &CONTENT).unwrap();
        let base = base.with_foe_ahead();
        let (me, it) = (base.control.0, base.individuals.creatures()[0]);
        let home = base.position(it);
        let (mut walked, mut against, mut sum) = (0, 0, 0xcbf2_9ce4_8422_2325_u64);
        for run in 0..40 {
            let mut rng = Lcg(run);
            let mut w = base.clone();
            let (mut at, mut goal) = (w.position(me), home);
            for i in 0..500 {
                if i % 40 == 0 {
                    let mut near = || 1200 - rng.below(2400) as i32;
                    goal = Pos {
                        x: home.x + near(),
                        y: home.y + near(),
                    };
                } else if i % 80 == 41 {
                    goal = w.position(it);
                }
                let way = direction(at, goal);
                let next = Pos {
                    x: at.x + way.x() * 38 / 1000,
                    y: at.y + way.y() * 38 / 1000,
                };
                // Every other one stands from the middle on, for them to come up to.
                if w.area.walkable(next.cell())
                    && !within(at, goal, 40)
                    && (run % 2 == 0 || i < 250)
                {
                    at = next;
                }
                w.individuals.move_character(me, |p, _, _| *p = at);
                w.individuals.heal(me, u32::MAX);
                w.refresh_objects();
                let before = w.position(it);
                tick(&mut w);
                let now = w.position(it);
                for part in [now.x, now.y] {
                    sum = (sum ^ part as u64).wrapping_mul(0x100_0000_01b3);
                }
                walked += u32::from(now != before);
                against += u32::from(now != before && within(now, at, APART + 4));
            }
        }
        println!("{kind}: {walked} ticks walked, {against} against the traveller, {sum:#x}");
        assert_eq!((walked, against, sum), told, "{kind}");
    }
}
