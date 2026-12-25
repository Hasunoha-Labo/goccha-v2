//! Bodies that want nothing of each other go round each other, and squeeze past where there is no
//! room. Crowds of any make are drawn beside the rule itself, in `motion/contact.rs`.
use super::any_foe::{Draw, ID, defined, ground};
use super::*;
use crate::explore::TICKS_PER_SECOND;
use crate::explore::items::shipped::edited;
use crate::explore::tests::support::build;
use crate::explore::thing::Placed;
use goccha_residents::{Phase as Walk, Round, Routine};
use std::collections::{BTreeMap, BTreeSet};

/// How far two bodies reach into each other, of their widths together, in hundredths.
pub(super) fn overlap(a: (Pos, i32), b: (Pos, i32)) -> i64 {
    let square = |d: i32| i64::from(d).pow(2);
    let apart = (square(a.0.x - b.0.x) + square(a.0.y - b.0.y)).isqrt();
    let both = i64::from(a.1 + b.1);
    (both - apart).max(0) * 100 / both
}

pub(super) fn body(w: &World, id: PersistentId) -> (Pos, i32) {
    let f = w.individuals.fighter(id).unwrap();
    (w.position(id), f.walk_radius())
}

/// A wall across the way with a door this many tiles wide in it. Nine leave nothing of the wall.
pub(super) fn door(wide: usize) -> World {
    let mut rows = vec![format!("#{}#", ".".repeat(13)); 11];
    rows[0] = "#".repeat(15);
    rows[10] = rows[0].clone();
    for (y, row) in rows.iter_mut().enumerate().take(10).skip(1) {
        if wide < 9 && !(5..5 + wide).contains(&y) {
            row.replace_range(7..8, "#");
        }
    }
    rows[1].replace_range(1..2, "S");
    let rows: Vec<_> = rows.iter().map(String::as_str).collect();
    World::from_surface(build(&rows), 1, SurfaceTuning::STANDARD).at_once()
}

/// Somebody at `at` who goes to `to` and stays there, or has no day of their own.
fn someone(
    w: &mut World,
    law: Arc<Law>,
    at: Pos,
    to: Option<Pos>,
    drive: Option<Drive>,
) -> PersistentId {
    let round = |to: Pos| Round {
        stops: Vec::new(),
        end: (to.x, to.y),
        daily: None,
        retry_ticks: 32,
        at: 0,
        arrived_at: None,
        phase: Walk::Standing,
    };
    let mut knowledge = Knowledge::new(&w.area, w.tuning);
    knowledge.perceive(&w.area, at.cell(), 0);
    w.individuals.spawn_one(Components {
        position: Some(at),
        plane: Some(Plane::default()),
        knowledge: Some(knowledge),
        motion: Some(Motion::new(MoveIntent::new(1000, 0))),
        sightings: Some(Default::default()),
        fighter: Some(Fighter::new(law, Plane::default())),
        drive,
        routine: to.map(|to| Routine {
            name: "人".into(),
            round: Some(round(to)),
        }),
        ..Default::default()
    })
}

/// Someone grown who goes to `to` and stays there.
pub(super) fn walker(w: &mut World, laws: &Laws, at: Pos, to: Pos) -> PersistentId {
    someone(w, laws.person("grown").unwrap(), at, Some(to), None)
}

/// A creature that goes for people on the ground about the second place, and otherwise to `to`.
fn hunter(
    w: &mut World,
    laws: &Laws,
    at: Pos,
    (hunt, home): (Arc<Hunt>, Pos),
    to: Option<Pos>,
) -> PersistentId {
    let want = Want::Intruders(home);
    let law = laws.creature("cave_bat").unwrap();
    someone(w, law, at, to, Some(Drive { hunt, want }))
}

/// One that sees as far as `sight` tiles, at a walk.
fn far_sighted(sight: i32) -> Arc<Hunt> {
    Arc::new(Hunt {
        id: "cave_bat".into(),
        sight: sight * UNITS_PER_TILE,
        territory: sight * UNITS_PER_TILE,
        hearing: 1000,
        speed: 1000,
        ram: None,
    })
}

/// Two rooms, columns 1 to 4 and 10 to 13, and row 5 between them, one tile wide.
fn passage() -> World {
    let mut rows = vec!["#....#####....#"; 11];
    rows[0] = "###############";
    rows[1] = "#S...#####....#";
    rows[5] = "#.............#";
    rows[10] = rows[0];
    World::from_surface(build(&rows), 1, SurfaceTuning::STANDARD).at_once()
}

/// Whom a hunter is after now.
fn after(w: &World, id: PersistentId) -> Option<PersistentId> {
    let drive = w.individuals.drive(id).unwrap();
    w.mark(id, &drive, &w.quarry()).map(|mark| mark.id)
}

/// The traveller at `at`, as a body to go for.
pub(super) fn traveller_at(w: &mut World, laws: &Laws, at: Pos) -> PersistentId {
    let me = w.control.0;
    let traveller = Fighter::new(laws.player(), Plane::default());
    w.individuals.make_fighter(me, traveller);
    w.individuals.move_character(me, |p, _, _| *p = at);
    me
}

fn row(x: i32) -> Pos {
    Cell::new(x, 5).center()
}

/// Who wants people as the content's people would.
fn after_people(laws: &Laws, home: Pos) -> Drive {
    let own = laws.hunt("grown").unwrap();
    // A person keeps no ground of their own, and this one goes for all they see.
    let hunt = Hunt {
        id: own.id.clone(),
        territory: own.sight,
        ..*own
    };
    Drive {
        hunt: hunt.into(),
        want: Want::Intruders(home),
    }
}

/// The longest step at a walk, with what rounding to whole units adds.
fn step(w: &World) -> i32 {
    (w.tuning.walk_mm_per_second * i64::from(UNITS_PER_TILE) / 64_000) as i32 + 2
}

pub(super) fn apart(a: Pos, b: Pos) -> i32 {
    let square = |d: i32| i64::from(d).pow(2);
    (square(a.x - b.x) + square(a.y - b.y)).isqrt() as i32
}

/// Two come straight at each other through a door. Where there is room for both nobody touches,
/// where there is none they squeeze past at half their pace, and who is written down first makes
/// no difference.
#[test]
fn two_meet_in_a_door_and_both_get_through() {
    let laws = Laws::new(RULES, &CONTENT).unwrap();
    for wide in [1, 2, 3, 9] {
        let row = if wide == 1 { 5 } else { 6 };
        let (west, east) = (Cell::new(2, row).center(), Cell::new(12, row).center());
        let play = |turned: bool| {
            let mut w = door(wide);
            let mut both = [(west, east), (east, west)];
            if turned {
                both.reverse();
            }
            let mut ids = both.map(|(at, to)| walker(&mut w, &laws, at, to));
            if turned {
                ids.reverse();
            }
            w.refresh_objects();
            let mut way = Vec::new();
            for _ in 0..8 * TICKS_PER_SECOND {
                tick(&mut w);
                way.push(ids.map(|id| w.position(id)));
            }
            way
        };
        let way = play(false);
        assert_eq!(way, play(true), "{wide}");
        let deep = |at: &[Pos; 2]| overlap((at[0], 328), (at[1], 328));
        let deepest = way.iter().map(deep).max().unwrap();
        let took = way.iter().position(|at| *at == [east, west]);
        let took = took.unwrap_or_else(|| panic!("door of {wide}: {:?}", way.last()));
        println!("door of {wide}: deepest {deepest} %, both through after {took} ticks");
        // 266 with nobody in the way.
        assert!(took <= if wide > 2 { 272 } else { 300 }, "{wide}: {took}");
        assert!(wide < 3 || deepest == 0, "{wide}: {deepest}");
    }
}

/// An order of the traveller ends where it was to, past whoever stands on the way and also in the
/// very place. Nobody is moved by it.
#[test]
fn an_order_leads_past_whoever_stands_there() {
    let laws = Laws::new(RULES, &CONTENT).unwrap();
    for (wide, x) in [(1, 7), (9, 7), (9, 12)] {
        for (weighs, reached) in [(false, 266), (true, 300)] {
            let mut w = door(wide);
            if weighs {
                w.tuning.ramp_milliseconds = SurfaceTuning::STANDARD.ramp_milliseconds;
            }
            let (from, to) = (Cell::new(2, 5).center(), Cell::new(12, 5).center());
            let stands = Cell::new(x, 5).center();
            let other = walker(&mut w, &laws, stands, stands);
            let me = w.control.0;
            let traveller = Fighter::new(laws.player(), Plane::default());
            w.individuals.make_fighter(me, traveller);
            w.individuals.move_character(me, |p, _, _| *p = from);
            w.refresh_objects();
            w.apply(Command::MoveTo(to)).unwrap();
            let (mut ended, mut slow) = (None, 0);
            for t in 0..12 * TICKS_PER_SECOND {
                let was = w.position(me);
                let events = tick(&mut w);
                assert!(apart(was, w.position(me)) <= step(&w));
                assert_eq!(w.position(other), stands);
                slow += u32::from(overlap(body(&w, me), body(&w, other)) > 5);
                if let Some(end) = events
                    .iter()
                    .find(|e| matches!(e, Event::Reached { .. } | Event::Unreachable { .. }))
                {
                    ended = Some((t, end.clone()));
                    break;
                }
            }
            let (took, end) = ended.expect("the order ends");
            let told = format!("door of {wide}, someone at {x}, weight {weighs}");
            println!("{told}: {took} ticks, {slow} of them in each other");
            assert!(
                matches!(end, Event::Reached { position, .. } if position == to),
                "{told}"
            );
            assert!(wide == 1 || x == 12 || slow == 0, "{told}: {slow}");
            assert!(took < reached + 40, "{told}: {took}");
        }
    }
}

/// Without an order the traveller stays where they are, and so do one who fell, one in a flinch
/// and one in a blow, whoever comes through and wherever they stand.
#[test]
fn nobody_is_moved_by_who_goes_past() {
    let laws = Laws::new(RULES, &CONTENT).unwrap();
    let at = Cell::new(7, 5).center();
    for wide in [1, 9] {
        for state in ["traveller", "fallen", "hurt", "striking"] {
            let mut w = door(wide);
            let me = w.control.0;
            let id = if state == "traveller" {
                let traveller = Fighter::new(laws.player(), Plane::default());
                w.individuals.make_fighter(me, traveller);
                w.individuals.move_character(me, |p, _, _| *p = at);
                me
            } else {
                walker(&mut w, &laws, at, at)
            };
            let ends = 20 * TICKS_PER_SECOND;
            let (west, east) = (Cell::new(2, 5).center(), Cell::new(12, 5).center());
            let others =
                [(west, east), (east, west)].map(|(a, b)| (walker(&mut w, &laws, a, b), b));
            let f = w.individuals.fighter_mut(id);
            match state {
                "fallen" => {
                    f.hp = 0;
                    f.enter(Phase::Fallen, 0, 0);
                }
                "hurt" => {
                    f.enter(Phase::Hurt, 0, ends);
                    f.ready = ends;
                }
                "striking" => {
                    let swing = f.law.bare;
                    f.wind_up(me, MoveIntent::new(1000, 0), 0, 0, false, swing);
                    f.end = ends;
                    f.ready = ends;
                }
                _ => {}
            }
            w.refresh_objects();
            for _ in 0..8 * TICKS_PER_SECOND {
                tick(&mut w);
                assert_eq!(w.position(id), at, "{state} in a door of {wide}");
            }
            for (other, to) in others {
                assert_eq!(w.position(other), to, "past {state} in a door of {wide}");
            }
        }
    }
}

/// Someone turns on a passer-by at any moment while they squeeze past each other: from then on
/// both hold their ground. Nobody jumps, nobody is pushed further in, and each still gets out
/// the way they came. Once it is over both go on.
#[test]
fn a_change_of_mind_in_a_door_shuts_nobody_in() {
    let laws = Laws::new(RULES, &CONTENT).unwrap();
    let (west, east) = (Cell::new(2, 5).center(), Cell::new(12, 5).center());
    let here = Cell::new(7, 5).center();
    let mut w = door(1);
    let me = w.control.0;
    let traveller = Fighter::new(laws.player(), Plane::default());
    w.individuals.make_fighter(me, traveller);
    w.individuals.move_character(me, |p, _, _| *p = west);
    let robber = walker(&mut w, &laws, east, west);
    w.refresh_objects();
    w.apply(Command::MoveTo(east)).unwrap();
    let mut turned = 0;
    for _ in 0..5 * TICKS_PER_SECOND {
        tick(&mut w);
        if overlap(body(&w, me), body(&w, robber)) == 0 {
            continue;
        }
        turned += 1;
        let mut w = w.clone();
        w.individuals.give_drive(robber, after_people(&laws, here));
        let back = if w.position(me).x < w.position(robber).x {
            west
        } else {
            east
        };
        w.apply(Command::MoveTo(back)).unwrap();
        let mut deep = overlap(body(&w, me), body(&w, robber));
        for t in 0..10 * TICKS_PER_SECOND {
            // Struck on the way they do not go on by themselves.
            if w.individuals.fighter(me).unwrap().ready <= w.tick && t % 16 == 15 {
                w.apply(Command::MoveTo(back)).unwrap();
            }
            w.individuals.fighter_mut(me).hp = 36;
            let was = [me, robber].map(|id| w.position(id));
            tick(&mut w);
            let now = [me, robber].map(|id| w.position(id));
            for (was, now) in was.into_iter().zip(now) {
                assert!(apart(was, now) <= step(&w), "{was:?} {now:?}");
            }
            let deeper = overlap(body(&w, me), body(&w, robber));
            assert!(deeper <= deep + 1, "{deep} {deeper}");
            deep = deeper;
        }
        assert_eq!(deep, 0);
        assert_eq!(w.position(me), back);
        w.individuals.give_drive(
            robber,
            Drive {
                want: Want::Nobody,
                ..after_people(&laws, here)
            },
        );
        for _ in 0..60 * TICKS_PER_SECOND {
            tick(&mut w);
        }
        assert_eq!(w.position(robber), west);
    }
    assert!(turned > 10, "{turned}");
}

/// Five that come for the traveller from one side of open ground all find a place of their own.
#[test]
fn a_den_spreads_round_whom_it_wants() {
    let laws = Laws::new(RULES, &CONTENT).unwrap();
    let mut w = door(9);
    let me = w.control.0;
    let at = Cell::new(4, 5).center();
    let traveller = Fighter::new(laws.player(), Plane::default());
    w.individuals.make_fighter(me, traveller);
    w.individuals.move_character(me, |p, _, _| *p = at);
    let hunt = laws.hunt("cave_bat").unwrap();
    let ids: Vec<_> = (0..5)
        .map(|i| {
            let home = Pos {
                x: at.x + 2300 + 300 * (i % 2),
                y: at.y + 500 * (i - 2),
            };
            hunter(&mut w, &laws, home, (hunt.clone(), home), None)
        })
        .collect();
    w.refresh_objects();
    let mut struck = BTreeSet::new();
    for _ in 0..10 * TICKS_PER_SECOND {
        w.individuals.fighter_mut(me).hp = 36;
        tick(&mut w);
        let striking = |id: &&PersistentId| w.individuals.fighter(**id).unwrap().strikes();
        struck.extend(ids.iter().filter(striking).copied());
        assert_eq!(w.position(me), at);
    }
    assert_eq!(struck.len(), ids.len());
    for (i, &a) in ids.iter().enumerate() {
        for &b in &ids[i + 1..] {
            let deep = overlap(body(&w, a), body(&w, b));
            assert!(deep < 10, "{deep} %");
        }
    }
}

/// Whoever keeps the shop goes through their day also with the traveller standing where they
/// stay, and is never shut out of a place for it.
#[test]
fn a_day_goes_on_with_the_traveller_in_ones_place() {
    let day = [
        ("/schedule/dwell_seconds", 5),
        ("/schedule/day_seconds", 90),
    ];
    let content = edited(&CONTENT, Kind::Shopkeeper, None, day);
    let region = RegionInput::from_seed(7, SurfaceTuning::for_radius(64));
    let dungeons = Dungeons::built_in();
    let w = World::expedition(7, &region, &content, APPRAISAL, RULES, VITALS, dungeons).unwrap();
    let keeper = w.individuals.residents()[0];
    let round = |w: &World| {
        let mut w = w.clone();
        w.individuals.resident_mut(keeper).1.round.clone().unwrap()
    };
    let places: Vec<_> = round(&w).stops.iter().map(|s| s.place).collect();
    let end = round(&w).end;
    for (x, y) in places.iter().copied().chain([end]) {
        let mut w = w.clone();
        let (me, at) = (w.control.0, Pos { x, y });
        w.individuals.move_character(me, |p, _, _| *p = at);
        w.refresh_objects();
        let mut came = BTreeSet::new();
        for _ in 0..200 * TICKS_PER_SECOND {
            tick(&mut w);
            let now = w.position(keeper);
            came.insert((now.x, now.y));
            let phase = &w
                .individuals
                .resident_mut(keeper)
                .1
                .round
                .as_ref()
                .unwrap()
                .phase;
            assert!(!matches!(phase, Walk::Blocked { .. }));
            assert_eq!(w.position(me), at);
        }
        let all = places.iter().chain([&end]);
        assert!(all.clone().all(|place| came.contains(place)), "{at:?}");
    }
}

/// Two that would hunt but see nobody pass each other like anybody, both on their way or one of
/// them standing in the passage. What holds them apart is whom they are after, not their nature.
#[test]
fn hunters_after_nobody_pass_each_other() {
    let laws = Laws::new(RULES, &CONTENT).unwrap();
    for stands in [None, Some(6), Some(7), Some(9)] {
        let mut w = passage();
        let hunt = laws.hunt("cave_bat").unwrap();
        let (west, east) = (row(2), row(12));
        let from = stands.map_or(east, row);
        let one = hunter(&mut w, &laws, west, (hunt.clone(), west), Some(east));
        let to = stands.is_none().then_some(west);
        let other = hunter(&mut w, &laws, from, (hunt, from), to);
        w.refresh_objects();
        let ends = [east, to.unwrap_or(from)];
        let took = (0..20 * TICKS_PER_SECOND).find(|_| {
            tick(&mut w);
            [one, other].map(|id| w.position(id)) == ends
        });
        println!("hunters after nobody, one standing at {stands:?}: {took:?} ticks");
        // 266 with nobody in the way, and twice as long for the width of two bodies.
        assert!(took.is_some_and(|t| t < 340), "{stands:?}: {took:?}");
    }
}

/// Each is after somebody behind the other one. They do not want the same place, so they squeeze
/// past each other like anybody and both get there.
#[test]
fn hunters_after_different_ones_pass_each_other() {
    let laws = Laws::new(RULES, &CONTENT).unwrap();
    let mut w = passage();
    let (west, east) = (row(4), row(10));
    let wanted = [east, west].map(|at| walker(&mut w, &laws, at, at));
    // Six tiles lie between the wanted: each goes only for the one on its own ground.
    let ids = [(5, east), (9, west)]
        .map(|(x, home)| hunter(&mut w, &laws, row(x), (far_sighted(5), home), None));
    w.refresh_objects();
    assert_eq!(ids.map(|id| after(&w, id)), wanted.map(Some));
    let mut struck = [None; 2];
    for t in 0..20 * TICKS_PER_SECOND {
        for id in wanted {
            w.individuals.fighter_mut(id).hp = 36;
        }
        tick(&mut w);
        for i in 0..2 {
            if w.individuals.fighter(ids[i]).unwrap().target == Some(wanted[i]) {
                struck[i].get_or_insert(t);
            }
        }
    }
    println!("hunters after different ones: at them after {struck:?} ticks");
    assert!(
        struck.iter().all(|t| t.is_some_and(|t| t < 400)),
        "{struck:?}"
    );
}

/// Those after the same one wait behind who is nearer. Where there is room for one, one is at
/// them and the rest wait, and the next comes as soon as that one falls or is gone.
#[test]
fn whoever_waits_takes_the_place_that_falls_free() {
    let laws = Laws::new(RULES, &CONTENT).unwrap();
    for falls in [true, false] {
        let mut w = passage();
        let me = traveller_at(&mut w, &laws, row(8));
        let mut left: Vec<_> = [6, 5, 4]
            .map(|x| hunter(&mut w, &laws, row(x), (far_sighted(6), row(6)), None))
            .to_vec();
        w.refresh_objects();
        while !left.is_empty() {
            let (mut first, mut at_them) = (None, BTreeSet::new());
            for t in 0..5 * TICKS_PER_SECOND {
                w.individuals.fighter_mut(me).hp = 36;
                tick(&mut w);
                for &id in &left {
                    if w.individuals.fighter(id).unwrap().target == Some(me) {
                        first.get_or_insert(t);
                        at_them.insert(id);
                    }
                }
                for (i, &a) in left.iter().enumerate() {
                    for &b in &left[i + 1..] {
                        assert_eq!(overlap(body(&w, a), body(&w, b)), 0);
                    }
                }
            }
            println!(
                "falls {falls}, {} left: at them after {first:?}",
                left.len()
            );
            assert!(first.is_some_and(|t| t < 2 * TICKS_PER_SECOND), "{first:?}");
            assert_eq!(at_them.len(), 1);
            let gone = *at_them.first().unwrap();
            left.retain(|&id| id != gone);
            if falls {
                w.individuals.fighter_mut(gone).hp = 0;
            } else {
                w.individuals.give_drive(
                    gone,
                    Drive {
                        hunt: far_sighted(6),
                        want: Want::Nobody,
                    },
                );
                w.individuals
                    .move_character(gone, |p, _, _| *p = Cell::new(1, 9).center());
            }
        }
    }
}

/// In a passage one tile wide one can be at the traveller from each side, however many come.
#[test]
fn a_passage_lets_one_at_the_traveller_from_each_side() {
    let laws = Laws::new(RULES, &CONTENT).unwrap();
    for (from, most) in [([2, 3, 4, 5, 6], 1), ([3, 4, 5, 10, 11], 2)] {
        let mut w = passage();
        let me = traveller_at(&mut w, &laws, row(8));
        let hunt = far_sighted(7);
        let ids = from.map(|x| hunter(&mut w, &laws, row(x), (hunt.clone(), row(8)), None));
        w.refresh_objects();
        let (mut at_them, mut hits) = (BTreeSet::new(), 0);
        for _ in 0..60 * TICKS_PER_SECOND {
            w.individuals.fighter_mut(me).hp = 36;
            tick(&mut w);
            hits += u32::from(w.individuals.fighter(me).unwrap().hp < 36);
            let target = |id: PersistentId| w.individuals.fighter(id).unwrap().target;
            at_them.extend(ids.into_iter().filter(|&id| target(id) == Some(me)));
        }
        println!(
            "five in a passage from {from:?}: {} at the traveller, {hits} hits in 60 s",
            at_them.len()
        );
        assert_eq!(at_them.len(), most, "{from:?}");
    }
}

/// From anywhere before the mouth of the passage, also among shelves: they do not end up in each
/// other, never wedge each other in for good, and with each that falls the next one comes, until
/// all had their turn. A trail lost behind a corner ends a hunt, as ever: whoever sees nobody any
/// more waits for nothing.
#[test]
fn everybody_has_their_turn_at_a_narrow_place() {
    let laws = Laws::new(RULES, &CONTENT).unwrap();
    let at = row(5);
    let (mut slowest, mut turns, mut lost) = (0, 0, 0);
    let (mut deepest, mut crowded, mut pairs) = (0, 0, 0);
    let (mut furnished, mut barred, mut longest) = (0, 0, 0);
    let blocks = CONTENT.things().records.iter().find(|thing| thing.blocks);
    let shelf = Arc::new(blocks.unwrap().into());
    for case in 0..400u64 {
        let mut w = passage();
        let me = traveller_at(&mut w, &laws, at);
        // SplitMix64 over the spots that see the traveller and lie clear of each other.
        let mut state = case;
        let mut draw = |n: i32| {
            state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
            let mut z = state;
            z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
            z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
            ((z ^ (z >> 31)) % n as u64) as i32
        };
        let count = 2 + case as usize % 4;
        let mut spots: Vec<Pos> = Vec::new();
        for _ in 0..1000 {
            let spot = Pos {
                x: UNITS_PER_TILE + 330 + draw(4 * UNITS_PER_TILE - 660),
                y: at.y - 2 * UNITS_PER_TILE + draw(4 * UNITS_PER_TILE),
            };
            let sees = (spot.y - at.y).abs() * 10 < (at.x - spot.x) * 8;
            if spots.len() < count && sees && spots.iter().all(|&s| apart(s, spot) > 700) {
                spots.push(spot);
            }
        }
        let hunt = far_sighted(8);
        // Every other room is furnished, beside the straight way out of it.
        let mut shelves = BTreeSet::new();
        for _ in 0..case % 2 * 3 {
            let cell = Cell::new(2 + draw(3), [3, 4, 6, 7][draw(4) as usize]);
            let far = |c: Cell| spots.iter().all(|&s| apart(s, c.center()) > UNITS_PER_TILE);
            if far(cell) {
                shelves.insert(cell);
            }
        }
        furnished += u32::from(!shelves.is_empty());
        let shelves = shelves.into_iter().map(|cell| {
            let (piece, facing) = (Arc::clone(&shelf), (0, 1));
            (cell, Placed { piece, facing })
        });
        let plane = Plane::default();
        w.individuals.put_down(&w.area, plane, shelves).unwrap();
        // They look for no way round a shelf. Who is held up by one alone says nothing of a crowd.
        let alone = |&spot: &Pos| {
            let mut w = w.clone();
            let id = hunter(&mut w, &laws, spot, (hunt.clone(), at), None);
            w.refresh_objects();
            (0..6 * TICKS_PER_SECOND).any(|_| {
                w.individuals.fighter_mut(me).hp = 36;
                tick(&mut w);
                w.individuals.fighter(id).unwrap().target == Some(me)
            })
        };
        let all = spots.len();
        spots.retain(alone);
        barred += all - spots.len();
        let mut left: Vec<_> = spots
            .iter()
            .map(|&spot| hunter(&mut w, &laws, spot, (hunt.clone(), at), None))
            .collect();
        w.refresh_objects();
        let mut waited = 0;
        let mut brushing = BTreeMap::new();
        while left.iter().any(|&id| after(&w, id).is_some()) {
            w.individuals.fighter_mut(me).hp = 36;
            tick(&mut w);
            waited += 1;
            for (i, &a) in left.iter().enumerate() {
                for &b in &left[i + 1..] {
                    let deep = overlap(body(&w, a), body(&w, b));
                    deepest = deepest.max(deep);
                    let since = brushing.entry((a, b)).or_insert(0);
                    *since = if deep > 5 { *since + 1 } else { 0 };
                    longest = longest.max(*since);
                    crowded += u32::from(deep > 5);
                    pairs += 1;
                }
            }
            let target = |id: PersistentId| w.individuals.fighter(id).unwrap().target;
            if let Some(&id) = left.iter().find(|&&id| target(id) == Some(me)) {
                w.individuals.fighter_mut(id).hp = 0;
                left.retain(|&other| other != id);
                slowest = slowest.max(waited);
                (waited, turns) = (0, turns + 1);
            }
            let places: Vec<_> = left.iter().map(|&id| w.position(id)).collect();
            assert!(
                waited < 6 * TICKS_PER_SECOND,
                "{case}: {spots:?} {places:?}"
            );
        }
        lost += left.len();
    }
    println!("{turns} had their turn, {lost} lost sight, the longest wait was {slowest} ticks");
    println!("{furnished} rooms with shelves, {barred} barred by one even alone");
    println!("{crowded} of {pairs} pairs in each other, {deepest} % and {longest} ticks at most");
    assert!(lost * 20 < turns, "{lost} of {turns}");
    assert!(furnished > 100 && barred < 20, "{furnished}, {barred}");
    // The foremost brushes past those it leaves behind. Nobody stays in another.
    assert!(
        longest < TICKS_PER_SECOND && deepest < 30,
        "{longest} ticks, {deepest} %"
    );
}

/// Whoever points at once where it goes and is after somebody keeps its eyes on them while it goes
/// round the others who are: whatever creatures they are, however many, and wherever they get in
/// each other's way. Else it would jerk from side to side, as a way round comes and goes from tick
/// to tick.
#[test]
fn whoever_goes_round_another_looks_at_whom_it_is_after() {
    let mut draw = Draw(136_408);
    let degrees = |x: i64, y: i64| (y as f64).atan2(x as f64).to_degrees();
    let between = |a: f64, b: f64| ((b - a + 540.0).rem_euclid(360.0) - 180.0).abs();
    let (mut watched, mut round) = (0, [0; 5]);
    for case in 0..400 {
        let mut w = match case % 4 {
            0 => ground(true),
            1 => ground(false),
            2 => door(2),
            _ => passage(),
        };
        w.tuning.ramp_milliseconds = SurfaceTuning::STANDARD.ramp_milliseconds;
        let me = traveller_at(&mut w, &Laws::new(RULES, &CONTENT).unwrap(), row(8));
        let mut foes = Vec::new();
        for _ in 0..2 + case % 5 {
            let (law, hunt) = loop {
                let Some((content, _)) = defined(&mut draw) else {
                    continue;
                };
                let laws = Laws::new(RULES, &content).unwrap();
                let law = laws.creature(ID).unwrap();
                if law.turning.is_none() && law.size.solid {
                    break (law, laws.hunt(ID).unwrap());
                }
            };
            let at = loop {
                let at = Cell::new(draw.from(3, 13), draw.from(3, 7)).center();
                if w.area.walkable(at.cell()) && at != row(8) {
                    break at;
                }
            };
            let want = Want::Intruders(row(8));
            foes.push(someone(&mut w, law, at, None, Some(Drive { hunt, want })));
        }
        w.refresh_objects();
        for i in 0..5 * TICKS_PER_SECOND {
            if i % 25 == 0 {
                let way = MoveIntent::new(draw.from(-900, 900).into(), draw.from(-900, 900).into());
                w.apply(Command::SetMove(way)).unwrap();
            }
            w.individuals.fighter_mut(me).hp = 36;
            let was = foes.iter().map(|&foe| w.position(foe));
            let was: Vec<_> = was.collect();
            let wanted = w.position(me);
            tick(&mut w);
            for (&foe, was) in foes.iter().zip(was) {
                let m = w.individuals.character_mut(foe).1.clone();
                let goes = m.intent != MoveIntent::STOP && m.travel.is_none();
                if !goes || w.individuals.fighter(foe).unwrap().strikes() {
                    continue;
                }
                watched += 1;
                let after = degrees((wanted.x - was.x).into(), (wanted.y - was.y).into());
                let facing = degrees(m.facing().x().into(), m.facing().y().into());
                let off = between(after, facing);
                assert!(off < 1.0, "{case}, tick {i}: looks {off} degrees past them");
                round[case as usize % 5] +=
                    u32::from(between(after, degrees(m.pace.x, m.pace.y)) > 5.0);
            }
        }
    }
    println!("{watched} steps after somebody, round another by number of creatures: {round:?}");
    assert!(round.iter().all(|&n| n > 100), "{round:?}");
}
