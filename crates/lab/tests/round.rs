//! The whole round of the game in one journey: buy, go down, fight or turn back, come home, sell,
//! change the gear, go down again. What must hold at every order is checked by the journey
//! itself. Here it is lived through on several lands, and shown what it has to find.
use goccha_lab::journey::{Defect, Journey};
use goccha_lab::stage;
use goccha_lab::tables::{Rows, Tables};
use goccha_lab::wayfarer::{PLAIN, Turn, Visit, live};
use goccha_sim::explore::{
    BagAction, Change as Edit, Definitions, ItemAction, Kind, TICK_MICROS, World,
};
use std::cell::Cell;
use std::collections::BTreeSet;

/// Lives through `visits` rounds. With `load`, beside a copy that is saved to a real file at every
/// turn of the journey, loaded again and handed to `load`.
fn lived(
    tables: &Tables,
    world: World,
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
    let told = live(&mut journey, PLAIN, visits)?;
    assert_eq!(
        load.is_some(),
        loads.get() > visits,
        "{} loads",
        loads.get()
    );
    Ok(told)
}

/// The creatures' blows and health, in thousandths of the shipped.
fn stronger(blows: u32, health: u32) -> Tables {
    let tables = Tables::shipped().unwrap();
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

/// Lands far apart in size and in what lies near the town. No place, creature or find is named,
/// and no number is hoped for: the numbers of the game may change under this.
#[test]
fn a_round_leads_to_the_next() {
    let tables = Tables::shipped().unwrap();
    let round = |seed, twin: bool| {
        let world = stage::journey(&tables, seed).unwrap();
        let land = world.seed();
        let told = lived(&tables, world, 2, twin.then_some(&as_saved as _));
        let told = told.unwrap_or_else(|defect| panic!("land {land}: {defect}"));
        let [first, second] = &told[..] else {
            panic!("land {land}: {} rounds", told.len());
        };
        assert!(
            first.place.is_some() && second.place.is_some(),
            "land {land}: {told:?}"
        );
        assert!(
            told.iter().any(|v| v.tally.coins_earned > 0),
            "land {land}: nothing sold: {told:?}"
        );
        (land, told.iter().any(|v| v.tally.coins_spent > 0))
    };
    let lands = std::thread::scope(|scope| {
        let lands = [(4, false), (7, true), (27, true), (29, true)];
        let lands = lands.map(|(seed, twin)| scope.spawn(move || round(seed, twin)));
        lands.map(|land| land.join().unwrap())
    });
    // When there is money for something depends on what the land gave.
    assert!(lands.iter().any(|(_, bought)| *bought), "nothing bought");
    let different: BTreeSet<u64> = lands.iter().map(|(land, _)| *land).collect();
    assert_eq!(
        different.len(),
        lands.len(),
        "a land lived on twice: {lands:?}"
    );
}

/// The shipped creatures never got this traveller down. Here they last long, and hit so that the
/// salves run out, or so that a few blows are enough. Either way there is a second round after the
/// first. A few blows are always enough here, but who can still turn back hangs on how each fight
/// goes, so other strengths are tried where the first does not lead to it.
#[test]
fn the_hurt_turn_back_and_the_fallen_go_on() {
    let first = |blows, health| {
        let tables = stronger(blows, health);
        let world = stage::journey(&tables, 7).unwrap();
        lived(&tables, world, 2, Some(&as_saved)).unwrap().remove(0)
    };
    std::thread::scope(|scope| {
        let hurt = scope.spawn(|| {
            let strengths = [(1500, 5000), (1400, 5500), (1600, 6000), (1250, 5000)];
            let mut lives = strengths
                .iter()
                .map(|&(blows, health)| first(blows, health));
            lives.find(|told| told.turn == Turn::Hurt)
        });
        let fell = first(6000, 5000);
        assert_eq!(fell.turn, Turn::Fell, "{fell:?}");
        assert!(fell.tally.coins_for_rescue > 0, "{fell:?}");
        // The two hours from the fall are told apart from the time somebody plays, but for the
        // moment they lie there.
        assert!(
            (119 * 384..=120 * 384).contains(&fell.spent.asleep),
            "{fell:?}"
        );
        assert!(fell.spent.rest < 6 * 384 * 10, "{fell:?}");
        assert!(hurt.join().unwrap().is_some(), "nobody turned back");
    });
}

#[test]
fn a_journey_that_comes_back_changed_is_found_out() {
    let tables = Tables::shipped().unwrap();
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
        let defect = lived(&tables, start.clone(), 1, Some(load)).unwrap_err();
        assert!(defect.contains("load"), "{defect}");
    }
}

/// Of a land without a shop.
#[test]
fn whoever_gets_nowhere_says_at_what() {
    let tables = Tables::shipped().unwrap();
    let world = stage::depart(&tables, 7).unwrap();
    let defect = lived(&tables, world, 1, None).unwrap_err();
    assert!(
        defect.contains("looking for someone who trades: stuck at"),
        "{defect}"
    );
}
