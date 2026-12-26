use super::attention::Errand;
use super::state::{FighterState, FighterStateError, SwingState};
use super::*;
use crate::explore::Dungeons;
use crate::explore::items::shipped::{self, CLAD, CONTENT, OWN, RARE, cached};
use crate::explore::{BagAction, BagRefusal, ItemAction, Query, RegionInput, TICK_MICROS};
use crate::explore::{Change, Content, Kind};

mod any_foe;
mod any_parts;
mod attention;
mod contact;
mod crouch;
mod crowd;
mod flank;
mod grade;
mod hearing;
mod horn;
mod kinds;
mod ladder;
mod one_tick;
mod outpost;
mod outside;
mod people;
mod tell;
mod turned;

const RULES: &str = include_str!("../../../../../../client/combat.tsv");

const APPRAISAL: &str = include_str!("../../../../../../content/knowledge/appraisal.tsv");
const VITALS: &str = include_str!("../../../../../../content/vitals/metabolism.tsv");

mod cart;
mod chest;
mod drops;
mod loot;
mod remains;
mod sources;
mod wear;

fn region() -> World {
    World::seeded(
        7,
        &RegionInput::from_seed(7, SurfaceTuning::for_radius(64)),
        Some(&OWN),
    )
    .unwrap()
}
fn start() -> World {
    facing(&OWN)
}
fn facing(content: &Content) -> World {
    region()
        .with_encounter(RULES, content)
        .unwrap()
        .with_foe_ahead()
}
/// The same against a beetle that wears an armor.
fn clad() -> World {
    facing(&CLAD)
}
/// The new game the port starts: departure supplies, appraisal and the encounter.
fn expedition() -> World {
    expedition_of(&OWN)
}
fn expedition_of(content: &Content) -> World {
    let region = RegionInput::from_seed(7, SurfaceTuning::for_radius(64));
    World::expedition(
        7,
        &region,
        content,
        APPRAISAL,
        RULES,
        VITALS,
        Dungeons::built_in(),
    )
    .unwrap()
    .with_foe_ahead()
}
fn tick(w: &mut World) -> Vec<Event> {
    w.advance(TICK_MICROS)
}
fn enemy(w: &World) -> ObservedId {
    ObservedId(w.objects().combatants[1].observed_id.try_into().unwrap())
}
fn cue(events: &[Event], actor: u32, what: Cue) -> bool {
    events.iter().any(
        |e| matches!(e, Event::Combat{observed_id,cue,..} if *observed_id==actor && *cue==what),
    )
}
/// The committed blow of `id` comes down on `target`, and no other with it.
fn lone_blow(w: &mut World, id: PersistentId, target: PersistentId, events: &mut Vec<Event>) {
    let blow = w.blow(id, target);
    w.land_together(vec![Due { blow, id, target }], events);
}
fn refused(w: &mut World, id: ObservedId, reason: Rejected) {
    let before = w.clone();
    assert_eq!(w.query(Query::Attack(id)), Err(reason));
    assert_eq!(w.apply(Command::Attack(id)), Err(reason));
    assert_eq!(*w, before);
}
fn approach(w: &mut World) -> MoveIntent {
    let view = w.combatants();
    assert_eq!(view.len(), 2);
    let dir = direction(view[0].position, view[1].position);
    let retreat = direction(view[1].position, view[0].position);
    w.apply(Command::SetMove(dir)).unwrap();
    let mut moved = false;
    for _ in 0..240 {
        let events = tick(w);
        let beetle = &w.combatants()[1];
        moved |= beetle.phase == Phase::Move && beetle.position != view[1].position;
        if cue(&events, beetle.observed_id, Cue::Windup) {
            assert!(moved);
            assert_eq!(beetle.phase, Phase::Windup);
            w.apply(Command::Stop).unwrap();
            return retreat;
        }
    }
    panic!("no approach: {:?}", w.combatants());
}

#[test]
fn same_telegraph_hit_or_dodge_and_withdraw() {
    let mut w = start().near_sighted();
    let id = enemy(&w);
    refused(&mut w, id, Rejected::OutOfReach);
    let back = approach(&mut w);
    assert_eq!(w.combatants()[1].phase_end_tick - w.tick, 48);
    let mut escape = w.clone();
    let mut resumed = w.save_state().rebuild().unwrap();
    for i in 1..=48 {
        if i == 18 {
            escape.apply(Command::SetMove(back)).unwrap();
        }
        let hit = tick(&mut w);
        assert_eq!(hit, tick(&mut resumed));
        assert_eq!(w.objects(), resumed.objects());
        let miss = tick(&mut escape);
        if i < 48 {
            assert!(hit.is_empty() && miss.is_empty());
        } else {
            assert!(cue(&hit, 0, Cue::Hurt) && cue(&hit, id.0.get(), Cue::Hit));
            assert!(cue(&miss, id.0.get(), Cue::Miss) && !cue(&miss, 0, Cue::Hurt));
            println!("tick {}: stay {hit:?}, withdraw {miss:?}", w.tick);
        }
    }
    let actor = w.control.0;
    assert!(w.individuals.heal(actor, u32::MAX));
    assert!(!w.individuals.heal(actor, 1));
    assert!(!escape.individuals.heal(actor, 1));
    for _ in 0..400 {
        assert!(!cue(&tick(&mut escape), 0, Cue::Hurt));
        if escape.combatants().len() == 1 {
            break;
        }
    }
    assert_eq!(escape.combatants().len(), 1);
    refused(&mut escape, id, Rejected::Unavailable);
    let mut gone = escape.clone();
    let beetle = gone.individuals.creatures()[0];
    gone.individuals.forget_entity(beetle);
    for _ in 0..10 {
        assert_eq!(tick(&mut escape), tick(&mut gone));
        assert_eq!(escape.objects(), gone.objects());
    }
}

#[test]
fn paused_order_resumes_once_and_range_is_rechecked_at_impact() {
    let mut w = start().at_once();
    let back = approach(&mut w);
    let id = enemy(&w);
    w.apply(Command::SetPaused(true)).unwrap();
    w.apply(Command::Attack(id)).unwrap();
    refused(&mut w, id, Rejected::Busy);
    let before = w.clone();
    assert!(tick(&mut w).is_empty());
    assert_eq!(before, w);
    let mut saved = w.save_state().rebuild().unwrap();
    for trial in [&mut w, &mut saved] {
        trial.apply(Command::SetMove(back)).unwrap();
        trial.apply(Command::SetPaused(false)).unwrap();
        let result = trial.advance(16 * TICK_MICROS);
        assert_eq!(
            result
                .iter()
                .filter(|e| matches!(
                    e,
                    Event::Combat {
                        observed_id: 0,
                        cue: Cue::Windup,
                        ..
                    }
                ))
                .count(),
            1
        );
        assert!(cue(&result, 0, Cue::Miss));
        assert!(!cue(&result, 0, Cue::Hit));
    }
    assert_eq!(w.observe(), saved.observe());
    assert_eq!(w.objects(), saved.objects());
    assert_eq!(
        w.individuals.save_rows(w.control),
        saved.individuals.save_rows(saved.control)
    );
}

#[test]
fn deterministic_mitigation_and_single_recoverable_drop() {
    for (health, expected) in [(45, 5), (27, 3)] {
        let field = [("/hp_points", health)];
        let clad = shipped::edited(&CLAD, Kind::Enemy, Some("iron_beetle"), field);
        let mut w = region()
            .with_encounter(RULES, &clad)
            .unwrap()
            .with_foe_ahead();
        approach(&mut w);
        let id = enemy(&w);
        let beetle = w.individuals.creatures()[0];
        let armor = w.individuals.fighter(beetle).unwrap().armor.unwrap();
        let before = w.objects().items;
        let mut blows = 0;
        for _ in 0..400 {
            if w.query(Query::Attack(id)).is_ok() {
                w.apply(Command::Attack(id)).unwrap();
                blows += 1;
            }
            let events = tick(&mut w);
            if cue(&events, 0, Cue::Hit) {
                assert!(cue(&events, id.0.get(), Cue::Block));
            }
            if cue(&events, id.0.get(), Cue::Fall) {
                break;
            }
        }
        assert_eq!(blows, expected);
        assert_eq!(w.combatants()[1].phase, Phase::Fallen);
        refused(&mut w, id, Rejected::Unavailable);
        for _ in 0..100 {
            assert!(!cue(&tick(&mut w), id.0.get(), Cue::Fall));
        }
        let loot: Vec<_> = w
            .objects()
            .items
            .into_iter()
            .filter(|i| i.visible && !before.iter().any(|old| old.observed_id == i.observed_id))
            .collect();
        assert_eq!(loot.len(), 1);
        let handle = loot[0].observed_id;
        assert_eq!(w.pickup_plan(handle, None).unwrap().target, armor);
        w.apply(Command::PickUp(handle)).unwrap();
        assert!(w.apply(Command::PickUp(handle)).is_err());
        assert_eq!(
            w.objects().bag.items[0].weight_g,
            shipped::def_gear_weight(&CLAD, "scale_armor", "iron")
        );
        let resumed = w.save_state().rebuild().unwrap();
        assert_eq!(w.objects(), resumed.objects());
        println!(
            "health {health}: {blows} hits, loot {:?}",
            w.objects().bag.items
        );
    }
}

#[test]
fn defeated_player_cannot_act_or_be_healed() {
    let mut w = start();
    approach(&mut w);
    let id = enemy(&w);
    for _ in 0..500 {
        if cue(&tick(&mut w), 0, Cue::Fall) {
            break;
        }
    }
    assert!(w.fallen());
    assert_eq!(w.objects().combatants[0].health, Some((0, 36)));
    assert_eq!(w.objects().combatants[1].health, None);
    let before = w.clone();
    for cmd in [
        Command::Attack(id),
        Command::MoveTo(w.area.start().center()),
        Command::PickUp(id),
        Command::Stop,
    ] {
        assert_eq!(w.apply(cmd), Err(Rejected::Fallen));
    }
    assert!(!w.individuals.heal(w.control.0, 100));
    assert_eq!(w, before);
    assert!(tick(&mut w).is_empty());
}

#[test]
fn ram_obeys_the_swept_body_speed_limit() {
    let cap = SurfaceTuning::MAX_WALK_MM_PER_SECOND;
    for speed in [cap, cap + 1] {
        let faster = OWN.with(&[Change::new(
            Kind::Enemy,
            Some("iron_beetle"),
            "/ram/speed_mm_per_second",
            speed,
        )]);
        assert_eq!(faster.is_ok(), speed == cap, "ram speed {speed} mm/s");
        if let Ok(faster) = faster {
            region().with_encounter(RULES, &faster).unwrap();
        }
    }
}

/// Whether a creature can carry what is its own is settled for every draw at once, so none ends the
/// start of a game, and tuned loot closes no record.
#[test]
fn a_load_too_heavy_for_any_draw_is_refused_before_it() {
    let armor = |grams: u32| {
        let field = [("/base_weight_grams", grams)];
        shipped::edited(&CLAD, Kind::Item, Some("scale_armor"), field)
    };
    // The heaviest material, adamantite, weighs 1800 permille and is never drawn.
    region().with_encounter(RULES, &armor(16_111)).unwrap();
    let refused = region().with_encounter(RULES, &armor(16_112)).unwrap_err();
    assert_eq!(
        refused.reason,
        "iron_beetle's scale_armor is over 29000 g in adamantite"
    );
    // The most a body may be found with counts as well, whatever is drawn.
    let scrap = |grams: u32| {
        let field = [("/base_weight_grams", grams)];
        let one = [("/remains/least_count", 1), ("/remains/most_count", 1)];
        let one = shipped::beetle(one);
        shipped::edited(&one, Kind::Item, Some("chitin_scrap"), field)
    };
    region().with_encounter(RULES, &scrap(29_000)).unwrap();
    let refused = region().with_encounter(RULES, &scrap(29_001)).unwrap_err();
    assert_eq!(refused.field, "records[0].remains");
    assert_eq!(
        refused.reason,
        "1 of chitin_scrap in iron_beetle are over 29000 g"
    );
}

#[test]
fn reject_bad_laws_before_allocating_an_encounter() {
    let base = region();
    for bad in [
        RULES.replace("combat\t3", "combat\t2"),
        RULES.replace("player\t36", "player\t0"),
        RULES.replace("impact\t6", "impact\t0"),
        RULES.replace("fist\tbone", "fist\tmissing"),
        RULES.replace("fist\tbone\t40", "fist\tbone\t0"),
        RULES.replace("skin\tflesh", "skin\tmissing"),
        RULES
            .lines()
            .map(|line| {
                if line.starts_with("skin\tflesh\t") {
                    "skin\tflesh\t0"
                } else {
                    line
                }
            })
            .collect::<Vec<_>>()
            .join("\n")
            + "\n",
        RULES.replace("iron_beetle", "missing"),
        RULES.replace("beetle\t6", "beetle\t4"),
        RULES.replace("beetle\t6", "beetle\t9"),
        RULES.replace("posting\tiron_beetle\t6\n", ""),
        format!("{RULES}{RULES}"),
    ] {
        assert_ne!(bad, RULES);
        let refused = base.clone().with_encounter(&bad, &OWN).unwrap_err();
        assert_eq!(refused.file, "client/combat.tsv", "{refused}");
    }
}

#[test]
fn full_block_and_one_tick_windup_are_each_published_once() {
    let quick = RULES.replace("1440\t16", "1440\t1");
    let thick = shipped::beetle([("/layers/0/depth_hundredths_mm", 2000)]);
    let mut w = region()
        .with_encounter(&quick, &thick)
        .unwrap()
        .with_foe_ahead();
    approach(&mut w);
    let id = enemy(&w);
    w.apply(Command::Attack(id)).unwrap();
    let events = tick(&mut w);
    assert_eq!(
        events,
        [(0, Cue::Windup), (0, Cue::Swing), (id.0.get(), Cue::Block)].map(|(observed_id, cue)| {
            Event::Combat {
                tick: w.tick,
                observed_id,
                cue,
                weapon: (cue == Cue::Swing).then(String::new),
                through: (cue == Cue::Block).then_some(0),
                outside: (cue == Cue::Block).then(|| Outside::Body("chitin".into())),
            }
        })
    );
    assert!(tick(&mut w).is_empty());
}

fn walk(w: &mut World, point: Pos) {
    w.apply(Command::MoveTo(point)).unwrap();
    for _ in 0..4096 {
        tick(w);
        if w.observe().player.destination.is_none() {
            break;
        }
    }
    assert_eq!(w.observe().player.position, point);
}

#[test]
fn wounded_beetle_and_its_armor_survive_retreat_and_reentry() {
    use crate::explore::appraisal::{AppraisalRules, KnowledgeSource};
    let rules = include_str!("../../../../../../content/knowledge/appraisal.tsv");
    let mut w = clad()
        .with_appraisal(AppraisalRules::parse(rules).unwrap())
        .unwrap();
    let gate = crate::explore::dungeon::nearest_rooms(&w.area);
    walk(&mut w, gate);
    w.apply(Command::UseStairs).unwrap();
    w.met_below();
    let landing = w.return_stair().unwrap();
    let id = enemy(&w);
    approach(&mut w);
    let target = w.attack_plan(id).unwrap();
    let before = w.individuals.fighter(target).unwrap();
    let armor = before.armor.unwrap();
    w.individuals
        .reveal(target, armor, KnowledgeSource::Equip)
        .unwrap();
    assert!(
        w.individuals
            .appraisal(target, armor, w.tick)
            .unwrap()
            .identified
    );
    w.apply(Command::Attack(id)).unwrap();
    assert!(cue(&w.advance(16 * TICK_MICROS), 0, Cue::Hit));
    let wounded = w.individuals.fighter(target).unwrap();
    assert!(wounded.hp < before.hp && wounded.hp > 0);
    walk(&mut w, landing);
    w.apply(Command::UseStairs).unwrap();
    refused(&mut w, id, Rejected::Unavailable);
    assert!(w.combatants().iter().all(|f| f.observed_id != id.0.get()));
    let mut resume = w.save_state().rebuild().unwrap();
    for _ in 0..120 {
        let events = tick(&mut w);
        assert!(
            events.is_empty(),
            "{events:?} {:?} at {gate:?}",
            w.combatants()
        );
        assert_eq!(events, tick(&mut resume));
    }
    w.apply(Command::UseStairs).unwrap();
    resume.apply(Command::UseStairs).unwrap();
    assert_eq!(w.objects(), resume.objects());
    // Out of sight it left no trace, so nothing tells that this is the same one.
    assert_ne!(enemy(&w), id);
    let id = enemy(&w);
    assert_eq!(w.individuals.fighter(target).unwrap().hp, wounded.hp);
    let at = w.combatants()[1].position;
    w.apply(Command::SetMove(direction(landing, at))).unwrap();
    for _ in 0..250 {
        tick(&mut w);
        if within(w.observe().player.position, w.combatants()[1].position, 980) {
            break;
        }
    }
    w.apply(Command::Stop).unwrap();
    for _ in 0..350 {
        if w.query(Query::Attack(id)).is_ok() {
            w.apply(Command::Attack(id)).unwrap();
        }
        if cue(&tick(&mut w), id.0.get(), Cue::Fall) {
            break;
        }
    }
    assert_eq!(w.combatants()[1].phase, Phase::Fallen);
    let loot = w
        .objects()
        .items
        .into_iter()
        .find(|item| {
            item.visible
                && w.pickup_plan(item.observed_id, None)
                    .is_ok_and(|plan| plan.target == armor)
        })
        .unwrap();
    walk(&mut w, landing);
    w.apply(Command::UseStairs).unwrap();
    assert!(
        w.objects()
            .items
            .iter()
            .all(|s| s.observed_id != loot.observed_id || !s.visible)
    );
    w.apply(Command::UseStairs).unwrap();
    assert_eq!(w.combatants()[1].phase, Phase::Fallen);
    walk(&mut w, loot.position);
    w.apply(Command::PickUp(loot.observed_id)).unwrap();
    walk(&mut w, landing);
    w.apply(Command::UseStairs).unwrap();
    // The same armor crossed floors, but its previous holder's knowledge did not.
    let rebuilt = w.save_state().rebuild().unwrap();
    for world in [&w, &rebuilt] {
        assert!(!world.appraisal(loot.observed_id).unwrap().identified);
        let bag = world.objects().bag;
        assert_eq!(bag.items[0].observed_id, loot.observed_id);
        // Only the type and the weight are public: its name and look, never
        // the material or the actual statistics.
        let row = &bag.items[0];
        let item = world.individuals.item(armor).unwrap();
        assert_eq!(
            (row.name.as_str(), row.appearance.as_str(), row.identified),
            ("未鑑定の鱗鎧", "scale_armor", false)
        );
        assert_eq!(
            row.description,
            "未鑑定：鑑定・鑑定の巻物・装備で正体が判明"
        );
        let source = item.source().unwrap();
        let expected_g = shipped::def_gear_weight(&CLAD, &source.equipment, &source.material);
        assert_eq!(
            (row.weight_g, bag.weight_g, item.weight_g()),
            (expected_g, expected_g, expected_g)
        );
    }
    println!(
        "gate {gate:?}, HP {} -> {}, armor returned {:?}",
        before.hp,
        wounded.hp,
        w.objects().bag.items
    );
}

#[test]
fn bait_a_straight_ram_and_step_across_its_bearing() {
    let mut stay = start();
    let fighters = stay.combatants();
    let forward = direction(fighters[0].position, fighters[1].position);
    let side = MoveIntent::new(-i64::from(forward.y()), i64::from(forward.x()));
    let foe = fighters[1].observed_id;
    stay.apply(Command::SetMove(forward)).unwrap();
    for _ in 0..70 {
        tick(&mut stay);
    }
    stay.apply(Command::Stop).unwrap();
    assert!((0..100).any(|_| cue(&tick(&mut stay), foe, Cue::Windup)));
    let windup = stay.combatants()[1].clone();
    assert!(!within(
        stay.observe().player.position,
        windup.position,
        2048
    ));
    assert_eq!(windup.phase_end_tick - stay.tick, 48);
    let mut dodge = stay.clone();
    for i in 1..=48 {
        if i == 18 {
            dodge.apply(Command::SetMove(side)).unwrap();
        }
        let hit = tick(&mut stay);
        let miss = tick(&mut dodge);
        if i == 39 {
            dodge = dodge.save_state().rebuild().unwrap();
        }
        let rushing = &stay.combatants()[1];
        assert_eq!(rushing.position, dodge.combatants()[1].position);
        assert_eq!(rushing.facing, windup.facing);
        assert_eq!(rushing.position == windup.position, i <= 32);
        if i < 48 {
            assert!(hit.is_empty() && miss.is_empty());
        } else {
            assert!(cue(&hit, 0, Cue::Hurt) && cue(&hit, foe, Cue::Hit));
            assert!(cue(&miss, foe, Cue::Miss) && !cue(&miss, 0, Cue::Hurt));
            println!(
                "ram {:?} -> {:?}, tick {}: stay {hit:?}, sidestep {miss:?}",
                windup.position, rushing.position, stay.tick
            );
        }
    }
}

#[test]
fn exact_health_follows_control_after_injury_and_healing() {
    let mut w = start();
    let player = w.control.0;
    let beetle = w.individuals.creatures()[0];
    let health = |w: &World| {
        let views = w.objects().combatants;
        assert_eq!(views[0].observed_id, 0);
        assert!(
            views[1..]
                .iter()
                .all(|v| v.observed_id > 0 && v.health.is_none())
        );
        views[0].health.unwrap()
    };
    assert_eq!(w.objects().combatants.len(), 2);
    assert_eq!(health(&w), (36, 36));
    approach(&mut w);
    for _ in 0..48 {
        tick(&mut w);
    }
    assert_eq!(health(&w), (25, 36));
    w.control = Control(beetle);
    assert_eq!(health(&w), (44, 44));
    let before = w.objects();
    assert!(w.individuals.heal(player, 5));
    assert_eq!(w.objects(), before);
    w.control = Control(player);
    assert_eq!(health(&w), (30, 36));
}

#[test]
fn injury_from_any_cause_is_one_mutation_without_blow_cues() {
    let mut w = clad();
    let beetle = w.individuals.creatures()[0];
    let armor = w.individuals.fighter(beetle).unwrap().armor.unwrap();
    let before = w.clone();
    let mut events = Vec::new();
    assert_eq!(w.injure(beetle, 0, &mut events), Injury::Ignored);
    assert_eq!(w, before);
    let max = w.individuals.fighter(beetle).unwrap().hp;
    assert_eq!(w.injure(beetle, 1, &mut events), Injury::Wounded);
    let wounded = w.individuals.fighter(beetle).unwrap();
    assert_eq!(wounded.hp, max - 1);
    // Only a blow flinches or announces itself.
    assert_eq!(
        wounded.phase,
        before.individuals.fighter(beetle).unwrap().phase
    );
    assert!(events.is_empty());
    assert_eq!(w.injure(beetle, u32::MAX, &mut events), Injury::Fell);
    let fallen = w.individuals.fighter(beetle).unwrap();
    assert_eq!(
        (fallen.hp, fallen.phase, fallen.armor),
        (0, Phase::Fallen, None)
    );
    // No blow cues: the fall itself and, in sight, the one dropped piece.
    assert!(events.iter().all(|e| matches!(
        e,
        Event::Combat { cue: Cue::Fall, .. } | Event::LootDropped { .. }
    )));
    let drops = events
        .iter()
        .filter(|e| matches!(e, Event::LootDropped { .. }));
    assert_eq!(drops.count(), 1);
    assert!(w.individuals.carried(beetle, armor).is_none());
    assert_eq!(
        w.individuals.read_character(beetle, |_, m, _| m.velocity),
        Velocity::default()
    );
    let dropped = w.clone();
    assert_eq!(w.injure(beetle, 5, &mut events), Injury::Ignored);
    assert_eq!(w, dropped);
}

/// The creature wears its armor, so it
/// occupies no grid cells; its weight stays with the creature until the drop, which
/// releases it once; the same item is the loot; and every stage rebuilds.
#[test]
fn worn_armor_rebuilds_through_death_loot_pickup_and_equip() {
    fn rebuilds(w: &World, stage: &str) {
        let resumed = w
            .save_state()
            .rebuild()
            .unwrap_or_else(|| panic!("rebuild refused {stage}"));
        assert_eq!(w.objects(), resumed.objects(), "{stage}");
    }
    let load = |w: &World, owner| {
        w.individuals
            .read_observer(owner, |_, bag| bag.map(|b| (b.used_slots, b.weight_g)))
            .unwrap()
    };
    let mut w = clad();
    let beetle = w.individuals.creatures()[0];
    let armor = w.individuals.fighter(beetle).unwrap().armor.unwrap();
    let weight = w.individuals.item(armor).unwrap().weight_g();
    assert_eq!(load(&w, beetle), (0, weight), "worn armor takes no cells");
    rebuilds(&w, "at the start");
    approach(&mut w);
    rebuilds(&w, "at the first windup");
    // Fight on the restored world: its armor link must still be worn on the body.
    w = w.save_state().rebuild().unwrap();
    assert_eq!(
        w.individuals.carried(beetle, armor).map(|(_, place)| place),
        Some(crate::explore::items::inventory::Placement::Worn(
            goccha_items::Slot::Body
        )),
        "restored armor link"
    );
    let id = enemy(&w);
    for _ in 0..400 {
        if w.query(Query::Attack(id)).is_ok() {
            w.apply(Command::Attack(id)).unwrap();
        }
        if cue(&tick(&mut w), id.0.get(), Cue::Fall) {
            break;
        }
        assert_eq!(
            load(&w, beetle),
            (0, weight),
            "weight leaves only with the drop"
        );
    }
    assert_eq!(w.combatants()[1].phase, Phase::Fallen);
    assert_eq!(load(&w, beetle), (0, 0), "the drop released the armor once");
    rebuilds(&w, "after the fall");
    tick(&mut w);
    let loot: Vec<_> = w
        .objects()
        .items
        .into_iter()
        .filter(|i| {
            i.visible
                && w.pickup_plan(i.observed_id, None)
                    .is_ok_and(|p| p.target == armor)
        })
        .collect();
    assert_eq!(loot.len(), 1, "the worn armor is the one loot");
    let handle = loot[0].observed_id;
    w.apply(Command::PickUp(handle)).unwrap();
    assert!(w.apply(Command::PickUp(handle)).is_err());
    assert_eq!(load(&w, beetle), (0, 0));
    let carried: Vec<_> = w
        .objects()
        .bag
        .items
        .into_iter()
        .filter(|i| i.observed_id == handle)
        .collect();
    assert_eq!(carried.len(), 1);
    assert_eq!(carried[0].weight_g, weight);
    rebuilds(&w, "after the pickup");
    assert_eq!(
        w.bag_action(crate::explore::BagAction::Equip(handle)),
        Ok(())
    );
    assert!(
        w.objects()
            .bag
            .items
            .iter()
            .any(|i| i.observed_id == handle && i.equipped)
    );
    rebuilds(&w, "after equipping the loot");
}

/// Take a departure supply of this public type from where the traveller stands.
fn take(w: &mut World, appearance: &str) -> ObservedId {
    let item = w
        .objects()
        .items
        .into_iter()
        .find(|i| i.visible && i.appearance == appearance)
        .unwrap_or_else(|| panic!("no {appearance} in sight"));
    w.apply(Command::PickUp(item.observed_id)).unwrap();
    item.observed_id
}

/// Fight the first creature down with the traveller's current gear. Returns
/// the armor it dropped and the floor handle of it.
fn defeat(w: &mut World) -> (PersistentId, ObservedId) {
    approach(w);
    let id = enemy(w);
    let beetle = w.individuals.creatures()[0];
    let armor = w.individuals.fighter(beetle).unwrap().armor.unwrap();
    for _ in 0..400 {
        if w.query(Query::Attack(id)).is_ok() {
            w.apply(Command::Attack(id)).unwrap();
        }
        if cue(&tick(w), id.0.get(), Cue::Fall) {
            break;
        }
    }
    assert_eq!(w.combatants()[1].phase, Phase::Fallen);
    let handle = w
        .objects()
        .items
        .into_iter()
        .find(|i| {
            i.visible
                && w.pickup_plan(i.observed_id, None)
                    .is_ok_and(|p| p.target == armor)
        })
        .unwrap()
        .observed_id;
    (armor, handle)
}

fn defeat_and_take(w: &mut World) -> (PersistentId, ObservedId) {
    let (armor, handle) = defeat(w);
    w.apply(Command::PickUp(handle)).unwrap();
    (armor, handle)
}

/// The traveller's body armor goes through the same rule as the creature's:
/// what is worn takes its part, removing it restores the bare blow, and the
/// worn type is public on the traveller's own row.
#[test]
fn what_the_traveller_wears_changes_the_blow_it_takes() {
    let taken = |wear: Option<&str>, remove: bool| {
        let mut w = expedition();
        if let Some(key) = wear {
            let handle = take(&mut w, key);
            w.bag_action(BagAction::Equip(handle)).unwrap();
            assert_eq!(w.combatants()[0].armor, key);
            if remove {
                w.bag_action(BagAction::Unequip(handle)).unwrap();
            }
        }
        let shown = if remove { "" } else { wear.unwrap_or("") };
        assert_eq!(w.combatants()[0].armor, shown);
        approach(&mut w);
        for _ in 0..48 {
            tick(&mut w);
        }
        assert_eq!(w.objects(), w.save_state().rebuild().unwrap().objects());
        let (hp, max) = w.objects().combatants[0].health.unwrap();
        max - hp
    };
    assert_eq!(
        [
            taken(None, false),
            taken(Some("vest"), false),
            taken(Some("scale_armor"), false),
            taken(Some("scale_armor"), true),
        ],
        [11, 10, 8, 11]
    );
}

/// Only the type and the weight are public before appraisal, whatever else the
/// hidden material does to the actual piece.
#[test]
fn unidentified_loot_shows_its_type_whatever_its_material() {
    let iron_g = shipped::def_gear_weight(&CLAD, "scale_armor", "iron");
    let mithril_g = shipped::def_gear_weight(&CLAD, "scale_armor", "mithril");
    let loot = |material: &str| {
        let content = shipped::worn(&CLAD, material);
        // With a hand that gets through every one of them.
        let hard = RULES.replace("fist\tbone\t40\t16", "fist\tadamantite\t40\t2");
        assert_ne!(hard, RULES);
        let mut w = region()
            .with_encounter(&hard, &content)
            .unwrap()
            .with_foe_ahead();
        let (armor, handle) = defeat_and_take(&mut w);
        let bag = w.objects().bag.items;
        let mut row = bag.into_iter().find(|i| i.observed_id == handle).unwrap();
        let real = w.individuals.item(armor).unwrap().weight_g();
        assert_eq!(std::mem::replace(&mut row.weight_g, iron_g), real);
        (real, row)
    };
    let (_, iron) = loot("iron");
    assert_eq!(
        (iron.name.as_str(), iron.appearance.as_str(), iron.weight_g),
        ("未鑑定の鱗鎧", "scale_armor", iron_g)
    );
    assert!(!iron.identified && !iron.actions.contains(&ItemAction::Use));
    assert!(!iron.description.contains("鉄"), "{}", iron.description);
    assert_eq!(
        loot("mithril").0,
        mithril_g,
        "the material changes the piece"
    );
    for material in shipped::circulating() {
        assert_eq!(loot(&material).1, iron, "{material}");
    }
}

/// A salve restores health up to the maximum and spends one dose, and only
/// when it changes a living wounded body.
#[test]
fn salve_heals_a_wound_once_and_nothing_else() {
    let mut w = expedition();
    take(&mut w, "salve");
    take(&mut w, "salve");
    let salve = |w: &World| {
        w.objects()
            .bag
            .items
            .iter()
            .find(|i| i.appearance == "salve")
            .unwrap()
            .observed_id
    };
    let doses = |w: &World| {
        w.objects()
            .bag
            .items
            .iter()
            .filter(|i| i.appearance == "salve")
            .map(|i| i.count)
            .sum::<u32>()
    };
    let health = |w: &World| w.objects().combatants[0].health.unwrap();
    let full = doses(&w);
    assert!(full >= 2, "the departure stocks more than one dose");
    assert_eq!(
        w.bag_action(BagAction::Use(salve(&w))),
        Err(BagRefusal::NoEffect)
    );
    assert_eq!((doses(&w), health(&w)), (full, (36, 36)));
    approach(&mut w);
    for _ in 0..48 {
        tick(&mut w);
    }
    assert_eq!(health(&w), (25, 36));
    w.bag_action(BagAction::Use(salve(&w))).unwrap();
    assert_eq!((doses(&w), health(&w)), (full - 1, (36, 36)));
    let resumed = w.save_state().rebuild().unwrap();
    assert_eq!(w.objects(), resumed.objects());
    let actor = w.control.0;
    assert_eq!(w.injure(actor, u32::MAX, &mut Vec::new()), Injury::Fell);
    assert_eq!(
        w.bag_action(BagAction::Use(salve(&w))),
        Err(BagRefusal::Fallen)
    );
    assert_eq!((doses(&w), health(&w).0), (full - 1, 0));
}

/// A drop the traveller watches is announced once, by the same public
/// handles its floor row and the fallen body's row show. A drop out of
/// sight, a later tick or a rebuilt world announces nothing.
#[test]
fn a_visible_drop_is_announced_once_by_its_floor_handle() {
    let drops = |events: &[Event]| {
        events
            .iter()
            .filter_map(|e| match e {
                Event::LootDropped {
                    tick,
                    observed_id,
                    source_observed_id,
                } => Some((*tick, *observed_id, *source_observed_id)),
                _ => None,
            })
            .collect::<Vec<_>>()
    };
    let mut w = clad();
    let unseen = w.individuals.creatures()[1];
    assert!(w.visible_id(w.control.0, unseen).is_none());
    let mut events = Vec::new();
    assert_eq!(w.injure(unseen, u32::MAX, &mut events), Injury::Fell);
    assert!(drops(&events).is_empty(), "a drop out of sight: {events:?}");
    approach(&mut w);
    let id = enemy(&w);
    let beetle = w.individuals.creatures()[0];
    let armor = w.individuals.fighter(beetle).unwrap().armor.unwrap();
    let mut announced = Vec::new();
    for _ in 0..400 {
        if w.query(Query::Attack(id)).is_ok() {
            w.apply(Command::Attack(id)).unwrap();
        }
        let events = tick(&mut w);
        announced.extend(drops(&events));
        if cue(&events, id.0.get(), Cue::Fall) {
            break;
        }
    }
    let floor = w
        .objects()
        .items
        .into_iter()
        .find(|i| {
            i.visible
                && w.pickup_plan(i.observed_id, None)
                    .is_ok_and(|p| p.target == armor)
        })
        .unwrap();
    assert_eq!(
        announced,
        [(w.tick, floor.observed_id.0.get(), Some(id.0.get()))]
    );
    let mut resumed = w.save_state().rebuild().unwrap();
    for _ in 0..100 {
        assert!(drops(&tick(&mut w)).is_empty());
        assert!(drops(&tick(&mut resumed)).is_empty());
    }
}

/// Take a departure supply by the name the traveller sees on the ground.
fn take_named(w: &mut World, name: &str) -> ObservedId {
    let item = w
        .objects()
        .items
        .into_iter()
        .find(|i| i.visible && i.name == name)
        .unwrap_or_else(|| panic!("no {name} in sight"));
    w.apply(Command::PickUp(item.observed_id)).unwrap();
    item.observed_id
}

/// Fell the first creature with what the traveller wields. Returns the
/// blows accepted, the windup the traveller telegraphed, in ticks, and the
/// health the first blow took.
fn duel(w: &mut World) -> (u32, u64, u16) {
    approach(w);
    let id = enemy(w);
    let body = w.attack_plan(id).unwrap();
    let hp = |w: &World| w.individuals.fighter(body).unwrap().hp;
    let whole = hp(w);
    let (mut blows, mut windup, mut first) = (0, None, None);
    for _ in 0..600 {
        if w.query(Query::Attack(id)).is_ok() {
            w.apply(Command::Attack(id)).unwrap();
            blows += 1;
            let me = &w.combatants()[0];
            windup.get_or_insert(me.phase_end_tick - me.phase_start_tick);
        }
        let fell = cue(&tick(w), id.0.get(), Cue::Fall);
        if first.is_none() && hp(w) < whole {
            first = Some(whole - hp(w));
        }
        if fell {
            break;
        }
    }
    assert_eq!(
        w.combatants()[1].phase,
        Phase::Fallen,
        "{:?}",
        w.combatants()
    );
    (blows, windup.unwrap(), first.unwrap())
}

/// The same creature on the real new-game path, fought by one who wields the piece of this name,
/// if any, after `setup`.
fn fight(
    content: &Content,
    weapon: Option<&str>,
    setup: fn(&mut World, ObservedId),
) -> (u32, u64, u16) {
    let mut w = expedition_of(content);
    if let Some(name) = weapon {
        let id = take_named(&mut w, name);
        w.bag_action(BagAction::Equip(id)).unwrap();
        setup(&mut w, id);
    }
    duel(&mut w)
}

/// The weapon's force adds to that of the traveller's own arm once, its timing replaces the
/// unarmed one, and a broken weapon fights as bare hands until it is mended. Whether the traveller
/// would win is no matter here, so the creature strikes weakly.
#[test]
fn the_wielded_weapon_changes_blows_and_windup_against_the_same_creature() {
    let weak = [("/attack/power_points", 1)];
    let weak = &shipped::edited(&RARE, Kind::Enemy, Some("iron_beetle"), weak);
    let laws = data::Laws::new(RULES, weak).unwrap();
    let (me, foe) = (laws.player(), laws.creature("iron_beetle").unwrap());
    let expected = |windup: u64, blow: Striker| {
        let pain = blow.on(&foe.layers).pain();
        let hp = u32::from(foe.max_hp);
        (hp.div_ceil(pain), windup, pain.min(hp) as u16)
    };
    let catalog = crate::explore::catalog(weak);
    let armed = |weapon: &str, material: &str| {
        let strike = catalog.equipment(weapon, material).unwrap().strike();
        let strike = strike.unwrap();
        expected(strike.windup.into(), strike.wielded(me.bare.striker.force))
    };
    let bare = expected(me.bare.windup, me.bare.striker);
    let sword = armed("sword", "iron");
    assert_ne!(sword, bare);
    fn broken(w: &mut World, id: ObservedId) {
        let actor = w.control.0;
        let target = w
            .individuals
            .read_observer(actor, |s, _| s.unwrap().records[&id].target);
        w.individuals.wear_item(target, u32::MAX);
        assert_eq!(w.equipment().weapon, "", "a broken weapon is no weapon");
    }
    let mended: fn(&mut World, ObservedId) = |w, id| {
        broken(w, id);
        let stone = take(w, "whetstone");
        w.bag_action(BagAction::Use(stone)).unwrap();
        assert_ne!(w.equipment().weapon, "");
    };
    for (what, found, expected) in [
        ("unarmed", fight(weak, None, |_, _| {}), bare),
        (
            "iron sword",
            fight(weak, Some("鉄製の剣"), |_, _| {}),
            sword,
        ),
        (
            "iron spear",
            fight(weak, Some("鉄製の槍"), |_, _| {}),
            armed("spear", "iron"),
        ),
        (
            "unidentified sword",
            fight(weak, Some("未鑑定の剣"), |_, _| {}),
            armed("sword", "mithril"),
        ),
        ("broken sword", fight(weak, Some("鉄製の剣"), broken), bare),
        ("mended sword", fight(weak, Some("鉄製の剣"), mended), sword),
    ] {
        assert_eq!(found, expected, "{what}: blows, windup, first blow");
    }
}

#[test]
#[ignore = "balance: 5 blows bare, 3 with an iron sword, 2 with an iron spear or a mithril sword; 16, 10, 20 and 8 ticks to raise them; the first takes 9, 21, 22 and 27"]
fn the_first_beetle_falls_to_as_many_blows_as_agreed() {
    let weapons = [None, Some("鉄製の剣"), Some("鉄製の槍"), Some("未鑑定の剣")];
    let shipped = cached(&CONTENT, "mithril");
    let results = weapons.map(|weapon| fight(&shipped, weapon, |_, _| {}));
    println!("bare, iron sword, iron spear, mithril sword: blows, ticks, first blow {results:?}");
    assert_eq!(results, [(5, 16, 9), (3, 10, 21), (2, 20, 22), (2, 8, 27)]);
}

/// Whether the creature is in reach follows the wielded weapon's reach.
#[test]
fn reach_follows_the_wielded_weapon_at_its_boundary() {
    let mut w = expedition();
    let sword = take_named(&mut w, "鉄製の剣");
    let spear = take_named(&mut w, "鉄製の槍");
    let bare = w.individuals.fighter(w.control.0).unwrap().law.bare.reach;
    let view = w.combatants();
    w.apply(Command::SetMove(direction(
        view[0].position,
        view[1].position,
    )))
    .unwrap();
    let id = enemy(&w);
    let reach = |w: &World| w.equipment().strike.unwrap().reach;
    let mut bands = [0; 2];
    for _ in 0..400 {
        tick(&mut w);
        if w.combatants()[1].phase == Phase::Windup {
            break;
        }
        let mut armed = [w.clone(), w.clone()];
        armed[0].bag_action(BagAction::Equip(sword)).unwrap();
        armed[1].bag_action(BagAction::Equip(spear)).unwrap();
        let view = w.combatants();
        for (world, reach) in [
            (&w, bare),
            (&armed[0], reach(&armed[0])),
            (&armed[1], reach(&armed[1])),
        ] {
            let inside = within(view[0].position, view[1].position, reach);
            let answer = world.query(Query::Attack(id));
            assert_eq!(answer.is_ok(), inside, "reach {reach}: {answer:?}");
            if !inside {
                assert_eq!(answer, Err(Rejected::OutOfReach));
            }
        }
        let close = |r| within(view[0].position, view[1].position, r);
        bands[0] += u32::from(!close(bare) && close(reach(&armed[0])));
        bands[1] += u32::from(!close(reach(&armed[0])) && close(reach(&armed[1])));
    }
    assert!(bands.iter().all(|&n| n > 0), "boundary ticks {bands:?}");
}

/// A blow is fixed when its windup is accepted: changing gear before it
/// lands alters neither its timing nor its damage, and a world rebuilt
/// mid-swing lands the same blow.
#[test]
fn a_telegraphed_blow_keeps_the_gear_it_was_accepted_with() {
    let blow = |wield_first: bool| {
        let mut w = expedition();
        let sword = take_named(&mut w, "鉄製の剣");
        if wield_first {
            w.bag_action(BagAction::Equip(sword)).unwrap();
        }
        approach(&mut w);
        let id = enemy(&w);
        let beetle = w.individuals.creatures()[0];
        while w.query(Query::Attack(id)).is_err() {
            tick(&mut w);
        }
        w.apply(Command::Attack(id)).unwrap();
        let end = w.combatants()[0].phase_end_tick;
        let swap = if wield_first {
            BagAction::Unequip(sword)
        } else {
            BagAction::Equip(sword)
        };
        w.bag_action(swap).unwrap();
        assert_eq!(w.combatants()[0].phase_end_tick, end);
        let mut resumed = w.save_state().rebuild().unwrap();
        let hp = w.individuals.fighter(beetle).unwrap().hp;
        while w.tick < end {
            assert_eq!(tick(&mut w), tick(&mut resumed));
        }
        assert_eq!(w.objects(), resumed.objects());
        hp - w.individuals.fighter(beetle).unwrap().hp
    };
    assert_eq!([blow(false), blow(true)], [9, 21]);
}

/// Every fighter's combat state restores to the same fighter at this tick.
fn restores(w: &World, stage: &str) -> Vec<FighterState> {
    w.individuals
        .fighters()
        .into_iter()
        .map(|id| {
            let f = w.individuals.fighter(id).unwrap();
            let state = f.state();
            assert_eq!(Fighter::restore(state.clone(), w.tick), Ok(f), "{stage}");
            state
        })
        .collect()
}

/// The combat state survives every reachable stage: a committed blow kept
/// with the gear it was accepted with, a creature's charge, each timed
/// phase, the stair disengagement, the fall and the dropped armor.
#[test]
fn combat_state_restores_at_every_reachable_stage() {
    let mut w = expedition();
    restores(&w, "start");
    let sword = take_named(&mut w, "鉄製の剣");
    approach(&mut w);
    let beetle = &restores(&w, "creature windup")[1];
    assert!(beetle.committed.is_some() && beetle.phase == Phase::Windup);
    let id = enemy(&w);
    while w.query(Query::Attack(id)).is_err() {
        tick(&mut w);
    }
    w.apply(Command::Attack(id)).unwrap();
    w.bag_action(BagAction::Equip(sword)).unwrap();
    let mine = &restores(&w, "committed bare blow, sword equipped after")[0];
    let bare = w.individuals.fighter(w.control.0).unwrap().law.bare.into();
    assert_eq!(
        mine.committed,
        Some(bare),
        "the blow keeps the gear it was accepted with"
    );
    let mut seen = std::collections::BTreeSet::new();
    for _ in 0..400 {
        if w.query(Query::Attack(id)).is_ok() {
            w.apply(Command::Attack(id)).unwrap();
        }
        let fallen = cue(&tick(&mut w), id.0.get(), Cue::Fall);
        for s in restores(&w, "fight") {
            seen.insert(format!("{:?}", s.phase));
        }
        if fallen {
            break;
        }
    }
    for phase in ["Windup", "Strike", "Recover", "Hurt", "Fallen"] {
        assert!(seen.contains(phase), "{phase} not reached: {seen:?}");
    }
    let fallen = &restores(&w, "after the fall")[1];
    assert_eq!((fallen.hp, fallen.armor, fallen.target), (0, None, None));

    // A charge baited from the middle distance.
    let mut stay = start();
    let view = stay.combatants();
    stay.apply(Command::SetMove(direction(
        view[0].position,
        view[1].position,
    )))
    .unwrap();
    for _ in 0..70 {
        tick(&mut stay);
    }
    stay.apply(Command::Stop).unwrap();
    assert!((0..100).any(|_| cue(&tick(&mut stay), view[1].observed_id, Cue::Windup)));
    assert!(restores(&stay, "charge")[1].ramming);

    // The stairs end a committed exchange on both sides.
    let mut gone = start();
    approach(&mut gone);
    gone.disengage(gone.control.0);
    for s in restores(&gone, "stair disengagement") {
        assert!(s.target.is_none() && s.committed.is_none());
    }
}

/// Each invariant one fighter must keep is refused on restore.
#[test]
fn combat_state_refuses_invalid_combinations() {
    use FighterStateError::*;
    let mut w = clad();
    approach(&mut w);
    let [player, windup] = &restores(&w, "windup")[..2] else {
        unreachable!()
    };
    let tick = w.tick;
    let mut fallen = clad();
    let beetle = fallen.individuals.creatures()[0];
    fallen.injure(beetle, u32::MAX, &mut Vec::new());
    let dead = &restores(&fallen, "fallen")[1];
    let refused = |state: FighterState, tick: u64, error| {
        assert_eq!(
            Fighter::restore(state.clone(), tick),
            Err(error),
            "{state:?}"
        );
    };
    refused(
        FighterState {
            hp: player.law.max_hp + 1,
            ..player.clone()
        },
        tick,
        Health,
    );
    refused(
        FighterState {
            hp: 0,
            ..player.clone()
        },
        tick,
        Fallen,
    );
    refused(
        FighterState {
            phase: Phase::Fallen,
            ..player.clone()
        },
        tick,
        Fallen,
    );
    refused(
        FighterState {
            target: windup.target,
            ..dead.clone()
        },
        fallen.tick,
        FallenActs,
    );
    refused(
        FighterState {
            armor: windup.armor,
            ..dead.clone()
        },
        fallen.tick,
        FallenActs,
    );
    refused(
        FighterState {
            committed: None,
            ..windup.clone()
        },
        tick,
        Commitment,
    );
    refused(
        FighterState {
            target: None,
            ..windup.clone()
        },
        tick,
        Commitment,
    );
    refused(
        FighterState {
            phase: Phase::Idle,
            phase_end: 0,
            ..windup.clone()
        },
        tick,
        Commitment,
    );
    refused(
        FighterState {
            phase_end: windup.phase_end + 1,
            ..windup.clone()
        },
        tick,
        PhaseTime,
    );
    refused(
        FighterState {
            ready: windup.ready + 1,
            ..windup.clone()
        },
        tick,
        PhaseTime,
    );
    refused(windup.clone(), windup.phase_end, PhaseTime);
    refused(
        FighterState {
            phase_start: tick + 1,
            ..player.clone()
        },
        tick,
        PhaseTime,
    );
    refused(
        FighterState {
            phase: Phase::Recover,
            phase_end: player.ready + 1,
            ..player.clone()
        },
        tick,
        PhaseTime,
    );
    refused(
        FighterState {
            ramming: true,
            ..player.clone()
        },
        tick,
        Charge,
    );
    let mut zero = windup.committed.unwrap();
    zero.striker.force = 0;
    refused(
        FighterState {
            committed: Some(zero),
            ..windup.clone()
        },
        tick,
        Blow,
    );
}

/// A baited charge, from its windup on, as every later stage sees it.
fn charging() -> World {
    let mut w = start();
    let view = w.combatants();
    w.apply(Command::SetMove(direction(
        view[0].position,
        view[1].position,
    )))
    .unwrap();
    for _ in 0..70 {
        tick(&mut w);
    }
    w.apply(Command::Stop).unwrap();
    assert!((0..100).any(|_| cue(&tick(&mut w), view[1].observed_id, Cue::Windup)));
    assert!(restores(&w, "charge windup")[1].ramming);
    w
}

/// Every state a charge leads to restores: its strike, recovery and the
/// next approach, a stair break and a death in the middle of it.
#[test]
fn combat_state_restores_after_a_charge_ends_however_it_ends() {
    let mut through = charging();
    for i in 0..160 {
        tick(&mut through);
        restores(&through, &format!("{i} ticks after the charge windup"));
    }
    let mut broken = charging();
    broken.disengage(broken.control.0);
    for s in restores(&broken, "stairs mid-charge") {
        assert!(!s.ramming && s.target.is_none());
    }
    let mut slain = charging();
    let beetle = slain.individuals.creatures()[0];
    assert_eq!(
        slain.injure(beetle, u32::MAX, &mut Vec::new()),
        Injury::Fell
    );
    assert!(!restores(&slain, "death mid-charge")[1].ramming);
}

/// A target that falls before the blow lands leaves a legitimate pending
/// blow: it restores, then misses once.
#[test]
fn combat_state_keeps_a_blow_whose_target_fell_meanwhile() {
    let mut w = start();
    approach(&mut w);
    let id = enemy(&w);
    while w.query(Query::Attack(id)).is_err() {
        tick(&mut w);
    }
    w.apply(Command::Attack(id)).unwrap();
    let beetle = w.individuals.creatures()[0];
    assert_eq!(w.injure(beetle, u32::MAX, &mut Vec::new()), Injury::Fell);
    let mine = &restores(&w, "pending blow at a fallen target")[0];
    assert_eq!(mine.target, Some(beetle));
    let end = mine.phase_end;
    let mut misses = 0;
    while w.tick <= end + 1 {
        let events = tick(&mut w);
        misses += events
            .iter()
            .filter(|e| {
                matches!(
                    e,
                    Event::Combat {
                        observed_id: 0,
                        cue: Cue::Miss,
                        ..
                    }
                )
            })
            .count();
        restores(&w, "after the miss");
    }
    assert_eq!(misses, 1);
}

/// Saved ticks that overflow are refused, never a panic.
#[test]
fn combat_state_refuses_overflowing_ticks() {
    let mut w = start();
    approach(&mut w);
    let [player, windup] = &restores(&w, "windup")[..2] else {
        unreachable!()
    };
    let top = u64::MAX - 1;
    for (state, tick) in [
        (
            FighterState {
                phase_start: top,
                ..windup.clone()
            },
            u64::MAX,
        ),
        (
            FighterState {
                phase_start: top,
                phase: Phase::Strike,
                target: None,
                committed: None,
                ramming: false,
                ..player.clone()
            },
            u64::MAX,
        ),
        (
            FighterState {
                phase_start: top,
                phase: Phase::Hurt,
                target: None,
                committed: None,
                ..player.clone()
            },
            u64::MAX,
        ),
        (
            FighterState {
                committed: Some(SwingState {
                    recovery: u64::MAX,
                    ..windup.committed.unwrap()
                }),
                ..windup.clone()
            },
            w.tick,
        ),
    ] {
        assert_eq!(
            Fighter::restore(state.clone(), tick),
            Err(FighterStateError::PhaseTime),
            "{state:?}"
        );
    }
}
