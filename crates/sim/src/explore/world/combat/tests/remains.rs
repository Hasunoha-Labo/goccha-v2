//! What is found in a fallen creature: settled as the journey begins, told to nobody while it
//! lives, and the same pieces through every record.
use super::drops::{GRASS, arena_of, body_handle, fell, place};
use super::*;
use crate::explore::Dungeons;
use crate::explore::{
    Definitions, LootAction, LootItem, LootRefusal, LootVerb, LootView, SaveError,
    definitions::json,
};
use std::collections::BTreeSet;

const SCRAP: &str = "chitin_scrap";

/// How many pieces each beetle has in it, in the order they were placed.
fn counts(w: &World) -> Vec<usize> {
    let beetle = CombatantKind::Creature("iron_beetle".into());
    let people = &w.individuals;
    let mut found = Vec::new();
    for id in people.fighters() {
        if *people.fighter(id).unwrap().law.kind() == beetle {
            let (_, rows) = people.projection();
            let own = rows.filter(|(_, c)| c.carried_by.as_ref().is_some_and(|by| by.0 == id));
            let own: Vec<_> = own.map(|(_, c)| c.item.unwrap()).collect();
            assert!(own.iter().all(|item| item.supply_id() == Some(SCRAP)));
            found.push(own.len());
        }
    }
    found
}

fn definitions(content: &Content) -> Definitions<'_> {
    Definitions {
        content: Some(content),
        appraisal: Some(APPRAISAL),
        combat: Some(RULES),
        vitals: Some(VITALS),
        dungeons: Some(Dungeons::built_in()),
    }
}

/// One or two, by the seed and the place alone: neither play nor a record draws again.
#[test]
fn the_seed_settles_one_or_two_pieces_for_each_beetle() {
    let mut w = expedition();
    let first = counts(&w);
    println!("region 7: {first:?}");
    assert_eq!(counts(&expedition()), first);
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    approach(&mut w);
    w.save_with(&path, definitions(&OWN)).unwrap();
    let back = World::resume_with(&path, definitions(&OWN)).unwrap();
    assert_eq!(counts(&back), first);
    back.audit().unwrap();
    // A record of a beetle in an armor names other definitions, so it is not half read.
    let refused = World::resume_with(&path, definitions(&CLAD)).unwrap_err();
    assert!(matches!(refused, SaveError::IncompatibleDefinitions));

    // The ground of one seed, so only the draw differs.
    let ground = arena_of(&OWN, |_| GRASS).area.clone();
    let drawn = |seed| {
        let w = World::from_definitions(ground.clone(), seed, "", &[]).unwrap();
        counts(&w.with_encounter(RULES, &OWN).unwrap())[0]
    };
    let all: Vec<_> = (0..200).map(drawn).collect();
    let two = all.iter().filter(|&&n| n == 2).count();
    assert_eq!(BTreeSet::from_iter(all), [1, 2].into());
    assert!((70..=130).contains(&two), "{two} of 200");
}

/// All a client is told of a creature that comes, strikes, and falls beside the traveller.
#[test]
fn nothing_tells_the_count_before_the_fall() {
    let told = |count: i32| {
        let own = [(
            "/remains",
            json!({"item": SCRAP, "least_count": count, "most_count": count}),
        )];
        let content = shipped::edited(&OWN, Kind::Enemy, Some("iron_beetle"), own);
        let mut w = arena_of(&content, |_| GRASS);
        let body = w.individuals.creatures()[0];
        let at = w.observe().player.position;
        place(
            &mut w,
            body,
            Pos {
                y: at.y - 700,
                ..at
            },
            (0, 1000),
        );
        // It belongs there, and does not leave once the traveller is down.
        let there = w.position(body);
        w.individuals.move_home(body, there);
        let source = ObservedId(body_handle(&w, body).unwrap().try_into().unwrap());
        let mut seen = Vec::new();
        for _ in 0..200 {
            let events = tick(&mut w);
            assert_eq!(w.query_loot(source), Err(LootRefusal::Unavailable));
            let taken = w.clone().loot_action(source, LootAction::TakeAll);
            assert_eq!(taken, Err(LootRefusal::Unavailable));
            seen.push((events, w.objects(), w.observe()));
        }
        let fall = fell(&mut w, body);
        let lying = w.objects();
        let held = w.query_loot(source).unwrap().items;
        ((seen, fall, lying), held[0].item.count)
    };
    let ((few, one), (many, three)) = (told(1), told(3));
    assert_eq!((one, three), (1, 3));
    assert!(few == many, "the count shows");
}

/// Beaten in ordinary combat, the shipped beetle lays nothing on the ground. Its pieces are one
/// row, known to anyone, that is taken and stacked and serves for nothing else in the bag.
#[test]
fn a_beaten_beetle_is_searched_for_its_pieces() {
    fn rebuilds(w: &World, source: ObservedId) {
        let back = w.save_state().rebuild().expect("a legal save");
        assert_eq!(back.objects(), w.objects());
        assert_eq!(back.query_loot(source), w.query_loot(source));
        w.audit().unwrap();
    }
    let mut w = expedition();
    let expected = counts(&w)[0] as u32;
    approach(&mut w);
    let source = enemy(&w);
    let lying = w.objects().items.len();
    let mut fallen = false;
    for _ in 0..400 {
        if w.query(Query::Attack(source)).is_ok() {
            w.apply(Command::Attack(source)).unwrap();
        }
        let events = tick(&mut w);
        let dropped = |e: &Event| matches!(e, Event::LootDropped { .. });
        assert!(!events.iter().any(dropped));
        fallen = cue(&events, source.0.get(), Cue::Fall);
        if fallen {
            break;
        }
    }
    assert!(fallen);
    assert_eq!(w.objects().items.len(), lying, "nothing came off it");
    rebuilds(&w, source);
    let LootView {
        items,
        take_all_blocked: None,
    } = w.query_loot(source).unwrap()
    else {
        panic!("there is room")
    };
    let [LootItem { item, actions }] = &items[..] else {
        panic!("{items:?}")
    };
    assert_eq!(actions, &[LootVerb::Take]);
    assert_eq!(
        (item.name.as_str(), item.appearance.as_str(), item.count),
        ("キチンの素材片", SCRAP, expected)
    );
    let scrap_g = shipped::def_item_weight(&OWN, "chitin_scrap");
    assert_eq!((item.weight_g, item.identified), (scrap_g * expected, true));
    assert_eq!(
        (item.description.as_str(), item.width, item.height),
        ("素材", 1, 1)
    );
    w.loot_action(source, LootAction::TakeAll).unwrap();
    rebuilds(&w, source);
    assert_eq!(w.query_loot(source).unwrap().items, []);
    let bag = w.objects().bag;
    let [row] = &bag.items[..] else {
        panic!("{:?}", bag.items)
    };
    assert_eq!((row.count, bag.used_slots), (expected, 1));
    // It is moved and put down like anything, and never used, worn or kept in a quick slot.
    assert_eq!(row.actions, [ItemAction::Move, ItemAction::Drop]);
    assert_eq!(row.refill_key, None);
    let id = row.observed_id;
    for action in [BagAction::Use(id), BagAction::Equip(id)] {
        assert_eq!(w.bag_action(action), Err(BagRefusal::Unavailable));
    }
}
