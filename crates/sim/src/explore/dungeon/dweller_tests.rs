//! Who else lives below, in the game a player starts: met on the way to the ring, unseen and
//! unheard until then, and in the journey for good from its first tick.
use super::*;
use crate::explore::Dungeons;
use crate::explore::items::shipped::edited;
use crate::explore::motion::BODY_RADIUS_UNITS;
use crate::explore::{Cue, EntranceKind, SiteRole};

const BAT: &str = "cave_bat";

fn is_bat(kind: &CombatantKind) -> bool {
    *kind == CombatantKind::Creature(BAT.into())
}

/// How many bats the definition has wait together below an entrance of `kind`.
fn colony(content: &Content, kind: EntranceKind) -> usize {
    let places = content.dwellers().places.by_name().into_iter();
    let (_, own) = { places }
        .find(|(name, _)| *name == dungeon::kind_name(kind))
        .unwrap();
    let bats = own.iter().filter(|own| own.enemy.as_str() == BAT);
    bats.map(|own| own.count.get() as usize).sum()
}

fn kind_of(w: &World, plane: Plane) -> EntranceKind {
    match w.area.role(plane.exit(&w.area).unwrap().id) {
        Some(SiteRole::Entrance(kind)) => kind,
        role => panic!("{role:?}"),
    }
}

/// `content` with nobody below but the posted creatures.
fn nobody() -> Content {
    let none =
        json!({"abandoned_mine": [], "crypt": [], "rock_cave": [], "ruins": [], "watchtower": []});
    let change = Change::new(Kind::Dwellers, None, "/places", none);
    OWN.with(&[change]).unwrap()
}

/// The first entrance with a bat below, by place order.
fn den(w: &World) -> (Plane, Pos) {
    let mut gates = gates(w).into_iter();
    gates
        .find(|&(plane, _)| !fighters_on(w, plane).is_empty())
        .unwrap()
}

/// Down the stairs, with the sword and the armour of the departure on.
fn descend(w: &mut World, gate: Pos) {
    for key in ["sword", "scale_armor"] {
        let piece = take(w, key);
        w.bag_action(crate::explore::BagAction::Equip(piece))
            .unwrap();
    }
    stand_at(w, gate);
    w.apply(Command::UseStairs).unwrap();
}

fn short_way(w: &World, plane: Plane) -> Vec<Cell> {
    let area = plane.area(&w.area).unwrap();
    let relic = plane.layout(&w.area).unwrap().relic;
    route(area, area.start(), relic, |_| false).unwrap()
}

/// The way to the bat's room from the arrival.
fn way_to_the_bat(w: &World, plane: Plane) -> Vec<Cell> {
    let area = plane.area(&w.area).unwrap();
    let watches = watches(w, plane, &OWN);
    route(area, area.start(), watches[0].0.cell(), |_| false).unwrap()
}

/// Holds the key for the next step of `way`.
fn walk_on(w: &mut World, way: &[Cell]) {
    let here = w.observe().player.position;
    let i = way.iter().position(|&c| c == here.cell()).unwrap_or(0);
    let next = way[(i + 1).min(way.len() - 1)].center();
    let step = MoveIntent::new(i64::from(next.x - here.x), i64::from(next.y - here.y));
    w.apply(Command::SetMove(step)).unwrap();
}

/// One look at the screen and what a plain player does about it: on along `way` until a bat stirs,
/// then stand and, where `strikes`, strike whenever it is in reach, and on again once none is left.
fn play_on(w: &mut World, way: &[Cell], strikes: bool, ticks: u64) -> Vec<Event> {
    match bat(w).filter(|bat| !matches!(bat.phase, Phase::Idle | Phase::Fallen)) {
        None => walk_on(w, way),
        Some(bat) => {
            w.apply(Command::Stop).unwrap();
            let id = ObservedId(bat.observed_id.try_into().unwrap());
            if strikes && w.query(Query::Attack(id)).is_ok() {
                w.apply(Command::Attack(id)).unwrap();
            }
        }
    }
    w.advance(ticks * TICK_MICROS)
}

/// The nearest bat in sight that still stands, or a felled one where none does.
fn bat(w: &World) -> Option<crate::explore::CombatantView> {
    let here = w.observe().player.position;
    let rows = w.objects().combatants.into_iter();
    rows.filter(|c| is_bat(&c.kind)).min_by_key(|c| {
        let (x, y) = (c.position.x - here.x, c.position.y - here.y);
        let away = i64::from(x).pow(2) + i64::from(y).pow(2);
        (c.phase == Phase::Fallen, away)
    })
}

/// Where the rule finds room, checked against the floor alone: out of sight of the whole landing
/// room, with only the floor's own dwellers and a way to the ring that nobody notices.
#[test]
fn a_bat_waits_unseen_beyond_the_landing_wherever_the_floor_leaves_a_way_past() {
    let mut told = BTreeMap::new();
    for seed in 0..12 {
        let w = expedition(seed);
        for (plane, _) in gates(&w) {
            let kind = kind_of(&w, plane);
            let watches = watches(&w, plane, &OWN);
            let (area, layout) = (plane.area(&w.area).unwrap(), plane.layout(&w.area).unwrap());
            let at = format!("{seed} {plane:?} {kind:?}");
            let foes = fighters_on(&w, plane);
            let bats: Vec<_> = foes
                .iter()
                .copied()
                .filter(|&(id, _)| is_bat(w.individuals.fighter(id).unwrap().state().law.kind()))
                .collect();
            assert_eq!(bats.len(), foes.len(), "{at}: unexpected non-dweller below");
            let row: &mut [usize; 3] = told.entry(format!("{kind:?}")).or_default();
            row[0] += 1;
            assert!(quiet_way(&w, plane, &OWN).is_some(), "{at}");
            if bats.is_empty() {
                assert!(watches.is_empty(), "{at}");
                continue;
            }
            assert_eq!(watches.len(), 1, "{at}");
            row[1] += 1;
            assert_eq!(bats.len(), colony(&OWN, kind), "{at}");
            let (home, _far) = watches[0];
            for (i, &(_, bat)) in bats.iter().enumerate() {
                assert!(within(bat, home, UNITS_PER_TILE), "{at}");
                let apart = |&(_, other): &(_, Pos)| !within(bat, other, 2 * BODY_RADIUS_UNITS);
                assert!(bats[..i].iter().all(apart), "{at}");
            }
            assert_ne!(kind, EntranceKind::Watchtower, "{at}");
            assert_ne!(home.cell(), layout.relic, "{at}");
            let landing = &layout.rooms[layout.landing];
            for y in landing.origin.y..landing.origin.y + landing.size.y {
                for x in landing.origin.x..landing.origin.x + landing.size.x {
                    let c = Cell::new(x, y);
                    let sees = |to| clear_segment(c.center(), to, |c| area.opaque(c));
                    let seen = area.walkable(c) && bats.iter().any(|&(_, bat)| sees(bat));
                    assert!(!seen, "{at}: seen from {c:?}");
                }
            }
            let short = short_way(&w, plane);
            row[2] += usize::from(short.iter().any(|&c| notices(area, watches[0], c)));
        }
    }
    println!(
        "by kind of entrance: floors, with a bat, whose shortest way to the ring the bat \
         watches: {told:?}"
    );
    let bats: usize = told.values().map(|row| row[1]).sum();
    let places: usize = told
        .iter()
        .filter(|(kind, _)| *kind != "Watchtower")
        .map(|(_, row)| row[0])
        .sum();
    assert!(bats * 10 >= places * 9, "{told:?}");
}

/// Across generated regions, every creature underground belongs to that place's shipped dwellers,
/// appears in the stated count within the place's limit, stands on a free cell without overlap,
/// stays unseen from the entry stairs, and leaves a quiet way past; meanwhile the surface keeps
/// only its posted creature clear of the start, roads and town doors.
#[test]
fn every_underground_creature_is_a_stated_dweller_within_limits_and_unseen_from_stairs() {
    use crate::explore::definitions::place::Kind as PlaceKind;
    let dungeons = Dungeons::built_in();
    let dweller_map: BTreeMap<&str, BTreeMap<&str, usize>> = CONTENT
        .dwellers()
        .places
        .by_name()
        .into_iter()
        .map(|(place, list)| {
            let mut counts = BTreeMap::new();
            for d in list {
                *counts.entry(d.enemy.as_str()).or_default() += d.count.get() as usize;
            }
            (place, counts)
        })
        .collect();
    let posted_id = COMBAT
        .lines()
        .find_map(|line| line.strip_prefix("posting\t"))
        .and_then(|rest| rest.split('\t').next())
        .expect("posting row");
    let mut checked_floors = BTreeMap::<&str, usize>::new();
    for seed in 0..30u64 {
        let w = begin(seed, &CONTENT, COMBAT, dungeons);
        // Surface: only the posted creature, never underground dwellers.
        let surface_foes = fighters_on(&w, Plane::default());
        assert_eq!(surface_foes.len(), 1, "seed {seed}: surface count");
        let (sid, sat) = surface_foes[0];
        assert_eq!(
            w.individuals.fighter(sid).unwrap().state().law.kind(),
            &CombatantKind::Creature(posted_id.into()),
            "seed {seed}: surface creature kind"
        );
        let sight = detection(
            &CONTENT,
            w.individuals.fighter(sid).unwrap().state().law.kind(),
        );
        assert!(!within(w.area.start().center(), sat, sight), "seed {seed}");
        // Underground: group floors by entrance so multi-floor crypts are checked whole.
        let mut by_entrance: BTreeMap<u32, Vec<Plane>> = BTreeMap::new();
        for (plane, _) in dungeon::floors(&w.area) {
            by_entrance.entry(plane.region).or_default().push(plane);
        }
        for floors in by_entrance.values() {
            let kind = kind_of(&w, floors[0]);
            let name = dungeon::kind_name(kind);
            let expected = &dweller_map[name];
            let limit = PlaceKind::ALL
                .into_iter()
                .find(|k| k.name() == name)
                .map(|k| dungeons.places.get(k).den.most_creatures.get() as usize);
            let mut populated_floors = 0usize;
            for &plane in floors {
                *checked_floors.entry(name).or_default() += 1;
                let area = plane.area(&w.area).unwrap();
                let foes = fighters_on(&w, plane);
                let at = format!("seed {seed} {name} {plane:?}");
                if let Some(max_c) = limit {
                    assert!(foes.len() <= max_c, "{at}: {} > limit {max_c}", foes.len());
                }
                let mut counts: BTreeMap<String, usize> = BTreeMap::new();
                let chests: std::collections::BTreeSet<Cell> = w
                    .individuals
                    .chests(plane)
                    .iter()
                    .map(|(_, p)| p.cell())
                    .collect();
                let solid = w.individuals.solid_things(plane);
                for (i, &(id, pos)) in foes.iter().enumerate() {
                    let fstate = w.individuals.fighter(id).unwrap().state();
                    let CombatantKind::Creature(cid) = fstate.law.kind() else {
                        panic!("{at}: non-creature fighter");
                    };
                    let cid: &str = cid;
                    assert!(expected.contains_key(cid), "{at}: uninvited creature {cid}");
                    *counts.entry(cid.to_string()).or_default() += 1;
                    assert!(
                        area.walkable(pos.cell()),
                        "{at}: {cid} on non-walkable {:?}",
                        pos.cell()
                    );
                    assert!(!chests.contains(&pos.cell()), "{at}: {cid} on chest");
                    assert!(!solid.contains(&pos.cell()), "{at}: {cid} on solid thing");
                    for &(_, other) in &foes[..i] {
                        assert!(
                            !within(pos, other, 2 * BODY_RADIUS_UNITS),
                            "{at}: overlapping creatures {pos:?} and {other:?}"
                        );
                    }
                    let csight = detection(
                        &CONTENT,
                        w.individuals.fighter(id).unwrap().state().law.kind(),
                    );
                    // One given as an entry of its own keeps ground of its own.
                    let alone = CONTENT.dwellers().places.by_name();
                    let mut alone = alone.into_iter().filter(|(place, _)| *place == name);
                    let alone = alone.any(|(_, list)| {
                        let mut own = list.iter().filter(|d| d.enemy.as_str() == cid);
                        own.all(|d| d.count.get() == 1)
                    });
                    for &(other, there) in foes[..i].iter().filter(|_| alone) {
                        let law = &w.individuals.fighter(other).unwrap().state().law;
                        assert!(
                            law.kind() != fstate.law.kind() || !within(pos, there, 2 * csight),
                            "{at}: {cid} not alone"
                        );
                    }
                    let stair = area.start().center();
                    assert!(
                        !within(stair, pos, csight),
                        "{at}: {cid} notices entry stairs"
                    );
                    assert!(
                        !clear_segment(stair, pos, |c| area.opaque(c)),
                        "{at}: {cid} in line of sight of entry stairs"
                    );
                }
                let expected_owned: BTreeMap<String, usize> = expected
                    .iter()
                    .map(|(k, &v)| ((*k).to_owned(), v))
                    .collect();
                if plane.lived(&w.area).is_some() {
                    // Multi-floor places hold a full den on at least half their floors.
                    if !foes.is_empty() {
                        assert_eq!(counts, expected_owned, "{at}");
                        populated_floors += 1;
                    }
                } else {
                    assert_eq!(counts, expected_owned, "{at}");
                    if !foes.is_empty() {
                        populated_floors += 1;
                    }
                    assert!(
                        quiet_way(&w, plane, &CONTENT).is_some(),
                        "{at}: no quiet way"
                    );
                }
            }
            if !expected.is_empty() && floors[0].lived(&w.area).is_some() {
                assert!(
                    populated_floors >= floors.len().div_ceil(2),
                    "seed {seed} {name}: only {populated_floors}/{} floors had dens",
                    floors.len()
                );
            }
        }
    }
    println!("verified underground floors across 30 regions: {checked_floors:?}");
    for kind in ["abandoned_mine", "crypt", "ruins", "watchtower"] {
        assert!(
            checked_floors.get(kind).copied().unwrap_or(0) >= 10,
            "too few {kind}"
        );
    }
}

/// The unit's promise (#60 D and G, #74): in the game as it starts, on its own region, whoever
/// goes in for the ring fights creatures other than the beetle, which come together and strike in
/// their own way, and all of them can be fought and felled. Here by bats too weak to win.
#[test]
fn an_ordinary_expedition_meets_and_fights_the_bats() {
    let weak = [("/hp_points", 1), ("/attack/power_points", 1)];
    fight_the_bats(&edited(&OWN, Kind::Enemy, Some(BAT), weak));
}

#[test]
#[ignore = "balance: the traveller is left standing by the first bats on the way to a ring"]
fn the_first_bats_can_be_beaten() {
    let w = fight_the_bats(&CONTENT);
    let (left, most) = w.objects().combatants[0].health.unwrap();
    println!("{left} of {most} health left");
    assert!(left > 0);
}

#[test]
#[ignore = "balance: 0 bats in a mine (slime+spider), 4 in ruins, 5 in a crypt and none in a tower (the owner, #423)"]
fn as_many_bats_wait_below_as_agreed() {
    use EntranceKind::{AbandonedMine, Crypt, Ruins, Watchtower};
    let bats = [AbandonedMine, Ruins, Crypt, Watchtower];
    let bats = bats.map(|kind| colony(&CONTENT, kind));
    println!("bats in a mine, in ruins, in a crypt, in a tower: {bats:?}");
    assert_eq!(bats, [0, 4, 5, 0]);
}

fn fight_the_bats(content: &Content) -> World {
    let mut w = begin(7, content, COMBAT, Dungeons::built_in());
    let (plane, gate) = den(&w);
    descend(&mut w, gate);
    assert!(bat(&w).is_none(), "told on arrival");
    let home = fighters_on(&w, plane)[0].1;
    let way = way_to_the_bat(&w, plane);
    let mut events = Vec::new();
    while bat(&w).is_none_or(|b| b.phase != Phase::Windup) {
        events.extend(play_on(&mut w, &way, false, 1));
        assert!(w.observe().tick < 5_000, "never challenged");
    }
    let raised = bat(&w).unwrap();
    assert_ne!(raised.position, home, "it came out to meet the traveller");
    let mut enemies = content.enemies().iter();
    let record = enemies.find(|enemy| enemy.id.as_str() == BAT).unwrap();
    let windup = raised.phase_end_tick - raised.phase_start_tick;
    assert_eq!(windup, u64::from(record.attack.windup_ticks.get()));
    assert!(raised.tell.is_some() && raised.armor.is_empty());
    let felled = |w: &World| {
        let rows = w.objects().combatants.into_iter();
        rows.filter(|c| is_bat(&c.kind) && c.phase == Phase::Fallen)
            .count()
    };
    let colony = colony(content, kind_of(&w, plane));
    // They bite before the traveller answers.
    for i in 0..20 * TICKS_PER_SECOND {
        events.extend(play_on(&mut w, &way, i > 60, 1));
        if felled(&w) == colony {
            break;
        }
    }
    let heard = |who: u32, what: Cue| {
        events.iter().any(|e| {
            matches!(e, Event::Combat { observed_id, cue, .. } if (*observed_id, *cue) == (who, what))
        })
    };
    assert!(heard(raised.observed_id, Cue::Swing) && heard(raised.observed_id, Cue::Fall));
    assert_eq!(felled(&w), colony);
    w.audit().unwrap();
    w
}

/// Two games that differ by the bats alone are one game to a traveller who never meets one: the
/// same screen, the same sounds and the same answers, on the surface, on arrival and all the way
/// to the ring and back past the bat's own watch.
#[test]
fn a_bat_out_of_sight_changes_nothing_a_player_can_tell() {
    let (plane, gate) = den(&expedition(7));
    let mut with = expedition(7);
    let mut without = begin(7, &nobody(), COMBAT, Dungeons::built_in());
    assert_eq!(fighters_on(&without, plane).len(), 0);
    let same = |a: &World, b: &World| {
        assert_eq!(a.observe(), b.observe());
        assert_eq!(a.objects(), b.objects());
        assert_eq!(a.land_since(0), b.land_since(0));
        assert_eq!(a.vitals(), b.vitals());
        for id in 1..64 {
            let id = ObservedId(id.try_into().unwrap());
            assert_eq!(a.query(Query::Attack(id)), b.query(Query::Attack(id)));
        }
        assert_eq!(a.query(Query::UseStairs), b.query(Query::UseStairs));
    };
    same(&with, &without);
    let way = quiet_way(&with, plane, &OWN).unwrap();
    for w in [&mut with, &mut without] {
        descend(w, gate);
    }
    same(&with, &without);
    let back: Vec<_> = way.iter().rev().copied().collect();
    for path in [&way, &back] {
        for leg in 1..path.len() {
            let step = &path[leg - 1..=leg];
            assert_eq!(follow(&mut with, step), follow(&mut without, step));
            assert!(bat(&with).is_none());
            same(&with, &without);
        }
        with.apply(Command::Stop).unwrap();
        without.apply(Command::Stop).unwrap();
    }
}

/// `dwellers.json` is read as a journey begins and never again. Saved before anyone went below
/// and opened under another one, with no bats or with swarms, the journey finds on the floors
/// what the unbroken one finds, through the fight and on a second visit.
#[test]
fn a_journey_keeps_its_own_dwellers_whatever_the_file_says_later() {
    let swarm = json!([{"enemy": BAT, "count": 8}]);
    let swarms = json!({"abandoned_mine": swarm, "crypt": [], "rock_cave": [], "ruins": swarm, "watchtower": swarm});
    let swarms = OWN
        .with(&[Change::new(Kind::Dwellers, None, "/places", swarms)])
        .unwrap();
    let (plane, gate) = den(&expedition(7));
    let dir = tempfile::tempdir().unwrap();
    for (i, content) in [nobody(), swarms].iter().enumerate() {
        let now = Definitions {
            content: Some(content),
            ..*DEFINITIONS
        };
        let path = dir.path().join(format!("journey{i}"));
        let mut uncut = expedition(7);
        uncut.save_with(&path, *DEFINITIONS).unwrap();
        let mut cut = World::resume_with(&path, now).unwrap();
        // The file does say otherwise.
        let other = begin(7, content, COMBAT, Dungeons::built_in());
        assert_ne!(
            fighters_on(&other, plane).len(),
            fighters_on(&uncut, plane).len()
        );
        let (mut met, mut looks) = (0, 0);
        let mut both = |act: &dyn Fn(&mut World) -> Vec<Event>| {
            let told = act(&mut uncut);
            assert_eq!(act(&mut cut), told);
            assert_eq!(cut.observe(), uncut.observe());
            assert_eq!(cut.objects(), uncut.objects());
            assert_eq!(cut.land_since(0), uncut.land_since(0));
            met += usize::from(bat(&uncut).is_some());
            // Its own record, opened again under the other file.
            looks += 1;
            if looks % 25 == 1 {
                cut.save_with(&path, now).unwrap();
                cut = World::resume_with(&path, now).unwrap();
            }
        };
        both(&|w| {
            descend(w, gate);
            Vec::new()
        });
        let way = way_to_the_bat(&expedition(7), plane);
        for _ in 0..500 {
            both(&|w| play_on(w, &way, true, 8));
        }
        assert!(met > 0, "never met");
        println!("{i}: met on {met} of {looks} looks");
    }
}

/// The whole fight cut by a file every few ticks reports what the unbroken one does: its approach,
/// its raised blow, the strike, its recovery and its fall.
#[test]
fn a_fight_with_a_bat_through_files_is_the_fight_without_them() {
    let (plane, gate) = den(&expedition(7));
    let mut t = Twice::new(7);
    t.play(|w| descend(w, gate));
    let way = way_to_the_bat(&t.uncut, plane);
    // Up to where it is in sight there is nothing to interrupt.
    while bat(&t.uncut).is_none_or(|b| b.phase == Phase::Idle) {
        t.play(|w| play_on(w, &way, false, 1));
    }
    let mut phases = std::collections::BTreeSet::new();
    for i in 0..400 {
        // It is let strike once, however long it takes to come.
        let strikes = phases.contains("Recover");
        t.play(|w| play_on(w, &way, strikes, 1));
        if i % 5 == 0 {
            t.reopen();
        }
        phases.extend(bat(&t.uncut).map(|b| format!("{:?}", b.phase)));
        if phases.contains("Fallen") {
            break;
        }
    }
    for phase in ["Move", "Windup", "Strike", "Recover", "Fallen"] {
        assert!(phases.contains(phase), "{phase}: {phases:?}");
    }
    println!("phases through {} files: {phases:?}", t.files);
}

/// Whoever chased the traveller to the stairs does not lie in wait there: each goes back to its own
/// seat while nobody is on the floor, and the floor then rests as if nobody had come.
#[test]
fn a_den_left_behind_is_back_on_its_seats() {
    let (mut dens, mut stirred) = (0, 0);
    for seed in 0..12 {
        let mut w = expedition(seed);
        let floors: Vec<_> = dungeon::floors(&w.area).map(|(plane, _)| plane).collect();
        let den = |&plane: &Plane| fighters_on(&w, plane).len() > 3;
        let Some(plane) = floors.into_iter().find(den) else {
            continue;
        };
        dens += 1;
        let seats = fighters_on(&w, plane);
        let distinct: std::collections::BTreeSet<_> = seats.iter().map(|&(_, at)| at).collect();
        assert_eq!(distinct.len(), seats.len());
        let (last, _) = *seats.last().unwrap();
        let home = w.individuals.drive(last).unwrap().home().unwrap();
        let up = w.observe().player.position;
        stand_on(&mut w, plane, home);
        w.advance(96 * TICK_MICROS);
        assert!(!w.fallen(), "{seed}");
        stand_on(&mut w, Plane::default(), up);
        let away = fighters_on(&w, plane);
        stirred += away.iter().zip(&seats).filter(|(a, b)| a != b).count();
        for _ in 0..40 {
            w.advance(64 * TICK_MICROS);
        }
        assert_eq!(fighters_on(&w, plane), seats, "{seed}");
        for (id, seat) in seats {
            let (own, attention) = w.individuals.dwells(id).unwrap();
            assert_eq!(own, seat);
            assert!(attention.rests(seat, own), "{seed}");
        }
    }
    assert!(dens >= 4 && stirred >= 8, "{dens} dens, {stirred} stirred");
}

/// How far somebody goes from its seat decides nothing about where anybody, or anything, is put.
#[test]
fn a_wider_territory_moves_nobody() {
    let with = |units: i32| {
        let of = |id| Change::new(Kind::Enemy, Some(id), "/pursuit/territory_units", units);
        OWN.with(&[of("iron_beetle"), of(BAT)]).unwrap()
    };
    let contents = [1000, 4096, 20_000].map(with);
    for seed in 0..3 {
        let [first, others @ ..] = contents.each_ref().map(|content| {
            let w = begin(seed, content, COMBAT, Dungeons::built_in());
            let foes = w.individuals.driven().into_iter();
            let foes: Vec<_> = foes
                .map(|(id, drive)| {
                    let at = w.individuals.read_character(id, |p, _, _| p);
                    (id, w.individuals.plane(id), at, drive.watch())
                })
                .collect();
            let planes: std::collections::BTreeSet<_> = foes.iter().map(|foe| foe.1).collect();
            let chests: Vec<_> = planes
                .into_iter()
                .map(|plane| w.individuals.chests(plane).to_vec())
                .collect();
            assert!(chests.iter().flatten().count() > 0);
            (foes, chests, w.chest_contents(), w.area)
        });
        assert!(first.0.len() > 10);
        assert!(others.iter().all(|other| *other == first), "{seed}");
    }
}
