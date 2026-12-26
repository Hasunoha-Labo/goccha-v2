//! The whole round of the game in one journey: buy, go down, fight or turn back, come home, sell,
//! change the gear, go down again. What must hold at every order is checked by the journey
//! itself. Here it is lived through on several lands, and shown what it has to find.
use goccha_lab::journey::{Defect, Journey, Tally};
use goccha_lab::stage;
use goccha_lab::tables::{Rows, Tables};
use goccha_lab::wayfarer::{Manner, PLAIN, Turn, Visit, live};
use goccha_sim::explore::{
    BagAction, Change as Edit, Definitions, ItemAction, Kind, TICK_MICROS, World,
};
use std::cell::Cell;
use std::collections::BTreeSet;

mod settled;

/// The game with the numbers of `settled`.
fn tables() -> Tables {
    let rows = Rows {
        items: settled::settled(1),
        combat: Vec::new(),
    };
    Tables::shipped().unwrap().with_rows(&rows).unwrap()
}

/// Lives through `visits` rounds. With `load`, beside a copy that is saved to a real file at every
/// turn of the journey, loaded again and handed to `load`. What is told of the rounds has to add up
/// to what is in the purse in the end, count the health that was gone and name every place come to,
/// and the traveller wears the armour of the departure or better if they are to wear any.
fn lived(
    tables: &Tables,
    world: World,
    manner: Manner,
    visits: usize,
    load: Option<&dyn Fn(World) -> World>,
) -> Result<Vec<Visit>, Defect> {
    let content = tables.content().unwrap();
    let definitions = Definitions {
        content: Some(&content),
        appraisal: Some(&tables.appraisal),
        combat: Some(&tables.combat.table),
        vitals: Some(&tables.vitals),
        dungeons: Some(tables.dungeons()),
    };
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    let loads = Cell::new(0);
    let reopen = |world: &World| {
        loads.set(loads.get() + 1);
        let saved = world.save_with(&path, definitions);
        saved.map_err(|e| format!("not saved: {e:?}"))?;
        let loaded = World::resume_with(&path, definitions);
        let loaded = loaded.map_err(|e| format!("not loaded: {e:?}"))?;
        let bytes = std::fs::read(&path).map_err(|e| e.to_string())?;
        let loaded = match load {
            Some(load) => load(loaded),
            None => loaded,
        };
        Ok((loaded, bytes))
    };
    let twin = load.is_some().then_some(&reopen as _);
    let mut journey = Journey::new(world, &content, twin)?;
    let (had, (whole, _)) = (journey.money(), journey.health());
    let told = live(&mut journey, manner, visits)?;
    let sum = |coins: fn(&Tally) -> u64| told.iter().map(|v| coins(&v.tally)).sum::<u64>();
    let paid = sum(|t| t.coins_spent) + sum(|t| t.coins_for_rescue);
    let earned = sum(|t| t.coins_earned);
    assert_eq!(had + earned, journey.money() + paid, "{told:?}");
    if let Some(first) = told.first() {
        let lost = u32::from(whole.saturating_sub(first.least_health));
        assert!(first.tally.health_lost >= lost, "{first:?}");
    }
    let catalog = tables.catalog()?;
    let armor = content.items().iter().filter(|item| {
        let piece = catalog.equipment(item.id.as_str(), "iron");
        piece.is_ok_and(|piece| piece.plate().is_some())
    });
    let armor: Vec<_> = armor.map(|item| item.name.as_str()).collect();
    for visit in &told {
        assert_eq!(visit.place.is_some(), visit.trip.is_some(), "{visit:?}");
        let mut worn = visit.outfit.worn.iter();
        let armoured = worn.any(|worn| armor.iter().any(|name| worn.contains(name)));
        assert_eq!(armoured, manner.armoured, "{visit:?}");
    }
    let mut idle = journey.bag().iter();
    let idle = idle.find(|row| !row.equipped && ["hand", "body"].contains(&row.slot));
    assert_eq!(idle, None, "gear neither worn nor sold: {told:?}");
    assert_eq!(
        load.is_some(),
        loads.get() > visits,
        "{} loads",
        loads.get()
    );
    Ok(told)
}

/// The creatures' blows and health, in thousandths of the settled.
fn stronger(blows: u32, health: u32) -> Tables {
    let tables = tables();
    let content = tables.content().unwrap();
    let edits = content.enemies().iter().flat_map(|enemy| {
        let edit = |field: &str, was: u32, permille: u32| {
            Edit::new(
                Kind::Enemy,
                Some(enemy.id.as_str()),
                field,
                was * permille / 1000,
            )
        };
        [
            edit(
                "/attack/power_points",
                enemy.attack.power_points.into(),
                blows,
            ),
            edit("/hp_points", enemy.hp_points.into(), health),
        ]
    });
    let rows = Rows {
        items: edits.collect(),
        combat: Vec::new(),
    };
    tables.with_rows(&rows).unwrap()
}

fn as_saved(world: World) -> World {
    world
}

/// The journey itself checks at every turn that the copy which was saved and loaded goes on as the
/// one that was not.
#[test]
fn a_whole_round_goes_the_same_through_saves() {
    let tables = tables();
    let world = stage::journey(&tables, 7).unwrap();
    let told = lived(&tables, world, PLAIN, 1, Some(&as_saved)).unwrap();
    assert_eq!(told.len(), 1);
    assert!(told[0].place.is_some(), "{told:?}");
}

/// Creatures this strong fell anybody. The hours from the fall to waking are told apart from the
/// time somebody plays, and there is a second round after the first.
#[test]
fn the_fallen_wake_and_go_on_through_saves() {
    let tables = stronger(6000, 5000);
    let content = tables.content().unwrap();
    let rescue = content.rescue();
    let asleep = u64::from(rescue.asleep_minutes.get()) * 384;
    let world = stage::journey(&tables, 7).unwrap();
    let told = lived(&tables, world, PLAIN, 2, Some(&as_saved)).unwrap();
    let [fell, _] = &told[..] else {
        panic!("{told:?}");
    };
    assert_eq!(fell.turn, Turn::Fell, "{fell:?}");
    let paid = fell.tally.coins_for_rescue > 0;
    assert_eq!(paid, rescue.paid_permille.get() > 0, "{fell:?}");
    assert!(
        (asleep - 384..=asleep).contains(&fell.spent.asleep),
        "{fell:?}"
    );
    assert!(fell.spent.rest < asleep, "{fell:?}");
}

/// Whoever is badly hurt below and has nothing left to heal with goes home alive. Here those who
/// wait below bite weakly and last long, everybody else is felled by a touch, and the traveller
/// neither steps aside nor wears armour, which they sell, and buy what they lack.
#[test]
fn whoever_is_badly_hurt_below_turns_back() {
    let settled = tables();
    let content = settled.content().unwrap();
    let dwellers = content.dwellers().places.by_name().into_iter();
    let below: BTreeSet<_> = dwellers
        .flat_map(|(_, own)| own)
        .map(|d| &d.enemy)
        .collect();
    let bare = Manner {
        dodges: 0,
        armoured: false,
        ..PLAIN
    };
    for bite in [3, 8] {
        let enemies = content.enemies().iter().flat_map(|enemy| {
            let (power, health) = if below.contains(&enemy.id) {
                (bite, 400)
            } else {
                (1, 1)
            };
            let edit = |field, value| Edit::new(Kind::Enemy, Some(enemy.id.as_str()), field, value);
            [
                edit("/attack/power_points", power),
                edit("/hp_points", health),
            ]
        });
        // The game does not start with a sword that breaks on them.
        let sword = Edit::new(
            Kind::Item,
            Some("sword"),
            "/kind/weapon/durability_points",
            1000,
        );
        let rows = Rows {
            items: enemies.chain([sword]).collect(),
            combat: Vec::new(),
        };
        let tables = settled.clone().with_rows(&rows).unwrap();
        let world = stage::journey(&tables, 7).unwrap();
        let told = lived(&tables, world, bare, 1, None).unwrap().remove(0);
        assert_eq!(told.turn, Turn::Hurt, "{bite}: {told:?}");
        assert!(told.place.is_some() && told.least_health > 0, "{told:?}");
        assert!(told.tally.coins_earned > 0, "{told:?}");
        assert!(
            told.tally.coins_spent > 0 && !told.bought.is_empty(),
            "{told:?}"
        );
    }
}

/// Lands far apart in size and in what lies near the town. No place, creature or find is named.
#[test]
#[ignore = "balance: on four lands there are two rounds, something is sold on each and something bought on one"]
fn a_round_leads_to_the_next() {
    let tables = Tables::shipped().unwrap();
    let round = |seed, twin: bool| {
        let world = stage::journey(&tables, seed).unwrap();
        let land = world.seed();
        let told = lived(&tables, world, PLAIN, 2, twin.then_some(&as_saved as _));
        let told = told.unwrap_or_else(|defect| panic!("land {land}: {defect}"));
        let [first, second] = &told[..] else {
            panic!("land {land}: {} rounds", told.len());
        };
        assert!(
            first.place.is_some() && second.place.is_some(),
            "land {land}: {told:?}"
        );
        let [earned, spent] = [
            told.iter().map(|v| v.tally.coins_earned).sum::<u64>(),
            told.iter().map(|v| v.tally.coins_spent).sum::<u64>(),
        ];
        assert!(earned > 0, "land {land}: nothing sold: {told:?}");
        (land, earned, spent)
    };
    let lands = std::thread::scope(|scope| {
        let lands = [(4, false), (7, true), (27, true), (29, true)];
        let lands = lands.map(|(seed, twin)| scope.spawn(move || round(seed, twin)));
        lands.map(|land| land.join().unwrap())
    });
    println!("land, coins earned, coins spent: {lands:?}");
    // When there is money for something depends on what the land gave.
    assert!(
        lands.iter().any(|&(_, _, spent)| spent > 0),
        "nothing bought"
    );
    let different: BTreeSet<u64> = lands.iter().map(|&(land, _, _)| land).collect();
    assert_eq!(
        different.len(),
        lands.len(),
        "a land lived on twice: {lands:?}"
    );
}

#[test]
fn a_journey_that_comes_back_changed_is_found_out() {
    let tables = tables();
    let later = |mut world: World| {
        world.advance(TICK_MICROS);
        world
    };
    let poorer = |mut world: World| {
        let bag = world.objects().bag.items;
        if let Some(row) = bag
            .iter()
            .find(|row| row.actions.contains(&ItemAction::Drop))
        {
            world.bag_action(BagAction::Drop(row.observed_id)).unwrap();
        }
        world
    };
    let start = stage::journey(&tables, 7).unwrap();
    for load in [&later as &dyn Fn(World) -> World, &poorer] {
        let defect = lived(&tables, start.clone(), PLAIN, 1, Some(load)).unwrap_err();
        assert!(defect.contains("load"), "{defect}");
    }
}

/// Of a land without a shop.
#[test]
fn whoever_gets_nowhere_says_at_what() {
    let tables = Tables::shipped().unwrap();
    let world = stage::depart(&tables, 7).unwrap();
    let defect = lived(&tables, world, PLAIN, 1, None).unwrap_err();
    assert!(
        defect.contains("looking for someone who trades: stuck at"),
        "{defect}"
    );
}
