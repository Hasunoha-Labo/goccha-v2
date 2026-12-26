//! Who a committed horn meets: a body on its line, not everyone in reach.
use super::*;

const REACH: i32 = 980;

/// Bait a charge from the middle distance and stand still.
pub(super) fn baited() -> World {
    let mut w = start().at_once();
    let view = w.combatants();
    let forward = direction(view[0].position, view[1].position);
    w.apply(Command::SetMove(forward)).unwrap();
    for _ in 0..70 {
        tick(&mut w);
    }
    w.apply(Command::Stop).unwrap();
    assert!((0..100).any(|_| cue(&tick(&mut w), view[1].observed_id, Cue::Windup)));
    let beetle = w.individuals.creatures()[0];
    assert!(w.individuals.fighter(beetle).unwrap().ramming);
    w
}

/// Play out a windup: walk in along the horn's line for `inward` ticks, then
/// across it for `aside` ticks from tick 18 on, and stand. A second copy is
/// rebuilt while paused in the middle and must report the same. Returns
/// whether the blow landed.
fn play(w: &World, inward: u64, aside: u64) -> bool {
    let foe = w.combatants()[1].clone();
    let (x, y) = (i64::from(foe.facing.x()), i64::from(foe.facing.y()));
    assert_eq!(foe.phase_end_tick - w.tick, 48);
    assert!(inward < 17 && 18 + aside <= 48);
    let (mut a, mut b) = (w.clone(), w.clone());
    let mut seen = Vec::new();
    for i in 1..=48 {
        for trial in [&mut a, &mut b] {
            if i == 1 + inward || i == 18 + aside {
                trial.apply(Command::Stop).unwrap();
            }
            if i == 1 && inward > 0 {
                let toward = MoveIntent::new(-x, -y);
                trial.apply(Command::SetMove(toward)).unwrap();
            }
            if i == 18 && aside > 0 {
                let across = MoveIntent::new(-y, x);
                trial.apply(Command::SetMove(across)).unwrap();
            }
            if i == 20 {
                trial.apply(Command::SetPaused(true)).unwrap();
                assert!(tick(trial).is_empty());
            }
        }
        if i == 20 {
            b = b.save_state().rebuild().unwrap();
            for trial in [&mut a, &mut b] {
                trial.apply(Command::SetPaused(false)).unwrap();
            }
        }
        assert_eq!(a.combatants()[1].facing, foe.facing, "the aim is committed");
        seen = tick(&mut a);
        assert_eq!(seen, tick(&mut b), "tick {i}");
        assert_eq!(a.objects(), b.objects(), "tick {i}");
        assert_eq!(seen.is_empty(), i < 48, "tick {i}: {seen:?}");
    }
    let hit = cue(&seen, 0, Cue::Hurt);
    assert_eq!(hit, cue(&seen, foe.observed_id, Cue::Hit));
    assert_ne!(hit, cue(&seen, foe.observed_id, Cue::Miss));
    // Every case ends in front of the creature and inside its radius, so
    // only the place relative to its line decides.
    let (me, it) = (a.observe().player.position, a.combatants()[1].position);
    let (dx, dy) = (i64::from(me.x - it.x), i64::from(me.y - it.y));
    let (ahead, across) = ((dx * x + dy * y) / 1000, (dx * y - dy * x) / 1000);
    assert!(within(me, it, REACH) && ahead > 0, "{ahead} {across}");
    println!("{inward} in, {aside} aside: ahead {ahead}, across {across}, hit {hit}");
    hit
}

/// About 0.8 m off and 0.3 m aside is well inside the radius, yet the drawn
/// horn stops 0.25 m short of that body.
#[test]
fn a_short_sidestep_inside_reach_avoids_the_horn() {
    let mut w = start().at_once();
    approach(&mut w);
    assert!(play(&w, 0, 0), "standing still");
    assert!(play(&w, 3, 5), "a sway the horn still covers");
    assert!(!play(&w, 3, 10), "a sidestep");
}

#[test]
fn a_short_sidestep_avoids_a_charge_that_ends_in_reach() {
    let w = baited();
    assert!(play(&w, 0, 0), "standing still");
    assert!(play(&w, 0, 5), "a sway the horn still covers");
    assert!(!play(&w, 0, 8), "a sidestep");
}

/// Walking up to the creature ends body to body, still in front of the tip:
/// from there the sway and the sidestep fare as they do farther out. One that
/// a charge runs into ends against its wider head.
#[test]
fn a_short_sidestep_from_right_before_it_avoids_the_horn_but_not_a_charge() {
    let mut w = start().at_once();
    approach(&mut w);
    assert!(play(&w, 12, 5), "a sway");
    assert!(!play(&w, 12, 8), "a sidestep");
    assert!(play(&baited(), 10, 8), "charging");
}

/// A charge is quicker than a walk, and still sets out and stops within a tick: only the
/// traveller takes time over it.
#[test]
fn a_charge_ends_where_its_blow_falls() {
    let mut w = baited();
    let (me, it) = (w.control.0, w.individuals.creatures()[0]);
    let (from, aim) = (w.position(it), w.combatants()[1].facing);
    // Out of its way, so that nothing but its own end stops it.
    w.individuals.move_character(me, |p, _, _| {
        p.x += aim.y();
        p.y -= aim.x();
    });
    let mut steps = Vec::new();
    for _ in 0..60 {
        let before = w.position(it);
        tick(&mut w);
        let now = w.position(it);
        steps.push(f64::from(now.x - before.x).hypot(f64::from(now.y - before.y)));
    }
    println!("{steps:?}");
    let quickest = steps.iter().copied().fold(0.0, f64::max);
    assert!(quickest > 80.0 && !within(from, w.position(it), 300));
    let running = |s: &&f64| **s > 0.0;
    let whole = steps.iter().skip_while(|s| !running(s)).take_while(running);
    assert!(whole.clone().all(|s| quickest - s < 2.0), "{steps:?}");
    assert_eq!(
        whole.count(),
        steps.iter().filter(running).count(),
        "{steps:?}"
    );
}

/// A longer step that stays inside the radius avoids it too.
#[test]
fn a_wide_sidestep_clears_its_head_inside_reach() {
    let mut w = start();
    approach(&mut w);
    assert!(!play(&w, 12, 20));
}

/// One blow at a target `at` away, committed along `aim`. The creature
/// strikes the traveller, or the traveller the creature.
fn struck(w: &World, aim: (i64, i64), at: (i32, i32), by_player: bool) -> bool {
    let mut w = w.clone();
    let foe = enemy(&w).0.get();
    let (traveller, creature) = (w.control.0, w.individuals.creatures()[0]);
    let (id, target, who) = if by_player {
        (traveller, creature, 0)
    } else {
        (creature, traveller, foe)
    };
    let from = w.position(id);
    let to = Pos {
        x: from.x + at.0,
        y: from.y + at.1,
    };
    w.individuals.move_character(target, |p, _, _| *p = to);
    let (swing, tick) = (w.swing(id), w.tick);
    let aim = MoveIntent::new(aim.0, aim.1);
    let f = w.individuals.fighter_mut(id);
    f.wind_up(target, aim, 0, tick, false, swing);
    let mut events = Vec::new();
    lone_blow(&mut w, id, target, &mut events);
    let hit = cue(&events, who, Cue::Hit);
    assert_ne!(hit, cue(&events, who, Cue::Miss), "{events:?}");
    hit
}

/// The outline's arithmetic, on the table before #120 narrowed the head: these
/// are its numbers. The shipped table is checked below and in flank.rs.
#[test]
fn the_horn_meets_a_body_ahead_within_its_contact_and_reach() {
    let mut w = super::flank::with_horn(super::flank::BEFORE);
    approach(&mut w);
    for (aim, at, hit, what) in [
        ((1000, 0), (600, 0), true, "centred"),
        ((1000, 0), (REACH, 0), true, "centred at full reach"),
        ((1000, 0), (REACH + 1, 0), false, "centred past reach"),
        ((1000, 0), (800, 276), true, "horn, one edge"),
        ((1000, 0), (800, -276), true, "horn, other edge"),
        ((1000, 0), (800, 277), false, "horn, past one edge"),
        ((1000, 0), (800, -277), false, "horn, past the other"),
        ((1000, 0), (960, 250), false, "in width, past reach"),
        ((1000, 0), (600, 304), true, "taper, edge"),
        ((1000, 0), (600, 305), false, "taper, past"),
        ((1000, 0), (461, -584), true, "head, edge"),
        ((1000, 0), (461, -585), false, "head, past"),
        ((1000, 0), (1, 0), true, "just ahead"),
        ((1000, 0), (0, 200), false, "beside"),
        ((1000, 0), (-1, 0), false, "just behind"),
        ((1000, 0), (-600, 0), false, "behind"),
        ((0, -1000), (276, -800), true, "north, edge"),
        ((0, -1000), (277, -800), false, "north, past"),
        // 800 ahead along (3, 4), then 275 or 280 to either side.
        ((600, 800), (480 - 220, 640 + 165), true, "slant, inside"),
        ((600, 800), (480 - 224, 640 + 168), false, "slant, outside"),
        ((600, 800), (480 + 220, 640 - 165), true, "slant, inside"),
        ((600, 800), (480 + 224, 640 - 168), false, "slant, outside"),
        // 600 ahead, on the taper: 300 or 305 aside.
        (
            (600, 800),
            (360 - 240, 480 + 180),
            true,
            "slant taper, inside",
        ),
        (
            (600, 800),
            (360 - 244, 480 + 183),
            false,
            "slant taper, outside",
        ),
        // 778 ahead, 275.77 or 277.19 aside.
        ((707, 707), (550 + 195, 550 - 195), true, "diagonal, inside"),
        (
            (707, 707),
            (550 + 196, 550 - 196),
            false,
            "diagonal, outside",
        ),
        (
            (-707, 707),
            (-550 - 195, 550 - 195),
            true,
            "diagonal, inside",
        ),
        (
            (-707, 707),
            (-550 - 196, 550 - 196),
            false,
            "diagonal, outside",
        ),
        // Wound up on top of its target: no line, so only an overlap counts.
        ((0, 0), (0, 0), true, "no line, same place"),
        ((0, 0), (0, 584), true, "no line, edge"),
        ((0, 0), (0, 585), false, "no line, apart"),
    ] {
        assert_eq!(struck(&w, aim, at, false), hit, "{what}: {aim:?} {at:?}");
    }
}

/// The shipped horn, body to body: the head's width ends at 553 ahead, so
/// its front is struck and the flank beside its head is not.
#[test]
#[ignore = "balance: its front and tip strike, the flank beside its head does not"]
fn the_shipped_horn_covers_its_front_body_to_body() {
    let mut w = facing(&CONTENT);
    approach(&mut w);
    for (at, hit, what) in [
        ((553, 362), true, "head, edge"),
        ((553, -363), false, "head, past"),
        ((591, 308), true, "taper, 27.5 degrees off"),
        ((553, 384), false, "beside the head, 34.8 degrees off"),
        ((476, 461), false, "beside the head, 44.1 degrees off"),
        ((668, 0), true, "front"),
        ((656, 276), true, "tip, edge"),
        ((656, 277), false, "tip, past"),
    ] {
        let met = struck(&w, (1000, 0), at, false);
        println!("{what}: {at:?} {}", if met { "struck" } else { "missed" });
        assert_eq!(met, hit, "{what}: {at:?}");
    }
}

/// The contact is the enemy definition's to tune.
#[test]
fn a_wider_horn_catches_the_same_sidestep() {
    for (half, hit) in [(276, false), (340, true)] {
        let mut w = super::flank::with_horn([553, 362, 614, half]);
        approach(&mut w);
        assert_eq!(struck(&w, (1000, 0), (800, 300), false), hit, "{half}");
    }
}

/// A weapon follows its target anywhere in reach.
#[test]
fn the_travellers_weapon_keeps_its_radius() {
    let mut w = start();
    approach(&mut w);
    for at in [(600, 0), (600, 600), (0, 900), (-900, 0), (1440, 0)] {
        assert!(struck(&w, (1000, 0), at, true), "{at:?}");
    }
    assert!(!struck(&w, (1000, 0), (1441, 0), true));
}

/// Walks straight up to the creature and lets go this far off. The world as it raises a charge, if
/// its next blow is one.
fn let_go(mut w: World, far: i32) -> Option<World> {
    let it = w.individuals.creatures()[0];
    let place = |w: &World| (w.observe().player.position, w.position(it));
    while !within(place(&w).0, place(&w).1, far) {
        let (me, foe) = place(&w);
        w.apply(Command::SetMove(direction(me, foe))).unwrap();
        tick(&mut w);
    }
    w.apply(Command::Stop).unwrap();
    for _ in 0..200 {
        tick(&mut w);
        let f = w.individuals.fighter(it).unwrap();
        if f.phase == Phase::Windup {
            return f.ramming.then_some(w);
        }
    }
    None
}

/// A charge is raised at a traveller who has let go, while they still run on.
#[test]
fn whoever_has_let_go_is_charged_before_they_stand() {
    let w = start();
    let it = w.individuals.creatures()[0];
    let ram = w.individuals.drive(it).unwrap().hunt.ram.unwrap();
    let runs = |w: &World| {
        let me = w.control.0;
        w.individuals
            .read_character(me, |_, m, _| m.velocity != Velocity::default())
    };
    let raised = (ram.near..ram.far + UNITS_PER_TILE).step_by(50);
    let raised = raised.filter_map(|far| let_go(w.clone(), far));
    let running = raised.filter(runs).count();
    assert!(running > 0);
}

/// A traveller who walks straight up and lets go at a middle distance baits a charge, though it
/// still runs on: from as near and as far as one who stops at once. It can step out of the way
/// 0.25 s after the warning begins, to either side.
#[test]
#[ignore = "balance: over 20 of 26 baited, at most 2 fewer by who stops slowly; they are still in time when they step aside at tick 16 of the warning, or at a later one"]
fn letting_go_at_the_middle_distance_baits_a_charge() {
    // The last tick of the warning after which a step aside still avoids the charge.
    let latest = |w: &World, side: i32| {
        let aim = w.combatants()[1].facing;
        let aside = MoveIntent::new((-aim.y() * side).into(), (aim.x() * side).into());
        (0..48).rev().find(|&wait| {
            let mut w = w.clone();
            let mut hurt = false;
            for i in 0..60 {
                if i == wait {
                    w.apply(Command::SetMove(aside)).unwrap();
                }
                hurt |= cue(&tick(&mut w), 0, Cue::Hurt);
            }
            !hurt
        })
    };
    let (mut slow, mut quick) = (0, 0);
    let (mut slow_wait, mut quick_wait) = (48, 48);
    for far in (2150..=3350).step_by(100) {
        for side in [-1, 1] {
            if let Some(w) = let_go(facing(&CONTENT), far) {
                slow += 1;
                slow_wait = slow_wait.min(latest(&w, side).unwrap_or(0));
            }
            if let Some(w) = let_go(facing(&CONTENT).at_once(), far) {
                quick += 1;
                quick_wait = quick_wait.min(latest(&w, side).unwrap_or(0));
            }
        }
    }
    println!("{slow} of 26, in time until tick {slow_wait}; at once {quick}, until {quick_wait}");
    assert!(quick > 20 && slow + 2 >= quick, "{slow} {quick}");
    assert!(slow_wait >= 16, "{slow_wait}");
}

/// A pillar shields from a blow whoever stands round its corner, as rock does: neither the
/// creature nor the traveller strikes through it, though each is in reach of the other.
#[test]
fn a_pillar_shields_from_blows_as_rock_does() {
    use super::drops::{GRASS, arena, body_handle, place};
    use crate::explore::{Cell, Feature, Ground};
    let shield = Cell::new(21, 20);
    let corner = (shield.x * UNITS_PER_TILE, shield.y * UNITS_PER_TILE);
    let at = |(x, y): (i32, i32)| Pos {
        x: corner.0 + x,
        y: corner.1 + y,
    };
    for (tile, open) in [
        (GRASS, true),
        ((Ground::Rock, None), false),
        ((Ground::Stone, Some(Feature::Pillar)), false),
    ] {
        let mut w = arena(|cell| if cell == shield { tile } else { GRASS });
        let (traveller, creature) = (w.control.0, w.individuals.creatures()[0]);
        // Both clear of the shield's sides, and the line between them inside its corner.
        let (from, to) = (at((-330, 345)), at((345, -330)));
        for spot in [from, to] {
            assert!(motion::sweep_clear(
                |cell| w.area.walkable(cell),
                BODY_RADIUS_UNITS,
                spot,
                spot
            ));
        }
        place(&mut w, creature, to, (-707, 707));
        place(&mut w, traveller, from, (707, -707));
        assert_eq!(body_handle(&w, creature).is_some(), open, "{tile:?}");
        for by_player in [false, true] {
            let (id, target) = if by_player {
                (traveller, creature)
            } else {
                (creature, traveller)
            };
            let (mut w, swing) = (w.clone(), w.swing(id));
            assert!(within(from, to, swing.reach), "{swing:?}");
            let aim = direction(w.position(id), w.position(target));
            let tick = w.tick;
            let f = w.individuals.fighter_mut(id);
            f.wind_up(target, aim, 0, tick, false, swing);
            let hp = w.individuals.fighter(target).unwrap().hp;
            lone_blow(&mut w, id, target, &mut Vec::new());
            let hurt = w.individuals.fighter(target).unwrap().hp < hp;
            assert_eq!(hurt, open, "{tile:?}, by the traveller: {by_player}");
        }
    }
}
