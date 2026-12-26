//! The ground at the traveller's feet, in the rows a fallen body shows, and
//! picking a piece up into a chosen cell of the bag.
use super::*;
use crate::explore::{LootItem, LootVerb, PickupRefusal, items::shipped::unweighed_loot};

fn find(w: &World, name: &str) -> ObservedId {
    let items = w.objects().items;
    let found = items.iter().find(|i| i.name == name);
    found.unwrap_or_else(|| panic!("{items:?}")).observed_id
}

fn ground(w: &World) -> Vec<LootItem> {
    w.query_ground().unwrap().items
}

fn limit(w: &mut World, max_weight_g: u32) {
    w.individuals.carry_at_most(w.control.0, max_weight_g);
}

#[test]
fn the_ground_shows_what_is_within_reach_as_the_bag_will() {
    let mut w = camp();
    let near = |w: &World| {
        let mut ids: Vec<_> = (w.objects().items.into_iter())
            .map(|i| i.observed_id)
            .filter(|&id| w.query(Query::PickUp(id)) == Ok(()))
            .collect();
        ids.sort();
        ids
    };
    let rows = ground(&w);
    let ids: Vec<_> = rows.iter().map(|r| r.item.observed_id).collect();
    assert!(ids.len() > 5);
    assert_eq!(ids, near(&w));
    for shown in rows {
        let id = shown.item.observed_id;
        assert_eq!(shown.actions, [LootVerb::Take]);
        let mut fresh = w.clone();
        fresh.apply(Command::PickUp(id)).unwrap();
        let mut carried = row(&fresh, id).unwrap();
        assert_eq!((carried.x, carried.y), (0, 0));
        // The bag adds its own actions and cell, and nothing else.
        carried.actions.clear();
        (carried.x, carried.y) = (-1, -1);
        // It may lie turned there.
        if std::mem::take(&mut carried.rotated) {
            (carried.width, carried.height) = (carried.height, carried.width);
        }
        assert_eq!(shown.item, carried);
        let iron = shown.item.name.starts_with("鉄製の").then_some("iron");
        assert_eq!(shown.item.material.as_deref(), iron, "{}", shown.item.name);
        // What it looks like where it lies follows from the same facts.
        let seen = w.objects().items;
        let seen = seen.iter().find(|i| i.observed_id == id).unwrap();
        let of_row = (&shown.item.material, shown.item.durability);
        assert_eq!((&seen.material, seen.durability), of_row);
        assert!(ground(&fresh).iter().all(|r| r.item.observed_id != id));
    }
    // Out of reach there is nothing.
    let away = w.observe().player.position;
    walk(
        &mut w,
        Pos {
            x: away.x,
            y: away.y + 4 * crate::explore::UNITS_PER_TILE,
        },
    );
    assert_eq!(ground(&w), []);
}

/// #196: an unknown piece shows neither its material nor its wear, but always
/// its real weight, and the question answers as lifting it will.
#[test]
fn the_ground_and_the_question_tell_of_an_unknown_piece_only_its_weight() {
    let scene = |material: &str, wear: u32| {
        let (mut w, other) = beside_another_appraiser(&cached(&OWN, material));
        let sword = find(&w, "未鑑定の剣");
        let target = individual(&w, sword);
        w.individuals.wear_item(target, wear);
        w.refresh_objects();
        let real = w.individuals.item(target).unwrap().weight_g();
        (w, other, sword, real)
    };
    let scenes = [
        scene("iron", 0),
        scene("gold", 0),
        scene("gold", 700),
        scene("mithril", 0),
    ];
    let [iron, gold, mithril] = [scenes[0].3, scenes[1].3, scenes[3].3];
    assert_eq!(
        (iron, gold, mithril),
        (
            def_gear_weight(&OWN, "sword", "iron"),
            def_gear_weight(&OWN, "sword", "gold"),
            def_gear_weight(&OWN, "sword", "mithril"),
        )
    );
    assert!(mithril < iron && iron < gold);
    let mut told = Vec::new();
    for max in [mithril - 1, mithril, iron - 1, iron, gold - 1, gold] {
        let mut shown = Vec::new();
        let mut answers = Vec::new();
        for (w, other, sword, real) in &scenes {
            let mut w = w.clone();
            limit(&mut w, max);
            let mine = w.query_ground().unwrap();
            let theirs = w.individuals.ground(*other);
            for view in [&mine, &theirs] {
                let row = view.items.iter().find(|r| r.item.name == "未鑑定の剣");
                assert_eq!(row.unwrap().item.weight_g, *real);
            }
            shown.push((unweighed_loot(mine), unweighed_loot(theirs), w.objects()));
            let before = w.clone();
            let answer = w.query(Query::PickUp(*sword));
            assert_eq!(w, before, "query at {max} g");
            assert_eq!(w.apply(Command::PickUp(*sword)), answer, "{max}");
            if answer.is_err() {
                assert_eq!(w, before, "refusal at {max} g");
            }
            answers.push(answer);
        }
        assert!(shown.iter().all(|s| *s == shown[0]), "{max}");
        told.push(answers);
    }
    let heavy = Err(Rejected::Pickup(PickupRefusal::TooHeavy));
    assert_eq!(
        told,
        [
            [heavy, heavy, heavy, heavy],
            [heavy, heavy, heavy, Ok(())],
            [heavy, heavy, heavy, Ok(())],
            [Ok(()), heavy, heavy, Ok(())],
            [Ok(()), heavy, heavy, Ok(())],
            [Ok(()); 4],
        ]
    );
}

/// What the traveller has learnt it sees on the ground again; a bystander does not.
#[test]
fn a_known_piece_on_the_ground_shows_itself_to_its_knower_only() {
    let (mut w, other) = beside_another_appraiser(&RARE);
    let rare = take(&mut w, "未鑑定の剣");
    w.bag_action(Equip(rare)).unwrap();
    w.bag_action(Unequip(rare)).unwrap();
    let known = row(&w, rare).unwrap();
    w.bag_action(Drop(rare)).unwrap();
    let rows = ground(&w);
    let mine = rows.iter().find(|r| r.item.observed_id == rare).unwrap();
    assert!(mine.item.identified && mine.item.gear_stats == known.gear_stats);
    assert_eq!(mine.item.material.as_deref(), Some("mithril"));
    assert_eq!(mine.item.weight_g, known.weight_g);
    let theirs = w.individuals.ground(other).items;
    let names: Vec<_> = theirs.iter().map(|r| r.item.name.as_str()).collect();
    assert!(names.contains(&"未鑑定の剣") && !names.contains(&"ミスリル製の剣"));
    let made_of = |r: &LootItem| r.item.material.as_deref() == Some("mithril");
    assert!(!theirs.iter().any(made_of));
}

#[test]
fn a_piece_goes_to_the_chosen_cell_or_stays_where_it_lies() {
    let mut w = camp();
    let denied = |w: &mut World, id, x, y, reason| {
        let before = w.clone();
        let refused = Err(Rejected::Pickup(reason));
        assert_eq!(w.apply(Command::PickUpTo(id, x, y)), refused, "{x} {y}");
        assert_eq!(*w, before);
    };
    let cell = |w: &World, id| {
        let row = row(w, id).unwrap();
        (row.x, row.y, row.count)
    };
    let sword = find(&w, "鉄製の剣");
    let salve = find(&w, "薬草軟膏");
    let (width, height) = {
        let rows = ground(&w);
        let row = rows.iter().find(|r| r.item.observed_id == sword).unwrap();
        (row.item.width, row.item.height)
    };
    // Every edge it would hang over, and cells far outside.
    for (x, y) in [(9 - width, 0), (0, 5 - height), (8, 0), (0, 4), (255, 255)] {
        denied(&mut w, sword, x, y, PickupRefusal::NoSpace);
    }
    let (x, y) = (8 - width, 4 - height);
    w.apply(Command::PickUpTo(sword, x, y)).unwrap();
    assert_eq!(cell(&w, sword), (i32::from(x), i32::from(y), 1));
    // Onto the sword, by any of its cells, nothing else goes.
    denied(&mut w, salve, x, y, PickupRefusal::NoSpace);
    denied(&mut w, salve, 7, 3, PickupRefusal::NoSpace);
    denied(&mut w, sword, 0, 0, PickupRefusal::Unavailable);

    w.apply(Command::PickUpTo(salve, 2, 1)).unwrap();
    // Another of its kind joins it there, or starts a stack of its own elsewhere.
    let more = find(&w, "薬草軟膏");
    let mut apart = w.clone();
    apart.apply(Command::PickUpTo(more, 4, 1)).unwrap();
    assert_eq!(
        (cell(&apart, salve), cell(&apart, more)),
        ((2, 1, 1), (4, 1, 1))
    );
    assert_eq!(apart.save_state().rebuild().unwrap(), apart);
    w.apply(Command::PickUpTo(more, 2, 1)).unwrap();
    assert_eq!(cell(&w, salve), (2, 1, 2));
    assert_eq!(w.save_state().rebuild().unwrap(), w);
    // The weight decides wherever it is to go.
    let rare = find(&w, "未鑑定の剣");
    let carried = w.objects().bag.weight_g;
    limit(&mut w, carried);
    denied(&mut w, rare, 0, 0, PickupRefusal::TooHeavy);
}
