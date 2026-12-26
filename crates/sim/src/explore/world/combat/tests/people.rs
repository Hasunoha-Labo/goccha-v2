//! Everyone who lives on the land has a body as the traveller has.
use super::*;
use crate::explore::items::shipped::edited;
use crate::explore::{Ground, ResidentView, TICKS_PER_SECOND, TradeRefusal, residents};
use goccha_residents::Phase as Walk;

fn journey(seed: u64, content: &Content) -> World {
    on_land(seed, SurfaceTuning::for_radius(64), content)
}

fn on_land(seed: u64, tuning: SurfaceTuning, content: &Content) -> World {
    let region = RegionInput::from_seed(seed, tuning);
    let dungeons = Dungeons::built_in();
    World::expedition(seed, &region, content, APPRAISAL, RULES, VITALS, dungeons).unwrap()
}

/// The shipped day, but short, so that whoever keeps the shop is on the way most of the time.
fn busy() -> Content {
    let day = [
        ("/schedule/dwell_seconds", 5),
        ("/schedule/day_seconds", 90),
    ];
    edited(&OWN, Kind::Shopkeeper, None, day)
}

/// What the traveller sees of the shopkeeper.
fn seen(w: &World) -> ResidentView {
    let keeper = w.individuals.residents()[0];
    let look = w.individuals.look(keeper, w.seed);
    w.objects()
        .residents
        .into_iter()
        .find(|r| r.look == Some(look))
        .unwrap()
}

/// The one who keeps the shop two tiles before the traveller, with everything looked at again.
fn meet(w: &mut World) -> PersistentId {
    let keeper = w.individuals.residents()[0];
    let start = w.observe().player.position;
    let (dx, dy) = w.area.facing;
    let at = Pos {
        x: start.x + dx * 2048,
        y: start.y + dy * 2048,
    };
    w.individuals.move_character(keeper, |p, _, _| *p = at);
    w.refresh_objects();
    keeper
}

/// Any body the content gives them is theirs, none is told as an opponent, and nobody is after
/// anyone.
#[test]
fn whoever_lives_on_the_land_has_the_body_their_record_names() {
    let (own, other) = (
        OWN.people()[0].hp_points.get() as u16,
        edited(&OWN, Kind::Person, Some("grown"), [("/hp_points", 7)]),
    );
    for (content, hp) in [(&*OWN, own), (&other, 7)] {
        let mut w = journey(7, content);
        let keeper = meet(&mut w);
        let f = w.individuals.fighter(keeper).unwrap();
        let person = CombatantKind::Person(content.shopkeeper().person.as_str().into());
        assert_eq!((f.law.kind(), f.hp, f.law.max_hp), (&person, hp, hp));
        assert_eq!(w.individuals.drive(keeper).unwrap().want, Want::Nobody);
        assert_eq!(w.combatants().len(), w.objects().combatants.len());
        assert!(w.combatants().iter().all(|c| c.kind != person));
        let view = seen(&w);
        let pose = view.pose.unwrap();
        assert_eq!((view.visible, pose.phase), (true, Phase::Idle));
        let handle = view.observed_id;
        assert_eq!(w.query(Query::Attack(handle)), Err(Rejected::Unavailable));
    }
}

/// A creature goes for a passer-by as it goes for the traveller. Whoever is struck stands the
/// blow out and goes on with their day. Whoever fell lies there, deals with nobody and strikes
/// nobody, while the shop keeps its goods and money.
#[test]
fn a_creature_goes_for_whoever_comes_by_and_they_can_fall() {
    let mut w = journey(7, &busy()).with_foe_on_the_road();
    let me = w.control.0;
    let start = w.observe().player.position;
    let keeper = meet(&mut w);
    let foe = w.individuals.creatures()[0];
    // On the far side of the creature, so that the way home leads past it.
    let (dx, dy) = w.area.facing;
    let past = w.position(foe);
    let past = Pos {
        x: past.x + dx * 2048,
        y: past.y + dy * 2048,
    };
    w.individuals.move_character(keeper, |p, _, _| *p = past);
    w.refresh_objects();
    assert_eq!(w.individuals.plane(foe), Plane::default());
    let mut told = Vec::new();
    let mut struck_at = None;
    for _ in 0..60 * TICKS_PER_SECOND {
        tick(&mut w);
        assert!(w.individuals.fighter(keeper).unwrap().target.is_none());
        let phase = seen(&w).pose.map(|pose| pose.phase);
        if told.last() != Some(&phase) {
            told.push(phase);
        }
        if phase == Some(Phase::Hurt) {
            // Stands where it happened while the flinch lasts.
            let at = w.position(keeper);
            assert_eq!(*struck_at.get_or_insert(at), at);
        } else {
            struck_at = None;
        }
        if phase == Some(Phase::Fallen) {
            break;
        }
    }
    assert!(told.contains(&Some(Phase::Hurt)), "{told:?}");
    assert_eq!(told.last(), Some(&Some(Phase::Fallen)), "{told:?}");
    assert_eq!(w.individuals.fighter(me).unwrap().hp, 36);
    assert_eq!(w.observe().player.position, start);
    let (lies, handle) = (w.position(keeper), seen(&w).observed_id);
    let shop = w.individuals.kept_shop(keeper).unwrap();
    let purse = w.individuals.shop(shop).is_some() && w.individuals.purse(shop).is_some();
    let stock = |w: &World| {
        let (_, rows) = w.individuals.projection();
        rows.filter(|(_, parts)| parts.stocked_by.as_ref().is_some_and(|by| by.shop == shop))
            .map(|(id, _)| id)
            .collect::<Vec<_>>()
    };
    let shelf = stock(&w);
    assert!(purse && !shelf.is_empty());
    // Right beside the counter, had they still kept it.
    w.individuals.move_character(me, |p, _, _| *p = lies);
    w.individuals.fighter_mut(foe).hp = 0;
    w.refresh_objects();
    let refused = |w: &World| w.query_trade(handle).err();
    assert_eq!(refused(&w), Some(TradeRefusal::Unavailable));
    // Past every hour at which the caravan comes.
    for _ in 0..24 * 60 {
        w.advance(TICK_MICROS * crate::explore::time::TICKS_PER_GAME_MINUTE);
        let view = seen(&w);
        assert_eq!(
            (w.position(keeper), view.velocity),
            (lies, Velocity::default())
        );
        assert_eq!(view.pose.unwrap().phase, Phase::Fallen);
    }
    assert_eq!(stock(&w), shelf);
    assert_eq!(refused(&w), Some(TradeRefusal::Unavailable));
}

/// Whoever is hurt or falls at any moment of their day is the same after a save, and a wound does
/// not keep them from it.
#[test]
fn a_save_keeps_whoever_was_struck_at_any_moment_of_their_day() {
    let mut w = journey(7, &busy());
    let keeper = w.individuals.residents()[0];
    let same = |a: &World, b: &World| {
        assert_eq!(a.individuals.fighter(keeper), b.individuals.fighter(keeper));
        assert_eq!(a.individuals.drive(keeper), b.individuals.drive(keeper));
        assert_eq!(a.position(keeper), b.position(keeper));
        assert_eq!(a.objects(), b.objects());
    };
    let (mut walking, mut standing) = (0, 0);
    for round in 0..60 {
        for _ in 0..101 {
            tick(&mut w);
        }
        let day = w.individuals.resident_mut(keeper).1.clone();
        match day.round.unwrap().phase {
            Walk::Walking { .. } => walking += 1,
            _ => standing += 1,
        }
        for amount in [0, 1, u32::MAX] {
            let mut now = w.clone();
            now.injure(keeper, amount, &mut Vec::new());
            if amount == 1 {
                // As a blow leaves them.
                let f = now.individuals.fighter_mut(keeper);
                f.enter(Phase::Hurt, now.tick, now.tick + f.law.hurt);
                f.ready = f.end;
            }
            let mut back = now
                .save_state()
                .rebuild()
                .unwrap_or_else(|| panic!("{round}: a record with {amount} taken is refused"));
            for _ in 0..90 {
                same(&now, &back);
                tick(&mut now);
                tick(&mut back);
            }
            let fell = now.individuals.fighter(keeper).unwrap().hp == 0;
            assert_eq!(fell, amount == u32::MAX);
        }
    }
    assert!(walking > 5 && standing > 5, "{walking} {standing}");
}

/// Whoever a blow stops in their stride, their own or one that lands on them, is seen to stand
/// from then on: a save made at that moment reads back as it was.
#[test]
fn a_save_keeps_whoever_a_blow_stops_in_their_stride() {
    let mut w = start();
    let toward = approach(&mut w);
    let foe = enemy(&w);
    let same = |w: &World| {
        let back = w.save_state().rebuild().unwrap();
        let rows = |w: &World| w.individuals.save_rows(w.control);
        assert_eq!(rows(&back), rows(w));
    };
    let runs = |w: &World| w.observe().player.velocity != Velocity::default();
    let (mut struck, mut struck_out) = (0, 0);
    for (stop, aside) in (30..48).flat_map(|stop| [(stop, 1), (stop, -1)]) {
        let mut w = w.clone();
        let (x, y) = (i64::from(toward.x()), i64::from(toward.y()));
        let way = MoveIntent::new(-y * aside, x * aside);
        for i in 1..=48 {
            // Aside for a few steps only, so that the blow still lands.
            match i {
                _ if i == stop - 6 => w.apply(Command::SetMove(way)).unwrap(),
                _ if i == stop => w.apply(Command::Stop).unwrap(),
                _ => {}
            }
            let ran = runs(&w);
            let mut other = w.clone();
            if i >= stop && other.apply(Command::Attack(foe)).is_ok() {
                struck_out += u32::from(ran && !runs(&other));
                same(&other);
            }
            let events = tick(&mut w);
            struck += u32::from(cue(&events, 0, Cue::Hurt) && ran && !runs(&w));
            same(&w);
        }
    }
    assert!(struck > 5 && struck_out > 100, "{struck} {struck_out}");
}

/// In any land, no creature that goes for people has its ground on the gate, the road or before
/// a door, and whoever keeps the shop goes there and back all day unhurt.
#[test]
fn nobody_is_gone_for_on_the_ways_of_people() {
    let content = busy();
    let small = (0..LANDS).map(|seed| (seed, SurfaceTuning::for_radius(64)));
    let full = (0..2).map(|seed| (seed, SurfaceTuning::STANDARD));
    for (seed, tuning) in small.chain(full) {
        let mut w = on_land(seed, tuning, &content);
        let area = w.area.clone();
        let cells =
            (0..area.height()).flat_map(|y| (0..area.width()).map(move |x| Cell::new(x, y)));
        let road = cells.filter(|&c| area.tile(c).is_some_and(|t| t.ground == Ground::Road));
        let doors = residents::doors(&area).map(|(_, cell, _)| cell);
        let ways: Vec<_> = road.chain(doors).chain([area.start()]).collect();
        for id in w.individuals.creatures() {
            if w.individuals.plane(id) != Plane::default() {
                continue;
            }
            let (home, sight) = w.individuals.drive(id).unwrap().watch().unwrap();
            let on = ways.iter().find(|cell| within(home, cell.center(), sight));
            assert_eq!(on, None, "seed {seed}: {home:?}");
        }
        let keeper = w.individuals.residents()[0];
        let whole = w.individuals.fighter(keeper).unwrap().hp;
        let mut walked = 0;
        for _ in 0..90 {
            let from = w.position(keeper);
            w.advance(TICK_MICROS * TICKS_PER_SECOND);
            walked += u32::from(w.position(keeper) != from);
            let f = w.individuals.fighter(keeper).unwrap();
            assert_eq!(
                f.hp,
                whole,
                "seed {seed}: struck at {:?}",
                w.position(keeper)
            );
        }
        assert!(walked > 5, "seed {seed}: {walked}");
    }
}

/// How many small lands the last test goes through, besides two of the size of the game's.
const LANDS: u64 = 24;

/// From wherever somebody has no name, no answer about trade tells that they keep a shop. Their
/// clothes do, which are the same from anywhere.
#[test]
fn a_shopkeeper_is_told_from_anybody_else_only_near() {
    let mut w = journey(7, &OWN);
    let keeper = meet(&mut w);
    let (start, (dx, dy)) = (w.observe().player.position, w.area.facing);
    let mut answers = std::collections::BTreeSet::new();
    for step in 1..=60 {
        let at = Pos {
            x: start.x + dx * step * 512,
            y: start.y + dy * step * 512,
        };
        w.individuals.move_character(keeper, |p, _, _| *p = at);
        w.refresh_objects();
        let look = w.individuals.look(keeper, w.seed);
        let Some(one) = w
            .objects()
            .residents
            .into_iter()
            .find(|r| r.look == Some(look))
        else {
            continue;
        };
        let refused = w.query_trade(one.observed_id).err();
        assert_eq!(one.look, Some(w.individuals.look(keeper, w.seed)));
        let far = refused == Some(TradeRefusal::Unavailable);
        assert_eq!(one.name.is_empty(), step > 16, "{step}");
        assert_eq!(far, step > 16, "{step}: {refused:?}");
        answers.insert(refused.map(TradeRefusal::code));
    }
    assert_eq!(answers.len(), 3, "{answers:?}");
}

/// Only the traveller, and only above ground, notices from further off than before.
#[test]
fn nobody_else_notices_by_size() {
    let w = journey(7, &OWN).with_foe_on_the_road();
    let by_size = |id| {
        w.individuals
            .read_character(id, |_, _, k| k.far_sight_units(864).is_some())
    };
    assert!(by_size(w.control.0));
    for id in w
        .individuals
        .fighters()
        .into_iter()
        .filter(|&id| id != w.control.0 && w.individuals.animal(id).is_none())
    {
        assert!(!by_size(id));
    }
    let mut below = w.clone();
    below.individuals.change_plane(
        w.control.0,
        crate::explore::spatial::Plane {
            region: 1,
            floor: -1,
        },
        w.position(w.control.0),
        |from, k| {
            k.change_plane(
                from,
                crate::explore::spatial::Plane {
                    region: 1,
                    floor: -1,
                },
                &w.area,
                w.tuning,
            );
        },
    );
    assert!(below.individuals.read_character(w.control.0, |_, _, k| {
        k.far_sight_units(864).is_none() && k.sight_units() == 18 * UNITS_PER_TILE
    }));
}

/// Nobody who lives on the land minds a sound yet, however loud and near: their day is the same
/// without it.
#[test]
fn a_person_does_nothing_about_a_sound() {
    let mut w = journey(7, &busy());
    let mut quiet = w.clone();
    let keeper = w.individuals.residents()[0];
    let mut walked = 0;
    for i in 0..60 * TICKS_PER_SECOND {
        if i % 16 == 0 {
            let at = w.position(keeper).cell();
            w.ring_out(None, Plane::default(), at, 3000);
        }
        let from = w.position(keeper);
        tick(&mut w);
        tick(&mut quiet);
        let of = |w: &World| {
            let facing = w.individuals.read_character(keeper, |_, m, _| m.facing());
            (w.position(keeper), facing)
        };
        assert_eq!(of(&w), of(&quiet));
        walked += u32::from(w.position(keeper) != from);
    }
    assert!(walked > 100, "{walked}");
}
