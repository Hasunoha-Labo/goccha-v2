//! What happens before the traveller is there, and what they find.
use super::super::combat::data::no_place;
use super::*;
use crate::explore::cart::Cart;
use crate::explore::ecs::Components;
use crate::explore::fixture::start_text;
use crate::explore::items::shipped::CONTENT;
use crate::explore::{Change, Definitions, Kind, Phase, TICK_MICROS};
use goccha_definitions::json;
use goccha_residents::Phase as Walk;
use goccha_vitals::Tier;

const APPRAISAL: &str = include_str!("../../../../../../content/knowledge/appraisal.tsv");
const COMBAT: &str = include_str!("../../../../../../client/combat.tsv");
const VITALS: &str = include_str!("../../../../../../content/vitals/metabolism.tsv");

fn given(minutes_before: u32) -> Given<'static> {
    let mut given = Given::at_midnight(&CONTENT, APPRAISAL, COMBAT, VITALS, Dungeons::built_in());
    let text = start_text(5, 40).replace(
        "\"minutes_before\": 0",
        &format!("\"minutes_before\": {minutes_before}"),
    );
    given.start = Start::read(&text).unwrap();
    given
}

fn region(seed: u64) -> RegionInput {
    RegionInput::from_seed(seed, SurfaceTuning::for_radius(64))
}

fn under_way(seed: u64, minutes_before: u32) -> UnderWay {
    UnderWay::on_region(seed, &region(seed), &given(minutes_before)).unwrap()
}

/// Not when each was seen last, nor how many handles were given out on the way: whose turn it is
/// to be looked for goes by their number.
fn told(world: &World) -> Vec<String> {
    let rows = world.individuals.save_rows(world.control).apart_from_ids();
    let strip = |row: String, key: &str| {
        let mut parts = row.split(key);
        let first = parts.next().unwrap().to_owned();
        parts.fold(first, |told, part| {
            told + key + part.trim_start_matches(|c: char| c.is_ascii_digit())
        })
    };
    rows.into_iter()
        .map(|row| strip(strip(row, "last_seen_tick: "), "Associations { high: "))
        .collect()
}

impl World {
    /// The old way to a new game, with its traveller there from the first individual on. No
    /// journey of the game takes it: it is what [`UnderWay`] is compared with.
    fn begun_with_traveller(seed: u64, home: Homeland, given: &Given) -> Self {
        let (content, dungeons) = (given.content, given.dungeons);
        Self::challenged(seed, home, content, given.appraisal, given.combat, dungeons)
            .unwrap()
            .with_vitals(given.vitals)
            .unwrap()
            .with_shop(content)
    }

    /// The new game for a traveller without a body, the same way.
    pub(in crate::explore) fn challenged<'a>(
        seed: u64,
        home: impl Into<Homeland<'a>>,
        content: &Content,
        appraisal: &str,
        combat: &str,
        dungeons: Dungeons,
    ) -> Result<Self, Refusal> {
        let guard = Encounter::new(combat, content)?.guard();
        let laws = FloorLaws::new(dungeons, Some(guard))?;
        let (surface, tuning) = home.into().surface(seed)?;
        Self::with_floors(surface, seed, tuning, &laws, Some(content))
            .supplied(content, appraisal)
            .ok_or_else(|| unread("content/knowledge/appraisal.tsv"))?
            .with_encounter(combat, content)
    }
}

/// Everybody but the traveller.
fn others(world: &World) -> impl PartialEq + std::fmt::Debug {
    let rows = world.individuals.save_rows(world.control);
    rows.without(world.control.0.stored())
}

fn drawn(state: &mut u64, below: u64) -> u64 {
    *state = dungeon::mix(*state);
    *state % below
}

/// Without a run the journey is the one the old way begins, but for the numbers.
#[test]
fn a_world_that_begins_with_its_traveller_is_as_it_was() {
    for seed in 1..=6 {
        let (region, given) = (region(seed), given(0));
        let mut now = under_way(seed, 0).arrive().unwrap();
        let mut before = World::begun_with_traveller(seed, (&region).into(), &given);
        for walk in [None, Some(Cell::new(0, 1)), Some(Cell::new(1, 0))] {
            if let Some(Cell { x, y }) = walk {
                let intent = MoveIntent::new((x * MOVE_FULL).into(), (y * MOVE_FULL).into());
                let order = Command::SetMove(intent);
                assert_eq!(now.apply(order), before.apply(order));
                for tick in 0..640 {
                    if tick == 600 {
                        // Until everybody had their turn from here.
                        assert_eq!(now.apply(Command::Stop), before.apply(Command::Stop));
                    }
                    now.advance(TICK_MICROS);
                    before.advance(TICK_MICROS);
                }
            }
            assert_eq!(told(&now), told(&before), "seed {seed}");
            assert_eq!(now.vitals(), before.vitals());
            assert_eq!(now.observe().player, before.observe().player);
        }
    }
}

/// However the run is cut, down to the bytes of the record.
#[test]
fn the_cuts_of_a_run_change_nothing() {
    let bytes = |begun: UnderWay| {
        let world = begun.arrive().unwrap();
        postcard::to_allocvec(&world.save_state()).unwrap()
    };
    let mut dice = 5;
    for seed in [3, 7] {
        let whole = bytes(under_way(seed, 90));
        for _ in 0..3 {
            let mut begun = under_way(seed, 90);
            while begun.advance(drawn(&mut dice, 9000)) > drawn(&mut dice, 20_000) {}
            assert!(bytes(begun) == whole, "seed {seed}");
        }
    }
}

/// Wherever the one without a body is, also beside the creature or somebody of the town, nobody
/// takes notice.
#[test]
fn nobody_notices_who_is_not_there_yet() {
    let mut dice = 11;
    for seed in [3, 7] {
        let mut alone = under_way(seed, 60);
        let people = &alone.world.individuals;
        let mut places = vec![people.creatures()[0], people.residents()[0]]
            .into_iter()
            .map(|id| people.read_character(id, |at, _, _| at))
            .collect::<Vec<_>>();
        // Where one who stands without an order baits a charge.
        let charger = people.driven().into_iter().find(|(_, d)| d.charges());
        let charger = charger.expect("a creature that charges").0;
        let at = people.read_character(charger, |at, _, _| at);
        places.push(Pos {
            x: at.x + 2200,
            ..at
        });
        let size = alone.world.area_size();
        while places.len() < 6 {
            let mut side = |of: i32| drawn(&mut dice, of as u64) as i32;
            let cell = Cell::new(side(size.x), side(size.y));
            if alone.world.area.walkable(cell) {
                places.push(cell.center());
            }
        }
        let elsewhere = places.into_iter().map(|at| {
            let mut other = under_way(seed, 60);
            let traveller = other.world.control.0;
            let people = &mut other.world.individuals;
            people.change_plane(traveller, Plane::default(), at, |_, _| ());
            other
        });
        let mut elsewhere: Vec<_> = elsewhere.collect();
        while alone.left > 0 {
            alone.advance(2000);
            for other in &mut elsewhere {
                other.advance(2000);
                assert!(others(&other.world) == others(&alone.world), "seed {seed}");
            }
        }
    }
}

/// Whoever comes into a world that has run knows no more than one who was just born into it, and
/// the journey is saved and counted from there on.
#[test]
fn whoever_arrives_remembers_nothing() {
    for (seed, minutes) in [(3, 45), (7, 360)] {
        let mut world = under_way(seed, minutes).arrive().unwrap();
        let arrived = u64::from(minutes) * TICKS_PER_GAME_MINUTE;
        let seen = world.observe();
        assert_eq!((seen.tick, world.arrived), (arrived, arrived));
        let now = world.calendar();
        assert_eq!((now.year, now.day, now.hour, now.minute), (1, 1, 5, 40));

        let mut fresh = Knowledge::of_traveller(&world.area, world.tuning);
        fresh.perceive(&world.area, seen.player.cell, arrived);
        assert_eq!(world.land_since(0), fresh.land_since(0));
        assert!(seen.entities.iter().all(|e| e.last_seen_tick == arrived));
        // Nor do those below, who are put there with them.
        let people = &world.individuals;
        let mut below = people.fighters();
        below.retain(|&id| people.plane(id) != Plane::default());
        assert!(!below.is_empty());
        let known = |id| people.read_character(id, |_, _, known| known.entities());
        assert!(
            below
                .iter()
                .copied()
                .flat_map(known)
                .all(|e| e.last_seen_tick == arrived)
        );
        let seen_ticks = |id| {
            use crate::explore::step::Seen;
            people.read_observer(id, |s, _| {
                s.into_iter()
                    .flat_map(|s| s.records.values())
                    .filter_map(|k| match &k.state {
                        Seen::Item(s)
                        | Seen::Resident(s)
                        | Seen::Combatant(s)
                        | Seen::Held(s)
                        | Seen::Sack(s)
                        | Seen::Chest(s, _)
                        | Seen::Cart(s, _) => Some(s.last_seen_tick),
                        Seen::Carried => None,
                    })
                    .collect::<Vec<_>>()
            })
        };
        let ticks: Vec<_> = below.iter().copied().flat_map(seen_ticks).collect();
        assert!(!ticks.is_empty());
        assert!(ticks.into_iter().all(|tick| tick == arrived));
        let memory = world.individuals.close_eyes(world.control.0);
        world
            .individuals
            .open_eyes(world.control.0, Sightings::default());
        world.refresh_objects();
        let looked = world.individuals.close_eyes(world.control.0);
        assert_eq!(memory, looked);
        world
            .individuals
            .open_eyes(world.control.0, Sightings::default());
        world.refresh_objects();
        let vitals = world.vitals().unwrap();
        assert_eq!((vitals.hunger, vitals.hunger_tier), (750, Tier::Normal));

        let dir = tempfile::tempdir().unwrap();
        let defs = Definitions {
            content: Some(&CONTENT),
            appraisal: Some(APPRAISAL),
            combat: Some(COMBAT),
            vitals: Some(VITALS),
            dungeons: Some(Dungeons::built_in()),
        };
        world.save_with(dir.path().join("journey"), defs).unwrap();
        let mut back = World::resume_with(dir.path().join("journey"), defs).unwrap();
        let bytes = |world: &World| postcard::to_allocvec(&world.save_state()).unwrap();
        for _ in 0..500 {
            assert!(bytes(&back) == bytes(&world));
            back.advance(TICK_MICROS);
            world.advance(TICK_MICROS);
        }
    }
}

/// A fall is told by the time since the traveller came, not since the world began.
#[test]
fn a_journey_is_counted_from_its_arrival() {
    let mut world = under_way(7, 45).arrive().unwrap();
    for _ in 0..3 * TICKS_PER_GAME_MINUTE {
        world.advance(TICK_MICROS);
    }
    world.injure(world.control.0, u32::MAX, &mut Vec::new());
    assert_eq!(world.query_rescue(&CONTENT).unwrap().journeyed, 3);
    // No record has them fall before they came.
    for _ in 0..TICKS_PER_GAME_MINUTE {
        world.advance(TICK_MICROS);
    }
    let later = |world: &World, minutes: i32| {
        let mut world = world.clone();
        world.arrived += minutes as u64 * TICKS_PER_GAME_MINUTE;
        world.start_minute -= minutes;
        world.save_state().rebuild().is_some()
    };
    assert_eq!([0, 3, 4].map(|m| later(&world, m)), [true, true, false]);
}

/// Putting those underground there after the run spares its cost and nothing else.
#[test]
fn nobody_underground_is_missed_meanwhile() {
    for seed in [3, 7] {
        let run = 40 * TICKS_PER_GAME_MINUTE;
        let later = under_way(seed, 40).arrive().unwrap();
        let mut sooner = under_way(seed, 40);
        sooner.world.fill_below(&sooner.encounter).unwrap();
        assert_eq!(sooner.advance(run), 0);
        let everybody = |world: &World| {
            let people = &world.individuals;
            let mut there = people.fighters();
            there.extend(people.residents());
            there.retain(|&id| id != world.control.0);
            let one = |id| {
                let (at, facing) = people.read_body(id, |at, m| (at, m.facing()));
                let alive = people.fighter(id).map(|f| f.alive());
                format!("{:?} {at:?} {facing:?} {alive:?}", people.plane(id))
            };
            let mut there: Vec<_> = there.into_iter().map(one).collect();
            there.sort();
            there
        };
        let there = everybody(&sooner.world);
        assert!(there.len() > 4);
        assert_eq!(there, everybody(&later), "seed {seed}");
    }
}

/// Where more live than a floor has room for, that is told before anything runs.
#[test]
fn nobody_waits_for_a_journey_that_cannot_be() {
    let many = ["cave_bat", "iron_beetle"].map(|enemy| json!({"enemy": enemy, "count": 8}));
    let change = Change::new(Kind::Dwellers, None, "/places/crypt", json!(many));
    let content = CONTENT.with(&[change]).unwrap();
    for (seed, minutes) in [(1, 0), (2, 0), (3, 1), (4, 1440)] {
        let mut given = given(minutes);
        given.content = &content;
        let begun = UnderWay::on_region(seed, &region(seed), &given);
        assert_eq!(begun.err(), Some(no_place()), "seed {seed}");
    }
}

/// The start is free, or somebody or something stands on it: the traveller then comes to the
/// nearest place beside it, whatever number the other has.
#[test]
fn whoever_arrives_stands_in_nobody() {
    let world = under_way(7, 0).arrive().unwrap();
    let start = world.area.start().center();
    assert_eq!(world.observe().player.position, start);
    let mut found = Vec::new();
    for kind in 0..3 {
        let mut begun = under_way(7, 0);
        let people = &mut begun.world.individuals;
        let id = match kind {
            0 => people.creatures()[0],
            1 => people.residents()[0],
            _ => people.spawn_one(Components {
                position: Some(start),
                plane: Some(Plane::default()),
                cart: Some(Cart {
                    heading: MoveIntent::STOP,
                }),
                ..Components::default()
            }),
        };
        if kind < 2 {
            people.change_plane(id, Plane::default(), start, |_, _| ());
        }
        let at = begun.world.free_place();
        assert!(!within(at, start, 2 * BODY_RADIUS_UNITS), "{kind}: {at:?}");
        assert!(within(at, start, UNITS_PER_TILE), "{kind}: {at:?}");
        let world = begun.arrive().unwrap();
        assert_eq!(world.observe().player.position, at);
        // They know the land from where they are, not from the start.
        let mut fresh = Knowledge::of_traveller(&world.area, world.tuning);
        fresh.perceive(&world.area, at.cell(), 0);
        assert_eq!(world.land_since(0), fresh.land_since(0));
        // The supplies lie where the traveller is, not under the other.
        assert!(world.objects().items.iter().any(|item| item.position == at));
        found.push(at);
    }
    assert!(found.iter().all(|at| *at == found[0]), "{found:?}");
}

/// Six hours before the arrival, on lands as large as the game's: people go about their day with
/// a body each, nobody is hurt or shut out of a place, and whoever waits by the road still does.
#[test]
fn six_hours_hurt_nobody() {
    for seed in [1, 3, 7] {
        let region = RegionInput::from_seed(seed, SurfaceTuning::STANDARD);
        let mut begun = UnderWay::on_region(seed, &region, &given(360)).unwrap();
        let whole = |begun: &UnderWay, id| {
            let f = begun.world.individuals.fighter(id).unwrap();
            f.alive() && f.pose(MoveIntent::STOP).phase != Phase::Hurt
        };
        let place =
            |begun: &UnderWay, id| begun.world.individuals.read_character(id, |at, _, _| at);
        let residents = begun.world.individuals.residents();
        let creatures = begun.world.individuals.creatures();
        assert!(!residents.is_empty() && !creatures.is_empty());
        let waits: Vec<_> = creatures.iter().map(|&id| place(&begun, id)).collect();
        let mut went = BTreeSet::new();
        loop {
            // More often than a flinch lasts.
            let left = begun.advance(8);
            assert!(
                residents
                    .iter()
                    .chain(&creatures)
                    .all(|&id| whole(&begun, id))
            );
            for &id in &residents {
                let at = place(&begun, id);
                went.insert((id, at.x, at.y));
                let (_, routine) = begun.world.individuals.resident_mut(id);
                let phase = &routine.round.as_ref().unwrap().phase;
                assert!(!matches!(phase, Walk::Blocked { .. }), "seed {seed}");
            }
            if left == 0 {
                break;
            }
        }
        for &id in &residents {
            let round = begun.world.individuals.resident_mut(id).1.round.clone();
            for stop in round.unwrap().stops {
                assert!(
                    went.contains(&(id, stop.place.0, stop.place.1)),
                    "seed {seed}"
                );
            }
        }
        let still: Vec<_> = creatures.iter().map(|&id| place(&begun, id)).collect();
        assert_eq!(still, waits, "seed {seed}");
        begun.arrive().unwrap().audit().unwrap();
    }
}
