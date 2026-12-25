//! What each ability does, over all the points there can be and whatever a point is worth.
use super::vitals::UNITS;
use super::*;
use crate::explore::ability::{Abilities, AbilitiesRecord, Able};
use crate::explore::appraisal::AppraisalRules;
use crate::explore::items::shipped::CONTENT;
use crate::explore::{SurfaceTuning, fixture};
use goccha_definitions::ability::TRAVELLER;
use goccha_items::{Bag, Item};
use goccha_vitals::{Laws, Pace};

const VITALS: &str = include_str!("../../../../../content/vitals/metabolism.tsv");

const APPRAISAL: &str = include_str!("../../../../../content/knowledge/appraisal.tsv");

fn shipped() -> Abilities {
    Abilities::of(TRAVELLER, &CONTENT).unwrap()
}

fn world(change: impl FnOnce(&mut Able)) -> World {
    let mut w = World::new(fixture::frontier(), 7);
    let mut own = shipped();
    change(&mut own.born);
    w.individuals.give_abilities(w.control.0, own);
    w.refresh_objects();
    w
}

#[test]
fn ordinary_points_do_what_the_definitions_call_ordinary() {
    let effects = CONTENT.ability_effects();
    let points = effects.ordinary_points.get() as u8;
    let w = world(|able| (able.strength, able.vitality) = (points, points));
    let own = w.control.0;
    let most = w.individuals.bag(own).max_weight_g;
    assert_eq!(most, effects.ordinary_load_g.get());
    let pace = w.individuals.recovery(own);
    assert_eq!(pace.points, pace.ordinary.get());
}

/// Every step of strength carries as much more, and what is taken up is weighed against it.
#[test]
fn strength_decides_how_much_is_carried() {
    let mut last = None;
    for strength in 1..=100u8 {
        let w = world(|able| able.strength = strength);
        let most = w.objects().bag.max_weight_g;
        let step = CONTENT.ability_effects().load_per_strength_g.get();
        assert_eq!(most, last.map_or(most, |last| last + step), "{strength}");
        assert!(most > 0);
        last = Some(most);
        for (over, fits) in [(0, true), (1, false)] {
            let mut w = w.clone();
            let at = w.observe().player.position;
            crate::explore::step::populate(
                &mut w.individuals,
                &w.area,
                SurfaceTuning::STANDARD,
                [(1, (at, Item::plain("荷".into(), most + over)))].into(),
                Default::default(),
            );
            w.refresh_objects();
            let id = w.objects().items[0].observed_id;
            let taken = w.apply(crate::explore::Command::PickUp(id)).is_ok();
            assert_eq!(taken, fits, "{strength}, {over} g over");
            assert_eq!(w.objects().bag.max_weight_g, most);
        }
    }
}

/// Over an hour, health comes back in proportion to vitality.
#[test]
fn vitality_decides_how_fast_health_comes_back() {
    let laws = Laws::parse(VITALS, UNITS).unwrap();
    let ordinary = CONTENT.ability_effects().ordinary_points.get();
    let hour = 60 * UNITS.ticks_per_game_minute;
    let gained = |pace: Pace, ticks: std::ops::RangeInclusive<u64>| -> u64 {
        // Fed all the while: hunger is another matter.
        let mut body = laws.spawn(laws.protagonist()).unwrap();
        let full = body.clone();
        ticks
            .map(|tick| {
                body.clone_from(&full);
                u64::from(laws.elapse(&mut body, tick, true, pace).hp_gain)
            })
            .sum()
    };
    let by_ordinary = gained(Pace::ORDINARY, 1..=hour);
    assert!(by_ordinary > 0);
    for vitality in 1..=100u8 {
        let w = world(|able| able.vitality = vitality);
        let pace = w.individuals.recovery(w.control.0);
        // In proportion, but for the part of a point that each of the two has not gained yet.
        let own = gained(pace, 1..=hour) * u64::from(ordinary);
        let share = u64::from(vitality) * by_ordinary;
        assert!(own < share + u64::from(vitality), "{vitality}");
        assert!(share < own + u64::from(ordinary), "{vitality}");
    }
    // At the ordinary vitality, on the very ticks it always was.
    let same = Pace {
        points: ordinary,
        ordinary: ordinary.try_into().unwrap(),
    };
    for tick in 0..=hour {
        let ticks = tick..=tick;
        assert_eq!(gained(same, ticks.clone()), gained(Pace::ORDINARY, ticks));
    }
}

/// A journey keeps what everybody was born with, and is refused where a point is worth another
/// amount by now.
#[test]
fn a_journey_keeps_what_everybody_was_born_with() {
    use crate::explore::{Definitions, Kind, SaveError};
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    let w = world(|able| {
        *able = Able {
            strength: 1,
            dexterity: 100,
            vitality: 37,
            perception: 2,
            intellect: 99,
        }
    });
    let by = |content| Definitions {
        content: Some(content),
        ..Definitions::default()
    };
    assert!(matches!(w.save(&path), Err(SaveError::LiveDefinitions)));
    w.save_with(&path, by(&*CONTENT)).unwrap();
    let back = World::resume_with(&path, by(&*CONTENT)).unwrap();
    assert_eq!(back.objects().bag, w.objects().bag);
    let own = |w: &World| {
        (
            w.individuals.able(w.control.0),
            w.individuals.recovery(w.control.0),
        )
    };
    assert_eq!(own(&back), own(&w));
    // The next lower number, so that the weakest still carries something.
    let step = CONTENT.ability_effects().load_per_strength_g.get();
    let step = step.checked_sub(1).filter(|&less| less > 0).unwrap_or(2);
    let dearer = [("/effects/load_per_strength_g", step)];
    let other = crate::explore::items::shipped::edited(&CONTENT, Kind::Abilities, None, dearer);
    assert!(matches!(
        World::resume_with(&path, by(&other)),
        Err(SaveError::IncompatibleDefinitions)
    ));
}

#[test]
fn a_record_of_points_nobody_can_have_is_refused() {
    let own = shipped();
    assert_eq!(AbilitiesRecord::from(own).restore(), Some(own));
    let all: [fn(&mut Able) -> &mut u8; 5] = [
        |able| &mut able.strength,
        |able| &mut able.dexterity,
        |able| &mut able.vitality,
        |able| &mut able.perception,
        |able| &mut able.intellect,
    ];
    for points in all {
        for (value, sound) in [(0, false), (1, true), (100, true), (101, false)] {
            let mut own = own;
            *points(&mut own.born) = value;
            let back = AbilitiesRecord::from(own).restore();
            assert_eq!(back, sound.then_some(own), "{value}");
        }
    }
}

/// What a bag holds follows from who carries it, so a journey that says otherwise is damaged.
#[test]
fn a_bag_that_does_not_fit_its_carrier_is_refused() {
    for (more, sound) in [(0, true), (1, false)] {
        let mut w = world(|able| able.strength = 12);
        let own = w.control.0;
        let bag = w.individuals.bag(own);
        let bag = Bag {
            max_weight_g: bag.max_weight_g + more,
            ..bag
        };
        w.individuals.store_bag(own, bag, std::iter::empty());
        assert_eq!(w.save_state().rebuild().is_some(), sound, "{more}");
    }
}

/// The page of a person shows what the rules take: over all the points there can be, the load, the
/// health of an hour, and the points of an appraisal.
#[test]
fn a_person_is_told_what_each_ability_is_worth_to_the_rules() {
    let laws = Laws::parse(VITALS, UNITS).unwrap();
    let hour = 60 * UNITS.ticks_per_game_minute;
    let (mut loads, mut healths, mut chances) = (Vec::new(), Vec::new(), Vec::new());
    for points in 1..=100u8 {
        let own = Able {
            strength: points,
            dexterity: 101 - points,
            vitality: points,
            perception: points,
            intellect: points,
        };
        let mut w = world(|able| *able = own)
            .with_appraisal(AppraisalRules::parse(APPRAISAL).unwrap())
            .unwrap();
        let body = super::vitals::born(VITALS).unwrap();
        w.individuals.make_metabolism(w.control.0, body);
        let told = w.person().unwrap();
        assert_eq!(told.able, own);
        assert_eq!(told.most_load_g, w.objects().bag.max_weight_g);
        let body = laws.spawn(laws.protagonist()).unwrap();
        let pace = w.individuals.recovery(w.control.0);
        let gained = (1..=hour).map(|tick| {
            // Fed all the while: hunger is another matter.
            laws.elapse(&mut body.clone(), tick, true, pace).hp_gain
        });
        assert_eq!(told.recovery_per_hour, Some(gained.sum()), "{points}");
        loads.push(told.most_load_g);
        healths.push(told.recovery_per_hour.unwrap());
        chances.push(told.appraisal.unwrap());
    }
    // Every ability tells its own, whatever a point of it is worth.
    assert!(loads.is_sorted_by(|a, b| a < b));
    assert!(healths.is_sorted() && healths[0] < healths[99]);
    assert!(chances.is_sorted_by(|a, b| a.0 <= b.0 && a.1 <= b.1));
}

/// Nobody is told more of what they have on than the piece itself shows.
#[test]
fn a_person_is_told_nothing_of_a_piece_they_cannot_tell() {
    let mut w = world(|_| ());
    let at = w.observe().player.position;
    let catalog = crate::explore::catalog(&CONTENT);
    let mail = catalog.equipment("scale_armor", "iron").unwrap();
    crate::explore::step::populate(
        &mut w.individuals,
        &w.area,
        SurfaceTuning::STANDARD,
        [(1, (at, mail))].into(),
        Default::default(),
    );
    w.refresh_objects();
    let id = w.objects().items[0].observed_id;
    w.apply(crate::explore::Command::PickUp(id)).unwrap();
    assert!(w.person().unwrap().cover.is_some());
    // Nobody here appraises, so that wearing it tells nothing either.
    w.bag_action(crate::explore::BagAction::Equip(id)).unwrap();
    assert!(!w.objects().bag.items[0].identified);
    assert_eq!(w.person().unwrap().cover, None);
}
