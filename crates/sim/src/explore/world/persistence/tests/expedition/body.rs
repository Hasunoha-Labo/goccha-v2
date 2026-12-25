//! Bodies through a real file: what they owe, what they ate, and the events
//! a resumed game must neither lose nor say again.
use super::*;
use crate::explore::time::TICKS_PER_GAME_MINUTE;
use crate::explore::world::vitals::Metabolism;
use goccha_vitals::Vitals;

const RATION: &str = "携帯食";
const STATES: [&str; 3] = ["edge", "hungry", "starving"];

fn start(texts: &Texts) -> World {
    let region = RegionInput::from_seed(7, SurfaceTuning::for_radius(64));
    World::expedition(
        7,
        &region,
        &texts.0,
        &texts.1,
        &texts.2,
        &texts.3,
        Dungeons::laid_by(&texts.4),
    )
    .unwrap()
}

fn body(w: &World) -> Metabolism {
    w.individuals.metabolism(w.control.0).unwrap()
}

fn set(w: &mut World, change: impl FnOnce(&mut Vitals)) {
    w.individuals.with_metabolism(w.control.0, |_, v| change(v));
}

fn rations(w: &World) -> Option<(ObservedId, u32)> {
    let bag = w.objects().bag.items;
    bag.iter()
        .find(|i| i.name == RATION)
        .map(|i| (i.observed_id, i.count))
}

fn tiers(events: &[Event]) -> Vec<HungerTier> {
    let tier = |e: &Event| match e {
        Event::HungerTier { tier, .. } => Some(*tier),
        _ => None,
    };
    events.iter().filter_map(tier).collect()
}

/// Overburdened, one of two rations eaten, and mid-stride with a fraction of
/// a point owed and part of a tick elapsed.
fn laden(texts: &Texts, state: &str) -> World {
    let mut w = start(texts);
    for item in w.objects().items {
        w.apply(Command::MoveTo(item.position)).unwrap();
        while w.query(Query::PickUp(item.observed_id)).is_err() {
            w.advance(TICK_MICROS);
            assert!(w.observe().tick < 2000);
        }
        w.apply(Command::PickUp(item.observed_id)).unwrap();
    }
    let bag = w.objects().bag.items;
    let rare = bag.iter().find(|i| i.name == "未鑑定の剣").unwrap();
    w.bag_action(IdentifyScroll(rare.observed_id)).unwrap();
    set(&mut w, |v| v.satiety = 200);
    let (ration, count) = rations(&w).unwrap();
    assert_eq!(count, 2);
    w.bag_action(Use(ration)).unwrap();
    assert_eq!((rations(&w).unwrap().1, body(&w).state.satiety), (1, 520));
    // Just short of the hour at which an empty body is hurt.
    w.tick = 60 * TICKS_PER_GAME_MINUTE - 40;
    w.advance(TICK_MICROS);
    w.apply(Command::SetMove(MoveIntent::new(i64::from(MOVE_FULL), 0)))
        .unwrap();
    w.advance(5 * TICK_MICROS + 321);
    let owed = body(&w).state.burden_carry;
    assert_ne!(owed, 0);
    let full = body(&w).laws().burden_denominator();
    set(&mut w, |v| match state {
        "edge" => (v.satiety, v.burden_carry) = (350, full - 1),
        "hungry" => (v.satiety, v.sp) = (349, 7),
        "starving" => (v.satiety, v.sp) = (0, 5),
        _ => unreachable!(),
    });
    w
}

/// The unbroken walk and one that is replaced from its file at every tick.
#[test]
fn a_laden_walk_continues_after_the_writer_exits() {
    const DIR: &str = "GOCCHA_BODY_TEST_DIR";
    let texts = heavy_texts();
    if let Some(dir) = std::env::var_os(DIR) {
        for state in STATES {
            laden(&texts, state)
                .save_with(Path::new(&dir).join(state), defs(&texts))
                .unwrap();
        }
        return;
    }
    let dir = tempfile::tempdir().unwrap();
    let name = module_path!().split_once("::").unwrap().1;
    let status = std::process::Command::new(std::env::current_exe().unwrap())
        .env(DIR, dir.path())
        .args([
            "--exact",
            &format!("{name}::a_laden_walk_continues_after_the_writer_exits"),
        ])
        .status()
        .unwrap();
    assert!(status.success());
    for state in STATES {
        let path = dir.path().join(state);
        let mut a = laden(&texts, state);
        let mut b = World::resume_with(&path, defs(&texts)).unwrap();
        let same = |a: &World, b: &World| {
            compare(a, b);
            assert_eq!(body(a), body(b), "{state}");
            assert_eq!(a.vitals(), b.vitals(), "{state}");
        };
        same(&a, &b);
        assert_ne!(body(&b).state.burden_carry, 0);
        assert_eq!(rations(&b).unwrap().1, 1);
        let before = (b.vitals().unwrap(), b.objects().combatants[0].health);
        let from = b.observe().player.position;
        let mut seen = Vec::new();
        for _ in 0..60 {
            let events = b.advance(TICK_MICROS);
            assert_eq!(a.advance(TICK_MICROS), events, "{state}");
            same(&a, &b);
            seen.extend(events);
            b.save_with(&path, defs(&texts)).unwrap();
            b = World::resume_with(&path, defs(&texts)).unwrap();
            same(&a, &b);
        }
        assert_ne!(b.observe().player.position, from);
        // The hour strikes once, and only a tier that changed is announced.
        let after = (b.vitals().unwrap(), b.objects().combatants[0].health);
        let hp = |h: Option<(u16, u16)>| h.unwrap().0;
        let (sp_lost, hp_lost) = (before.0.sp - after.0.sp, hp(before.1) - hp(after.1));
        match state {
            "edge" => {
                assert_eq!(before.0.hunger_tier, HungerTier::Normal);
                assert_eq!(tiers(&seen), [HungerTier::Hungry]);
            }
            "hungry" => assert_eq!((sp_lost, hp_lost, tiers(&seen).len()), (1, 0, 0)),
            _ => assert_eq!((sp_lost, hp_lost, tiers(&seen).len()), (1, 1, 0)),
        }
        // The second ration is the last, in either copy.
        let (ration, _) = rations(&b).unwrap();
        for w in [&mut a, &mut b] {
            assert_eq!(w.bag_action(Use(ration)), Ok(()));
            assert_eq!(rations(w), None);
            assert!(w.bag_action(Use(ration)).is_err());
        }
        same(&a, &b);
        b.save_with(&path, defs(&texts)).unwrap();
        b = World::resume_with(&path, defs(&texts)).unwrap();
        assert_eq!(rations(&b), None);
        for _ in 0..20 {
            let events = b.advance(TICK_MICROS);
            assert_eq!(a.advance(TICK_MICROS), events);
            assert!(tiers(&events).is_empty(), "{state}: said again");
        }
        same(&a, &b);
    }
}

#[test]
fn every_body_shares_the_one_recorded_law() {
    let texts = texts();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    let mut w = start(&texts);
    let foe = w.individuals.creatures()[0];
    let mut other = body(&w);
    other.state.satiety = 119;
    w.individuals.make_metabolism(foe, other.clone());
    w.save_with(&path, defs(&texts)).unwrap();
    let back = World::resume_with(&path, defs(&texts)).unwrap();
    compare(&w, &back);
    let theirs = back.individuals.metabolism(foe).unwrap();
    assert_eq!(theirs, other);
    assert!(Arc::ptr_eq(theirs.laws(), body(&back).laws()));
}

#[test]
fn other_body_laws_are_refused_and_the_slot_is_kept() {
    let texts = texts();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    let w = start(&texts);
    let with = |vitals| Definitions {
        vitals,
        ..defs(&texts)
    };
    // The same laws spelled differently are still another text.
    let note = format!("{}# later\n", texts.3);
    let rate = texts
        .3
        .replacen("overburdened\t850\t20", "overburdened\t850\t21", 1);
    assert_ne!(rate, texts.3);
    // A body living by other laws cannot be recorded under these.
    let mut other = texts.clone();
    other.3.clone_from(&rate);
    let stranger = start(&other);
    assert!(matches!(
        stranger.save_with(&path, defs(&texts)),
        Err(SaveError::LiveDefinitions)
    ));
    assert!(!path.exists());
    w.save_with(&path, defs(&texts)).unwrap();
    let bytes = std::fs::read(&path).unwrap();
    for changed in [None, Some(""), Some(&*note), Some(&*rate)] {
        assert!(matches!(
            World::resume_with(&path, with(changed)),
            Err(SaveError::IncompatibleDefinitions)
        ));
        assert!(matches!(
            w.save_with(&path, with(changed)),
            Err(SaveError::IncompatibleDefinitions)
        ));
    }
    assert!(matches!(
        stranger.save_with(&path, defs(&texts)),
        Err(SaveError::LiveDefinitions)
    ));
    assert_eq!(std::fs::read(&path).unwrap(), bytes);
}

/// Writes `w` with a valid checksum and the given laws, then reads it.
fn forged(w: &World, texts: &Texts, vitals: Option<&str>) -> Result<World, SaveError> {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    let state = w.save_state();
    let rules = state.population.appraisal().unwrap();
    let bytes = encode(
        &state,
        Some(&texts.0.text()),
        rules.as_deref(),
        Some(&texts.2),
        vitals,
        None,
    )
    .unwrap();
    std::fs::write(&path, bytes).unwrap();
    let definitions = Definitions {
        vitals: vitals.or(Some(&texts.3)),
        ..defs(texts)
    };
    World::resume_with(&path, definitions)
}

#[test]
fn a_body_no_law_allows_is_invalid() {
    let texts = texts();
    let w = start(&texts);
    let laws = Some(&*texts.3);
    let invalid = |r| matches!(r, Err(SaveError::Invalid));
    let full = body(&w).laws().burden_denominator();
    let with = |change: &dyn Fn(&mut Vitals)| {
        let mut w = w.clone();
        set(&mut w, change);
        w
    };
    let edge = with(&|v| (v.satiety, v.sp, v.burden_carry) = (1000, 32, full - 1));
    compare(&edge, &forged(&edge, &texts, laws).unwrap());
    let changes: [&dyn Fn(&mut Vitals); 5] = [
        &|v| v.satiety = 1001,
        &|v| v.sp = 33,
        &|v| v.burden_carry = full,
        &|v| v.burden_carry = u64::MAX,
        &|v| v.species = "elf".into(),
    ];
    for (i, change) in changes.into_iter().enumerate() {
        assert!(invalid(forged(&with(change), &texts, laws)), "change {i}");
    }
    // A body needs its laws, and laws that can be read.
    assert!(invalid(forged(&w, &texts, None)));
    assert!(invalid(forged(&w, &texts, Some("vitals\t1\t1\n"))));
    // Neither an item nor someone who cannot be hurt has a body.
    let resident = w.individuals.residents()[0];
    let (_, mut rows) = w.individuals.projection();
    let item = rows.find(|(_, parts)| parts.item.is_some()).unwrap().0;
    for id in [resident, item] {
        let mut w = w.clone();
        if id == resident {
            w.individuals.take_body(id);
        }
        w.individuals.make_metabolism(id, body(&w));
        assert!(invalid(forged(&w, &texts, laws)), "{id:?}");
    }
}

#[test]
fn a_world_without_bodies_records_no_laws() {
    let texts = texts();
    let region = RegionInput::from_seed(7, SurfaceTuning::for_radius(64));
    let w = World::challenged(
        7,
        &region,
        &texts.0,
        &texts.1,
        &texts.2,
        Dungeons::laid_by(&texts.4),
    )
    .unwrap();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    w.save_with(&path, defs(&texts)).unwrap();
    for vitals in [None, Some(&*texts.3), Some("not laws")] {
        let definitions = Definitions {
            vitals,
            ..defs(&texts)
        };
        let back = World::resume_with(&path, definitions).unwrap();
        compare(&w, &back);
        assert_eq!(back.vitals(), None);
        back.save_with(&path, definitions).unwrap();
    }
    // Laws nobody lives by are not something this build writes.
    assert!(matches!(
        forged(&w, &texts, Some(&texts.3)),
        Err(SaveError::Invalid)
    ));
}
