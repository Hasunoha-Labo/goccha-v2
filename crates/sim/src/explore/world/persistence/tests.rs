use super::*;
use crate::explore::definitions::{json, to_value};
use crate::explore::items::shipped::{CLAD, CONTENT, beetle, cached, edited};
use crate::explore::*;
use goccha_items::Wear;

fn compare(a: &World, b: &World) {
    assert_eq!(a.observe(), b.observe());
    assert_eq!(a.objects(), b.objects());
    assert_eq!(a.land_since(0), b.land_since(0));
    assert_eq!(a.clock, b.clock);
    assert_eq!(
        a.individuals.save_rows(a.control),
        b.individuals.save_rows(b.control)
    );
}

fn reopen(source: &World, path: &Path) -> World {
    let definitions = Definitions {
        content: Some(&CONTENT),
        ..Definitions::default()
    };
    source.save_with(path, definitions).unwrap();
    let resumed = World::resume_with(path, definitions).unwrap();
    assert_eq!(source.area, resumed.area);
    assert_eq!(source.seed(), resumed.seed());
    assert_eq!(source.calendar(), resumed.calendar());
    compare(source, &resumed);
    resumed
}

#[test]
fn persisted_pickup_and_refusal_during_commute_continue_through_return() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    let input = RegionInput::from_seed(7, SurfaceTuning::for_radius(64));
    // The shipped one stays at the store nearly all day.
    let stay = [("/schedule/dwell_seconds", 3)];
    let content = edited(&CONTENT, Kind::Shopkeeper, None, stay);
    let mut live = World::seeded(7, &input, Some(&content)).unwrap();
    let resident = live.individuals.residents()[0];
    let home = *live.individuals.resident_mut(resident).0;
    for _ in 0..5 {
        live.advance(MAX_TICKS_PER_ADVANCE * TICK_MICROS);
    }
    assert_ne!(*live.individuals.resident_mut(resident).0, home);
    let stone = &live.objects().items[0];
    let query = Query::PickUp(stone.observed_id);
    let take = Command::PickUp(stone.observed_id);
    live.apply(Command::MoveTo(stone.position)).unwrap();
    live.advance(TICK_MICROS + 321);
    for who in [live.control.0, resident] {
        live.individuals
            .read_character(who, |_, m, _| assert!(m.travel.is_some()));
    }
    compare(&live, &live.save_state().rebuild().unwrap());
    let mut other = reopen(&live, &path);
    for expected in [Ok(()), Err(Rejected::Pickup(PickupRefusal::Unavailable))] {
        assert_eq!(live.query(query), expected);
        assert_eq!(other.query(query), expected);
        assert_eq!(live.apply(take), expected);
        assert_eq!(other.apply(take), expected);
        compare(&live, &other);
        other = reopen(&other, &path);
    }
    let mut worked = false;
    for _ in 0..100 {
        let step = MAX_TICKS_PER_ADVANCE * TICK_MICROS;
        assert_eq!(live.advance(step), other.advance(step));
        compare(&live, &other);
        let (position, routine) = other.individuals.resident_mut(resident);
        let round = routine.round.as_ref().unwrap();
        match round.arrived_at.map(|_| round.at) {
            Some(0) if !worked => {
                worked = true;
                other = reopen(&other, &path);
            }
            Some(1) if worked => {
                assert_eq!(*position, home);
                let bag = other.objects().bag;
                assert_eq!((bag.used_slots, bag.weight_g), (1, 2400));
                assert_eq!(bag.items[0].observed_id, stone.observed_id);
                return;
            }
            _ => {}
        }
    }
    panic!("commuter did not return");
}

#[test]
fn bad_files_and_incomplete_replacements_leave_both_games_intact() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("旅");
    let bad = dir.path().join("bad");
    let mut live = World::new(fixture::frontier(), 42);
    let saved = reopen(&live, &path);
    let bytes = std::fs::read(&path).unwrap();
    live.advance(TICK_MICROS);
    let before = live.clone();
    for at in MAGIC.len()..MAGIC.len() + STAMP.len() {
        let mut incompatible = bytes[..bytes.len() - 4].to_vec();
        incompatible[at] ^= 1;
        incompatible.extend(crc32fast::hash(&incompatible).to_le_bytes());
        std::fs::write(&bad, &incompatible).unwrap();
        assert!(matches!(
            World::resume(&bad),
            Err(SaveError::UnsupportedVersion)
        ));
        assert!(matches!(
            live.save(&bad),
            Err(SaveError::UnsupportedVersion)
        ));
        assert_eq!(std::fs::read(&bad).unwrap(), incompatible);
    }
    let mut damaged = bytes.clone();
    damaged[MAGIC.len() + STAMP.len() + 2] ^= 1;
    let mut state = live.save_state();
    state.population.rows[0].0 += 1; // dangling control, valid checksum
    for data in [
        damaged,
        bytes[..bytes.len() - 1].to_vec(),
        bytes[..MAGIC.len() + STAMP.len() - 1].to_vec(),
        encode(&state, None, None, None, None, None).unwrap(),
    ] {
        std::fs::write(&bad, data).unwrap();
        assert!(matches!(World::resume(&bad), Err(SaveError::Invalid)));
    }
    for fail in [true, false] {
        let err = replace((&live, None), &path, Definitions::default(), |file| {
            file.write_all(&bytes[..bytes.len() / 2])?;
            if fail {
                Err(io::Error::other("interrupted"))
            } else {
                Ok(())
            }
        });
        assert!(err.is_err());
        assert_eq!(std::fs::read(&path).unwrap(), bytes);
        compare(&saved, &World::resume(&path).unwrap());
        assert_eq!(live, before);
    }
    assert_eq!(std::fs::read_dir(dir.path()).unwrap().count(), 2);
}

#[test]
fn equipment_keeps_its_definition_and_damage_and_unknown_revisions_never_replace_it() {
    use crate::explore::step;
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gear");
    // Some of every kind.
    const WORN: Wear = Wear {
        plain: 1,
        cuts: 20,
        holes: 300,
        dents: 4000,
        hardest: 800,
    };
    let shipped = &*CONTENT;
    let make = |content: &Content| {
        let mut w = World::new(fixture::frontier(), 7);
        let gear = catalog(content).equipment("scale_armor", "iron").unwrap();
        let gear = gear.with_wear(WORN).unwrap();
        let position = w.observe().player.position;
        step::populate(
            &mut w.individuals,
            &w.area,
            w.tuning,
            [(1, (position, gear))].into(),
            Default::default(),
        );
        w.refresh_objects();
        w.apply(Command::PickUp(w.objects().items[0].observed_id))
            .unwrap();
        w
    };
    let with = |content| Definitions {
        content,
        ..Default::default()
    };
    let live = make(shipped);
    live.save_with(&path, with(Some(shipped))).unwrap();
    let restored = World::resume_with(&path, with(Some(shipped))).unwrap();
    compare(&live, &restored);
    let gear = restored
        .individuals
        .projection()
        .1
        .find_map(|(_, parts)| parts.item)
        .unwrap();
    assert_eq!(gear.wear(), Some(WORN));
    let armor = Some("scale_armor");
    let adjusted = edited(shipped, Kind::Item, armor, [("/base_weight_grams", 6300)]);
    let unknown = make(&adjusted);
    assert!(matches!(
        unknown.save_with(&path, with(Some(shipped))),
        Err(SaveError::LiveDefinitions)
    ));
    for text in [None, Some(&*adjusted)] {
        assert!(matches!(
            World::resume_with(&path, with(text)),
            Err(SaveError::IncompatibleDefinitions)
        ));
        assert!(matches!(
            live.save_with(&path, with(text)),
            Err(SaveError::IncompatibleDefinitions)
        ));
    }
    compare(
        &live,
        &World::resume_with(path, with(Some(shipped))).unwrap(),
    );
}

#[test]
fn named_walk_keeps_each_frame_including_pauses_and_refusals() {
    let scenario = crate::scenario::load("region_walk", Some(&CONTENT), |file| {
        std::fs::read(format!("../../client/scenarios/{file}")).ok()
    })
    .unwrap();
    let mut live = scenario.world;
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("walk");
    let mut other = reopen(&live, &path);
    for input in scenario.inputs {
        assert_eq!(input.run(&mut live), input.run(&mut other));
        other = reopen(&other, &path);
        compare(&live, &other);
    }
}

fn gate() -> World {
    World::from_definitions(
        fixture::gate(),
        7,
        "1\t4608\t12800\t地上\t1",
        &[fixture::resident(1, (4608, 12800), "人")],
    )
    .unwrap()
}

#[test]
fn a_changed_floor_layout_refuses_the_old_file_and_keeps_its_bytes() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("floor");
    let mut live = gate();
    live.apply(Command::UseStairs).unwrap();
    assert!(live.return_stair().is_some());
    reopen(&live, &path);
    let mut state = live.save_state();
    assert_eq!(state.floors.len(), 1);
    // Stand in for a later generator: the stored layout no longer matches.
    state.floors[0].1 ^= 1;
    let older = encode(&state, None, None, None, None, None).unwrap();
    std::fs::write(&path, &older).unwrap();
    assert!(matches!(
        World::resume(&path),
        Err(SaveError::IncompatibleDefinitions)
    ));
    assert!(matches!(
        live.save(&path),
        Err(SaveError::IncompatibleDefinitions)
    ));
    assert_eq!(std::fs::read(&path).unwrap(), older);
    // A missing or extra floor is a different layout as well.
    for change in [
        |s: &mut WorldState| s.floors.clear(),
        |s: &mut WorldState| {
            let extra = s.floors[0];
            s.floors.push(extra);
        },
    ] {
        let mut state = live.save_state();
        change(&mut state);
        std::fs::write(&path, encode(&state, None, None, None, None, None).unwrap()).unwrap();
        assert!(matches!(
            World::resume(&path),
            Err(SaveError::IncompatibleDefinitions)
        ));
    }
}

// The bridge always passes its current files. A journey without equipment or
// appraisal records neither, so editing those tables cannot strand it.
#[test]
fn a_plain_journey_records_no_unused_definitions() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("plain");
    let appraisal = std::fs::read_to_string("../../content/knowledge/appraisal.tsv").unwrap();
    let real = Definitions {
        content: Some(&CONTENT),
        appraisal: Some(&appraisal),
        combat: Some("combat\t1\t2\n"),
        vitals: Some("vitals\t1\t1\n"),
        dungeons: None,
    };
    let mut live = gate();
    live.apply(Command::UseStairs).unwrap();
    live.save_with(&path, real).unwrap();
    let lighter = edited(
        &CONTENT,
        Kind::Item,
        Some("vest"),
        [("/base_weight_grams", 1)],
    );
    let edited = Definitions {
        content: Some(&lighter),
        ..Default::default()
    };
    for definitions in [real, Definitions::default(), edited] {
        compare(&live, &World::resume_with(&path, definitions).unwrap());
        live.save_with(&path, definitions).unwrap();
    }
}

// The game's own start: issued and cached gear, stocked supplies and an
// appraiser, all from the real content tables.
mod expedition {
    use super::*;
    use crate::explore::BagAction::*;

    mod body;
    mod fight;
    mod start;
    mod view;

    /// The definitions the game starts from: the JSON set, appraisal, combat, vitals, and the layouts
    /// beside the shipped places.
    type Texts = (Content, String, String, String, String);

    fn content(file: &str) -> String {
        std::fs::read_to_string(
            Path::new(env!("CARGO_MANIFEST_DIR"))
                .join("../../content")
                .join(file),
        )
        .unwrap()
    }

    fn texts() -> Texts {
        (
            CONTENT.clone(),
            content("knowledge/appraisal.tsv"),
            content("../client/combat.tsv"),
            content("vitals/metabolism.tsv"),
            content("dungeons/layouts.tsv"),
        )
    }

    /// The same with a golden sword in the cache. Its weight takes the whole
    /// kit over the threshold; the shipped silver one is lighter than iron.
    fn heavy_texts() -> Texts {
        let mut texts = texts();
        texts.0 = cached(&texts.0, "gold");
        texts
    }

    fn defs((items, rules, combat, vitals, layouts): &Texts) -> Definitions<'_> {
        Definitions {
            content: Some(items),
            appraisal: Some(rules),
            combat: Some(combat),
            vitals: Some(vitals),
            dungeons: Some(Dungeons::laid_by(layouts)),
        }
    }

    fn take(w: &mut World, name: &str) -> ObservedId {
        let id = w
            .objects()
            .items
            .iter()
            .find(|i| i.name == name)
            .unwrap_or_else(|| panic!("{name} on the ground"))
            .observed_id;
        w.apply(Command::PickUp(id)).unwrap();
        id
    }

    struct Kit {
        sword: ObservedId,
        vest: ObservedId,
        rare: ObservedId,
        stone: ObservedId,
        scroll: ObservedId,
    }

    /// Moved, rotated, worn, mended and appraised: every bag fact #156 adds.
    fn played(texts: &Texts) -> (World, Kit) {
        let region = RegionInput::from_seed(7, SurfaceTuning::for_radius(64));
        let mut w = World::expedition(
            7,
            &region,
            &texts.0,
            &texts.1,
            &texts.2,
            &texts.3,
            Dungeons::laid_by(&texts.4),
        )
        .unwrap();
        let sword = take(&mut w, "鉄製の剣");
        let spear = take(&mut w, "鉄製の槍");
        w.bag_action(Move(spear, 3, 3)).unwrap();
        w.bag_action(Rotate(sword)).unwrap();
        let vest = take(&mut w, "鉄製の胸当て");
        let rare = take(&mut w, "未鑑定の剣");
        let stone = take(&mut w, "砥石");
        take(&mut w, "砥石");
        take(&mut w, "薬草軟膏");
        let scroll = take(&mut w, "鑑定の巻物");
        w.bag_action(Equip(sword)).unwrap();
        w.bag_action(Equip(vest)).unwrap();
        w.bag_action(Use(stone)).unwrap();
        w.bag_action(Identify(rare)).unwrap();
        w.advance(3 * TICK_MICROS);
        (
            w,
            Kit {
                sword,
                vest,
                rare,
                stone,
                scroll,
            },
        )
    }

    const SLOT: &str = "GOCCHA_EXPEDITION_TEST_DIR";

    #[test]
    fn issued_supplies_layout_wear_and_appraisal_continue_in_a_new_process() {
        let texts = texts();
        if let Some(dir) = std::env::var_os(SLOT) {
            played(&texts)
                .0
                .save_with(Path::new(&dir).join("journey"), defs(&texts))
                .unwrap();
            return;
        }
        let dir = tempfile::tempdir().unwrap();
        let name = module_path!().split_once("::").unwrap().1;
        let status = std::process::Command::new(std::env::current_exe().unwrap())
            .env(SLOT, dir.path())
            .args([
                "--exact",
                &format!(
                    "{name}::issued_supplies_layout_wear_and_appraisal_continue_in_a_new_process"
                ),
            ])
            .status()
            .unwrap();
        assert!(status.success());
        let path = dir.path().join("journey");
        let (mut a, kit) = played(&texts);
        let mut b = World::resume_with(&path, defs(&texts)).unwrap();
        // Every resolved piece, label, placement and the appraiser's record.
        assert_eq!(a, b);
        compare(&a, &b);
        assert_eq!(a.equipment(), b.equipment());
        let bag = b.objects().bag;
        let row = |id| bag.items.iter().find(|r| r.observed_id == id).unwrap();
        assert!(row(kit.sword).equipped && row(kit.vest).equipped);
        assert_eq!(row(kit.sword).durability.unwrap().left, 3600);
        assert!(row(kit.stone).identified && row(kit.scroll).identified);
        let rare = b.appraisal(kit.rare).unwrap();
        assert!(rare.identified || rare.retry_tick.is_some(), "{rare:?}");
        // Resuming never issues the departure again.
        let ground = |w: &World| w.objects().items.len();
        assert_eq!(ground(&a), ground(&b));
        assert_eq!(World::resume_with(&path, defs(&texts)).unwrap(), b);
        // Both copies take the same next steps, including a stack use.
        let next = [
            Use(kit.stone),
            Unequip(kit.vest),
            IdentifyScroll(kit.rare),
            Unequip(kit.sword),
            Pack,
        ];
        for action in next {
            assert_eq!(a.bag_action(action), b.bag_action(action), "{action:?}");
            assert_eq!(a.advance(TICK_MICROS), b.advance(TICK_MICROS));
            assert_eq!(a, b);
            assert_eq!(a.equipment(), b.equipment());
            b.save_with(&path, defs(&texts)).unwrap();
            b = World::resume_with(&path, defs(&texts)).unwrap();
            assert_eq!(a, b);
        }
    }

    #[test]
    fn the_game_start_refuses_saves_without_its_tables_and_keeps_the_slot() {
        let texts = texts();
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("journey");
        let (w, _) = played(&texts);
        for missing in [
            Definitions::default(),
            Definitions {
                content: None,
                ..defs(&texts)
            },
            Definitions {
                appraisal: None,
                ..defs(&texts)
            },
            Definitions {
                combat: None,
                ..defs(&texts)
            },
            Definitions {
                vitals: None,
                ..defs(&texts)
            },
            Definitions {
                dungeons: None,
                ..defs(&texts)
            },
            Definitions {
                dungeons: Some(Dungeons::laid_by("layouts\t1\t1\n")),
                ..defs(&texts)
            },
        ] {
            assert!(matches!(
                w.save_with(&path, missing),
                Err(SaveError::LiveDefinitions)
            ));
        }
        assert!(!path.exists());
        w.save_with(&path, defs(&texts)).unwrap();
        let bytes = std::fs::read(&path).unwrap();
        // Until definitions are compared per reference (a #98 follow-up), an
        // added unrelated record is another set: refused, never overwritten.
        let bandage = json!({
            "id": "bandage",
            "name": "包帯",
            "base_weight_grams": 50,
            "size": {"width_units": 60, "height_units": 60, "thickness_units": 60},
            "kind": {"supply": {"effect": {"heal": {"hp_points": 3}}}},
        });
        let more = edited(&texts.0, Kind::Item, Some("bandage"), [("", bandage)]);
        let note = format!("{}# later\n", texts.2);
        let meal = texts.3.replacen("\t750\t6\n", "\t750\t7\n", 1);
        assert_ne!(meal, texts.3);
        let ruins = texts.4.replacen("style\truins\t44", "style\truins\t45", 1);
        assert_ne!(ruins, texts.4);
        for other in [
            Definitions {
                content: Some(&more),
                ..defs(&texts)
            },
            Definitions {
                combat: Some(&note),
                ..defs(&texts)
            },
            Definitions {
                vitals: Some(&meal),
                ..defs(&texts)
            },
            Definitions {
                dungeons: Some(Dungeons::laid_by(&ruins)),
                ..defs(&texts)
            },
            Definitions {
                dungeons: None,
                ..defs(&texts)
            },
        ] {
            assert!(matches!(
                World::resume_with(&path, other),
                Err(SaveError::IncompatibleDefinitions)
            ));
            assert!(matches!(
                w.save_with(&path, other),
                Err(SaveError::IncompatibleDefinitions)
            ));
        }
        assert_eq!(std::fs::read(&path).unwrap(), bytes);
    }
}
