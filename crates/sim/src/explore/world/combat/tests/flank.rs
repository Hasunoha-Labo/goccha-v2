//! Body to body, the horn covers the creature's front and the line of its
//! tip, not the flank beside its head (#120). The table before, which struck
//! there too, is played beside it so the changed results stay in sight. Every
//! blow is also checked against the tell its windup showed.
use super::*;
use crate::explore::{Change, Kind};

/// A horn's near length and half width, then its far ones.
type Numbers = [i32; 4];

/// The horn before this change.
pub(super) const BEFORE: Numbers = [461, 584, 614, 276];

fn own_horn() -> Numbers {
    let horn = OWN.enemies()[0].attack.contact;
    [
        horn.near_units,
        horn.near_half_width_units,
        horn.far_units,
        horn.far_half_width_units,
    ]
    .map(|n| n.get() as i32)
}

pub(super) fn with_horn([near, near_half, far, far_half]: Numbers) -> World {
    let changes = [
        ("near_units", near),
        ("near_half_width_units", near_half),
        ("far_units", far),
        ("far_half_width_units", far_half),
    ]
    .map(|(field, value)| {
        let field = format!("/attack/contact/{field}");
        Change::new(Kind::Enemy, Some("iron_beetle"), &field, value)
    });
    let content = OWN.with(&changes).unwrap();
    let w = region().with_encounter(RULES, &content).unwrap();
    w.with_foe_ahead()
}

/// A fresh plain windup, as `approach` raises it.
fn raised(horn: Numbers) -> World {
    let mut w = with_horn(horn).at_once();
    approach(&mut w);
    w
}

/// A fresh charge, baited from the middle distance as `horn::baited` does.
fn charged(horn: Numbers) -> World {
    let mut w = with_horn(horn).at_once();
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

struct End {
    ahead: i64,
    across: i64,
    hit: bool,
}

impl End {
    /// Degrees off the creature's heading, seen from its centre.
    fn bearing(&self) -> f64 {
        (self.across.abs() as f64)
            .atan2(self.ahead as f64)
            .to_degrees()
    }
}

/// Plays a windup out: straight in for the first `inward` ticks, then from
/// tick `from` a key `turn` (cos, sin per mille) off straight in, held for
/// `held` ticks, then stand.
fn play(w: &World, inward: u64, turn: (i64, i64), from: u64, held: u64) -> End {
    let gap = from.saturating_sub(1 + inward);
    walk(
        w,
        &[
            (Key::In, inward),
            (Key::Stand, gap),
            (Key::Turn(turn), held),
        ],
    )
}

#[derive(Clone, Copy)]
enum Key {
    /// Straight at the creature, along its committed heading.
    In,
    /// So far (cos, sin per mille) off straight in.
    Turn((i64, i64)),
    Stand,
}

/// Plays a windup out on keys held in turn from its first tick, each for so
/// many ticks, then stands. Nobody ends inside the other, the aim stays committed, and the
/// blow does what the windup's tell says.
fn walk(w: &World, keys: &[(Key, u64)]) -> End {
    let mut w = w.clone();
    let foe = w.combatants()[1].clone();
    assert_eq!(
        (foe.phase, foe.phase_end_tick - w.tick),
        (Phase::Windup, 48)
    );
    let tell = foe.tell.expect("a windup shows what it covers");
    let (x, y) = (i64::from(foe.facing.x()), i64::from(foe.facing.y()));
    let (sx, sy) = (-x, -y);
    let mut changes = Vec::new();
    let mut at = 1;
    for &(key, ticks) in keys.iter().filter(|(_, ticks)| *ticks > 0) {
        let command = match key {
            Key::In => Command::SetMove(MoveIntent::new(sx, sy)),
            Key::Turn((cos, sin)) => {
                Command::SetMove(MoveIntent::new(sx * cos - sy * sin, sx * sin + sy * cos))
            }
            Key::Stand => Command::Stop,
        };
        changes.push((at, command));
        at += ticks;
    }
    changes.push((at, Command::Stop));
    let mut seen = Vec::new();
    for i in 1..=48 {
        for (_, command) in changes.iter().filter(|(at, _)| *at == i) {
            w.apply(*command).unwrap();
        }
        seen = tick(&mut w);
        let (me, it) = (w.observe().player.position, w.combatants()[1].position);
        assert!(
            !within(me, it, 2 * BODY_RADIUS_UNITS - 1),
            "tick {i}: inside it"
        );
        assert_eq!(w.combatants()[1].facing, foe.facing, "the aim is committed");
    }
    let hit = cue(&seen, 0, Cue::Hurt);
    assert_eq!(hit, cue(&seen, foe.observed_id, Cue::Hit));
    assert_ne!(hit, cue(&seen, foe.observed_id, Cue::Miss));
    let (me, it) = (w.observe().player.position, w.combatants()[1].position);
    let offset = Pos {
        x: me.x - it.x,
        y: me.y - it.y,
    };
    assert_eq!(
        tell.covers(foe.facing, offset),
        hit,
        "the tell said otherwise"
    );
    let (dx, dy) = (i64::from(offset.x), i64::from(offset.y));
    let long = (x * x + y * y).isqrt();
    End {
        ahead: (dx * x + dy * y) / long,
        across: (dx * y - dy * x) / long,
        hit,
    }
}

/// Walked in against its body, then round it on a key 60 degrees off, which
/// slides along it to about 50 degrees off its heading in 16 ticks; beyond
/// that the same key leads away. The table before struck all the way to 63
/// degrees. Now its front is struck as before, and 35 degrees or more aside
/// is not.
#[test]
fn body_to_body_its_front_is_struck_and_its_flank_is_not() {
    for (horn, front_only) in [(own_horn(), true), (BEFORE, false)] {
        let w = raised(horn);
        let mut kinds = [0; 2];
        for side in [866, -866] {
            for held in (0..=16).step_by(2) {
                let end = play(&w, 10, (500, side), 11, held);
                let bearing = end.bearing();
                println!(
                    "{horn:?}: round {held} ticks ({side}): ahead {}, across {}, {bearing:.1} deg, hit {}",
                    end.ahead, end.across, end.hit
                );
                let near = i64::from(2 * BODY_RADIUS_UNITS) + 70;
                assert!(
                    end.ahead.pow(2) + end.across.pow(2) <= near.pow(2),
                    "held against it"
                );
                if bearing <= 27.5 {
                    assert!(end.hit, "front at {bearing:.1}");
                    kinds[0] += 1;
                } else if (34.8..60.0).contains(&bearing) {
                    assert_eq!(end.hit, !front_only, "flank at {bearing:.1}");
                    kinds[1] += 1;
                }
            }
        }
        assert!(kinds.iter().all(|&n| n >= 4), "{horn:?}: {kinds:?}");
    }
}

/// A charge run into from the side: the sidestep the horn tests take from
/// tick 18, for 4 to 14 ticks, under both tables. Every blow follows its tell;
/// the cases the new table no longer strikes lie on the flank.
#[test]
fn a_charge_into_a_sidestep_follows_its_table() {
    for horn in [own_horn(), BEFORE] {
        let w = charged(horn);
        for held in 4..=14 {
            let end = play(&w, 10, (0, 1000), 18, held);
            println!(
                "{horn:?}: charge, aside {held}: ahead {}, across {}, {:.1} deg, hit {}",
                end.ahead,
                end.across,
                end.bearing(),
                end.hit
            );
        }
    }
    for held in 4..=14 {
        let (now, before) = (
            play(&charged(own_horn()), 10, (0, 1000), 18, held),
            play(&charged(BEFORE), 10, (0, 1000), 18, held),
        );
        assert_eq!(
            (now.ahead, now.across),
            (before.ahead, before.across),
            "same walk"
        );
        if now.hit != before.hit {
            assert!(before.hit && now.bearing() > 27.5, "aside {held}");
        }
    }
}

/// The other order: a step aside first, then straight in, against a plain
/// windup and a charge. The blow still does what the tell said, whichever
/// way the traveller came to stand where it struck.
#[test]
fn a_sidestep_then_a_step_in_follows_its_tell() {
    let aside = Key::Turn((0, 1000));
    for horn in [own_horn(), BEFORE] {
        let mut ends = [0; 2];
        for (name, w) in [("windup", raised(horn)), ("charge", charged(horn))] {
            for held in (2..=14).step_by(2) {
                let reversed = walk(&w, &[(aside, held), (Key::In, 10)]);
                let usual = walk(&w, &[(Key::In, 10), (aside, held)]);
                for (order, end) in [("aside, in", &reversed), ("in, aside", &usual)] {
                    println!(
                        "{horn:?}: {name}, {order} {held}: ahead {}, across {}, {:.1} deg, hit {}",
                        end.ahead,
                        end.across,
                        end.bearing(),
                        end.hit
                    );
                }
                ends[usize::from(reversed.hit)] += 1;
            }
        }
        assert!(ends.iter().all(|&n| n > 0), "{horn:?}: {ends:?}");
    }
}

/// The tell shows only while a creature winds up, from the table's numbers
/// and its own reach, never for the traveller.
#[test]
fn a_tell_shows_only_while_a_creature_winds_up() {
    let mut w = start();
    assert!(w.combatants().iter().all(|v| v.tell.is_none()));
    approach(&mut w);
    let numbers = own_horn();
    let view = w.combatants();
    assert_eq!(view[0].tell, None, "the traveller");
    assert_eq!(
        view[1].tell,
        Some(Tell {
            near: numbers[0],
            near_half: numbers[1],
            far: numbers[2],
            far_half: numbers[3],
            reach: 980,
            rush_ticks: 0,
        })
    );
    let mut ended = false;
    for _ in 0..120 {
        tick(&mut w);
        let foe = &w.combatants()[1];
        assert_eq!(
            foe.tell.is_some(),
            foe.phase == Phase::Windup,
            "{:?}",
            foe.phase
        );
        ended |= foe.phase != Phase::Windup;
    }
    assert!(ended);
}
