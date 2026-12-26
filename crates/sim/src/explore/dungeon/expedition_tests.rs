//! The game a player starts, on its generated floors: real spawns, real
//! definitions and real walking, for several worlds and every entrance.
use super::*;
use crate::explore::definitions::{Value, json, place::Places};
use crate::explore::dungeon;
use crate::explore::spatial::{Plane, clear_segment, within};
use crate::explore::{
    Change, Content, Kind, SiteRole,
    items::shipped::{CLAD, CONTENT, OWN},
};
use crate::explore::{
    CombatantKind, ObservedId, Phase, Query, RegionInput, TICK_MICROS, TICKS_PER_SECOND,
    identity::PersistentId,
};
use crate::explore::{Dungeons, Given, UnderWay};
use std::collections::{BTreeMap, VecDeque};
use std::sync::LazyLock;

#[path = "chest_tests.rs"]
mod chests;
#[path = "crypt_tests.rs"]
mod crypts;
#[path = "dweller_tests.rs"]
mod dwellers;

const APPRAISAL: &str = include_str!("../../../../../content/knowledge/appraisal.tsv");
const COMBAT: &str = include_str!("../../../../../client/combat.tsv");
const VITALS: &str = include_str!("../../../../../content/vitals/metabolism.tsv");
const RING: &str = "silver_ring";

static DEFINITIONS: LazyLock<Definitions> = LazyLock::new(|| Definitions {
    content: Some(&OWN),
    appraisal: Some(APPRAISAL),
    combat: Some(COMBAT),
    vitals: Some(VITALS),
    dungeons: Some(Dungeons::built_in()),
});

fn begin(seed: u64, content: &Content, combat: &str, dungeons: Dungeons) -> World {
    let region = RegionInput::from_seed(seed, SurfaceTuning::STANDARD);
    World::expedition(seed, &region, content, APPRAISAL, combat, VITALS, dungeons).unwrap()
}

fn expedition(seed: u64) -> World {
    begin(seed, &OWN, COMBAT, Dungeons::built_in())
}

/// How far the kind notices.
fn detection(content: &Content, kind: &CombatantKind) -> i32 {
    let CombatantKind::Creature(id) = kind else {
        panic!("the traveller")
    };
    let mut enemies = content.enemies().iter();
    let enemy = enemies.find(|e| e.id.as_str() == &**id).unwrap();
    enemy.pursuit.sight_units.get() as i32
}

/// Where each creature of the floor waits and how far it notices, the posted one first.
fn watches(w: &World, plane: Plane, content: &Content) -> Vec<(Pos, i32)> {
    let foes = fighters_on(w, plane).into_iter();
    let mut watches: Vec<_> = foes
        .map(|(id, _)| {
            let state = w.individuals.fighter(id).unwrap().state();
            let (home, _) = w.individuals.drive(id).unwrap().watch().unwrap();
            (home, detection(content, state.law.kind()))
        })
        .collect();
    // Those who wait together keep the same ground.
    watches.dedup();
    watches
}

/// The entrances with one floor of rooms below. The crypt is dug with room for everybody and has
/// tests of its own.
fn gates(w: &World) -> Vec<(Plane, Pos)> {
    let mut gates = entrances(w);
    gates.retain(|(plane, _)| plane.layout(&w.area).is_some());
    gates
}

fn entrances(w: &World) -> Vec<(Plane, Pos)> {
    w.area
        .places()
        .iter()
        .filter(|p| matches!(w.area.role(p.id), Some(SiteRole::Entrance(_))))
        .map(|p| (Plane::below(p.id), p.position))
        .collect()
}

fn fighters_on(w: &World, plane: Plane) -> Vec<(PersistentId, Pos)> {
    w.individuals
        .creatures()
        .into_iter()
        .filter(|&id| w.individuals.plane(id) == plane)
        .map(|id| (id, w.individuals.read_character(id, |p, _, _| p)))
        .collect()
}

/// Every ring in the world, on a floor or carried.
fn rings(w: &World) -> Vec<(Option<Plane>, Option<Pos>)> {
    let ring = crate::explore::content::catalog(&OWN).find(RING).unwrap();
    w.individuals
        .projection()
        .1
        .filter(|(_, c)| c.item.as_ref() == Some(&ring))
        .map(|(_, c)| (c.plane, c.position))
        .collect()
}

/// Fewest steps from `from` to `to` over floor that is not `shut`.
fn route(area: &Area, from: Cell, to: Cell, shut: impl Fn(Cell) -> bool) -> Option<Vec<Cell>> {
    let mut back = BTreeMap::from([(from, from)]);
    let mut queue = VecDeque::from([from]);
    while let Some(c) = queue.pop_front() {
        if c == to {
            let mut path = vec![to];
            while *path.last().unwrap() != from {
                path.push(back[path.last().unwrap()]);
            }
            path.reverse();
            return Some(path);
        }
        for (x, y) in [(1, 0), (0, 1), (-1, 0), (0, -1)] {
            let next = Cell::new(c.x + x, c.y + y);
            if area.walkable(next) && !shut(next) && !back.contains_key(&next) {
                back.insert(next, c);
                queue.push_back(next);
            }
        }
    }
    None
}

/// Whether a creature waiting at `home` and noticing within `sight` may notice a body on `c`.
fn notices(area: &Area, (home, sight): (Pos, i32), c: Cell) -> bool {
    // Half a tile for a body that is not on the cell's centre.
    within(home, c.center(), sight + UNITS_PER_TILE / 2)
        && clear_segment(home, c.center(), |c| area.opaque(c))
}

/// The way to the ring that nobody who waits on the floor ever notices.
fn quiet_way(w: &World, plane: Plane, content: &Content) -> Option<Vec<Cell>> {
    let area = plane.area(&w.area).unwrap();
    let relic = plane.layout(&w.area).unwrap().relic;
    let watches = watches(w, plane, content);
    let noticed = |c: Cell| watches.iter().any(|&watch| notices(area, watch, c));
    route(area, area.start(), relic, noticed)
}

/// Stand at a gate as if walked to. The walk itself is covered by the
/// default journey; other entrances lie hundreds of tiles away.
fn stand_at(w: &mut World, gate: Pos) {
    stand_on(w, Plane::default(), gate);
}

fn stand_on(w: &mut World, plane: Plane, at: Pos) {
    let (area, tick, tuning) = (plane.area(&w.area).unwrap(), w.tick, w.tuning);
    w.individuals
        .change_plane(w.control.0, plane, at, |from, knowledge| {
            if from != plane {
                knowledge.change_plane(from, plane, area, tuning);
            }
            knowledge.perceive(area, at.cell(), tick);
        });
    w.refresh_objects();
}

/// Walk cell by cell, one order per straight leg, and report every event.
fn follow(w: &mut World, path: &[Cell]) -> Vec<Event> {
    let mut events = Vec::new();
    for (i, &cell) in path.iter().enumerate().skip(1) {
        let turns = path.get(i + 1).is_none_or(|next| {
            let before = path[i - 1];
            (next.x - cell.x, next.y - cell.y) != (cell.x - before.x, cell.y - before.y)
        });
        if !turns {
            continue;
        }
        w.apply(Command::MoveTo(cell.center())).unwrap();
        for _ in 0..60 * TICKS_PER_SECOND {
            events.extend(w.advance(TICK_MICROS));
            if w.observe().player.destination.is_none() {
                break;
            }
        }
        assert_eq!(w.observe().player.position, cell.center());
    }
    events
}

/// The save tells the whole journey, so nothing but the seed is left of how it was chosen.
#[test]
fn a_journey_with_every_dungeon_is_the_one_its_own_seed_begins() {
    let bytes = |w: &World| postcard::to_allocvec(&w.save_state()).unwrap();
    let start = |seed| {
        let dungeons = Dungeons::built_in();
        let given = Given::at_midnight(&OWN, APPRAISAL, COMBAT, VITALS, dungeons);
        UnderWay::with_every_dungeon(seed, SurfaceTuning::STANDARD, &given)
            .and_then(UnderWay::arrive)
            .unwrap()
    };
    // The third land has no river. Named, it stays the third.
    let named = expedition(3);
    assert_eq!((named.seed(), entrances(&named).len()), (3, 2));
    let found = start(3);
    assert_eq!((found.seed(), entrances(&found).len()), (4, 4));
    assert!(bytes(&found) == bytes(&expedition(4)));
}

fn fighting(events: &[Event]) -> bool {
    events.iter().any(|e| matches!(e, Event::Combat { .. }))
}

#[test]
fn every_entrance_keeps_one_ring_out_of_sight_and_a_way_past_its_dwellers() {
    let (mut floors, mut lands) = (0, std::collections::BTreeSet::new());
    let (mut straight, mut round, mut guarded) = (0, 0, 0);
    for seed in 0..12 {
        let w = expedition(seed);
        let gates = gates(&w);
        assert_eq!(rings(&w).len(), entrances(&w).len(), "{seed}");
        for (plane, _) in gates {
            let area = plane.area(&w.area).unwrap();
            let layout = plane.layout(&w.area).unwrap();
            assert!(rings(&w).contains(&(Some(plane), Some(layout.relic.center()))));
            let stair = area.start().center();
            for (home, sight) in watches(&w, plane, &OWN) {
                assert!(!within(stair, home, sight), "{seed} {plane:?}");
                assert!(
                    !clear_segment(stair, home, |c| area.opaque(c)),
                    "{seed} {plane:?}"
                );
            }
            let way = quiet_way(&w, plane, &OWN).unwrap_or_else(|| panic!("{seed} {plane:?}"));
            let short = route(area, area.start(), layout.relic, |_| false).unwrap();
            straight += short.len() - 1;
            round += way.len() - 1;
            guarded += usize::from(way.len() > short.len());
            assert!(lands.insert(format!("{area:?}")), "{seed} {plane:?}");
            floors += 1;
        }
    }
    println!(
        "expedition floors: {floors}, all different; {guarded} with a dweller on every \
         shortest way; mean steps to the ring: {} shortest, {} unnoticed",
        straight / floors,
        round / floors
    );
}

/// One journey played twice from the same start with the same commands: once
/// without a break and once through a file wherever `reopen` is called.
struct Twice {
    uncut: World,
    cut: World,
    dir: tempfile::TempDir,
    files: u32,
}

impl Twice {
    fn new(seed: u64) -> Self {
        Self {
            uncut: expedition(seed),
            cut: expedition(seed),
            dir: tempfile::tempdir().unwrap(),
            files: 0,
        }
    }

    fn play<T: PartialEq + std::fmt::Debug>(&mut self, act: impl Fn(&mut World) -> T) -> T {
        let told = act(&mut self.uncut);
        assert_eq!(told, act(&mut self.cut));
        self.same();
        told
    }

    fn same(&self) {
        let (a, b) = (&self.uncut, &self.cut);
        assert_eq!(a.observe(), b.observe());
        assert_eq!(a.objects(), b.objects());
        assert_eq!(a.land_since(0), b.land_since(0));
        assert_eq!(a.area, b.area);
        assert_eq!(a.clock, b.clock);
        assert_eq!(a.vitals(), b.vitals());
        assert_eq!(
            a.individuals.save_rows(a.control),
            b.individuals.save_rows(b.control)
        );
    }

    fn reopen(&mut self) {
        let path = self.dir.path().join("journey");
        self.cut.save_with(&path, *DEFINITIONS).unwrap();
        self.cut = World::resume_with(&path, *DEFINITIONS).unwrap();
        self.same();
        self.files += 1;
    }
}

fn take(w: &mut World, appearance: &str) -> ObservedId {
    let items = w.objects().items;
    let id = items
        .iter()
        .find(|i| i.visible && i.appearance == appearance)
        .unwrap_or_else(|| panic!("no {appearance} in sight"))
        .observed_id;
    w.apply(Command::PickUp(id)).unwrap();
    id
}

/// Walk at the creature until it raises its horn, then stand and strike back
/// until it falls.
fn fell(w: &mut World) -> Vec<Event> {
    let mut events = Vec::new();
    let foe = |w: &World| w.objects().combatants[1].clone();
    let (here, there) = (w.observe().player.position, foe(w).position);
    let ahead = MoveIntent::new(i64::from(there.x - here.x), i64::from(there.y - here.y));
    w.apply(Command::SetMove(ahead)).unwrap();
    let id = ObservedId(foe(w).observed_id.try_into().unwrap());
    for _ in 0..20 * TICKS_PER_SECOND {
        if foe(w).phase == Phase::Windup {
            w.apply(Command::Stop).unwrap();
        }
        if w.query(Query::Attack(id)).is_ok() {
            w.apply(Command::Attack(id)).unwrap();
        }
        events.extend(w.advance(TICK_MICROS));
        if foe(w).phase == Phase::Fallen {
            w.apply(Command::Stop).unwrap();
            return events;
        }
    }
    panic!("not felled: {:?}", w.objects().combatants);
}

/// Below every entrance: pass the creature unnoticed, take the ring, come
/// back and fell the creature, climb, and go down again. The file is written
/// and read on each floor and between all of these.
#[test]
fn a_trip_for_the_ring_through_files_is_the_trip_without_them() {
    let (mut trips, mut files) = (0, 0);
    for seed in [7, 8] {
        let gates = gates(&expedition(seed));
        for &(plane, gate) in &gates {
            let mut t = Twice::new(seed);
            let people = t.uncut.individuals.projection().1.count();
            t.play(|w| {
                let sword = take(w, "sword");
                w.bag_action(crate::explore::BagAction::Equip(sword))
                    .unwrap();
                stand_at(w, gate);
            });
            t.reopen();
            t.play(|w| w.apply(Command::UseStairs).unwrap());
            assert_eq!(t.cut.individuals.plane(t.cut.control.0), plane);
            // On arrival neither treasure nor any dweller is in sight of the stairs.
            let seen = t.cut.objects();
            assert!(seen.items.is_empty() && seen.combatants.len() == 1);
            t.reopen();

            let waiting = fighters_on(&t.uncut, plane);
            let way = quiet_way(&t.uncut, plane, &OWN).unwrap();
            let half = way.len() / 2;
            assert!(!fighting(&t.play(|w| follow(w, &way[..=half]))));
            t.reopen();
            assert!(
                !fighting(&t.play(|w| follow(w, &way[half..]))),
                "{seed} {plane:?}"
            );
            t.reopen();
            let ring = t.play(|w| take(w, RING));
            t.reopen();
            let back: Vec<_> = way.iter().rev().copied().collect();
            assert!(!fighting(&t.play(|w| follow(w, &back))), "{seed} {plane:?}");
            assert_eq!(fighters_on(&t.cut, plane), waiting);

            let fought = !waiting.is_empty();
            if fought {
                let area = plane.area(&t.uncut.area).unwrap();
                let to_foe = route(area, area.start(), waiting[0].1.cell(), |_| false).unwrap();
                t.play(|w| {
                    for leg in 1..to_foe.len() {
                        follow(w, &to_foe[leg - 1..=leg]);
                        if w.objects().combatants.len() > 1 {
                            w.apply(Command::Stop).unwrap();
                            break;
                        }
                    }
                });
                assert!(fighting(&t.play(fell)));
                t.reopen();
            }
            let landing = t.cut.return_stair().unwrap();
            t.play(|w| {
                if w.query(Query::UseStairs).is_err() {
                    let area = plane.area(&w.area).unwrap();
                    let here = w.observe().player.position.cell();
                    let back = route(area, here, landing.cell(), |_| false).unwrap();
                    follow(w, &back);
                }
            });
            let known = |w: &World| -> BTreeMap<_, _> {
                w.land_since(0)
                    .into_iter()
                    .map(|l| (l.cell, l.tile))
                    .collect()
            };
            let below = known(&t.cut);
            t.play(|w| w.apply(Command::UseStairs).unwrap());
            assert_eq!(t.cut.observe().player.position, gate);
            t.reopen();
            t.play(|w| w.advance(16 * TICK_MICROS));

            // Down once more: the floor as it was left, and nobody new.
            t.play(|w| w.apply(Command::UseStairs).unwrap());
            t.reopen();
            // The stairs reach a step or two; their centre may show more.
            let mut again = known(&t.cut);
            again.retain(|cell, _| below.contains_key(cell));
            assert_eq!(again, below);
            assert_eq!(fighters_on(&t.cut, plane).len(), waiting.len());
            if fought {
                let fallen = t
                    .cut
                    .individuals
                    .creatures()
                    .into_iter()
                    .filter(|&id| t.cut.individuals.plane(id) == plane)
                    .filter(|&id| t.cut.individuals.fighter(id).unwrap().state().hp == 0)
                    .count();
                assert!(fallen >= 1, "{seed} {plane:?}: felled dweller rose again");
            }
            let left = t.cut.objects().items;
            assert!(left.iter().all(|i| i.appearance != RING), "{left:?}");
            t.play(|w| w.apply(Command::UseStairs).unwrap());
            t.reopen();
            let bag = t.cut.objects().bag.items;
            assert!(bag.iter().any(|i| i.observed_id == ring));
            assert_eq!(rings(&t.cut).len(), entrances(&t.cut).len());
            assert_eq!(rings(&t.cut).iter().filter(|r| r.0.is_none()).count(), 1);
            assert_eq!(t.cut.individuals.projection().1.count(), people);
            trips += 1;
            files += t.files;
        }
    }
    println!("trips: {trips}, through {files} files, each like the same trip without them");
}

/// The traveller sees 18 tiles below ground and the walls of every floor in
/// view. A creature does not: it keeps 8 tiles and only what a line reaches,
/// also through a file.
#[test]
fn a_creature_keeps_its_own_eyes_below_ground() {
    let w = expedition(7);
    let slot = tempfile::tempdir().unwrap();
    let path = slot.path().join("journey");
    w.save_with(&path, *DEFINITIONS).unwrap();
    let reopened = World::resume_with(&path, *DEFINITIONS).unwrap();
    for (plane, _) in gates(&w) {
        let area = plane.area(&w.area).unwrap();
        for (id, home) in fighters_on(&w, plane) {
            let mut surface = Knowledge::new(area, SurfaceTuning::STANDARD);
            surface.perceive(area, home.cell(), 0);
            surface.newly_in_sight();
            for w in [&w, &reopened] {
                w.individuals.read_character(id, |_, _, eyes| {
                    assert_eq!(eyes.sight_units(), 8 * UNITS_PER_TILE);
                    assert_eq!(*eyes, surface, "{plane:?}");
                });
            }
        }
    }
}

/// Before floors had a sight of their own (#118) the traveller saw 8 tiles
/// below ground and a save recorded that. Such a journey must go on, never be
/// taken for a damaged file: the floors it has seen keep their 8 tiles, the
/// others get 18. A surface tuned to 18 gave the same radius without walls; it
/// shows them from the next look on.
#[test]
fn a_floor_recorded_with_the_sight_of_the_surface_opens_and_keeps_it() {
    for radius in [8, 18] {
        keeps_the_sight_it_was_recorded_with(radius);
    }
}

fn keeps_the_sight_it_was_recorded_with(radius: i32) {
    let sight = |w: &World| {
        let read = |_, _: &Motion, k: &Knowledge| k.sight_units() / UNITS_PER_TILE;
        w.individuals.read_character(w.control.0, read)
    };
    let mut t = Twice::new(7);
    let (old, new) = (gates(&t.cut)[0], gates(&t.cut)[1]);
    t.play(|w| {
        stand_at(w, old.1);
        let (area, tick) = (old.0.area(&w.area).unwrap(), w.tick);
        let landing = area.start().center();
        w.individuals
            .change_plane(w.control.0, old.0, landing, |from, k| {
                k.change_plane(from, old.0, area, w.tuning);
                k.see_as_on_the_surface(SurfaceTuning {
                    sight_radius: radius,
                    ..w.tuning
                });
                k.perceive(area, landing.cell(), tick);
            });
        w.refresh_objects();
    });
    assert_eq!(sight(&t.cut), radius);
    // `reopen` fails on a refused file, and saves over the one before it.
    t.reopen();
    // The build that recorded it is gone: compare with this one's journey.
    let path = t.dir.path().join("journey");
    t.uncut = World::resume_with(&path, *DEFINITIONS).unwrap();
    let way = quiet_way(&t.uncut, old.0, &OWN).unwrap();
    let half = &way[..=way.len() / 2];
    t.play(|w| follow(w, half));
    t.reopen();
    let back: Vec<_> = half.iter().rev().copied().collect();
    t.play(|w| follow(w, &back));
    t.play(|w| w.apply(Command::UseStairs).unwrap());
    t.reopen();
    t.play(|w| w.apply(Command::UseStairs).unwrap());
    assert_eq!(sight(&t.cut), radius);
    t.reopen();
    t.play(|w| w.apply(Command::UseStairs).unwrap());
    t.play(|w| stand_at(w, new.1));
    t.play(|w| w.apply(Command::UseStairs).unwrap());
    assert_eq!(sight(&t.cut), 18);
    t.reopen();
    assert_eq!(sight(&t.cut), 18);
}

/// What only starts a journey is not in its record. Tuned since, it neither refuses the record
/// nor reaches into the journey, wherever that stood: at the first tick, in a fight, or on a
/// floor below, whose creatures were placed with the rest as the journey began.
#[test]
fn a_record_goes_on_as_it_was_when_only_the_start_of_a_journey_is_tuned() {
    let always = |rank: &str| {
        let field = format!("/chances_permille/{rank}");
        Change::new(Kind::Loot, None, &field, 1000)
    };
    let ladder = |id: &str| Change::new(Kind::Loot, None, "/ladder", vec![id]);
    let tier = Change::new(Kind::Loot, None, "/circulating_tier", 5);
    let places = |all: Value, crypt: Value| json!({"abandoned_mine": all, "crypt": crypt, "rock_cave": all, "ruins": all, "watchtower": all});
    let (nobody, swarms) = (
        places(json!([]), json!([])),
        places(
            json!([{"enemy": "cave_bat", "count": 8}]),
            json!([{"enemy": "cave_bat", "count": 4}]),
        ),
    );
    let tuned = [
        vec![
            tier,
            always("low_rank"),
            always("high_rank"),
            ladder("adamantite"),
        ],
        vec![always("low_rank"), always("high_rank"), ladder("paper")],
        vec![Change::new(
            Kind::Departure,
            None,
            "/goods/0/gear/material",
            "gold",
        )],
        vec![Change::new(
            Kind::Departure,
            None,
            "/goods/5/supply/count",
            9,
        )],
        // Nobody below but the posted one, and bats everywhere, eight to a floor of rooms.
        vec![Change::new(Kind::Dwellers, None, "/places", nobody)],
        vec![Change::new(Kind::Dwellers, None, "/places", swarms)],
        vec![Change::new(
            Kind::Shopkeeper,
            None,
            "/schedule/dwell_seconds",
            9,
        )],
    ]
    .map(|changes| CLAD.with(&changes).unwrap());
    let today = Definitions {
        content: Some(&CLAD),
        ..*DEFINITIONS
    };
    let state = |w: &World| (w.observe(), w.objects(), w.individuals.save_rows(w.control));
    let toward = |w: &World| {
        let (here, foe) = (
            w.observe().player.position,
            w.objects().combatants[1].position,
        );
        MoveIntent::new(i64::from(foe.x - here.x), i64::from(foe.y - here.y))
    };
    // Whoever wears something shows what the loot decides.
    let begun = begin(7, &CLAD, COMBAT, Dungeons::built_in()).with_foe_ahead();
    // Each makes another journey of one begun today.
    for (i, content) in tuned.iter().enumerate() {
        let other = begin(7, content, COMBAT, Dungeons::built_in());
        assert!(state(&other) != state(&begun), "{i} changes nothing");
    }
    let mut fight = begun.clone();
    fight.apply(Command::SetMove(toward(&begun))).unwrap();
    while fight.objects().combatants[1].phase != Phase::Windup {
        fight.advance(TICK_MICROS);
        assert!(fight.observe().tick < 1000);
    }
    let mut below = begun.clone();
    let gate = gates(&below)[0].1;
    stand_at(&mut below, gate);
    below.apply(Command::UseStairs).unwrap();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    for (stage, from) in [("begun", begun), ("fight", fight), ("below", below)] {
        for (i, content) in tuned.iter().enumerate() {
            let now = Definitions {
                content: Some(content),
                ..*DEFINITIONS
            };
            let mut uncut = from.clone();
            uncut.save_with(&path, today).unwrap();
            let mut cut = World::resume_with(&path, now).unwrap();
            for turn in 0..6 {
                assert!(state(&cut) == state(&uncut), "{stage}, {i}, turn {turn}");
                let foe = uncut.objects().combatants.get(1).map(|c| c.observed_id);
                let command = match (turn % 3, foe) {
                    (0, Some(_)) => Command::SetMove(toward(&uncut)),
                    (1, Some(foe)) => Command::Attack(ObservedId(foe.try_into().unwrap())),
                    _ => Command::Stop,
                };
                assert_eq!(cut.apply(command), uncut.apply(command));
                assert_eq!(
                    cut.advance(16 * TICK_MICROS),
                    uncut.advance(16 * TICK_MICROS)
                );
                // Its own record goes over the first.
                cut.save_with(&path, now).unwrap();
                cut = World::resume_with(&path, now).unwrap();
            }
            let back = World::resume_with(&path, today).unwrap();
            assert!(state(&back) == state(&uncut), "{stage}, {i}");
            std::fs::remove_file(&path).unwrap();
        }
    }
}

/// Two tables in one process. Each world keeps the floors of its own table,
/// and a file opens under any table that still digs the same ones.
#[test]
fn a_file_opens_only_where_its_floors_are_still_dug_the_same() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    fn with(layouts: &str) -> Definitions<'_> {
        Definitions {
            dungeons: Some(Dungeons::laid_by(layouts)),
            ..*DEFINITIONS
        }
    }
    // Not every kind of entrance stands in this world.
    let seed = 8;
    let mut w = expedition(seed);
    let kinds: std::collections::BTreeSet<_> = gates(&w)
        .iter()
        .map(
            |&(plane, _)| match w.area.role(plane.exit(&w.area).unwrap().id) {
                Some(crate::explore::SiteRole::Entrance(kind)) => format!("{kind:?}"),
                role => panic!("{role:?}"),
            },
        )
        .collect();
    let gate = gates(&w)[0].1;
    stand_at(&mut w, gate);
    w.apply(Command::UseStairs).unwrap();
    w.save_with(&path, *DEFINITIONS).unwrap();
    let bytes = std::fs::read(&path).unwrap();
    let mut opened = [0, 0];
    for (row, kind) in [
        ("crypt", "Crypt"),
        ("ruins", "Ruins"),
        ("abandoned_mine", "AbandonedMine"),
        ("watchtower", "Watchtower"),
    ] {
        let edited = Dungeons::built_in().layouts.replace(
            &format!("style\t{row}\t44\t34\t"),
            &format!("style\t{row}\t48\t36\t"),
        );
        assert_ne!(edited, Dungeons::built_in().layouts);
        let same = !kinds.contains(kind);
        opened[usize::from(same)] += 1;
        let back = World::resume_with(&path, with(&edited));
        let other = begin(seed, &OWN, COMBAT, Dungeons::laid_by(&edited));
        if same {
            assert_eq!(back.unwrap().observe(), w.observe());
            assert_eq!(other.area, w.area);
            continue;
        }
        let refused = |e: Option<SaveError>| matches!(e, Some(SaveError::IncompatibleDefinitions));
        assert!(refused(back.err()), "{row}");
        assert_ne!(other.area, w.area);
        for live in [&other, &w] {
            let told = live.save_with(&path, with(&edited)).err();
            assert!(refused(told), "{row}");
        }
        // The other world is as whole as this one, in a file of its own.
        let own = dir.path().join(row);
        other.save_with(&own, with(&edited)).unwrap();
        let back = World::resume_with(&own, with(&edited)).unwrap();
        assert_eq!((back.observe(), &back.area), (other.observe(), &other.area));
        assert!(World::resume_with(&own, *DEFINITIONS).is_err());
    }
    assert_eq!(std::fs::read(&path).unwrap(), bytes);
    let back = World::resume_with(&path, *DEFINITIONS).unwrap();
    assert_eq!((back.observe(), back.area), (w.observe(), w.area.clone()));
    assert!(opened[0] > 0 && opened[1] > 0, "{kinds:?}: {opened:?}");
}

/// Change only how far the enemy sees and where it is posted: the land and every floor it lives
/// on make room for it, without a second table to keep in step.
#[test]
fn floors_make_room_for_whatever_territory_the_encounter_table_gives() {
    let territory = |sight: i32, posting: i32| {
        let posted = format!("iron_beetle\t{posting}");
        let change = Change::new(
            Kind::Enemy,
            Some("iron_beetle"),
            "/pursuit/sight_units",
            sight,
        );
        let lives = |place: &str| {
            let one = json!([{"enemy": "iron_beetle", "count": 1}]);
            Change::new(Kind::Dwellers, None, &format!("/places/{place}"), one)
        };
        let lives = ["abandoned_mine", "crypt", "ruins", "watchtower"].map(lives);
        let content = OWN.with(&[&[change][..], &lives].concat()).unwrap();
        (content, COMBAT.replace("iron_beetle\t6", &posted))
    };
    // The crypt is dug for the most its own file allows, and no journey begins with more.
    let places = Places::read(|file| {
        let text = std::fs::read_to_string(format!("../../{file}"))?;
        Ok(text.replace("\"most_sight_units\": 4096", "\"most_sight_units\": 5200"))
    });
    let places = places.unwrap();
    let wider = Dungeons {
        places: &places,
        ..Dungeons::built_in()
    };
    for (sight, posting) in [(3000, 8), (4096, 5), (5200, 7)] {
        let (content, combat) = territory(sight, posting);
        let mut lived = 0;
        for seed in [7, 8] {
            let own = Dungeons::built_in();
            let own = if sight > 4096 {
                let region = RegionInput::from_seed(seed, SurfaceTuning::STANDARD);
                let w = World::expedition(seed, &region, &content, APPRAISAL, &combat, VITALS, own);
                assert_eq!(w.unwrap_err().field, "den.most_sight_units");
                wider
            } else {
                own
            };
            let w = begin(seed, &content, &combat, own);
            let surface_home = fighters_on(&w, Plane::default())[0].1;
            assert!(!within(w.area.start().center(), surface_home, sight));
            for (plane, _) in gates(&w) {
                let at = format!("{sight} {posting} {seed} {plane:?}");
                let arrival = plane.area(&w.area).unwrap().start().center();
                for (home, sees) in watches(&w, plane, &content) {
                    assert!(!within(arrival, home, sees), "{at}");
                    lived += 1;
                }
                assert!(quiet_way(&w, plane, &content).is_some(), "{at}");
            }
        }
        assert!(lived > 0, "{sight}: it lives nowhere");
    }
    // A territory that reaches the arrival is refused, whatever the seed.
    let (content, combat) = territory(4800, 5);
    for seed in 0..4 {
        let region = RegionInput::from_seed(seed, SurfaceTuning::STANDARD);
        let w = World::expedition(
            seed,
            &region,
            &content,
            APPRAISAL,
            &combat,
            VITALS,
            Dungeons::built_in(),
        );
        assert_eq!(w.unwrap_err().field, "posting");
    }
}

#[test]
fn walking_to_dwellers_meets_a_real_attack_below_every_populated_entrance() {
    let mut fought = 0;
    for seed in [7, 8] {
        let mut w = expedition(seed);
        for (plane, gate) in gates(&w) {
            let foes = fighters_on(&w, plane);
            if foes.is_empty() {
                continue;
            }
            stand_at(&mut w, gate);
            w.apply(Command::UseStairs).unwrap();
            let path = {
                let area = plane.area(&w.area).unwrap();
                route(area, area.start(), foes[0].1.cell(), |_| false).unwrap()
            };
            let mut raised = false;
            for leg in 1..path.len() {
                follow(&mut w, &path[leg - 1..=leg]);
                if w.objects().combatants.len() > 1 {
                    let here = w.observe().player.position;
                    let target = w.objects().combatants[1].position;
                    let ahead =
                        MoveIntent::new(i64::from(target.x - here.x), i64::from(target.y - here.y));
                    w.apply(Command::SetMove(ahead)).unwrap();
                    raised = (0..10 * TICKS_PER_SECOND).any(|_| {
                        w.advance(TICK_MICROS);
                        w.objects()
                            .combatants
                            .iter()
                            .skip(1)
                            .any(|c| c.phase == Phase::Windup)
                    });
                    if raised {
                        break;
                    }
                }
            }
            assert!(raised, "{seed} {plane:?}: never challenged");
            fought += 1;
            // Retreat to the stairs and leave.
            let back = {
                let area = plane.area(&w.area).unwrap();
                route(
                    area,
                    w.observe().player.position.cell(),
                    area.start(),
                    |_| false,
                )
                .unwrap()
            };
            follow(&mut w, &back);
            w.apply(Command::UseStairs).unwrap();
            assert!(w.return_stair().is_none());
        }
    }
    assert!(fought >= 2, "{fought}");
}

/// Below ground the character is told which kind of place they are in, after a resume too,
/// and above ground nothing, however many entrances the land has.
#[test]
fn only_the_place_the_character_is_below_is_told() {
    let mut kinds = std::collections::BTreeSet::new();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    for seed in [7, 8] {
        let mut w = expedition(seed);
        for (_, gate) in gates(&w) {
            assert_eq!(w.place_below(), None);
            stand_at(&mut w, gate);
            let seen = w
                .observe()
                .entities
                .into_iter()
                .find_map(|e| match e.detail {
                    Some(SiteRole::Entrance(kind)) if e.position == gate => Some(kind),
                    _ => None,
                });
            w.apply(Command::UseStairs).unwrap();
            assert!(seen.is_some());
            assert_eq!(w.place_below(), seen);
            kinds.insert(format!("{seen:?}"));
            w.save_with(&path, *DEFINITIONS).unwrap();
            let back = World::resume_with(&path, *DEFINITIONS).unwrap();
            assert_eq!(back.place_below(), seen);
            w.apply(Command::UseStairs).unwrap();
        }
        assert_eq!(w.place_below(), None);
    }
    assert!(kinds.len() > 1, "{kinds:?}");
}
