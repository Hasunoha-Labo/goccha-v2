//! Nobody strikes with their back (#136): a body that needs longer to turn to its target than its
//! windup takes lands its blow once it points there, and says so as it raises it.
use super::crowd::{body, door, overlap, traveller_at, walker};
use super::*;
use crate::explore::tests::support::{Lcg, build};

/// From any side, against whoever stands in reach.
#[test]
fn a_blow_waits_for_the_body_to_turn_to_it() {
    let mut base = start();
    let (me, foe) = (base.control.0, base.individuals.creatures()[0]);
    // It stands aside for as long as the fight lasts.
    base.individuals.fighter_mut(foe).ready = u64::MAX / 2;
    let to = base.position(foe);
    base.individuals.move_character(me, |at, m, _| {
        *at = Pos {
            x: to.x - 700,
            y: to.y,
        };
        m.halt();
    });
    base.refresh_objects();
    let aim = direction(base.position(me), to);
    let mut took = [0; 24];
    for (turn, took) in (0..).step_by(15).zip(&mut took) {
        let mut w = base.clone();
        let (sin, cos) = f64::from(turn).to_radians().sin_cos();
        let faces = MoveIntent::new((cos * 1000.0) as i64, (sin * 1000.0) as i64);
        w.individuals.character_mut(me).1.face(faces);
        w.refresh_objects();
        let windup = w.swing(me).windup;
        let began = w.tick;
        let id = enemy(&w);
        w.apply(Command::Attack(id)).unwrap();
        let ends = w.combatants()[0].phase_end_tick;
        assert!(ends - began >= windup, "{turn}");
        *took = ends - began;
        while w.tick + 1 < ends {
            assert!(!cue(&tick(&mut w), id.0.get(), Cue::Hurt), "{turn}: early");
        }
        assert!(cue(&tick(&mut w), id.0.get(), Cue::Hurt), "{turn}");
        assert_eq!(
            w.combatants()[0].facing,
            aim,
            "{turn}: struck with its side"
        );
    }
    // As long as the windup, or as the body takes for 45, 90, 135 and 180 degrees.
    let windup = base.swing(me).windup;
    let either = [13, 17, 21, 24].map(|turn: u64| turn.max(windup));
    assert_eq!([3, 6, 9, 12].map(|at| took[at]), either);
    assert_eq!([21, 18, 15].map(|at| took[at]), either[..3]);
    assert_eq!(took.iter().max(), Some(&either[3]));
}

/// Wherever it is sent while it raises a blow, at whichever tick, it strikes the way it aimed,
/// including when a passer-by stands on the way it is sent.
#[test]
fn a_blow_stays_aimed_wherever_the_body_is_sent_meanwhile() {
    let laws = Laws::new(RULES, &CONTENT).unwrap();
    let mut base = start();
    let (me, foe) = (base.control.0, base.individuals.creatures()[0]);
    base.individuals.fighter_mut(foe).ready = u64::MAX / 2;
    let to = base.position(foe);
    let from = Pos {
        x: to.x - 700,
        y: to.y,
    };
    base.individuals.move_character(me, |at, m, _| {
        *at = from;
        m.halt();
    });
    // A bystander on one side so a route that way meets somebody it would otherwise go round.
    let bystander = Pos {
        x: from.x,
        y: from.y + 800,
    };
    walker(&mut base, &laws, bystander, bystander);
    base.refresh_objects();
    let aim = direction(from, to);
    base.individuals.character_mut(me).1.face(aim);
    base.refresh_objects();
    let id = enemy(&base);
    base.apply(Command::Attack(id)).unwrap();
    let ends = base.combatants()[0].phase_end_tick;
    for after in 0..ends - base.tick {
        for (x, y) in [(1, 0), (0, 1), (-1, 0), (0, -1)] {
            let there = Pos {
                x: from.x + x * 3000,
                y: from.y + y * 3000,
            };
            for sent in [
                Command::MoveTo(there),
                Command::SetMove(MoveIntent::new(x.into(), y.into())),
            ] {
                let mut w = base.clone();
                for _ in 0..after {
                    tick(&mut w);
                }
                w.apply(sent).unwrap();
                while w.tick < ends {
                    tick(&mut w);
                    assert_eq!(w.combatants()[0].facing, aim, "{sent:?} after {after}");
                }
            }
        }
    }
}

/// Whoever falls while still turning, to go somewhere or to strike, lies the way it pointed then.
#[test]
fn whoever_falls_turns_no_further() {
    let mut base = start();
    let (me, foe) = (base.control.0, base.individuals.creatures()[0]);
    base.individuals.fighter_mut(foe).ready = u64::MAX / 2;
    let to = base.position(foe);
    base.individuals.move_character(me, |at, m, _| {
        *at = Pos {
            x: to.x - 700,
            y: to.y,
        };
        m.halt();
    });
    base.refresh_objects();
    let mut cut_short = 0;
    for turn in (0..360).step_by(15) {
        let (sin, cos) = f64::from(turn).to_radians().sin_cos();
        let way = MoveIntent::new((cos * 1000.0) as i64, (sin * 1000.0) as i64);
        for strikes in [false, true] {
            let mut w = base.clone();
            let ahead = MoveIntent::new(1000, 0);
            let (faces, sent) = if strikes {
                (way, Command::Attack(enemy(&w)))
            } else {
                (ahead, Command::SetMove(way))
            };
            w.individuals.character_mut(me).1.face(faces);
            w.apply(sent).unwrap();
            for after in 0..26 {
                let mut felled = w.clone();
                let was = felled.individuals.character_mut(me).1.facing();
                felled.injure(me, u32::MAX, &mut Vec::new());
                for _ in 0..30 {
                    tick(&mut felled);
                    let now = felled.individuals.character_mut(me).1.facing();
                    assert_eq!(now, was, "{sent:?} from {faces:?}, felled after {after}");
                }
                tick(&mut w);
                cut_short += u32::from(w.individuals.character_mut(me).1.facing() != was);
            }
        }
    }
    assert!(cut_short > 300, "{cut_short}");
}

/// Going round or squeezing past passers-by follows the same turning rule as open ground:
/// both held directions and routes turn at the body's rate, slow while turned aside, and resume
/// identically across a save.
#[test]
fn giving_way_to_passers_by_obeys_the_turning_rule() {
    const FULL: i64 = MOVE_FULL as i64;
    const PACE: i64 = WALK_MILLIMETRES_PER_SECOND * UNITS_PER_TILE as i64 * FULL;
    const RATE: i64 = PACE * 5 / 128;
    const SLACK: i64 = 8;
    const TURN: f64 = 802.0 / 64.0;
    const TWIST: f64 = 8021.0 / 4096.0;
    const ROUNDED: f64 = 0.25;

    let degrees = |way: MoveIntent| f64::from(way.y()).atan2(way.x().into()).to_degrees();
    let between = |from: f64, to: f64| (to - from + 540.0).rem_euclid(360.0) - 180.0;
    let length = |(x, y): (i64, i64)| (i128::from(x).pow(2) + i128::from(y).pow(2)).isqrt() as i64;

    let laws = Laws::new(RULES, &CONTENT).unwrap();
    let mut rng = Lcg(373_136);
    let (mut walk_detours, mut route_detours, mut squeezed, mut files) = (0, 0, 0, 0);

    for case in 0..24 {
        let wide = [1, 2, 3, 9][case % 4];
        let mut w = door(wide);
        w.tuning.ramp_milliseconds = SurfaceTuning::STANDARD.ramp_milliseconds;
        let me = traveller_at(&mut w, &laws, Cell::new(3, 5).center());
        let mut knowledge = Knowledge::new(&w.area, w.tuning);
        knowledge.perceive(&w.area, Cell::new(3, 5), 0);
        *w.individuals.character_mut(me).2 = knowledge;
        let mut crowd = Vec::new();
        for _ in 0..4 {
            let spot = |rng: &mut Lcg| {
                let x = 2 + rng.below(11) as i32;
                let y = if x == 7 && wide < 9 {
                    5 + rng.below(wide as u64) as i32
                } else {
                    2 + rng.below(7) as i32
                };
                Cell::new(x, y).center()
            };
            let at = spot(&mut rng);
            let to = if rng.below(2) == 0 {
                at
            } else {
                spot(&mut rng)
            };
            crowd.push(walker(&mut w, &laws, at, to));
        }
        w.refresh_objects();
        let mut other = w.clone();
        let (mut points, mut turned) = (degrees(w.observe().player.facing), 0.0);

        for _ in 0..24 {
            let here = w.observe().player.position;
            let command = match rng.below(6) {
                0..=2 => {
                    // Aim toward a passer-by half the time so `beside` triggers often in `walk`.
                    let way = if rng.below(2) == 0 {
                        let target = w.position(crowd[rng.below(crowd.len() as u64) as usize]);
                        MoveIntent::new(i64::from(target.x - here.x), i64::from(target.y - here.y))
                    } else {
                        let angle = rng.below(3600) as f64 / 10.0;
                        let (sin, cos) = angle.to_radians().sin_cos();
                        MoveIntent::new((cos * FULL as f64) as i64, (sin * FULL as f64) as i64)
                    };
                    Command::SetMove(way)
                }
                3 => Command::Stop,
                _ => {
                    // Send through the doorway or straight past a passer-by so `beside` triggers on routes.
                    let x = if here.x < 7 * UNITS_PER_TILE {
                        10 + rng.below(4) as i32
                    } else {
                        1 + rng.below(4) as i32
                    };
                    let y = 2 + rng.below(7) as i32;
                    Command::MoveTo(Cell::new(x, y).center())
                }
            };
            assert_eq!(w.apply(command), other.apply(command));
            for _ in 0..10 + rng.below(40) {
                if rng.below(20) == 0 {
                    other.apply(Command::SetPaused(true)).unwrap();
                    other.advance(TICK_MICROS);
                    let mut saved = other.save_state();
                    saved
                        .population
                        .resolve(None, None, None, None, Some(&laws))
                        .unwrap();
                    other = saved.rebuild().unwrap();
                    other.apply(Command::SetPaused(false)).unwrap();
                    files += 1;
                }
                let before = w.observe().player.velocity;
                let before = (before.x, before.y);
                let events = tick(&mut w);
                assert_eq!(events, tick(&mut other), "{case} {command:?}");
                assert_eq!(w.observe(), other.observe(), "{case} {command:?}");
                let p = w.observe().player;
                let now = (p.velocity.x, p.velocity.y);
                assert!(length(now) <= PACE, "{case} {command:?}");
                let facing = degrees(p.facing);
                let by = between(points, facing);
                assert!(
                    by.abs() <= TURN + ROUNDED && (by - turned).abs() <= TWIST + ROUNDED,
                    "{case} {command:?}: turned {by} after {turned}"
                );
                (points, turned) = (facing, by);
                let off = between(facing, degrees(p.bound));
                let share = (1.0 + off.to_radians().cos()) / 2.0;
                let may = (PACE as f64 * share) as i64 + PACE / 200;
                let change = length((now.0 - before.0, now.1 - before.1));
                assert!(
                    length(now) <= may || change >= RATE - SLACK,
                    "{case} {command:?}: speed {} > {may} ({off} deg off, change {change})",
                    length(now)
                );
                if p.intent != MoveIntent::STOP
                    && p.destination.is_none()
                    && between(degrees(p.intent), degrees(p.bound)).abs() > 3.0
                {
                    walk_detours += 1;
                }
                if let Some(goal) = p.destination
                    && length(now) > PACE / 10
                {
                    let straight = MoveIntent::new(
                        i64::from(goal.x - p.position.x),
                        i64::from(goal.y - p.position.y),
                    );
                    if straight != MoveIntent::STOP
                        && between(degrees(straight), degrees(p.bound)).abs() > 5.0
                        && crowd.iter().any(|&id| {
                            let d = crowd::apart(p.position, w.position(id));
                            d < 2 * UNITS_PER_TILE
                        })
                    {
                        route_detours += 1;
                    }
                }
                if crowd
                    .iter()
                    .any(|&id| overlap(body(&w, me), body(&w, id)) > 5)
                {
                    squeezed += 1;
                }
            }
        }
    }
    println!(
        "{walk_detours} walk detours, {route_detours} route detours, {squeezed} squeezed ticks, {files} files"
    );
    assert!(
        walk_detours > 50 && route_detours > 50 && squeezed > 50 && files > 50,
        "too little exercised: walk={walk_detours}, route={route_detours}, squeezed={squeezed}, files={files}"
    );
}

/// A creature that takes time to turn does so whatever sends it: after somebody, to look at a
/// sound on either side of a wall, back to its seat, round its own kind or to strike. It never
/// runs back the way it came without coming to rest, and goes on the same after a save.
#[test]
fn creatures_obey_the_turning_rule_whatever_sends_them() {
    const WALK: i64 = WALK_MILLIMETRES_PER_SECOND * UNITS_PER_TILE as i64 * MOVE_FULL as i64;
    const ROUNDED: f64 = 0.25;

    /// Nobody sees from one lane into the next but one.
    const HEDGES: [&str; 11] = [
        "TTTTTTTTTTTTTTT",
        "TS....T..T.T..T",
        "T.....T..T.T..T",
        "T........T....T",
        "T.....T..T.T..T",
        "T.....T..T.T..T",
        "T.....T..T.T..T",
        "T.....T....T..T",
        "T.....T..T.T..T",
        "T.....T..T.T..T",
        "TTTTTTTTTTTTTTT",
    ];

    let degrees = |way: MoveIntent| f64::from(way.y()).atan2(way.x().into()).to_degrees();
    let between = |from: f64, to: f64| (to - from + 540.0).rem_euclid(360.0) - 180.0;
    let length = |(x, y): (i64, i64)| (i128::from(x).pow(2) + i128::from(y).pow(2)).isqrt() as i64;
    let way = |of: MoveIntent| (i64::from(of.x()), i64::from(of.y()));

    let laws = Laws::new(RULES, &CONTENT).unwrap();
    let mut rng = Lcg(409_136);
    let (mut chased, mut looked, mut returned, mut braked, mut struck, mut crowded, mut files) =
        (0, 0, 0, 0, 0, 0, 0);
    let mut aside = 0;
    // What `content/enemies/enemies.json` gives them: degrees per second and per second squared.
    for (kind, turn, twist) in [("iron_beetle", 344.0, 2063.0), ("cave_bat", 573.0, 5730.0)] {
        let (law, hunt) = (laws.creature(kind).unwrap(), laws.hunt(kind).unwrap());
        assert!(law.turning.is_some(), "{kind}");
        let pace = WALK * i64::from(hunt.speed) / i64::from(MOVE_FULL);
        // By how much a chase and a way to a place change its speed in a tick.
        let (most, least) = (WALK * 5 / 128, pace * 5 / 128);
        for case in 0..8 {
            let mut w = match case / 4 {
                0 => door([1, 2, 3, 9][case % 4]),
                _ => World::from_surface(build(&HEDGES), 1, SurfaceTuning::STANDARD).at_once(),
            };
            w.tuning.ramp_milliseconds = SurfaceTuning::STANDARD.ramp_milliseconds;
            let looked_round = |w: &World, at: Pos| {
                let mut knowledge = Knowledge::new(&w.area, w.tuning);
                knowledge.perceive(&w.area, at.cell(), 0);
                knowledge
            };
            let begins = Cell::new(2, 5).center();
            let me = traveller_at(&mut w, &laws, begins);
            *w.individuals.character_mut(me).2 = looked_round(&w, begins);
            let mut foes = Vec::new();
            for i in 0..3 {
                let seat = Cell::new([10, 12, 13][i], [3, 5, 2][i]).center();
                let knowledge = looked_round(&w, seat);
                let id = w.individuals.spawn_one(Components {
                    position: Some(seat),
                    plane: Some(Plane::default()),
                    knowledge: Some(knowledge),
                    motion: Some(Motion::new(MoveIntent::new(-1000, 0))),
                    sightings: Some(Default::default()),
                    fighter: Some(Fighter::new(law.clone(), Plane::default())),
                    drive: Some(Drive {
                        hunt: hunt.clone(),
                        want: Want::Intruders(seat),
                    }),
                    seat: Some(Seat(seat)),
                    attention: Some(Attention::none(seat)),
                    ..Default::default()
                });
                foes.push((id, 180.0, 0.0, (0, 0)));
            }
            w.refresh_objects();
            let mut other = w.clone();
            for step in 0..16 {
                // Out to them, off again, and away for long enough that they give it up.
                let (x, y) = (rng.below(4) as i32, 2 + rng.below(7) as i32);
                let (to, ticks) = [
                    (Cell::new(8 + x, y), 60),
                    (Cell::new(2 + x, y), 50),
                    (Cell::new(7, 5), 50),
                    (Cell::new(1, 1), 260),
                ][step % 4];
                let noise = Cell::new(1 + rng.below(13) as i32, 1 + rng.below(9) as i32);
                for w in [&mut w, &mut other] {
                    let _ = w.apply(Command::MoveTo(to.center()));
                    if step % 4 != 0 {
                        w.ring_out(None, Plane::default(), noise, 16_000);
                    }
                }
                for _ in 0..ticks {
                    if rng.below(40) == 0 {
                        other.apply(Command::SetPaused(true)).unwrap();
                        let mut saved = other.save_state();
                        let laws = Some(&laws);
                        let read = saved.population.resolve(None, None, None, None, laws);
                        read.unwrap();
                        other = saved.rebuild().unwrap();
                        other.apply(Command::SetPaused(false)).unwrap();
                        files += 1;
                    }
                    // Nobody wins: they are to go on.
                    w.individuals.fighter_mut(me).hp = 36;
                    other.individuals.fighter_mut(me).hp = 36;
                    let told = format!("{kind} case {case} step {step}");
                    assert_eq!(tick(&mut w), tick(&mut other), "{told}");
                    let bodies: Vec<_> = foes.iter().map(|foe| body(&w, foe.0)).collect();
                    for (at, (id, faced, turned, went)) in foes.iter_mut().enumerate() {
                        let read = |w: &World| {
                            let of = |p, m: &Motion, _: &_| (p, m.clone());
                            w.individuals.read_character(*id, of)
                        };
                        let (_, motion) = read(&w);
                        assert_eq!(read(&w), read(&other), "{told}");
                        let fighter = w.individuals.fighter(*id).unwrap();
                        let facing = degrees(motion.facing());
                        let by = between(*faced, facing);
                        assert!(
                            by.abs() <= turn / 64.0 + ROUNDED
                                && (by - *turned).abs() <= twist / 4096.0 + ROUNDED,
                            "{told}: turned {by} after {turned}"
                        );
                        let now = (motion.velocity.x, motion.velocity.y);
                        if fighter.phase == Phase::Strike {
                            assert_eq!(motion.facing(), fighter.aim, "{told}: with its side");
                            struck += 1;
                        }
                        // A charge has a speed of its own, up to the tick that ends it.
                        if !fighter.charges() && fighter.start != w.tick {
                            let off = between(facing, degrees(motion.toward));
                            let share = (1.0 + off.to_radians().cos()) / 2.0;
                            let may = (pace as f64 * share) as i64 + pace / 100;
                            let tried = (motion.pace.x, motion.pace.y);
                            let change = length((tried.0 - went.0, tried.1 - went.1));
                            assert!(
                                length(now) <= pace + 16
                                    && (length(now) <= may || change >= least - 16),
                                "{told}: {now:?} after {went:?}, {off} deg off"
                            );
                            // Past others in its way it keeps its eyes on the one it is after,
                            // however it has to step.
                            if motion.intent != MoveIntent::STOP {
                                assert_eq!(motion.toward, motion.intent, "{told}");
                                let (ahead, off) = motion::turn(now, way(motion.intent));
                                aside += u32::from(off.abs() * 4 > ahead.abs());
                            }
                            let back = motion::turn(*went, now).0 < 0;
                            assert!(
                                !back || length(*went).min(length(now)) <= most + 16,
                                "{told}: runs back at {now:?} after {went:?}"
                            );
                        }
                        // They know their ground, however little of it they have looked at.
                        if let Some(travel) = &motion.travel {
                            assert_eq!(travel.route.goal, travel.destination, "{told}");
                            let open = |&cell: &Cell| w.area.walkable(cell);
                            assert!(travel.route.cells.iter().all(open), "{told}: into a wall");
                            braked += u32::from(travel.turning);
                        }
                        if now != (0, 0) {
                            match w.individuals.dwells(*id).unwrap().1.errand {
                                Errand::Look(_) => looked += 1,
                                Errand::Back => returned += 1,
                                Errand::Stay => chased += 1,
                            }
                        }
                        let near = |(i, &b): (usize, _)| i != at && overlap(bodies[at], b) > 0;
                        crowded += u32::from(bodies.iter().enumerate().any(near));
                        (*faced, *turned, *went) = (facing, by, now);
                    }
                }
            }
        }
    }
    println!(
        "{chased} ticks after somebody, {aside} of them past others, {looked} to look, {returned} back, {braked} braking to turn, {struck} striking, {crowded} pressed, {files} files"
    );
    assert!(
        [
            chased, aside, looked, returned, braked, struck, crowded, files
        ]
        .iter()
        .all(|&n| n > 50)
    );
}
