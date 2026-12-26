//! What holds for every creature a definition may give, whatever its size, its blow and its
//! pace. The creatures pass the same checks as the shipped ones and nothing here knows a kind.
//! Widths, sizes and charges are drawn over all that the definitions allow. Left out are a pace
//! below a tenth, a blow longer than 1.7 m or thinner than 4 units to a side, a windup longer
//! than a second and a sight beyond 5 m, for which the ground or the time would not do.
use super::*;
use crate::explore::Content;
use crate::explore::definitions::json;
use crate::explore::tests::support::build;

pub(super) const ID: &str = "anything";

/// SplitMix64.
pub(super) struct Draw(pub(super) u64);

impl Draw {
    /// From `low` to `high`, both included.
    pub(super) fn from(&mut self, low: i32, high: i32) -> i32 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        low + ((z ^ (z >> 31)) % (high - low + 1) as u64) as i32
    }

    pub(super) fn coin(&mut self) -> bool {
        self.from(0, 1) == 1
    }

    pub(super) fn cell(&mut self, w: &World) -> Pos {
        loop {
            let (x, y) = (self.from(1, 22), self.from(1, 14));
            if w.area.walkable(Cell::new(x, y)) {
                return Cell::new(x, y).center();
            }
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub(super) struct Numbers {
    walk: i32,
    struck: i32,
    stops: bool,
    /// Of the traveller's own blow.
    reach: i32,
    pub(super) sight: i32,
    pub(super) territory: i32,
    /// Its charge is as long as the way to the nearest it charges from.
    passes: bool,
}

const ARENA: [&str; 16] = [
    "########################",
    "#......................#",
    "#..#....#####....#.....#",
    "#.......#...#..........#",
    "#...#...#...#...##..#..#",
    "#.......#.......#...#..#",
    "#..##...#...#...#......#",
    "#.......##.##......#...#",
    "#S.....................#",
    "#.......#..#...#.#.....#",
    "#..#.#..#..#...........#",
    "#.......#..#..###.##...#",
    "#...#...#..#..#....#...#",
    "#.............#....#...#",
    "#..#....#..#...........#",
    "########################",
];

pub(super) fn ground(walls: bool) -> World {
    let mut rows = ARENA.map(String::from);
    if !walls {
        for row in &mut rows[1..15] {
            *row = format!("#{}#", ".".repeat(22));
        }
        rows[8].replace_range(1..2, "S");
    }
    let rows = rows.each_ref().map(String::as_str);
    World::from_surface(build(&rows), 1, SurfaceTuning::STANDARD)
}

/// From the softest to the hardest, one that gives way and brittle ones.
const STUFFS: [&str; 7] = [
    "flesh",
    "leather",
    "chitin",
    "bone",
    "iron",
    "glass",
    "adamantite",
];

/// A creature drawn whole; None where the definitions refuse it.
pub(super) fn defined(draw: &mut Draw) -> Option<(Content, Numbers)> {
    let reach = draw.from(300, 1700);
    let far = draw.from(2, reach);
    // An aim is kept in thousandths, so a thinner blow could pass beside whom it is aimed at.
    let near_half = draw.from(4, reach.min(700));
    let windup = draw.from(4, 60);
    let sight = draw.from(reach.max(2000), 5000);
    let near = draw.from(reach + 1, sight - 1);
    let (pace, length) = (draw.from(1000, 43_500), draw.from(1, windup - 1));
    let ram = draw.coin().then(|| {
        json!({
            "near_units": near,
            "far_units": draw.from(near + 1, sight),
            "speed_mm_per_second": pace,
            "duration_ticks": length,
        })
    });
    let numbers = Numbers {
        walk: draw.from(1, 328),
        struck: draw.from(1, 1024),
        stops: draw.coin(),
        reach: draw.from(700, 2400),
        sight,
        territory: draw.from(1000, 2 * sight),
        passes: ram.is_some() && pace * length * 16 / 1000 >= near,
    };
    let turning = draw.coin().then(|| {
        json!({
            "degrees_per_second": draw.from(200, 2000),
            "degrees_per_second_squared": draw.from(1000, 20_000),
        })
    });
    let layers: Vec<_> = (0..draw.from(1, 3))
        .map(|_| {
            let of = STUFFS[draw.from(0, STUFFS.len() as i32 - 1) as usize];
            json!({"of": of, "depth_hundredths_mm": draw.from(1, 600)})
        })
        .collect();
    let record = json!({
        "id": ID,
        "name": "何か",
        "hp_points": 60_000,
        "layers": layers,
        "body": {
            "walk_radius_units": numbers.walk,
            "struck_radius_units": numbers.struck,
            "longest_units": 512,
            "solid": numbers.stops,
        },
        "turning": turning,
        "gear": null,
        "remains": null,
        "attack": {
            "power_points": draw.from(1, 30),
            "form": {"width_mm": draw.from(1, 200), "thickness_mm": draw.from(1, 60)},
            "of": STUFFS[draw.from(0, STUFFS.len() as i32 - 1) as usize],
            "reach_units": reach,
            "windup_ticks": windup,
            "recovery_ticks": draw.from(1, 60),
            "contact": {
                "near_units": draw.from(1, far - 1),
                "near_half_width_units": near_half,
                "far_units": far,
                "far_half_width_units": draw.from(4, near_half),
            },
        },
        "pursuit": {
            "sight_units": sight,
            "territory_units": numbers.territory,
            "hearing_permille": draw.from(0, 3000),
            "speed_permille": draw.from(100, 1000),
        },
        "ram": ram,
    });
    let content = OWN.with(&[Change::new(Kind::Enemy, Some(ID), "", record)]);
    Some((content.ok()?, numbers))
}

/// One waiting somewhere on `ground`.
pub(super) fn drawn(ground: &World, draw: &mut Draw) -> Option<(World, Numbers)> {
    let (content, numbers) = defined(draw)?;
    let rules = RULES
        .replace("iron_beetle", ID)
        .replace("\t1440\t", &format!("\t{}\t", numbers.reach));
    let w = ground.clone().with_encounter(&rules, &content).unwrap();
    Some((w, numbers))
}

/// The traveller at `me` and the creature at `it`, which it takes for its home.
fn put(w: &mut World, me: Pos, it: Pos) -> PersistentId {
    let foe = w.individuals.creatures()[0];
    for (id, at) in [(w.control.0, me), (foe, it)] {
        w.individuals.move_character(id, |p, _, _| *p = at);
    }
    w.individuals.move_home(foe, it);
    w.refresh_objects();
    foe
}

fn apart(a: Pos, b: Pos) -> i32 {
    let square = |d: i32| i64::from(d).pow(2);
    (square(a.x - b.x) + square(a.y - b.y)).isqrt() as i32
}

#[derive(Default, Debug)]
struct Tally {
    refused: u32,
    fought: u32,
    foe_hits: u32,
    foe_misses: u32,
    hits: u32,
    misses: u32,
    out_of_reach: u32,
    unseen: u32,
    rushed: u32,
    leaned: u32,
    entered: u32,
}

/// Everything a fight must keep to in any one tick, watched while the traveller walks, leans,
/// strikes and hides at random.
#[test]
fn whatever_it_is_the_fight_keeps_its_rules() {
    let (ground, mut draw, mut t) = (ground(true), Draw(283), Tally::default());
    while t.fought < 600 {
        let Some((w, numbers)) = drawn(&ground, &mut draw) else {
            t.refused += 1;
            continue;
        };
        t.fought += 1;
        for _ in 0..4 {
            let (me, it) = (draw.cell(&w), draw.cell(&w));
            if apart(me, it) > numbers.sight || apart(me, it) < 700 {
                continue;
            }
            let mut w = w.clone();
            put(&mut w, me, it);
            fight(&mut w, numbers, &mut draw, &mut t);
            w.audit().unwrap();
        }
    }
    println!("{t:?}");
    let Tally {
        refused,
        fought: _,
        foe_hits,
        foe_misses,
        hits,
        misses,
        out_of_reach,
        unseen,
        rushed,
        leaned,
        entered,
    } = t;
    for (count, least) in [
        (refused, 5),
        (foe_hits, 100),
        (foe_misses, 100),
        (hits, 100),
        (misses, 20),
        (out_of_reach, 100),
        (unseen, 1000),
        (rushed, 100),
        (leaned, 100),
        (entered, 100),
    ] {
        assert!(count >= least, "too few to tell anything: {t:?}");
    }
}

fn fight(w: &mut World, n: Numbers, draw: &mut Draw, t: &mut Tally) {
    let me = w.control.0;
    let foe = w.individuals.creatures()[0];
    let (home, _) = w.individuals.drive(foe).unwrap().watch().unwrap();
    // How near two that stop each other may come: both step at once from what they last saw.
    let stride = |w: &World, id| {
        let v = w.individuals.read_character(id, |_, m, _| m.velocity);
        let square = |v: i64| i128::from(v).pow(2);
        ((square(v.x) + square(v.y)).isqrt() / i128::from(WALK_DENOMINATOR)) as i32 + 2
    };
    let hits_from = n.reach + n.struck - BODY_RADIUS_UNITS;
    let (mut raised, mut swung): (Option<(Tell, MoveIntent)>, bool) = (None, false);
    let mut closest = i32::MAX;
    for i in 0..300 {
        for id in [me, foe] {
            let f = w.individuals.fighter_mut(id);
            f.hp = f.law.max_hp;
        }
        if swung && w.individuals.fighter(foe).unwrap().target.is_none() && draw.from(0, 3) == 0 {
            // Off to about where the traveller's blow ends, as nobody walks away in time.
            let (mine, it) = (w.position(me), w.position(foe));
            let (away, far) = (
                direction(mine, it),
                i64::from(hits_from + draw.from(-60, 60)),
            );
            let step = |by: i32| (i64::from(by) * far / 1000) as i32;
            let to = Pos {
                x: mine.x + step(away.x()),
                y: mine.y + step(away.y()),
            };
            if motion::sweep_clear(|c| w.area.walkable(c), n.walk, it, to) {
                w.individuals.move_character(foe, |p, _, _| *p = to);
                w.refresh_objects();
                closest = i32::MAX;
            }
        }
        let (my_place, its_place) = (w.position(me), w.position(foe));
        let sees = |w: &World| w.visible_id(foe, me).is_some() && w.visible_id(me, foe).is_some();
        if i % 25 == 0 {
            let toward = direction(my_place, its_place);
            let way = match draw.from(0, 3) {
                0 => MoveIntent::STOP,
                1 | 2 => toward,
                _ => MoveIntent::new(draw.from(-1000, 1000).into(), draw.from(-1000, 1000).into()),
            };
            w.apply(Command::SetMove(way)).unwrap();
        }
        if let Some(handle) = w.visible_id(me, foe)
            && w.individuals.fighter(me).unwrap().ready <= w.tick
        {
            let near = within(my_place, its_place, hits_from);
            let answer = w.query(Query::Attack(handle));
            assert_eq!(answer.is_ok(), near, "{n:?}: {answer:?}");
            t.out_of_reach += u32::from(!near);
            if near && draw.from(0, 9) == 0 {
                w.apply(Command::Attack(handle)).unwrap();
            }
        }
        let noticed = w.visible_id(foe, me).is_some() && within(home, my_place, n.territory);
        let ramming = w.individuals.fighter(foe).unwrap().ramming;
        // One that takes its time to turn also takes it to come to a stand.
        let runs_on = w.turning(foe).map_or(0, |_| stride(w, foe));
        let events = tick(w);
        let (my_now, its_now) = (w.position(me), w.position(foe));

        // Neither its own width nor the traveller's ever goes through a wall.
        for (radius, was, now) in [(n.walk, its_place, its_now), (328, my_place, my_now)] {
            let open = |c| w.area.walkable(c);
            assert!(
                motion::sweep_clear(open, radius, now, now),
                "{n:?}: in a wall"
            );
            assert!(apart(was, now) < UNITS_PER_TILE);
        }

        // It goes nowhere for someone it does not see, or who is off its ground, but back.
        if !noticed && !ramming {
            let own = w.individuals.dwells(foe).unwrap().1;
            let back = own.errand == Errand::Back || its_now == home;
            let stands = apart(its_now, its_place) <= runs_on;
            assert!(stands || back, "{n:?}: after someone unseen");
            t.unseen += 1;
        }

        // Its aim is settled as it raises the blow, and a charge goes nowhere else.
        let f = w.individuals.fighter(foe).unwrap();
        if let Some((_, aim)) = raised {
            if f.phase == Phase::Windup {
                assert_eq!(f.aim, aim, "{n:?}: turned in its windup");
            }
            if its_now != its_place {
                assert!(ramming, "{n:?}: walked in its windup");
                let intent = w.individuals.read_character(foe, |_, m, _| m.intent);
                assert_eq!(intent, aim, "{n:?}: a charge off its line");
                t.rushed += 1;
            }
        }

        // Its blow lands on whoever is on the ground it showed, and on nobody else.
        let its_cue = |what| {
            let is = |e: &Event| matches!(e, Event::Combat { observed_id, cue, .. } if *observed_id != 0 && *cue == what);
            events.iter().any(is)
        };
        if f.phase == Phase::Strike && f.start == w.tick {
            let (tell, aim) = raised.take().expect("shown before it lands");
            let offset = Pos {
                x: my_now.x - its_now.x,
                y: my_now.y - its_now.y,
            };
            let lands = tell.covers(aim, offset) && w.visible_id(foe, me).is_some();
            let along = |a: i64, b: i32| a * i64::from(b);
            let ahead = along(aim.x().into(), offset.x) + along(aim.y().into(), offset.y) > 0;
            assert!(
                !lands || ahead || aim == MoveIntent::STOP,
                "{n:?}: behind it"
            );
            // Felt or held off, it is one or the other.
            let felt = cue(&events, 0, Cue::Hurt);
            assert_eq!(
                felt || cue(&events, 0, Cue::Block),
                lands,
                "{n:?}: {tell:?} {offset:?}"
            );
            if w.visible_id(me, foe).is_some() {
                assert_eq!(its_cue(Cue::Hit), felt);
            }
            *if lands {
                &mut t.foe_hits
            } else {
                &mut t.foe_misses
            } += 1;
        }
        // Everybody the traveller sees raise one shows it.
        if f.phase == Phase::Windup {
            let seen = w.combatants().into_iter().find(|c| c.observed_id != 0);
            if let Some(seen) = seen {
                raised = seen.tell.zip(seen.aim);
                assert!(raised.is_some(), "a windup in sight");
            } else if raised.is_none() {
                return;
            }
        } else {
            raised = None;
        }

        // The traveller's follows the same rule with a shape of its own.
        let mine = w.individuals.fighter(me).unwrap();
        if swung && mine.phase == Phase::Strike && mine.start == w.tick {
            let lands = within(my_now, its_now, hits_from) && w.visible_id(me, foe).is_some();
            let felt = cue(&events, 0, Cue::Hit);
            assert!(!felt || lands, "{n:?}: {my_now:?} {its_now:?}");
            assert_eq!(cue(&events, 0, Cue::Miss), !lands);
            *if lands { &mut t.hits } else { &mut t.misses } += 1;
        }
        swung = mine.phase == Phase::Windup;

        // The two never close in on each other beyond their widths, unless it lets them through.
        let (gap, held) = (apart(my_now, its_now), n.walk + BODY_RADIUS_UNITS);
        if n.stops && sees(w) {
            let least = held.min(closest.min(apart(my_place, its_place)));
            let steps = stride(w, me) + stride(w, foe);
            assert!(gap >= least - steps, "{n:?}: {gap} apart after {least}");
            t.leaned += u32::from(gap <= held + 4);
        } else if gap < held {
            t.entered += 1;
        }
        closest = gap;
    }
}

/// Whoever stands still in the open and in sight is reached and struck, whatever comes: nothing a
/// definition may say leaves it standing off with a blow that falls short. Left out are those
/// whose charge carries them past someone who does not stop them, and so may strike behind.
#[test]
fn whatever_it_is_it_gets_to_one_who_stands() {
    let (ground, mut draw) = (ground(false), Draw(74));
    let (mut struck, mut past) = (0, 0);
    while struck < 300 {
        let Some((mut w, n)) = drawn(&ground, &mut draw) else {
            continue;
        };
        if !n.stops && n.passes {
            past += 1;
            continue;
        }
        let me = Cell::new(12, 8).center();
        let it = Pos {
            x: me.x + n.sight * 7 / 10,
            y: me.y + draw.from(-600, 600),
        };
        if apart(me, it) > n.territory {
            continue;
        }
        put(&mut w, me, it);
        let reached = |events: &[Event]| {
            let felt = cue(events, 0, Cue::Hurt);
            felt || cue(events, 0, Cue::Block)
        };
        assert!((0..1500).any(|_| reached(&tick(&mut w))), "{n:?}");
        struck += 1;
    }
    println!("struck {struck}, left out {past}");
}

/// Walking straight at one that is busy: it stands in the way at its own width, or not at all.
#[test]
fn whatever_it_is_it_stops_the_traveller_or_lets_them_through() {
    let (ground, mut draw) = (ground(false), Draw(265));
    let (mut stopped, mut passed) = (0, 0);
    while stopped < 100 || passed < 100 {
        let Some((mut w, n)) = drawn(&ground, &mut draw) else {
            continue;
        };
        let (from, it) = (Cell::new(9, 8).center(), Cell::new(12, 8).center());
        let foe = put(&mut w, from, it);
        // Off its guard for as long as the walk takes.
        let until = w.tick + 300;
        w.individuals.fighter_mut(foe).ready = until;
        w.apply(Command::SetMove(MoveIntent::new(1000, 0))).unwrap();
        for _ in 0..200 {
            tick(&mut w);
        }
        let (now, held) = (w.position(w.control.0), n.walk + BODY_RADIUS_UNITS);
        assert_eq!(w.position(foe), it);
        if n.stops {
            assert!((held..held + 3).contains(&(it.x - now.x)), "{n:?}: {now:?}");
            stopped += 1;
        } else {
            assert!(now.x > it.x + held, "{n:?}: {now:?}");
            passed += 1;
        }
    }
}

/// What a body's size adds to a blow is its own extra width and no more, for any shape.
#[test]
fn whatever_strikes_a_wider_body_is_struck_from_as_much_farther_off() {
    let mut draw = Draw(120);
    let (mut struck, mut spared) = (0, 0);
    for _ in 0..20_000 {
        let reach = draw.from(300, 1700);
        let far = draw.from(2, reach);
        let near_half = draw.from(1, reach);
        let contact = Contact {
            near: draw.from(1, far - 1),
            near_half,
            far,
            far_half: draw.from(1, near_half),
        };
        let shape = Shape {
            reach,
            contact: draw.coin().then_some(contact),
        };
        assert_eq!(shape.against(BODY_RADIUS_UNITS), shape);
        let radius = draw.from(1, 1023);
        let (one, wider) = (shape.against(radius), shape.against(radius + 1));
        let origin = Pos { x: 0, y: 0 };
        let aim = MoveIntent::new(draw.from(-1000, 1000).into(), draw.from(-1000, 1000).into());
        let to = Pos {
            x: draw.from(-2000, 2000),
            y: draw.from(-2000, 2000),
        };
        let lands = one.lands(origin, aim, to);
        assert!(
            !lands || wider.lands(origin, aim, to),
            "{shape:?} {radius} {to:?}"
        );
        assert!(!lands || apart(origin, to) <= (reach + radius - BODY_RADIUS_UNITS).max(0));
        if shape.contact.is_none() {
            assert_eq!(
                lands,
                within(origin, to, (reach + radius - BODY_RADIUS_UNITS).max(0))
            );
        }
        *if lands { &mut struck } else { &mut spared } += 1;
        // Straight ahead, where the two widths hold.
        let Some(contact) = shape.contact else {
            continue;
        };
        for (ahead, half) in [
            (draw.from(1, contact.near), contact.near_half),
            (draw.from(far, reach), contact.far_half),
        ] {
            let half = (half + radius - BODY_RADIUS_UNITS).max(0);
            for (x, inside) in [(half, true), (half + 1, false)] {
                let to = Pos { x, y: ahead };
                let reached = within(origin, to, (reach + radius - BODY_RADIUS_UNITS).max(0));
                let lands = one.lands(origin, MoveIntent::new(0, 1000), to);
                assert_eq!(lands, inside && reached, "{shape:?} {radius} {to:?}");
            }
        }
    }
    assert!(struck > 1000 && spared > 1000, "{struck} {spared}");
}
