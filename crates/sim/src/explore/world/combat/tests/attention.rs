//! What somebody who lives somewhere does once there is nobody left to go for, whoever it is and
//! wherever its seat: drawn over all that a definition may say, on ground with walls.
use super::any_foe::{Draw, drawn, ground};
use super::*;
use crate::explore::chest::Standing;
use std::collections::{BTreeSet, VecDeque};

/// Every cell a body can get to from `from` within `radius` of `home`. Written apart from the rule.
pub(super) fn reached(w: &World, home: Pos, radius: i32, from: Pos) -> BTreeSet<(i32, i32)> {
    let mut found = BTreeSet::from([(from.cell().x, from.cell().y)]);
    let mut queue = VecDeque::from([from.cell()]);
    while let Some(at) = queue.pop_front() {
        for (x, y) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
            let next = Cell::new(at.x + x, at.y + y);
            let (dx, dy) = (next.center().x - home.x, next.center().y - home.y);
            let far = f64::from(dx).hypot(f64::from(dy));
            if far <= f64::from(radius) && w.area.walkable(next) && found.insert((next.x, next.y)) {
                queue.push_back(next);
            }
        }
    }
    found
}

/// A way over the ground somebody lives on leads to the very spot wherever there is one, also
/// from a cell at its edge, and is none everywhere else. The way home leads there from wherever
/// anybody can walk to.
#[test]
fn a_dweller_finds_its_way_about_its_ground() {
    let (w, mut draw) = (ground(true), Draw(1202));
    let (mut found, mut none, mut outside) = (0, 0, 0);
    while found < 3000 || none < 300 || outside < 300 {
        let (home, from, to) = (draw.cell(&w), draw.cell(&w), draw.cell(&w));
        let radius = draw.from(500, 12_000);
        let away = f64::from(from.x - home.x).hypot(f64::from(from.y - home.y));
        let led_out = away > f64::from(radius);
        let haunt = Haunt::around(home, radius, from);
        let route = haunt.plan(&w.area, from, &Standing::default(), to);
        let there = reached(&w, home, radius, from).contains(&(to.cell().x, to.cell().y));
        assert_eq!(route.is_some(), there, "{home:?} {radius} {from:?} {to:?}");
        let homeward = Haunt::homeward(from).plan(&w.area, from, &Standing::default(), home);
        let walked = reached(&w, home, i32::MAX, home).contains(&(from.cell().x, from.cell().y));
        assert_eq!(homeward.is_some_and(|way| way.goal == home), walked);
        if let Some(route) = route {
            assert_eq!(route.goal, to);
            found += 1;
            outside += u32::from(led_out);
        } else {
            none += 1;
        }
    }
}

/// The traveller is no more to anybody, and time goes on.
pub(super) fn vanish(w: &mut World) {
    let traveller = w.individuals.fighter_mut(w.control.0);
    traveller.hp = 0;
    traveller.phase = Phase::Fallen;
    traveller.start = u64::MAX / 2;
}

/// How far one that takes its time to turn still goes before it stands.
fn comes_to_rest(w: &World, id: PersistentId) -> i32 {
    let permille = i64::from(w.individuals.drive(id).unwrap().hunt.speed);
    let micros = w.tuning.walk_mm_per_second * permille * w.tuning.ramp_milliseconds / 1000;
    let units = micros * i64::from(UNITS_PER_TILE) / 1_000_000;
    w.turning(id).map_or(0, |_| units as i32 / 2 + 2)
}

/// Long enough for anybody to come round.
pub(super) const COMES_ROUND: u64 = 100;

/// The same out of a file. None is written while the traveller is down, so they stand for it.
fn filed(w: &World) -> World {
    let mut up = w.clone();
    let traveller = up.individuals.fighter_mut(up.control.0);
    traveller.revive(1000, w.tick);
    let mut back = up.save_state().rebuild().unwrap();
    let (was, traveller) = (w.individuals.fighter(w.control.0).unwrap(), up.control.0);
    *back.individuals.fighter_mut(traveller) = was;
    back
}

/// Whoever lost the one it was after stands and looks where that one was, for as long as its
/// attention lasts, goes back to its own seat from wherever it got to, and stays. A file in
/// between changes nothing.
#[test]
fn whoever_lost_someone_goes_back_to_its_seat() {
    let (ground, mut draw) = (ground(true), Draw(1203));
    let (mut back, mut led) = (0, 0);
    while back < 150 {
        let Some((mut w, n)) = drawn(&ground, &mut draw) else {
            continue;
        };
        let (me, foe) = (w.control.0, w.individuals.creatures()[0]);
        let (seat, at) = (draw.cell(&w), draw.cell(&w));
        for (id, at) in [(me, at), (foe, seat)] {
            w.individuals.move_character(id, |p, _, _| *p = at);
        }
        w.individuals.move_home(foe, seat);
        w.refresh_objects();
        for i in 0..draw.from(1, 400) {
            if i % 60 == 0 {
                let way = MoveIntent::new(draw.from(-900, 900).into(), draw.from(-900, 900).into());
                w.apply(Command::SetMove(way)).unwrap();
            }
            tick(&mut w);
            let traveller = w.individuals.fighter_mut(me);
            traveller.hp = traveller.law.max_hp;
        }
        let (_, before) = w.individuals.dwells(foe).unwrap();
        if before.level(w.tick) < Attention::FULL {
            continue;
        }
        vanish(&mut w);
        let from = w.position(foe);
        let runs_on = comes_to_rest(&w, foe);
        let busy = w.individuals.fighter(foe).unwrap().ready.max(w.tick);
        let since = w.tick;
        let mut other = None;
        let when = draw.from(1, 1500);
        let drive = w.individuals.drive(foe).unwrap();
        // To the other end of the ground and back, at its own pace.
        let slowest = 60 * 64 * 1000 * 5 / (12 * drive.hunt.speed) + 1000;
        for i in 0..slowest {
            tick(&mut w);
            if i == when {
                other = Some(filed(&w));
            } else if let Some(other) = &mut other {
                tick(other);
                assert_eq!(other.position(foe), w.position(foe), "{n:?}: after a file");
            }
            let quiet = w.tick < since + 224;
            if quiet && busy <= since {
                let now = w.position(foe);
                let stays = within(from, now, runs_on);
                assert!(stays, "{n:?}: no moment to look around");
            }
            let open = |c| w.area.walkable(c);
            let now = w.position(foe);
            assert!(motion::sweep_clear(open, 1, now, now));
            if now == seat && w.tick > since + 300 && other.is_some() {
                break;
            }
        }
        assert_eq!(w.position(foe), seat, "{n:?}: from {from:?}");
        if let Some(other) = other {
            let end = |w: &World| (w.position(foe), w.individuals.dwells(foe));
            assert_eq!(end(&other), end(&w), "{n:?}: another end after a file");
        }
        for _ in 0..100 {
            tick(&mut w);
        }
        assert_eq!(w.position(foe), seat);
        back += 1;
        led += u32::from(from != seat);
    }
    assert!(led > 100, "{led} went anywhere");
}

/// While it stands it faces where it saw them last.
#[test]
fn whoever_lost_someone_looks_where_they_were() {
    let (ground, mut draw) = (ground(false), Draw(1204));
    let mut seen = 0;
    while seen < 200 {
        let Some((mut w, n)) = drawn(&ground, &mut draw) else {
            continue;
        };
        let (me, foe) = (w.control.0, w.individuals.creatures()[0]);
        let (seat, at) = (draw.cell(&w), draw.cell(&w));
        for (id, at) in [(me, at), (foe, seat)] {
            w.individuals.move_character(id, |p, _, _| *p = at);
        }
        w.individuals.move_home(foe, seat);
        w.refresh_objects();
        tick(&mut w);
        let own = w.individuals.dwells(foe).unwrap().1;
        if own.level(w.tick) == 0 || at == w.position(foe) {
            continue;
        }
        vanish(&mut w);
        let until = w.individuals.fighter(foe).unwrap().ready.max(w.tick) + 2;
        let facing = |w: &World| w.individuals.read_character(foe, |_, m, _| m.facing());
        let looks = |w: &World| facing(w) == direction(w.position(foe), at);
        let latest = until + w.turning(foe).map_or(0, |_| COMES_ROUND);
        while w.tick < until || !looks(&w) && w.tick < latest {
            tick(&mut w);
        }
        assert!(looks(&w), "{n:?}: faces {:?}", facing(&w));
        seen += 1;
    }
}
