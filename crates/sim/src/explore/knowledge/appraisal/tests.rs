use super::*;
use crate::explore::{
    Command, Content, TICK_MICROS,
    ability::{Abilities, Able},
    appraisal::{KnowledgeSource, OWN_TABLE},
    fixture,
    identity::Control,
    items::shipped::{OWN, circulating, def_gear_weight, def_hardness, def_plate_depth, unweighed},
    step,
};
use std::path::Path;

/// The table and the traveller are of these tests' own: the shipped ones may be tuned.
fn rules() -> String {
    OWN_TABLE.into()
}

fn born(w: &mut World, change: impl FnOnce(&mut Able)) {
    let mut born = Able {
        strength: 10,
        dexterity: 10,
        vitality: 10,
        perception: 10,
        intellect: 11,
    };
    change(&mut born);
    let effects = *OWN.ability_effects();
    w.individuals
        .give_abilities(w.control.0, Abilities { born, effects });
}

fn scene(text: &str, material: &str, broken: bool) -> World {
    let mut w = World::new(fixture::frontier(), 11);
    born(&mut w, |_| ());
    let at = w.observe().player.position;
    let catalog = crate::explore::catalog(&OWN);
    let mut armor = catalog.equipment("scale_armor", material).unwrap();
    let mut spare = catalog.equipment("vest", material).unwrap();
    if broken {
        armor.damage(u32::MAX);
        spare.damage(u32::MAX);
    }
    step::populate(
        &mut w.individuals,
        &w.area,
        w.tuning,
        [(1, (at, armor)), (2, (at, spare))].into(),
        [(
            1,
            (
                at,
                crate::explore::residents::placed(&crate::explore::fixture::resident(
                    1,
                    (0, 0),
                    "旅人",
                )),
            ),
        )]
        .into(),
    );
    w.refresh_objects();
    w.with_appraisal(AppraisalRules::parse(text).unwrap())
        .unwrap()
}

fn held(text: &str) -> (World, ObservedId) {
    let mut w = scene(text, "adamantite", false);
    let id = w.objects().items[0].observed_id;
    w.apply(Command::PickUp(id)).unwrap();
    (w, id)
}

#[test]
fn refusal_and_queries_are_inert_and_public_fields_conceal_material() {
    for material in circulating() {
        conceals(&material);
    }
}

fn conceals(material: &str) {
    let mut a = scene(&rules(), "iron", false);
    let mut b = scene(&rules(), material, true);
    let id = a.objects().items[0].observed_id;
    assert_eq!(a.objects(), b.objects());
    for w in [&mut a, &mut b] {
        let before = w.clone();
        for target in [id, ObservedId(u32::MAX.try_into().unwrap())] {
            assert_eq!(w.appraisal(target), Err(AppraisalRefusal::Unavailable));
            assert_eq!(w.identify(target), Err(AppraisalRefusal::Unavailable));
        }
        assert_eq!(*w, before);
        w.apply(Command::PickUp(id)).unwrap();
        let before = w.clone();
        let v = w.appraisal(id).unwrap();
        assert_eq!(v.material, None);
        assert!(!v.identified);
        assert_eq!(*w, before);
    }
    assert_eq!(a.appraisal(id), b.appraisal(id));
    let (shown, other) = (a.objects(), b.objects());
    assert_eq!(unweighed(shown), unweighed(other));
    // Each shows its own weight and nothing else of its own.
    let iron_armor_g = def_gear_weight(&OWN, "scale_armor", "iron");
    let row = &a.objects().bag.items[0];
    assert_eq!(
        (row.name.as_str(), row.weight_g),
        ("未鑑定の鱗鎧", iron_armor_g)
    );
    assert_eq!(row.gear_stats, None);
    assert!(
        row.actions.contains(&crate::explore::ItemAction::Equip),
        "broken state stays hidden"
    );
    let real = def_gear_weight(&OWN, "scale_armor", material);
    let bag = b.objects().bag;
    assert_eq!((bag.items[0].weight_g, bag.weight_g), (real, real));
    assert_eq!(a.identify(id).unwrap().material.as_deref(), Some("iron"));
    assert_eq!(a.objects().bag.weight_g, iron_armor_g);
    assert_eq!(a.objects().bag.items[0].name, "鉄製の鱗鎧");
    assert_eq!(
        a.objects().bag.items[0].gear_stats,
        Some(crate::explore::GearStats::Armor {
            thickness: def_plate_depth(&OWN, "scale_armor"),
            hardness: def_hardness(&OWN, "iron"),
        })
    );
    let broken = b.clone();
    assert_eq!(
        b.bag_action(crate::explore::BagAction::Equip(id)),
        Err(crate::explore::BagRefusal::Unavailable)
    );
    assert_eq!(b, broken);
}

#[test]
fn cooldown_survives_reconstruction_and_releases_at_the_exact_tick() {
    let text = rules()
        .replace("15\t1920", "15\t3")
        .replace("5\t95", "0\t0");
    let (mut w, id) = held(&text);
    assert_eq!(w.identify(id).unwrap().retry_tick, Some(3));
    let other = w.objects().items[0].observed_id;
    w.apply(Command::PickUp(other)).unwrap();
    assert!(w.appraisal(other).unwrap().can_identify().is_ok());
    let mut resumed = w.save_state().rebuild().unwrap();
    let different = AppraisalRules::parse(&text.replace("15\t3", "15\t4")).unwrap();
    assert_eq!(
        resumed.clone().with_appraisal(different),
        Err(AppraisalRefusal::RulesChanged)
    );
    for current in [&mut w, &mut resumed] {
        current.advance(TICK_MICROS * 2);
        let before = current.clone();
        assert_eq!(
            current.appraisal(id).unwrap().can_identify(),
            Err(AppraisalRefusal::Cooldown(3))
        );
        assert_eq!(current.identify(id), Err(AppraisalRefusal::Cooldown(3)));
        assert_eq!(*current, before);
        current.advance(TICK_MICROS);
        assert_eq!(current.appraisal(id).unwrap().retry_tick, None);
        assert_eq!(current.identify(id).unwrap().retry_tick, Some(6));
    }
    assert_eq!(w.appraisal(id), resumed.appraisal(id));
    assert_eq!(w.appraisal_learning(), resumed.appraisal_learning());
}

#[test]
fn another_holder_can_try_the_same_individual_and_cannot_erase_the_first_memory() {
    let (mut w, id) = held(&rules().replace("5\t95", "0\t0"));
    let first = w.control;
    let second = Control(w.individuals.residents()[0]);
    let target = w.individuals.held_target(first.0, id).unwrap();
    let failed = w.identify(id).unwrap();
    assert_eq!(failed.retry_tick, Some(1920));
    w.individuals.drop_for_appraisal_test(first.0, target);
    w.refresh_objects();
    w.control = second;
    w.apply(Command::PickUp(id)).unwrap();
    assert_eq!(w.individuals.held_target(second.0, id).unwrap(), target);
    assert_eq!(w.appraisal(id).unwrap().retry_tick, None);
    w.individuals
        .reveal(second.0, target, KnowledgeSource::Scroll)
        .unwrap();
    assert_eq!(
        w.appraisal(id).unwrap().material.as_deref(),
        Some("adamantite")
    );
    w.individuals.drop_for_appraisal_test(second.0, target);
    w.refresh_objects();
    w.control = first;
    w.apply(Command::PickUp(id)).unwrap();
    assert_eq!(w.appraisal(id).unwrap(), failed);
}

#[test]
fn successful_actions_reveal_once_even_during_cooldown_without_replacing_the_item() {
    for source in [
        KnowledgeSource::Equip,
        KnowledgeSource::Use,
        KnowledgeSource::Scroll,
    ] {
        let (mut w, id) = held(&rules().replace("5\t95", "0\t0"));
        let actor = w.control.0;
        let target = w.individuals.held_target(actor, id).unwrap();
        let original = w.individuals.item(target);
        let bag = w.objects().bag;
        w.identify(id).unwrap();
        w.individuals.reveal(actor, target, source).unwrap();
        let view = w.appraisal(id).unwrap();
        assert_eq!(view.source, Some(source));
        assert_eq!(view.retry_tick, None);
        assert_eq!(w.objects().bag.items.len(), bag.items.len());
        assert_eq!(w.individuals.item(target), original);
        let before = w.clone();
        assert_eq!(
            w.individuals.reveal(actor, target, KnowledgeSource::Scroll),
            Err(AppraisalRefusal::AlreadyKnown)
        );
        assert_eq!(w.identify(id), Err(AppraisalRefusal::AlreadyKnown));
        assert_eq!(w, before);
        assert_eq!(w.save_state().rebuild().unwrap().appraisal(id), Ok(view));
    }
}

#[test]
fn same_roll_different_stat_skill_perk_difficulty_and_limits() {
    // Seed 11, observer-local item 1 at tick zero rolls 63. Baseline is 64%.
    let text = rules();
    for (from, to, expected) in [
        ("20\t15", "21\t15", false),
        ("5\t95", "5\t63", false),
        ("5\t95", "64\t95", true),
        ("40\t4", "36\t4", false),
    ] {
        let (mut w, id) = held(&text.replace(from, to));
        assert_eq!(w.identify(id).unwrap().identified, expected, "{to}");
    }
    let (mut duller, id) = held(&text);
    born(&mut duller, |able| able.intellect -= 1);
    let seeing = |more: u8| {
        let mut w = duller.clone();
        born(&mut w, |able| {
            able.intellect -= 1;
            able.perception += more;
        });
        w.identify(id).unwrap().identified
    };
    // Four points of perception above its threshold make up for one of intellect.
    assert_eq!([0, 3, 4].map(seeing), [false, false, true]);
    assert!(!duller.identify(id).unwrap().identified);
    let hard = text.replace("20\t15", "24\t15");
    let (mut novice, id) = held(&hard);
    let mut trained = novice.clone();
    assert!(!novice.identify(id).unwrap().identified);
    assert_eq!(trained.learn_arcane_appraiser().unwrap().learned_bonus, 12);
    assert_eq!(
        trained.identify(id).unwrap().source,
        Some(KnowledgeSource::Skill)
    );
    let (mut mage, id) = held(&hard.replace("novice\t1", "novice\t2"));
    assert!(mage.identify(id).unwrap().identified);
}

#[test]
fn learned_effects_and_knowledge_survive_loss_of_each_temporary_source() {
    let text = rules()
        .replace("5\t95", "100\t100")
        .replace("0\t20\t10", "0\t12\t10");
    let (mut w, id) = held(&text);
    born(&mut w, |able| (able.intellect, able.dexterity) = (14, 12));
    let actor = w.control.0;
    let target = w.individuals.held_target(actor, id).unwrap();
    w.learn_arcane_appraiser().unwrap();
    assert_eq!(
        w.learn_arcane_appraiser(),
        Err(AppraisalRefusal::Requirements)
    );
    let known = w.identify(id).unwrap();
    let learned = w.learn_arcane_appraiser().unwrap();
    assert_eq!(
        (learned.magic, learned.xp, learned.learned_bonus),
        (2, 12, 24)
    );
    assert_eq!(w.learn_arcane_appraiser(), Err(AppraisalRefusal::MaxRank));
    w.individuals.appraiser_mut(actor).unwrap().set_body(true);
    for _ in 0..2 {
        w.individuals.appraisal_focus(actor, target, true).unwrap();
    }
    assert_eq!(w.appraisal_learning().unwrap().equipment_bonus, 8);
    w.individuals.appraisal_focus(actor, target, false).unwrap();
    assert_eq!(w.appraisal_learning().unwrap().body_bonus, 5);
    w.individuals.appraiser_mut(actor).unwrap().set_body(false);
    assert_eq!(w.appraisal_learning(), Some(learned));
    assert_eq!(w.appraisal(id), Ok(known));
}

#[test]
fn invalid_tuning_is_rejected_at_load() {
    for (from, to) in [
        ("appraisal\t2\t1", "appraisal\t1\t1"),
        ("appraisal\t2\t1", "appraisal\t2\t0"),
        ("novice\t1", "novice\t0"),
        ("5\t95", "96\t95"),
        ("5\t95", "5\t101"),
        ("1920", "0"),
        ("20\t10\n", "20\t1\n"),
        ("8\t5\t0", "8\t0\t0"),
        ("appraiser\t2", "appraiser\t3"),
        ("focus", "unknown"),
    ] {
        let text = rules().replace(from, to);
        assert_ne!(text, rules(), "{from}");
        assert!(AppraisalRules::parse(&text).is_err(), "{to}");
    }
}

#[test]
fn practice_depends_on_target_and_outcome_and_temporary_help_changes_the_roll() {
    let text = rules().replace("5\t95", "100\t100");
    for (broken, xp) in [(false, 12), (true, 15)] {
        let mut w = scene(&text, "iron", broken);
        let id = w.objects().items[0].observed_id;
        w.apply(Command::PickUp(id)).unwrap();
        w.identify(id).unwrap();
        assert_eq!(w.appraisal_learning().unwrap().xp, xp);
    }
    let (mut w, id) = held(&rules().replace("20\t15", "24\t15"));
    let focus = w.objects().items[0].observed_id;
    w.apply(Command::PickUp(focus)).unwrap();
    let actor = w.control.0;
    let target = w.individuals.held_target(actor, focus).unwrap();
    w.individuals
        .reveal(actor, target, KnowledgeSource::Equip)
        .unwrap();
    w.individuals.appraisal_focus(actor, target, true).unwrap();
    let mut without = w.clone();
    without
        .individuals
        .appraisal_focus(actor, target, false)
        .unwrap();
    assert!(!without.identify(id).unwrap().identified);
    assert_eq!(without.appraisal_learning().unwrap().xp, 0);
    assert!(w.identify(id).unwrap().identified);
    assert_eq!(w.appraisal_learning().unwrap().xp, 12);
}

#[test]
fn replacing_the_local_land_memory_does_not_reset_character_progress() {
    let (mut w, id) = held(&rules());
    let actor = w.control.0;
    w.learn_arcane_appraiser().unwrap();
    let identified = w.identify(id).unwrap();
    let learned = w.appraisal_learning().unwrap();
    let mut memory = crate::explore::knowledge::Knowledge::new(&w.area, w.tuning);
    memory.perceive(&w.area, w.observe().player.cell, 0);
    *w.individuals.character_mut(actor).2 = memory;
    let resumed = w
        .save_state()
        .rebuild()
        .unwrap()
        .with_appraisal(AppraisalRules::parse(&rules()).unwrap())
        .unwrap();
    assert_eq!(resumed.appraisal(id), Ok(identified));
    assert_eq!(resumed.appraisal_learning(), Some(learned));
}

// The file carries the definition and progress; nothing is shared with the
// writer process. The holder goes underground before saving.
mod checkpoint {
    use super::*;
    use crate::explore::{Definitions, MAX_TICKS_PER_ADVANCE, SaveError};

    fn retrying() -> String {
        rules()
            .replace("15\t1920", "15\t3")
            .replace("5\t95", "10\t10")
    }

    fn kit(text: &str) -> (World, [ObservedId; 2]) {
        let mut w = World::from_definitions(
            fixture::gate(),
            11,
            "1\t4608\t12800\t石\t1",
            &[fixture::resident(1, (4608, 12800), "人")],
        )
        .unwrap();
        born(&mut w, |_| ());
        let at = w.observe().player.position;
        let catalog = crate::explore::catalog(&OWN);
        let mut broken = catalog.equipment("scale_armor", "iron").unwrap();
        broken.damage(u32::MAX);
        let fine = catalog.equipment("scale_armor", "adamantite").unwrap();
        step::populate(
            &mut w.individuals,
            &w.area,
            w.tuning,
            [(1, (at, fine)), (2, (at, broken))].into(),
            Default::default(),
        );
        w.refresh_objects();
        let gear: Vec<_> = w
            .objects()
            .items
            .into_iter()
            .filter(|i| i.appearance == "scale_armor")
            .map(|i| i.observed_id)
            .collect();
        for &id in &gear {
            w.apply(Command::PickUp(id)).unwrap();
        }
        let w = w
            .with_appraisal(AppraisalRules::parse(text).unwrap())
            .unwrap();
        (w, [gear[0], gear[1]])
    }

    fn until_known(w: &mut World, id: ObservedId) {
        for _ in 0..32 {
            let v = w.identify(id).unwrap();
            if v.identified {
                return;
            }
            while w.observe().tick < v.retry_tick.unwrap() {
                w.advance(MAX_TICKS_PER_ADVANCE * TICK_MICROS);
            }
        }
        panic!("never identified");
    }

    // A learned rank, body and equipment help, a skill and a scroll result.
    fn practiced() -> (World, [ObservedId; 2]) {
        let (mut w, [fine, broken]) = kit(&rules());
        let actor = w.control.0;
        w.learn_arcane_appraiser().unwrap();
        w.individuals.appraiser_mut(actor).unwrap().set_body(true);
        let target = w.individuals.held_target(actor, fine).unwrap();
        w.individuals.appraisal_focus(actor, target, true).unwrap();
        until_known(&mut w, broken);
        w.individuals
            .reveal(actor, target, KnowledgeSource::Scroll)
            .unwrap();
        w.apply(Command::UseStairs).unwrap();
        w.advance(TICK_MICROS * 7);
        (w, [fine, broken])
    }

    // Stop at the first failure, while its retry tick is still ahead.
    fn pending() -> (World, [ObservedId; 2]) {
        let (mut w, ids) = kit(&retrying());
        for id in ids {
            loop {
                let v = w.identify(id).unwrap();
                if v.retry_tick.is_some() {
                    w.apply(Command::UseStairs).unwrap();
                    return (w, ids);
                }
                if v.identified {
                    break;
                }
            }
        }
        panic!("no failure to carry");
    }

    fn with<'a>(items: &'a Content, appraisal: Option<&'a str>) -> Definitions<'a> {
        Definitions {
            content: Some(items),
            appraisal,
            ..Default::default()
        }
    }

    fn same(a: &World, b: &World, ids: [ObservedId; 2]) {
        assert_eq!(a.observe(), b.observe());
        assert_eq!(a.objects(), b.objects());
        assert_eq!(a.land_since(0), b.land_since(0));
        assert_eq!(a.appraisal_learning(), b.appraisal_learning());
        for id in ids {
            assert_eq!(a.appraisal(id), b.appraisal(id));
        }
        assert_eq!(
            a.individuals.save_rows(a.control),
            b.individuals.save_rows(b.control)
        );
    }

    // Recompute the checksum so the damage reaches the decoder and rebuild.
    fn seal(mut bytes: Vec<u8>) -> Vec<u8> {
        let end = bytes.len() - 4;
        let sum = crc32fast::hash(&bytes[..end]).to_le_bytes();
        bytes[end..].copy_from_slice(&sum);
        bytes
    }

    // Tamper resistance is out of scope: a damaged file may load. It must
    // never panic, replace the slot with a different game or touch the world.
    #[test]
    fn damaged_payloads_never_panic_or_disturb_the_live_world() {
        use std::panic::{AssertUnwindSafe, catch_unwind};
        let dir = tempfile::tempdir().unwrap();
        let (slot, damaged) = (dir.path().join("journey"), dir.path().join("damaged"));
        let items = &*OWN;
        let defaults = rules();
        let defs = with(items, Some(&defaults));
        let (w, _) = practiced();
        w.save_with(&slot, defs).unwrap();
        let bytes = std::fs::read(&slot).unwrap();
        let before = w.clone();
        // Resealing alone keeps the file loadable, so each case tests its damage.
        std::fs::write(&damaged, seal(bytes.clone())).unwrap();
        assert!(World::resume_with(&damaged, defs).is_ok());
        let body = 8..bytes.len() - 4;
        let flips = body.clone().map(|i| {
            let mut b = bytes.clone();
            b[i] ^= 0xff;
            b
        });
        let cuts = body.map(|end| {
            let mut b = bytes[..end].to_vec();
            b.extend([0; 4]);
            b
        });
        let (mut loaded, mut other) = (0, 0);
        for (n, case) in flips.chain(cuts).map(seal).enumerate() {
            std::fs::write(&damaged, &case).unwrap();
            let result = catch_unwind(AssertUnwindSafe(|| World::resume_with(&damaged, defs)));
            match result.expect("resume panicked") {
                Ok(_) => loaded += 1,
                Err(SaveError::IncompatibleDefinitions) => other += 1,
                Err(_) => {}
            }
            if n % 61 == 0 {
                let saved = catch_unwind(AssertUnwindSafe(|| w.save_with(&damaged, defs)));
                assert!(saved.is_ok(), "save panicked on case {n}");
                assert_eq!(w, before);
            }
        }
        eprintln!(
            "damaged payloads: {} bytes, {loaded} loaded, {other} other definitions",
            bytes.len()
        );
        assert_eq!(std::fs::read(&slot).unwrap(), bytes);
    }

    const SLOT: &str = "GOCCHA_APPRAISAL_TEST_DIR";

    #[test]
    fn progress_continues_after_the_writer_exits() {
        let items = &*OWN;
        if let Some(dir) = std::env::var_os(SLOT) {
            let dir = Path::new(&dir);
            let defaults = rules();
            let practiced_rules = with(items, Some(&defaults));
            practiced()
                .0
                .save_with(dir.join("practiced"), practiced_rules)
                .unwrap();
            let text = retrying();
            pending()
                .0
                .save_with(dir.join("pending"), with(items, Some(&text)))
                .unwrap();
            return;
        }
        let dir = tempfile::tempdir().unwrap();
        let name = module_path!().split_once("::").unwrap().1;
        let status = std::process::Command::new(std::env::current_exe().unwrap())
            .env(SLOT, dir.path())
            .args([
                "--exact",
                &format!("{name}::progress_continues_after_the_writer_exits"),
            ])
            .status()
            .unwrap();
        assert!(status.success());

        let defaults = rules();
        let (mut a, ids) = practiced();
        let mut b =
            World::resume_with(dir.path().join("practiced"), with(items, Some(&defaults))).unwrap();
        assert!(a.return_stair().is_some());
        same(&a, &b, ids);
        let learning = b.appraisal_learning().unwrap();
        assert_eq!(
            (
                learning.arcane_appraiser,
                learning.body_bonus,
                learning.equipment_bonus
            ),
            (1, 5, 8)
        );
        assert!(learning.xp > 0);
        assert_eq!(
            b.appraisal(ids[0]).unwrap().source,
            Some(KnowledgeSource::Scroll)
        );
        assert_eq!(
            b.appraisal(ids[1]).unwrap().source,
            Some(KnowledgeSource::Skill)
        );
        // Reapplying the same definition keeps every record.
        b = b
            .with_appraisal(AppraisalRules::parse(&defaults).unwrap())
            .unwrap();
        for w in [&mut a, &mut b] {
            w.apply(Command::UseStairs).unwrap();
            assert!(w.return_stair().is_none());
            assert_eq!(w.identify(ids[0]), Err(AppraisalRefusal::AlreadyKnown));
        }
        same(&a, &b, ids);

        let text = retrying();
        let (mut a, ids) = pending();
        let mut b =
            World::resume_with(dir.path().join("pending"), with(items, Some(&text))).unwrap();
        same(&a, &b, ids);
        let (mut waited, mut retried) = (false, false);
        for _ in 0..160 {
            for id in ids {
                let before = a.appraisal(id).unwrap();
                let result = a.identify(id);
                assert_eq!(result, b.identify(id));
                waited |= matches!(result, Err(AppraisalRefusal::Cooldown(_)));
                retried |= before.retry_tick.is_none() && result.is_ok() && waited;
            }
            same(&a, &b, ids);
            assert_eq!(a.advance(TICK_MICROS), b.advance(TICK_MICROS));
        }
        assert!(waited && retried);
        assert!(ids.iter().all(|&id| b.appraisal(id).unwrap().identified));
    }

    #[test]
    fn other_or_missing_definitions_never_load_or_replace_progress() {
        let dir = tempfile::tempdir().unwrap();
        let slot = dir.path().join("journey");
        let items = &*OWN;
        let defaults = rules();
        let (w, ids) = practiced();
        w.save_with(&slot, with(items, Some(&defaults))).unwrap();
        let bytes = std::fs::read(&slot).unwrap();
        let changed = defaults.replace("chance\t40", "chance\t41");
        let renumbered = changed.replacen("appraisal\t2\t1", "appraisal\t2\t2", 1);
        assert_ne!(renumbered, changed);
        for text in [None, Some(&*changed), Some(&*renumbered), Some("appraisal")] {
            assert!(matches!(
                World::resume_with(&slot, with(items, text)),
                Err(SaveError::IncompatibleDefinitions)
            ));
            assert!(matches!(
                w.save_with(&slot, with(items, text)),
                Err(SaveError::IncompatibleDefinitions)
            ));
            assert_eq!(std::fs::read(&slot).unwrap(), bytes);
        }
        // Equipment still needs its own catalog.
        let no_items = Definitions {
            content: None,
            appraisal: Some(&defaults),
            ..Default::default()
        };
        assert!(matches!(
            World::resume_with(&slot, no_items),
            Err(SaveError::IncompatibleDefinitions)
        ));
        // Comments do not change the definition.
        let noted = format!("# note\n{defaults}");
        let b = World::resume_with(&slot, with(items, Some(&noted))).unwrap();
        same(&w, &b, ids);
        // A newer appraisal schema from another build is refused, not overwritten.
        let mut newer = bytes.clone();
        let at = newer
            .windows(12)
            .position(|w| w == b"appraisal\t2\t")
            .unwrap();
        newer[at + 10] = b'3';
        let newer = seal(newer);
        std::fs::write(&slot, &newer).unwrap();
        for result in [
            World::resume_with(&slot, with(items, Some(&defaults))).map(|_| ()),
            w.save_with(&slot, with(items, Some(&defaults))),
        ] {
            assert!(matches!(result, Err(SaveError::IncompatibleDefinitions)));
        }
        assert_eq!(std::fs::read(&slot).unwrap(), newer);
        // Into an empty slot the world's own definitions must match. The
        // refusal names the live game, never the slot.
        let fresh = dir.path().join("fresh");
        for (content, rules) in [
            (Some(&**items), Some(&*changed)),
            (Some(items), Some("appraisal")),
            (Some(items), None),
            (None, Some(&*defaults)),
        ] {
            assert!(matches!(
                w.save_with(
                    &fresh,
                    Definitions {
                        content,
                        appraisal: rules,
                        ..Default::default()
                    }
                ),
                Err(SaveError::LiveDefinitions)
            ));
        }
        assert!(!fresh.exists());
    }
}
