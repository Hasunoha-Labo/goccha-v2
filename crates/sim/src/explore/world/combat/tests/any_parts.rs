//! What holds for everyone in a world, whichever parts they are made of: a body of any kind, with
//! or without a drive, with or without a day of their own. The traveller is one of them.
use super::any_foe::{Draw, defined, ground};
use super::*;
use crate::explore::TICKS_PER_SECOND;
use crate::explore::cart::Cart;
use goccha_residents::{Phase as Walk, Round, Routine, Stop};

/// Someone put in the world, by what they are made of.
#[derive(Clone, Copy, Debug)]
struct Who {
    id: PersistentId,
    creature: bool,
    driven: bool,
    round: bool,
}

fn parts(w: &World, id: PersistentId) -> Who {
    let people = &w.individuals;
    Who {
        id,
        creature: people.fighter(id).unwrap().is_creature(),
        driven: people.drive(id).is_some(),
        round: people.keeps_routine(id),
    }
}

/// Once through some places, and to stay at the last.
fn round(w: &World, draw: &mut Draw) -> Routine {
    let mut place = || {
        let at = draw.cell(w);
        (at.x, at.y)
    };
    Routine {
        name: "人".into(),
        round: Some(Round {
            stops: vec![Stop {
                place: place(),
                stay_ticks: 50,
            }],
            end: place(),
            daily: None,
            retry_ticks: 8,
            at: 0,
            arrived_at: None,
            phase: Walk::Standing,
        }),
    }
}

fn put(w: &mut World, at: Pos, law: Arc<Law>, drive: Option<Drive>, round: Option<Routine>) {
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
        routine: round,
        ..Default::default()
    });
}

/// The traveller and up to six others of any make, on ground with walls.
fn company(ground: &World, draw: &mut Draw) -> Option<World> {
    let (content, _) = defined(draw)?;
    let laws = Laws::new(&RULES.replace("iron_beetle", any_foe::ID), &content).unwrap();
    let mut w = ground.clone();
    let traveller = Fighter::new(laws.player(), Plane::default());
    w.individuals.make_fighter(w.control.0, traveller);
    let mut at = draw.cell(&w);
    for _ in 0..draw.from(2, 6) {
        // Now and then two on one spot, as near as each other to everybody.
        if draw.from(0, 3) > 0 {
            at = draw.cell(&w);
        }
        let law = match draw.from(0, 4) {
            0 => laws.player(),
            1 | 2 => laws.person(content.shopkeeper().person.as_str()).unwrap(),
            _ => laws.creature(any_foe::ID).unwrap(),
        };
        let drive = (draw.from(0, 3) > 0).then(|| Drive {
            hunt: laws.hunt(any_foe::ID).unwrap(),
            want: match draw.from(0, 4) {
                0 => Want::Nobody,
                1 | 2 => Want::Intruders(at),
                _ => Want::Intruders(draw.cell(&w)),
            },
        });
        let round = draw.coin().then(|| round(&w, draw));
        put(&mut w, at, law, drive, round);
        if draw.from(0, 3) == 0 {
            let cart = w.individuals.spawn_one(Components {
                position: Some(at),
                plane: Some(Plane::default()),
                cart: Some(Cart {
                    heading: MoveIntent::new(1000, 0),
                }),
                ..Default::default()
            });
            let who = *w.individuals.fighters().last().unwrap();
            // Who is too narrow for one goes without.
            w.individuals.pull(who, cart);
        }
    }
    // The traveller does as told, also with a drive.
    if draw.coin()
        && let Some((_, drive)) = w.individuals.driven().pop()
    {
        w.individuals.give_drive(w.control.0, drive);
    }
    w.refresh_objects();
    Some(w)
}

fn square(a: Pos, b: Pos) -> i64 {
    let d = |d: i32| i64::from(d).pow(2);
    d(a.x - b.x) + d(a.y - b.y)
}

/// Whom `id` may go for by what it can see now, the nearest first. Written apart from the rule.
fn wanted(w: &World, id: PersistentId) -> Vec<(i64, PersistentId, Pos)> {
    let Some(drive) = w.individuals.drive(id) else {
        return Vec::new();
    };
    let Want::Intruders(home) = drive.want else {
        return Vec::new();
    };
    let from = w.position(id);
    let [sight, territory] =
        [drive.hunt.sight, drive.hunt.territory].map(|far| i64::from(far).pow(2));
    let mut found = Vec::new();
    for other in w.individuals.fighters() {
        let f = w.individuals.fighter(other).unwrap();
        let at = w.position(other);
        if other != id
            && !f.is_creature()
            && f.hp > 0
            && w.visible_id(id, other).is_some()
            && square(from, at) <= sight
            && square(home, at) <= territory
        {
            found.push((square(from, at), other, at));
        }
    }
    found.sort_by_key(|&(d, id, _)| (d, id));
    found
}

#[derive(Default, Debug)]
struct Tally {
    aimed: u32,
    /// With more than one to choose from.
    chose: u32,
    /// By a person at a person who is not the traveller.
    among_people: u32,
    came: u32,
    /// With somebody else near enough to go round.
    beside: u32,
    charged: u32,
    /// At someone who is not the traveller, and may walk with no order left.
    baited: u32,
    kept_still: u32,
    walked_on: u32,
    /// With a cart behind.
    hauled: u32,
    fell: u32,
    struck: u32,
    fought_on: u32,
    loads: u32,
    told: u32,
}

/// Whatever they are made of: one turn a tick at their own pace, after nobody they do not see,
/// the nearest first, and a record that opens again at any moment.
#[test]
fn whatever_they_are_made_of_everyone_keeps_the_rules() {
    let (grounds, mut draw) = ([ground(true), ground(false)], Draw(115));
    let mut t = Tally::default();
    let mut worlds = 0;
    while worlds < 350 {
        let Some(mut w) = company(&grounds[worlds % 2], &mut draw) else {
            continue;
        };
        worlds += 1;
        for i in 0..400 {
            turn(&mut w, &mut draw, i, &mut t);
        }
    }
    println!("{t:?}");
    for (count, least) in [
        (t.aimed, 300),
        (t.chose, 50),
        (t.among_people, 50),
        (t.came, 1000),
        (t.beside, 1000),
        (t.charged, 20),
        (t.baited, 5),
        (t.kept_still, 1000),
        (t.walked_on, 1000),
        (t.hauled, 1000),
        (t.fell, 20),
        (t.struck, 100),
        (t.fought_on, 100),
        (t.loads, 500),
        (t.told, 100),
    ] {
        assert!(count >= least, "too few to tell anything: {t:?}");
    }
}

fn turn(w: &mut World, draw: &mut Draw, i: u64, t: &mut Tally) {
    let me = w.control.0;
    // The traveller stays to be hunted. The others live or fall.
    let now = w.tick;
    let f = w.individuals.fighter_mut(me);
    if f.hp == 0 {
        f.revive(1000, now);
    }
    f.hp = f.law.max_hp;
    if i.is_multiple_of(40) {
        let way = MoveIntent::new(draw.from(-1000, 1000).into(), draw.from(-1000, 1000).into());
        w.apply(Command::SetMove(way)).unwrap();
    }
    // At anybody in reach, person or creature.
    let there: Vec<_> = w
        .combatants()
        .into_iter()
        .filter_map(|c| c.observed_id.try_into().ok())
        .collect();
    let told = there
        .into_iter()
        .any(|id| w.apply(Command::Attack(ObservedId(id))).is_ok());
    t.told += u32::from(told);
    let people: Vec<_> = w.individuals.fighters();
    let people: Vec<_> = people.into_iter().map(|id| parts(w, id)).collect();
    let before: Vec<_> = people
        .iter()
        .map(|who| {
            let f = w.individuals.fighter(who.id).unwrap();
            let share = w.individuals.speed_drawing(who.id, 1_000_000) as f64 / 1e6;
            // One that takes its time to turn also takes it to slow down.
            let runs_on = w.turning(who.id).filter(|_| who.id != me).map_or(0.0, |_| {
                let went = w.individuals.read_character(who.id, |_, m, _| m.velocity);
                (went.x as f64).hypot(went.y as f64) / WALK_DENOMINATOR as f64
            });
            (w.position(who.id), f, wanted(w, who.id), share, runs_on)
        })
        .collect();
    tick(w);
    let steps =
        |mm: i64| (mm * i64::from(UNITS_PER_TILE)) as f64 / (1000 * TICKS_PER_SECOND) as f64;
    let walk = steps(w.tuning.walk_mm_per_second);
    for (who, (was, then, saw, share, runs_on)) in people.iter().zip(before) {
        let now = w.position(who.id);
        let f = w.individuals.fighter(who.id).unwrap();
        let hunt = w.individuals.drive(who.id).map(|drive| drive.hunt);
        let moved = (square(was, now) as f64).sqrt();
        let turns = who.id == me || who.round;
        // Whether the drive has the turn, also of one with a day of their own.
        let hunts = who.driven && (!turns || who.round && who.id != me && !saw.is_empty());

        // One turn, at a pace of their own.
        let pace = match &hunt {
            Some(hunt) if then.ramming => {
                steps(hunt.ram.expect("charges").speed_mm_per_second).max(walk)
            }
            Some(hunt) if hunts => walk * f64::from(hunt.speed) / f64::from(MOVE_FULL),
            _ => walk,
        };
        let pace = (pace * share).max(runs_on);
        t.hauled += u32::from(share < 1.0 && moved > 0.0);
        assert!(moved <= pace + 2.0, "{who:?} went {moved} of {pace}");
        if then.hp == 0 {
            assert!(moved == 0.0 && f.target.is_none(), "{who:?}: up again");
            continue;
        }
        t.fell += u32::from(f.hp == 0);
        t.struck += u32::from(f.hp < then.hp);

        if who.id == me {
            assert!(f.target.is_none() || then.target.is_some(), "aims untold");
            continue;
        }
        // Nobody goes for someone they do not see. With a day of their own they go on with it.
        if saw.is_empty() && !then.ramming && !turns && runs_on == 0.0 {
            assert_eq!(was, now, "{who:?}: after nobody");
            t.kept_still += 1;
        }
        t.walked_on += u32::from(who.round && saw.is_empty() && was != now);
        if then.ramming && f.phase == Phase::Windup {
            t.charged += u32::from(was != now);
        } else if then.ready < w.tick
            && let Some(&(_, after, at)) = saw.first()
            && was != now
            && runs_on == 0.0
        {
            // The nearest, straight on or along what is in the way. Round somebody who stands
            // there it may lead off by half a right angle, and a unit more by rounding.
            let (dx, dy) = (i64::from(now.x - was.x), i64::from(now.y - was.y));
            let ahead = dx * i64::from(at.x - was.x) + dy * i64::from(at.y - was.y);
            let near = |other: &Who| {
                ![who.id, after].contains(&other.id)
                    && square(w.position(other.id), was) < 2 * 1024 * 2 * 1024
            };
            let back = if people.iter().any(near) {
                let far = (square(was, at) as f64).sqrt();
                t.beside += 1;
                -((moved * 0.71 + 1.5) * far) as i64
            } else {
                -2000
            };
            assert!(
                ahead >= back.min(-2000),
                "{who:?}: {was:?} {now:?}, not to {at:?}"
            );
            t.came += 1;
        }
        // An aim is at the nearest they see, and only a drive takes one.
        if f.phase == Phase::Windup && f.start == w.tick {
            let sees = wanted(w, who.id);
            assert!(who.driven, "{who:?} aims for no reason");
            let aimed = f.target.unwrap();
            let nearest = sees.first().map(|&(_, id, _)| id);
            assert_eq!(Some(aimed), nearest, "{who:?}: {sees:?}");
            if f.ramming && f.target != Some(me) {
                let going = w.individuals.read_character(aimed, |_, m, _| m.velocity);
                assert_eq!(
                    going,
                    Velocity::default(),
                    "{who:?} charges at one who walks"
                );
                t.baited += 1;
            }
            t.aimed += 1;
            t.chose += u32::from(sees.len() > 1);
            t.among_people += u32::from(!who.creature && f.target != Some(me));
        }
        if who.round {
            // No way is left over from the drive that would keep them from their day.
            let intent = w.individuals.read_character(who.id, |_, m, _| m.intent);
            assert_eq!(intent, MoveIntent::STOP, "{who:?}");
            // And once it had the turn, the day begins anew from here.
            if who.driven && (then.ready > w.tick || !saw.is_empty()) {
                let (_, routine) = w.individuals.resident_mut(who.id);
                assert_eq!(routine.round.as_ref().unwrap().phase, Walk::Standing);
            }
        }
    }
    // Whoever takes the stairs ends their own fights, and nobody else's.
    if i.is_multiple_of(13) {
        let mut gone = w.clone();
        let who = people[draw.from(0, people.len() as i32 - 1) as usize].id;
        gone.disengage(who);
        for other in w.individuals.fighters() {
            let then = w.individuals.fighter(other).unwrap();
            let now = gone.individuals.fighter(other).unwrap();
            let theirs = other == who || then.target == Some(who);
            let left = then.target.filter(|_| !theirs);
            assert_eq!(now.target, left, "{other:?} as {who:?} left");
            t.fought_on += u32::from(left.is_some());
        }
    }
    if i.is_multiple_of(29) {
        let (back, control) = w.save_state().population.rebuild(&w.area, w.tick).unwrap();
        let rows = |people: &Individuals| people.save_rows(control);
        assert!(
            control == w.control && rows(&back) == rows(&w.individuals),
            "{people:?}"
        );
        // And goes on from there.
        w.individuals = back;
        t.loads += 1;
    }
}

/// Someone with a drive and a day of their own comes back to the day once nobody is left to go
/// for, and ends where it leads.
#[test]
fn whoever_was_after_someone_goes_on_with_their_day() {
    let (ground, mut draw) = (ground(false), Draw(317));
    let (mut done, mut hunted) = (0, 0);
    while done < 40 {
        let Some((content, n)) = defined(&mut draw) else {
            continue;
        };
        done += 1;
        let laws = Laws::new(&RULES.replace("iron_beetle", any_foe::ID), &content).unwrap();
        let mut w = ground.clone();
        let me = w.control.0;
        let traveller = Fighter::new(laws.player(), Plane::default());
        w.individuals.make_fighter(me, traveller);
        let at = Cell::new(12, 8).center();
        let drive = Drive {
            hunt: laws.hunt(any_foe::ID).unwrap(),
            want: Want::Intruders(at),
        };
        let day = round(&w, &mut draw);
        let end = day.round.as_ref().unwrap().end;
        put(&mut w, at, laws.player(), Some(drive), Some(day));
        let who = w.individuals.fighters()[1];
        let near = Pos {
            x: at.x - n.sight.min(n.territory).min(3000) / 2,
            y: at.y,
        };
        w.individuals.move_character(me, |p, _, _| *p = near);
        w.refresh_objects();
        let first = w.position(who);
        for _ in 0..60 {
            tick(&mut w);
        }
        hunted += u32::from(square(w.position(who), near) < square(first, near));
        // Gone for good.
        w.individuals.fighter_mut(me).hp = 0;
        w.individuals.fighter_mut(me).phase = Phase::Fallen;
        w.individuals.fighter_mut(me).start = u64::MAX / 2;
        for _ in 0..2500 {
            tick(&mut w);
        }
        let at = w.position(who);
        assert_eq!((at.x, at.y), end);
    }
    assert!(hunted > 20, "{hunted}");
}
