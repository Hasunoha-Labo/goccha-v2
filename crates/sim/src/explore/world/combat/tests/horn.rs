//! Who a committed horn meets: a body on its line, not everyone in reach.
use super::*;

const REACH: i32 = 980;

/// Bait a charge from the middle distance and stand still.
pub(super) fn baited() -> World {
    let mut w = start();
    let view = w.combatants();
    let forward = direction(view[0].position, view[1].position);
    w.apply(Command::SetMove(forward)).unwrap();
    for _ in 0..70 {
        tick(&mut w);
    }
    w.apply(Command::Stop).unwrap();
    assert!((0..100).any(|_| cue(&tick(&mut w), view[1].observed_id, Cue::Windup)));
    let beetle = w.individuals.fighters()[1];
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
    let mut w = start();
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
    let mut w = start();
    approach(&mut w);
    assert!(play(&w, 12, 5), "a sway");
    assert!(!play(&w, 12, 8), "a sidestep");
    assert!(play(&baited(), 10, 8), "charging");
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
    let (traveller, creature) = (w.control.0, w.individuals.fighters()[1]);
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
    f.wind_up(target, aim, tick, false, swing);
    let mut events = Vec::new();
    w.strike(id, target, &mut events);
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
fn the_shipped_horn_covers_its_front_body_to_body() {
    let mut w = start();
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
        assert_eq!(struck(&w, (1000, 0), at, false), hit, "{what}: {at:?}");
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
