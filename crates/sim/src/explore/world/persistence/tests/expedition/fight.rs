//! Fights cut by a real file. The resumed copy replaces itself after every
//! tick and must report exactly what the unbroken one does.
use super::*;
use crate::explore::Phase;

mod below;

struct Slot {
    texts: Texts,
    dir: tempfile::TempDir,
}

impl Slot {
    fn new() -> Self {
        Self::of(texts())
    }

    fn of(texts: Texts) -> Self {
        Self {
            texts,
            dir: tempfile::tempdir().unwrap(),
        }
    }

    fn path(&self) -> std::path::PathBuf {
        self.dir.path().join("journey")
    }

    fn reopen(&self, w: &World) -> World {
        w.save_with(self.path(), defs(&self.texts)).unwrap();
        let back = World::resume_with(self.path(), defs(&self.texts)).unwrap();
        compare(w, &back);
        back
    }
}

fn start(texts: &Texts) -> World {
    let region = RegionInput::from_seed(7, SurfaceTuning::for_radius(64));
    World::expedition(7, &region, &texts.0, &texts.1, &texts.2, &texts.3, &texts.4).unwrap()
}

fn foe(w: &World) -> CombatantView {
    w.objects().combatants[1].clone()
}

fn foe_id(w: &World) -> ObservedId {
    ObservedId(foe(w).observed_id.try_into().unwrap())
}

fn toward_foe(w: &World) -> MoveIntent {
    let (from, to) = (w.observe().player.position, foe(w).position);
    MoveIntent::new(i64::from(to.x - from.x), i64::from(to.y - from.y))
}

/// Walk in until the creature telegraphs a blow, then stand.
fn provoke(w: &mut World) {
    w.apply(Command::SetMove(toward_foe(w))).unwrap();
    for _ in 0..240 {
        w.advance(TICK_MICROS);
        if foe(w).phase == Phase::Windup {
            w.apply(Command::Stop).unwrap();
            return;
        }
    }
    panic!("no windup: {:?}", w.objects().combatants);
}

fn cues(events: &[Event], who: u32, what: Cue) -> usize {
    let same = |e: &&Event| matches!(e, Event::Combat { observed_id, cue, .. } if (*observed_id, *cue) == (who, what));
    events.iter().filter(same).count()
}

/// Both sides mid-windup, the traveller's own sword already put away, and
/// part of a tick elapsed.
fn exchange(texts: &Texts) -> World {
    let mut w = start(texts);
    let sword = take(&mut w, "鉄製の剣");
    w.bag_action(Equip(sword)).unwrap();
    provoke(&mut w);
    w.apply(Command::Attack(foe_id(&w))).unwrap();
    w.bag_action(Unequip(sword)).unwrap();
    w.advance(5 * TICK_MICROS + 321);
    let sides = w.objects().combatants;
    assert!(sides.iter().all(|f| f.phase == Phase::Windup), "{sides:?}");
    w
}

#[test]
fn both_windups_land_once_after_the_writer_exits() {
    const DIR: &str = "GOCCHA_FIGHT_TEST_DIR";
    let texts = texts();
    let paused = |mut w: World| {
        w.apply(Command::SetPaused(true)).unwrap();
        w
    };
    if let Some(dir) = std::env::var_os(DIR) {
        let w = exchange(&texts);
        let dir = Path::new(&dir);
        w.save_with(dir.join("running"), defs(&texts)).unwrap();
        paused(w)
            .save_with(dir.join("paused"), defs(&texts))
            .unwrap();
        return;
    }
    let dir = tempfile::tempdir().unwrap();
    let name = module_path!().split_once("::").unwrap().1;
    let status = std::process::Command::new(std::env::current_exe().unwrap())
        .env(DIR, dir.path())
        .args([
            "--exact",
            &format!("{name}::both_windups_land_once_after_the_writer_exits"),
        ])
        .status()
        .unwrap();
    assert!(status.success());
    for (file, mut a) in [
        ("running", exchange(&texts)),
        ("paused", paused(exchange(&texts))),
    ] {
        let mut b = World::resume_with(dir.path().join(file), defs(&texts)).unwrap();
        compare(&a, &b);
        let id = foe_id(&a);
        let mut seen = Vec::new();
        for w in [&mut a, &mut b] {
            // The first command meets the same world: the blow is committed.
            assert_eq!(w.apply(Command::Attack(id)), Err(Rejected::Busy));
            if file == "paused" {
                assert!(w.advance(TICK_MICROS).is_empty());
                w.apply(Command::SetPaused(false)).unwrap();
            }
        }
        // The fraction of a tick saved with the file still counts.
        let rest = TICK_MICROS - 321;
        let before = b.observe().tick;
        for usec in [rest - 1, 1].into_iter().chain([TICK_MICROS; 60]) {
            let events = b.advance(usec);
            assert_eq!(a.advance(usec), events);
            compare(&a, &b);
            if usec == rest - 1 {
                assert_eq!(b.observe().tick, before);
            }
            seen.extend(events);
        }
        let foe = id.0.get();
        for (who, what) in [
            (0, Cue::Swing),
            (0, Cue::Hit),
            (foe, Cue::Hurt),
            (foe, Cue::Swing),
            (foe, Cue::Hit),
            (0, Cue::Hurt),
        ] {
            assert_eq!(cues(&seen, who, what), 1, "{file}: {who} {what:?}");
        }
        assert_eq!(cues(&seen, 0, Cue::Windup), 0, "{file}: replayed a windup");
    }
}

/// Something else fells the target under a raised blow. The file keeps the
/// blow, and it misses once.
#[test]
fn a_blow_at_a_body_that_fell_meanwhile_misses_once_after_a_file() {
    let slot = Slot::new();
    let mut a = exchange(&slot.texts);
    let target = a.individuals.fighters()[1];
    a.injure(target, u32::MAX, &mut Vec::new());
    assert_eq!(foe(&a).phase, Phase::Fallen);
    let mut b = slot.reopen(&a);
    let mut seen = Vec::new();
    for _ in 0..40 {
        let events = b.advance(TICK_MICROS);
        assert_eq!(a.advance(TICK_MICROS), events);
        b = slot.reopen(&b);
        seen.extend(events);
    }
    let mine = [Cue::Swing, Cue::Miss, Cue::Hit].map(|cue| cues(&seen, 0, cue));
    assert_eq!(mine, [1, 1, 0]);
}

/// To the kill, what it wore and its appraisal, with a fresh file at every tick.
#[test]
fn a_fight_cut_at_every_tick_matches_the_unbroken_one() {
    let mut texts = texts();
    texts.0 = CLAD.clone();
    let slot = Slot::of(texts);
    let mut a = start(&slot.texts);
    take(&mut a, "鑑定の巻物");
    provoke(&mut a);
    let id = foe_id(&a);
    let floor = a.objects().items;
    let mut b = slot.reopen(&a);
    let (mut seen, mut stages) = (Vec::new(), Vec::new());
    let mut blows = 0;
    while foe(&a).phase != Phase::Fallen {
        // The command after a restore gets the same answer and effect.
        let blow = a.apply(Command::Attack(id));
        assert_eq!(b.apply(Command::Attack(id)), blow);
        blows += usize::from(blow.is_ok());
        stages.extend(
            a.objects()
                .combatants
                .iter()
                .map(|f| (f.kind.clone(), f.phase)),
        );
        b = slot.reopen(&b);
        let events = b.advance(TICK_MICROS);
        assert_eq!(a.advance(TICK_MICROS), events);
        compare(&a, &b);
        seen.extend(events);
        assert!(a.observe().tick < 2000);
    }
    for kind in [
        CombatantKind::Player,
        CombatantKind::Creature("iron_beetle".into()),
    ] {
        for phase in [Phase::Windup, Phase::Strike, Phase::Recover, Phase::Hurt] {
            assert!(
                stages.contains(&(kind.clone(), phase)),
                "never saved {kind:?} in {phase:?}"
            );
        }
    }
    assert_eq!(cues(&seen, 0, Cue::Swing), blows);
    assert_eq!(cues(&seen, 0, Cue::Hit), blows);
    assert_eq!(cues(&seen, id.0.get(), Cue::Fall), 1);

    // On the ground, then in the bag, then known: always the one piece.
    let drops: Vec<_> = seen
        .iter()
        .filter_map(|e| match e {
            Event::LootDropped { observed_id, .. } => Some(*observed_id),
            _ => None,
        })
        .collect();
    let new: Vec<_> = a
        .objects()
        .items
        .into_iter()
        .map(|i| i.observed_id)
        .filter(|id| !floor.iter().any(|old| old.observed_id == *id))
        .collect();
    assert_eq!(new.iter().map(|id| id.0.get()).collect::<Vec<_>>(), drops);
    let [loot] = new[..] else {
        panic!("one drop, got {new:?}")
    };
    let carried = |w: &World| {
        let bag = w.objects().bag.items;
        bag.into_iter().find(|i| i.observed_id == loot)
    };
    b = slot.reopen(&b);
    for w in [&mut a, &mut b] {
        assert!(w.advance(TICK_MICROS).is_empty(), "replayed the fall");
        assert_eq!(w.apply(Command::PickUp(loot)), Ok(()));
    }
    b = slot.reopen(&b);
    for w in [&mut a, &mut b] {
        assert_eq!(
            w.apply(Command::PickUp(loot)),
            Err(Rejected::Pickup(PickupRefusal::Unavailable))
        );
        assert!(!carried(w).unwrap().identified);
        assert_eq!(w.bag_action(IdentifyScroll(loot)), Ok(()));
    }
    b = slot.reopen(&b);
    compare(&a, &b);
    assert!(carried(&b).unwrap().identified);
    for w in [&mut a, &mut b] {
        assert_eq!(w.bag_action(Equip(loot)), Ok(()));
        assert_eq!(w.objects().combatants[0].armor, "scale_armor");
    }
    b = slot.reopen(&b);
    for _ in 0..100 {
        assert_eq!(a.advance(TICK_MICROS), b.advance(TICK_MICROS));
    }
    compare(&a, &b);
}

/// Stand off, let the creature charge, and cut the charge at every tick.
#[test]
fn a_charge_keeps_its_line_through_a_file() {
    let slot = Slot::new();
    let mut a = start(&slot.texts);
    let line = toward_foe(&a);
    a.apply(Command::SetMove(line)).unwrap();
    for _ in 0..70 {
        a.advance(TICK_MICROS);
    }
    a.apply(Command::Stop).unwrap();
    while foe(&a).phase != Phase::Windup {
        a.advance(TICK_MICROS);
        assert!(a.observe().tick < 200);
    }
    let id = foe_id(&a).0.get();
    let from = foe(&a).position;
    // Stand, step 0.3 m aside within reach of the horn, or keep walking.
    for aside in [0, 8, 60] {
        let mut a = a.clone();
        let mut b = slot.reopen(&a);
        let mut seen = Vec::new();
        let mut rushed = 0;
        for i in 1..=60 {
            for w in [&mut a, &mut b] {
                if aside > 0 && i == 18 {
                    let side = MoveIntent::new(-i64::from(line.y()), i64::from(line.x()));
                    w.apply(Command::SetMove(side)).unwrap();
                }
                if aside > 0 && i == 18 + aside {
                    w.apply(Command::Stop).unwrap();
                }
            }
            b = slot.reopen(&b);
            let events = b.advance(TICK_MICROS);
            assert_eq!(a.advance(TICK_MICROS), events);
            compare(&a, &b);
            rushed += u32::from(foe(&b).phase == Phase::Windup && foe(&b).position != from);
            seen.extend(events);
        }
        assert!(rushed > 0, "never saved while charging");
        let landed = [cues(&seen, id, Cue::Hit), cues(&seen, id, Cue::Miss)];
        assert_eq!(landed, if aside > 0 { [0, 1] } else { [1, 0] }, "{aside}");
    }
}

/// Step in a little under a raised horn, then 0.3 m off its line. The file keeps the
/// committed aim, so the blow ends the same way after any cut or pause.
#[test]
fn a_horn_keeps_its_line_through_a_file() {
    let slot = Slot::new();
    let mut start = start(&slot.texts);
    provoke(&mut start);
    let (id, aim, toward) = (
        foe_id(&start).0.get(),
        foe(&start).facing,
        toward_foe(&start),
    );
    let side = MoveIntent::new(-i64::from(aim.y()), i64::from(aim.x()));
    for dodge in [false, true] {
        let (mut a, mut b) = (start.clone(), slot.reopen(&start));
        let mut seen = Vec::new();
        for i in 1..=48 {
            let order = match i {
                1 => Some(Command::SetMove(toward)),
                11 if dodge => Some(Command::SetMove(side)),
                4 | 21 => Some(Command::Stop),
                _ => None,
            };
            for w in [&mut a, &mut b] {
                if let Some(order) = order {
                    w.apply(order).unwrap();
                }
                w.apply(Command::SetPaused(i == 15)).unwrap();
            }
            b = slot.reopen(&b);
            for w in [&mut a, &mut b] {
                if i == 15 {
                    assert!(w.advance(TICK_MICROS).is_empty());
                    w.apply(Command::SetPaused(false)).unwrap();
                }
            }
            assert_eq!(foe(&b).facing, aim);
            let events = b.advance(TICK_MICROS);
            assert_eq!(a.advance(TICK_MICROS), events);
            compare(&a, &b);
            seen.extend(events);
        }
        let (me, it) = (b.observe().player.position, foe(&b).position);
        let (dx, dy) = (i64::from(me.x - it.x), i64::from(me.y - it.y));
        assert!(dx * dx + dy * dy <= 980 * 980, "still inside the radius");
        let landed = [cues(&seen, id, Cue::Hit), cues(&seen, id, Cue::Miss)];
        assert_eq!(landed, if dodge { [0, 1] } else { [1, 0] });
    }
}

/// Walk to the nearest entrance and down it, to the stair that leads back.
fn descend(w: &mut World) -> Pos {
    let gates = w.area.places().iter();
    let gate = gates
        .filter(|p| p.kind == EntityKind::DungeonEntrance)
        .min_by_key(|p| p.position.cell().distance_squared(w.area.start()))
        .unwrap()
        .position;
    w.apply(Command::MoveTo(gate)).unwrap();
    while w.observe().player.destination.is_some() {
        w.advance(TICK_MICROS);
        assert!(w.observe().tick < 20_000);
    }
    assert_eq!(w.observe().player.position, gate);
    w.apply(Command::UseStairs).unwrap();
    w.return_stair().unwrap()
}

/// Take the stairs under a raised blow. Neither floor replays or lands it.
#[test]
fn leaving_by_the_stairs_ends_the_exchange_through_a_file() {
    let slot = Slot::new();
    let mut a = start(&slot.texts);
    let landing = descend(&mut a);
    // Step into its territory, however far off this floor has it, and stand
    // until it answers with a charge. Then run for the stairs.
    let arrived = a.observe().tick;
    let home = foe(&a).position;
    a.apply(Command::SetMove(toward_foe(&a))).unwrap();
    while foe(&a).position == home {
        a.advance(TICK_MICROS);
        assert!(a.observe().tick < arrived + 200, "never noticed");
    }
    a.apply(Command::Stop).unwrap();
    while foe(&a).phase != Phase::Windup {
        a.advance(TICK_MICROS);
        assert!(a.observe().tick < arrived + 400, "never charged");
    }
    let (id, stood) = (foe_id(&a).0.get(), foe(&a).position);
    a.apply(Command::MoveTo(landing)).unwrap();
    let mut b = slot.reopen(&a);
    // Close to the stairs, the charge may still have to start.
    while a.query(Query::UseStairs).is_err() || foe(&a).position == stood {
        assert_eq!(a.advance(TICK_MICROS), b.advance(TICK_MICROS));
        assert_eq!(foe(&a).phase, Phase::Windup, "the stairs were out of reach");
    }
    b = slot.reopen(&b);
    let raised = foe(&b);
    assert!(
        raised.phase == Phase::Windup && raised.position != stood,
        "{raised:?}"
    );
    let mut seen = Vec::new();
    for _ in 0..2 {
        for w in [&mut a, &mut b] {
            assert_eq!(w.apply(Command::UseStairs), Ok(()));
        }
        b = slot.reopen(&b);
        for _ in 0..8 {
            let events = b.advance(TICK_MICROS);
            assert_eq!(a.advance(TICK_MICROS), events);
            compare(&a, &b);
            seen.extend(events);
        }
    }
    // Back below before the old blow was due: it is gone, not postponed.
    assert!(b.return_stair().is_some() && b.observe().tick > raised.phase_end_tick);
    for who in [0, id] {
        for what in [Cue::Swing, Cue::Hit, Cue::Miss, Cue::Hurt] {
            assert_eq!(cues(&seen, who, what), 0, "{who} {what:?}");
        }
    }
    assert_eq!(b.objects().combatants[0].health, Some((36, 36)));
}

#[test]
fn a_fallen_traveller_leaves_the_last_record_as_it_was() {
    let slot = Slot::new();
    let mut w = start(&slot.texts);
    provoke(&mut w);
    slot.reopen(&w);
    let bytes = std::fs::read(slot.path()).unwrap();
    while w.objects().combatants[0].phase != Phase::Fallen {
        w.advance(TICK_MICROS);
        assert!(w.observe().tick < 2000);
    }
    let fresh = slot.dir.path().join("fresh");
    for path in [slot.path(), fresh.clone()] {
        assert!(matches!(
            w.save_with(path, defs(&slot.texts)),
            Err(SaveError::Defeated)
        ));
    }
    assert!(!fresh.exists());
    assert_eq!(std::fs::read(slot.path()).unwrap(), bytes);
    let back = World::resume_with(slot.path(), defs(&slot.texts)).unwrap();
    assert!(back.objects().combatants[0].health.unwrap().0 > 0);
}

/// Fighters made by another table cannot be written as this one's. In a file whose header claims
/// it all the same, they are this table's fighters or no game at all.
#[test]
fn fighters_must_follow_the_recorded_table() {
    let slot = Slot::new();
    let path = slot.path();
    let (content, rules, combat, vitals, layouts) = &slot.texts;
    let table = |from: &str, to: &str| {
        assert_eq!(combat.matches(from).count(), 1);
        (content.clone(), combat.replace(from, to))
    };
    let enemy = |field: &str, value: i32| (beetle([(field, value)]), combat.clone());
    for (i, (made, fought)) in [
        table("player\t36", "player\t37"),
        table("impact\t4\t6\t10", "impact\t4\t60000\t10"),
        table("combat\t2\t5", "combat\t2\t6"),
        enemy("/hp_points", 28),
        enemy("/attack/power_points", 12),
        enemy("/pursuit/speed_permille", 541),
        enemy("/ram/duration_ticks", 17),
    ]
    .into_iter()
    .enumerate()
    {
        let other = (made, rules.clone(), fought, vitals.clone(), layouts.clone());
        let w = start(&other);
        assert!(matches!(
            w.save_with(&path, defs(&slot.texts)),
            Err(SaveError::LiveDefinitions)
        ));
        assert!(!path.exists(), "case {i}");
        let state = w.save_state();
        let rules = state.population.appraisal().unwrap();
        let claimed = encode(
            &state,
            Some(&content.text()),
            rules.as_deref(),
            Some(combat),
            Some(vitals),
            None,
        )
        .unwrap();
        std::fs::write(&path, claimed).unwrap();
        match World::resume_with(&path, defs(&slot.texts)) {
            Err(told) => assert!(matches!(told, SaveError::Invalid), "case {i}: {told:?}"),
            // Written again under the table, which only its own fighters can be.
            Ok(back) => back.save_with(&path, defs(&slot.texts)).unwrap(),
        }
        std::fs::remove_file(&path).unwrap();
    }
}

/// The horn's contact and the body's sizes are not in the state, like the rest of what a kind
/// decides. A game made with others cannot be written under this table, and a file takes those its
/// own header gives.
#[test]
fn the_horn_and_the_body_are_as_wide_as_the_recorded_table_says() {
    for (field, value) in [
        ("/attack/contact/far_half_width_units", json!(340)),
        ("/body/walk_radius_units", json!(300)),
        ("/body/struck_radius_units", json!(400)),
        ("/body/stops_traveller", json!(false)),
    ] {
        let slot = Slot::new();
        let path = slot.path();
        let mut other = slot.texts.clone();
        other.0 = beetle([(field, value)]);
        let mut made = start(&other);
        provoke(&mut made);
        assert!(matches!(
            made.save_with(&path, defs(&slot.texts)),
            Err(SaveError::LiveDefinitions)
        ));
        assert!(!path.exists());
        made.save_with(&path, defs(&other)).unwrap();
        let back = World::resume_with(&path, defs(&other)).unwrap();
        compare(&made, &back);
        let rows = |w: &World| w.individuals.save_rows(w.control);
        assert_eq!(rows(&made), rows(&back));
        assert!(matches!(
            World::resume_with(&path, defs(&slot.texts)),
            Err(SaveError::IncompatibleDefinitions)
        ));
    }
}

/// Journeys that earlier builds wrote with their own F5, on seed 7 and a radius of 64 m: main at
/// e1403ef8, whose items were TSV, and at d76b67e1, the last with one kind of enemy, whose horn is
/// raised. They are of another format, never damaged or read as this one's, so no save goes over
/// them.
#[test]
fn a_save_of_an_earlier_build_is_refused_and_kept() {
    for build in ["e1403ef8", "d76b67e1"] {
        refused_and_kept(&format!(
            "../../client/explore/tests/saves/main_{build}.goccha"
        ));
    }
}

fn refused_and_kept(record: &str) {
    let slot = Slot::new();
    let path = slot.path();
    let bytes = std::fs::read(record).unwrap();
    std::fs::write(&path, &bytes).unwrap();
    let mut w = start(&slot.texts);
    provoke(&mut w);
    let plain = Definitions::default();
    for refused in [
        World::resume_journey(&path, defs(&slot.texts)).err(),
        World::resume_with(&path, defs(&slot.texts)).err(),
        w.save_with(&path, defs(&slot.texts)).err(),
        // A world without any of it cannot take the file either.
        World::resume_with(&path, plain).err(),
        gate().save_with(&path, plain).err(),
    ] {
        assert!(
            matches!(refused, Some(SaveError::UnsupportedVersion(11))),
            "{refused:?}"
        );
        assert_eq!(std::fs::read(&path).unwrap(), bytes);
    }
}

/// The journey main at 4ac973ea wrote with its own F5 just before the kinds of place were read, on
/// seed 7 and a radius of 64 m: a stone in the bag, the beetle's horn raised. It opens and saves
/// again for as long as the format and all it says the journey was played by are still this
/// build's, and once a change means to end that, it is refused and kept as those above are.
#[test]
fn a_save_of_the_build_before_opens_until_its_rules_change() {
    let record = "../../client/explore/tests/saves/main_4ac973ea.goccha";
    let slot = Slot::new();
    let path = slot.path();
    let bytes = std::fs::read(record).unwrap();
    std::fs::write(&path, &bytes).unwrap();
    let (content, appraisal, combat, vitals, _) = &slot.texts;
    let appraisal = AppraisalRules::parse(appraisal).unwrap().to_tsv();
    let holds = |text: &str| {
        bytes
            .windows(text.len())
            .any(|part| part == text.as_bytes())
    };
    let same = bytes[MAGIC.len()..].starts_with(&SAVE_VERSION.to_le_bytes())
        && [&content.text(), &appraisal, combat, vitals].map(|text| holds(text)) == [true; 4];
    let opened = World::resume_journey(&path, defs(&slot.texts));
    if !same {
        assert!(matches!(
            opened,
            Err(SaveError::UnsupportedVersion(_) | SaveError::IncompatibleDefinitions)
        ));
        assert!(
            start(&slot.texts)
                .save_with(&path, defs(&slot.texts))
                .is_err()
        );
        assert_eq!(std::fs::read(&path).unwrap(), bytes);
        return;
    }
    let (mut kept, view) = opened.unwrap();
    assert!(view.is_some());
    assert_eq!(kept.objects().bag.items.len(), 1);
    assert_eq!(foe(&kept).phase, Phase::Windup);
    kept.save_journey(&path, defs(&slot.texts), view.as_ref())
        .unwrap();
    let (mut again, shown) = World::resume_journey(&path, defs(&slot.texts)).unwrap();
    assert_eq!(shown, view);
    for _ in 0..120 {
        assert_eq!(kept.advance(TICK_MICROS), again.advance(TICK_MICROS));
        compare(&kept, &again);
    }
}

/// Every issued piece picked up, back at the start, and the creature's horn
/// raised at a traveller whose load makes each step cost satiety.
fn laden_under_the_horn(texts: &Texts) -> World {
    let mut w = start(texts);
    let walk = |w: &mut World, to: Pos, done: &dyn Fn(&World) -> bool| {
        w.apply(Command::MoveTo(to)).unwrap();
        // Bounded by attempts: a world whose time stopped still ends here.
        let arrived = (0..2000).any(|_| {
            w.advance(TICK_MICROS);
            done(w)
        });
        assert!(arrived, "{to:?}: {:?}", w.observe().player);
        w.apply(Command::Stop).unwrap();
    };
    for item in w.objects().items {
        let near = |w: &World| w.query(Query::PickUp(item.observed_id)).is_ok();
        if !near(&w) {
            walk(&mut w, item.position, &near);
        }
        w.apply(Command::PickUp(item.observed_id)).unwrap();
    }
    // The weight of the rare sword crosses the threshold.
    let bag = w.objects().bag.items;
    let rare = bag.iter().find(|i| i.name == "未鑑定の剣").unwrap();
    w.bag_action(IdentifyScroll(rare.observed_id)).unwrap();
    let home = w.area.start().center();
    walk(&mut w, home, &|w| w.observe().player.position == home);
    provoke(&mut w);
    assert_ne!(w.vitals().unwrap().burden_tier, BurdenTier::Normal);
    assert_eq!(w.objects().combatants[0].health, Some((36, 36)));
    w
}

/// One file, written mid-stride under a raised horn by a traveller who owes a
/// fraction of a step's hunger. The horn's contact and the body's laws are
/// both attached on load: the blow keeps its line and lands or misses once,
/// and the walk goes on owing exactly what it owed.
#[test]
fn a_laden_sidestep_under_the_horn_resumes_once_from_one_file() {
    let slot = Slot::of(heavy_texts());
    let raised = laden_under_the_horn(&slot.texts);
    let aim = foe(&raised).facing;
    let id = foe_id(&raised).0.get();
    let toward = toward_foe(&raised);
    let side = MoveIntent::new(-i64::from(aim.y()), i64::from(aim.x()));
    let body = |w: &World| w.individuals.metabolism(w.control.0).unwrap();
    // A sway the horn still covers, or 0.3 m off its line. The owed fraction
    // is what the walk itself added up, or is set to one step short of the
    // hungry tier, which no walk this short reaches.
    for (aside, hit) in [(5, true), (10, false)] {
        for injected in [false, true] {
            let mut a = raised.clone();
            let mut b = None;
            let mut seen = Vec::new();
            let mut owed = 0;
            for i in 1..=48 + 40 {
                let order = match i {
                    1 => Some(Command::SetMove(toward)),
                    11 => Some(Command::SetMove(side)),
                    _ if i == 4 || i == 11 + aside => Some(Command::Stop),
                    _ => None,
                };
                for w in [Some(&mut a), b.as_mut()].into_iter().flatten() {
                    if let Some(order) = order {
                        w.apply(order).unwrap();
                    }
                }
                if i == 14 {
                    // Mid-stride, with part of a tick elapsed.
                    assert!(a.advance(321).is_empty());
                    owed = body(&a).state.burden_carry;
                    assert_ne!(owed, 0);
                    if injected {
                        a.individuals.with_metabolism(a.control.0, |laws, v| {
                            owed = laws.burden_denominator() - 1;
                            (v.satiety, v.burden_carry) = (350, owed);
                        });
                    }
                    assert_eq!(foe(&a).phase, Phase::Windup);
                    a.save_with(slot.path(), defs(&slot.texts)).unwrap();
                    let back = World::resume_with(slot.path(), defs(&slot.texts)).unwrap();
                    compare(&a, &back);
                    assert_eq!(body(&a), body(&back));
                    for fighter in a.individuals.fighters() {
                        let same = back.individuals.fighter(fighter);
                        assert_eq!(a.individuals.fighter(fighter), same);
                    }
                    b = Some(back);
                    seen.clear();
                }
                let events = a.advance(TICK_MICROS);
                if let Some(b) = &mut b {
                    assert_eq!(b.advance(TICK_MICROS), events, "tick {i}");
                    compare(&a, b);
                    assert_eq!(body(&a), body(b), "tick {i}");
                    assert_eq!(a.vitals(), b.vitals(), "tick {i}");
                }
                if i <= 48 {
                    assert_eq!(foe(&a).facing, aim, "the aim is committed");
                }
                if i == 48 {
                    let hp = if hit { 25 } else { 36 };
                    assert_eq!(a.objects().combatants[0].health, Some((hp, 36)));
                }
                seen.extend(events);
            }
            let b = b.unwrap();
            let source = if injected { "injected" } else { "walked" };
            let case = format!("{aside} aside, {source} carry");
            let count = |who, what| cues(&seen, who, what);
            assert_eq!(count(id, Cue::Windup), 0, "{case}: raised again");
            assert_eq!(count(id, Cue::Swing), 1, "{case}");
            assert_eq!(count(id, Cue::Hit), usize::from(hit), "{case}");
            assert_eq!(count(0, Cue::Hurt), usize::from(hit), "{case}");
            assert_eq!(count(id, Cue::Miss), usize::from(!hit), "{case}");
            assert_ne!(body(&b).state.burden_carry, owed, "{case}: walked on");
            let tiers: Vec<_> = seen
                .iter()
                .filter_map(|e| match e {
                    Event::HungerTier { tier, .. } => Some(*tier),
                    _ => None,
                })
                .collect();
            let told = [HungerTier::Hungry];
            assert_eq!(tiers, if injected { &told[..] } else { &[] }, "{case}");
            let (at, it) = (b.observe().player.position, foe(&b).position);
            println!(
                "{case}: {owed} at the file, {:?} after; {at:?} under {it:?}, hit {hit}",
                body(&b).state
            );
        }
    }
}

/// Pressed against the creature by a load that makes every step cost: a held
/// walk costs nothing, and one file written there resumes it unchanged.
#[test]
fn a_laden_push_against_the_creature_costs_no_steps_through_a_file() {
    let slot = Slot::of(heavy_texts());
    let mut a = laden_under_the_horn(&slot.texts);
    let id = foe_id(&a).0.get();
    let body = |w: &World| w.individuals.metabolism(w.control.0).unwrap().state;
    a.apply(Command::SetMove(toward_foe(&a))).unwrap();
    let mut b = None;
    let mut seen = Vec::new();
    let mut held = None;
    for i in 1..=48 {
        if i == 24 {
            b = Some(slot.reopen(&a));
            held = Some((a.observe().player.position, body(&a).burden_carry));
        }
        let events = a.advance(TICK_MICROS);
        if let Some(b) = &mut b {
            assert_eq!(b.advance(TICK_MICROS), events, "tick {i}");
            compare(&a, b);
            assert_eq!(body(&a), body(b), "tick {i}");
            let me = a.observe().player;
            assert_eq!(held, Some((me.position, body(&a).burden_carry)), "tick {i}");
            assert_eq!(me.velocity, Velocity::default(), "tick {i}");
            assert_ne!(me.intent, MoveIntent::STOP, "the key is still down");
        }
        seen.extend(events);
    }
    assert_eq!(cues(&seen, id, Cue::Hit), 1);
    assert_eq!(a.objects().combatants[0].health, Some((25, 36)));
    // Backing off works at once, and costs again.
    let back = foe(&a).facing;
    a.apply(Command::SetMove(back)).unwrap();
    a.advance(TICK_MICROS);
    assert_ne!(a.observe().player.velocity, Velocity::default());
    assert_ne!(body(&a).burden_carry, held.unwrap().1);
}

/// The definitions name the creature, and nothing else has to know of it. A file
/// holds its id and the same state whatever it is called, and only its own
/// definitions read or write it.
#[test]
fn another_creature_fights_and_resumes_under_its_own_id() {
    let named = |id: &str| {
        let (content, rules, combat, vitals, layouts) = texts();
        let mut enemy = to_value(&content.enemies()[0]).unwrap();
        enemy["id"] = id.into();
        let more = edited(&content, Kind::Enemy, Some(id), [("", enemy)]);
        let posted = combat.replace("posting\tiron_beetle\t", &format!("posting\t{id}\t"));
        assert_ne!(posted, combat);
        (more, rules, posted, vitals, layouts)
    };
    let kind = |w: &World| foe(w).kind;
    let crab = Slot::of(named("marsh_crab"));
    let mut a = start(&crab.texts);
    assert_eq!(kind(&a), CombatantKind::Creature("marsh_crab".into()));
    let mut beetle = start(&texts());
    assert_eq!(kind(&beetle), CombatantKind::Creature("iron_beetle".into()));
    for w in [&mut a, &mut beetle] {
        provoke(w);
    }
    // The kind and nothing it decides: the two games differ on disk by the one word.
    let state = |w: &World, id: &str| {
        let bytes = postcard::to_allocvec(&w.save_state()).unwrap();
        let word = [&[id.len() as u8], id.as_bytes()].concat();
        let at: Vec<_> = (0..bytes.len())
            .filter(|&i| bytes[i..].starts_with(&word))
            .collect();
        assert!(!at.is_empty(), "{id} is not in the record");
        let mut rest = bytes;
        for i in at.into_iter().rev() {
            rest.drain(i..i + word.len());
        }
        rest
    };
    assert_eq!(state(&a, "marsh_crab"), state(&beetle, "iron_beetle"));

    let id = foe_id(&a);
    let mut b = crab.reopen(&a);
    let mut seen = Vec::new();
    while foe(&a).phase != Phase::Fallen {
        assert_eq!(a.apply(Command::Attack(id)), b.apply(Command::Attack(id)));
        let events = b.advance(TICK_MICROS);
        assert_eq!(a.advance(TICK_MICROS), events);
        b = crab.reopen(&b);
        assert_eq!(kind(&b), kind(&a));
        seen.extend(events);
        assert!(a.observe().tick < 2000);
    }
    assert_eq!(cues(&seen, id.0.get(), Cue::Fall), 1);

    // Under a table that names another creature it is another game.
    let slot = Slot::new();
    assert!(matches!(
        a.save_with(slot.path(), defs(&slot.texts)),
        Err(SaveError::LiveDefinitions)
    ));
    assert!(matches!(
        World::resume_with(crab.path(), defs(&slot.texts)),
        Err(SaveError::IncompatibleDefinitions)
    ));
    // The client tells the traveller from creatures by this word.
    let region = RegionInput::from_seed(7, SurfaceTuning::for_radius(64));
    let mut player = to_value(&CONTENT.enemies()[0]).unwrap();
    player["id"] = "player".into();
    let refused = CONTENT.with(&[Change::new(Kind::Enemy, Some("player"), "", player)]);
    assert_eq!(refused.unwrap_err().field, "records[2].id");
    // Nor is there a game against one that no record defines.
    let (content, rules, combat, vitals, layouts) = texts();
    let nobody = combat.replace("iron_beetle", "marsh_crab");
    let start = World::expedition(7, &region, &content, &rules, &nobody, &vitals, &layouts);
    let refused = start.unwrap_err();
    assert_eq!(
        (&*refused.file, &*refused.field),
        ("client/combat.tsv", "posting")
    );
    assert!(refused.reason.contains("marsh_crab"), "{refused}");
}
