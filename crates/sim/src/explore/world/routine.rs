//! Someone's round through the real movement and the real record, driven off, held up and let go
//! at any tick. What an ordinary journey does not have yet is put on by hand: a round made once,
//! and whatever drives someone off.
use super::*;
use crate::explore::identity::PersistentId;
use crate::explore::{TICK_MICROS, fixture};
use goccha_residents::{BLOCKED_RETRIES, Daily, Phase, Round, Stop};
use std::collections::BTreeSet;

struct Draw(u64);

impl Draw {
    fn up_to(&mut self, bound: u64) -> u64 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        (z ^ (z >> 31)) % bound
    }

    fn between(&mut self, from: u64, to: u64) -> u64 {
        from + self.up_to(to - from)
    }

    fn cell(&mut self, among: &[Cell]) -> (i32, i32) {
        let at = among[self.up_to(among.len() as u64) as usize].center();
        (at.x, at.y)
    }
}

/// What keeps someone from their round.
#[derive(Clone, Copy, PartialEq)]
enum Trouble {
    /// They run this way.
    Driven(MoveIntent),
    /// They want to go on, but do not get anywhere.
    Held,
}

/// The cells within `far` steps of the start, one step at a time.
fn around(area: &Area, far: usize) -> Vec<Cell> {
    let mut seen = BTreeSet::from([(area.start().x, area.start().y)]);
    for _ in 0..far {
        for (x, y) in seen.clone() {
            let near = [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)];
            seen.extend(
                near.iter()
                    .filter(|&&(x, y)| area.walkable(Cell::new(x, y))),
            );
        }
    }
    seen.into_iter().map(|(x, y)| Cell::new(x, y)).collect()
}

fn place(round: &Round, at: usize) -> (i32, i32) {
    round.stops.get(at).map_or(round.end, |s| s.place)
}

fn someone(world: &mut World, id: PersistentId) -> (Pos, Round) {
    let (at, routine) = world.individuals.resident_mut(id);
    (*at, routine.round.clone().unwrap())
}

#[derive(Default, Debug)]
struct Seen {
    returned: u32,
    moved_on: u32,
    driven_twice_on_one_way: u32,
    blocked: u32,
    late_records: u32,
    arrivals: u32,
}

/// Goes through one round and the troubles in it, and checks every tick.
fn follow(seed: u64, once: bool, seen: &mut Seen) {
    let mut dice = Draw(seed);
    let area = fixture::frontier();
    let cells = around(&area, 9);
    let from = dice.cell(&cells);
    let person = [fixture::resident(1, from, "人")];
    let mut w = World::from_definitions(area, seed, "", &person).unwrap();
    let id = w.individuals.residents()[0];
    let retry_ticks = dice.between(2, 12);
    let stops = (0..dice.between(1, 4)).map(|_| Stop {
        place: dice.cell(&cells),
        stay_ticks: dice.between(1, 300),
    });
    let stops = stops.collect::<Vec<_>>();
    let last = stops.len();
    let daily = (!once).then(|| Daily {
        departure_tick: dice.between(1, 200),
        day_ticks: dice.between(1500, 4000).try_into().unwrap(),
    });
    w.individuals.resident_mut(id).1.round = Some(Round {
        end: if once { dice.cell(&cells) } else { from },
        daily,
        retry_ticks,
        // Whoever passes through once sets out at once. The others begin at home.
        at: if once { 0 } else { last },
        arrived_at: (!once).then_some(0),
        phase: Phase::Standing,
        stops,
    });

    let mut troubles = Vec::new();
    let mut tick = dice.between(1, 200);
    for _ in 0..dice.up_to(6) {
        let trouble = if dice.up_to(3) == 0 {
            Trouble::Held
        } else {
            let mut part = || dice.up_to(2001) as i64 - 1000;
            Trouble::Driven(MoveIntent::new(part(), 500 + part().abs() / 2))
        };
        let end = tick + dice.between(1, 400);
        troubles.push((tick..end, trouble));
        tick = end + dice.between(1, 300);
    }
    // Long enough for what is left: every stay, every way, and one wait after being blocked.
    let quiet = tick;
    let until = quiet + 3 * 300 + 4 * 800 + retry_ticks * (BLOCKED_RETRIES + 2);

    let mut visited = Vec::new();
    let (mut position, mut before) = someone(&mut w, id);
    let mut sent = 0;
    let mut held = None;
    let mut driven_before = false;
    for tick in 1..=until {
        let trouble = troubles.iter().find(|(when, _)| when.contains(&tick));
        let trouble = trouble.map(|&(_, trouble)| trouble);
        // Someone held loses the way, as after a step that did not fit, and every step they
        // still make is taken back before the next one.
        held = held.filter(|_| trouble == Some(Trouble::Held));
        w.individuals.move_character(id, |at, motion, _| {
            let away = match trouble {
                Some(Trouble::Driven(away)) => away,
                _ => MoveIntent::STOP,
            };
            if trouble == Some(Trouble::Held) {
                position = *held.get_or_insert(*at);
                *at = position;
            }
            if motion.intent != away || trouble == Some(Trouble::Held) {
                motion.steer(away);
            }
        });
        w.advance(TICK_MICROS);
        let case = format!("seed {seed}, once {once}, tick {tick}");
        let (now, round) = someone(&mut w, id);
        let (intent, goal) = w.individuals.read_character(id, |_, m, _| {
            (m.intent, m.travel.as_ref().map(|t| t.destination))
        });
        // A direction or a way to a place, never both, and the way is to the place that is next.
        assert!(intent == MoveIntent::STOP || goal.is_none(), "{case}");
        let (x, y) = place(&round, round.at);
        assert!(goal.is_none_or(|goal| goal == Pos { x, y }), "{case}");

        let over = before.arrived_at.is_some_and(|arrived| {
            let stay = before.stops.get(before.at).map(|s| arrived + s.stay_ticks);
            stay.or(before.daily.map(|d| d.departure_tick))
                .is_some_and(|leave| tick >= leave)
        });
        let driven = matches!(trouble, Some(Trouble::Driven(_)));
        let there = (position.x, position.y) == place(&before, before.at);
        // A way short enough is over within the tick that ordered it.
        let ordered = goal.is_some() || (now.x, now.y) == (x, y);
        if driven_before && !driven && !there {
            assert!(ordered, "no new way: {case}");
        }
        driven_before = driven;
        let stuck = matches!(before.phase, Phase::Blocked { .. });
        if driven {
            assert_eq!(
                (round.at, round.arrived_at),
                (before.at, before.arrived_at),
                "{case}"
            );
            sent += u32::from(goal.is_none() && before.phase != Phase::Standing);
        } else if over {
            // The stay ended, however long ago: on to the next place.
            let next = if before.at == last { 0 } else { before.at + 1 };
            assert_eq!((round.at, round.arrived_at), (next, None), "{case}");
            assert!(ordered, "{case}");
            seen.moved_on += u32::from(!there);
        } else if round.at != before.at {
            // Only a new day ends an attempt that nothing else would.
            let departure = before.daily.expect(&case).departure_tick;
            assert!(stuck && tick >= departure, "{case}");
            visited.clear();
        } else if before.phase == Phase::Standing && round.arrived_at.is_some() {
            // Before it is over they are at the place or on the way back to it.
            assert!(if there { goal.is_none() } else { ordered }, "{case}");
            seen.returned += u32::from(!there);
        }
        if round.at == before.at && before.arrived_at.is_some() {
            assert_eq!(round.arrived_at, before.arrived_at, "{case}");
        }
        if round.at != before.at {
            seen.driven_twice_on_one_way += u32::from(sent > 1);
            sent = 0;
        }
        if before.arrived_at.is_none() && round.arrived_at.is_some() {
            visited.push(round.at);
            seen.arrivals += 1;
        }
        seen.blocked += u32::from(!stuck && matches!(round.phase, Phase::Blocked { .. }));

        // The record is good at any time, and says the same.
        if tick % 61 == 0 || (driven && over) {
            let bytes = postcard::to_allocvec(&w.save_state()).unwrap();
            let state = postcard::from_bytes::<state::WorldState>(&bytes).unwrap();
            let again = state
                .rebuild()
                .unwrap_or_else(|| panic!("no record: {case}"));
            let again = postcard::to_allocvec(&again.save_state()).unwrap();
            assert_eq!(again, bytes, "{case}");
            seen.late_records += u32::from(driven && over);
        }
        (position, before) = (now, round);
    }
    let case = format!("seed {seed}, once {once}, visited {visited:?}, {before:?}");
    if once {
        assert!(visited.iter().copied().eq(0..=last), "{case}");
        assert_eq!((position.x, position.y), before.end, "{case}");
    } else {
        let mut turn = visited.windows(2);
        assert!(turn.all(|p| p[1] == (p[0] + 1) % (last + 1)), "{case}");
        assert!(!visited.is_empty(), "{case}");
    }
}

#[test]
fn whoever_is_kept_from_their_round_goes_on_with_what_is_left_of_it() {
    let mut seen = Seen::default();
    for seed in 0..60 {
        follow(seed, seed % 2 == 0, &mut seen);
    }
    println!("{seen:?}");
    let Seen {
        returned,
        moved_on,
        driven_twice_on_one_way,
        blocked,
        late_records,
        arrivals,
    } = seen;
    for count in [
        returned,
        moved_on,
        driven_twice_on_one_way,
        blocked,
        late_records,
        arrivals,
    ] {
        assert!(count >= 5, "too few of a kind to say anything");
    }
}

#[test]
fn a_round_that_cannot_have_happened_is_no_record() {
    let area = fixture::frontier();
    let start = area.start().center();
    let person = [fixture::resident(1, (start.x, start.y), "人")];
    let mut w = World::from_definitions(area, 7, "", &person).unwrap();
    let id = w.individuals.residents()[0];
    w.advance(3 * TICK_MICROS);
    let now = w.tick;
    let home = (start.x, start.y);
    let round = Round {
        stops: vec![Stop {
            place: home,
            stay_ticks: 1,
        }],
        end: home,
        daily: Some(Daily {
            departure_tick: 1,
            day_ticks: 9.try_into().unwrap(),
        }),
        retry_ticks: 1,
        at: 1,
        arrived_at: Some(0),
        phase: Phase::Standing,
    };
    let walking = |last_position, changed_at| Phase::Walking {
        last_position,
        changed_at,
        retried: false,
    };
    let mut good = |change: &dyn Fn(&mut Round)| {
        let mut round = round.clone();
        change(&mut round);
        w.individuals.resident_mut(id).1.round = Some(round);
        w.save_state().rebuild().is_some()
    };
    assert!(good(&|_| {}));
    assert!(good(&|r| (r.at, r.arrived_at) = (0, Some(0))), "overdue");
    assert!(good(&|r| (r.daily, r.stops[0].stay_ticks) = (None, 99)));
    assert!(good(&|r| r.phase = walking(home, now)));
    assert!(good(&|r| r.phase = Phase::Blocked { since: now }));
    let outside = (-1, 0);
    assert!(!good(&|r| r.end = outside));
    assert!(!good(&|r| r.stops[0].place = outside));
    assert!(!good(&|r| r.stops[0].stay_ticks = 0));
    assert!(!good(&|r| r.stops[0].stay_ticks = 9));
    assert!(!good(&|r| r.retry_ticks = 0));
    assert!(!good(&|r| r.retry_ticks = 9));
    assert!(!good(&|r| r.daily.as_mut().unwrap().departure_tick = 0));
    assert!(!good(&|r| r.at = 2));
    assert!(!good(&|r| r.arrived_at = Some(now + 1)));
    assert!(!good(&|r| r.phase = walking(outside, now)));
    assert!(!good(&|r| r.phase = walking(home, now + 1)));
    assert!(!good(&|r| r.phase = Phase::Blocked { since: now + 1 }));
}

/// Whatever has been seen so far, and however little of a house, a way is found to every door of
/// the town that can be walked to: what is not known is no hindrance.
#[test]
fn a_way_that_is_there_is_found_from_every_street_of_a_generated_town() {
    use crate::explore::{RegionInput, SurfaceTuning, residents};
    let tuning = SurfaceTuning::STANDARD;
    let mut ways = 0;
    for seed in 1..=4 {
        let area = RegionInput::from_seed(seed, tuning).surface(seed).unwrap();
        let doors: BTreeSet<_> = residents::doors(&area)
            .map(|(_, c, _)| (c.x, c.y))
            .collect();
        // All the ground between the doors, as far as it can be walked from the first one.
        let across = |of: fn(&(i32, i32)) -> i32| {
            let ends = (doors.iter().map(of).min(), doors.iter().map(of).max());
            ends.0.unwrap() - 2..=ends.1.unwrap() + 2
        };
        let (xs, ys) = (across(|c| c.0), across(|c| c.1));
        let mut streets = BTreeSet::from([*doors.first().unwrap()]);
        let mut next: Vec<_> = streets.iter().copied().collect();
        while let Some((x, y)) = next.pop() {
            for (x, y) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)] {
                let open = xs.contains(&x) && ys.contains(&y) && area.walkable(Cell::new(x, y));
                if open && streets.insert((x, y)) {
                    next.push((x, y));
                }
            }
        }
        for &(x, y) in streets.iter().step_by(7) {
            let eye = Cell::new(x, y);
            let mut knowledge = Knowledge::new(&area, tuning);
            knowledge.perceive(&area, eye, 0);
            for &(x, y) in doors.intersection(&streets) {
                let to = Cell::new(x, y).center();
                let way = plan(&area, eye.center(), &knowledge, &Standing::default(), to);
                let goal = way.map(|way| way.goal);
                assert_eq!(goal, Some(to), "seed {seed}, from {eye:?}");
                ways += 1;
            }
        }
    }
    assert!(ways > 1000, "{ways} ways");
}
