//! Every order in every situation: a refused one changes nothing and disturbs no event, after one
//! that was taken the journey can be saved, loaded and gone on with as if it never had been, and
//! what is put down can be taken up again. A journey is lived as in round.rs, and tried at from
//! aside. No case is written out here.
//!
//! `ORDERS_SEEDS=40 cargo test -p goccha-lab --test orders -- --nocapture` tries more,
//! and `ORDERS_FROM=8` begins with another land.
use goccha_lab::journey::{Defect, Journey};
use goccha_lab::probe::{Probe, Tried};
use goccha_lab::tables::Tables;
use goccha_lab::{stage, wayfarer};
use goccha_sim::explore::{Definitions, SurfaceTuning, World};
use std::collections::BTreeSet;

/// Lives one round on a small land, for a save of a large one takes ten times as long.
fn lived(tables: &Tables, world: World, before: Tried, rescues: u32) -> Result<Tried, Defect> {
    let content = tables.content()?;
    let definitions = Definitions {
        content: Some(&content),
        appraisal: Some(&tables.appraisal),
        combat: Some(&tables.combat.table),
        vitals: Some(&tables.vitals),
        dungeons: Some(tables.dungeons()),
    };
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    let reopen = |world: &World| {
        // To write over a record means to read it first.
        std::fs::remove_file(&path).ok();
        let saved = world.save_with(&path, definitions);
        saved.map_err(|e| format!("not saved: {e:?}"))?;
        let loaded = World::resume_with(&path, definitions);
        let loaded = loaded.map_err(|e| format!("not loaded: {e:?}"))?;
        Ok((loaded, std::fs::read(&path).map_err(|e| e.to_string())?))
    };
    let land = world.seed();
    let catalog = tables.catalog()?;
    // More than the traveller can carry away.
    let supplies = ["salve", "travel_ration", "whetstone", "repair_kit"];
    let supplies = supplies.map(|kind| catalog.supply(kind).unwrap());
    let spears = [3000, 2000, 1000, 0].map(|damage| {
        let mut spear = catalog.equipment("spear", "iron").unwrap();
        spear.damage(damage);
        spear
    });
    let goods = supplies
        .map(|item| item.with_label(true))
        .into_iter()
        .chain(spears);
    let world = world.with_cart(goods.collect());
    let probe = Probe::new(land, before, rescues, &reopen);
    let watch = |journey: &Journey| probe.watch(journey);
    let mut journey = Journey::new(world, &content, None)?.watched(&watch);
    let lived = wayfarer::live(&mut journey, wayfarer::PLAIN, 1);
    lived.map_err(|e| format!("land {land}: {e}"))?;
    Ok(probe.tried())
}

/// The shipped start, but the world has run by itself since the day before.
fn ran_ahead(tables: &Tables) -> Tables {
    let (now, ahead) = ("\"minutes_before\": 0", "\"minutes_before\": 500");
    assert_eq!(tables.start.matches(now).count(), 1, "the game runs ahead");
    let mut tables = tables.clone();
    tables.start = tables.start.replace(now, ahead);
    tables
}

/// Lives as many lives as asked for, each on another land. What a life meets is the land's to say,
/// so more of them follow for whatever was not to be had, and try that alone.
#[test]
fn every_order_holds_in_every_situation() {
    let asked = |name, or| std::env::var(name).map_or(or, |n| n.parse().unwrap());
    let least = asked("ORDERS_SEEDS", 2);
    let mut next = asked("ORDERS_FROM", 1);
    let most = least + 10;
    let tables = &Tables::shipped().unwrap();
    let ahead = &ran_ahead(tables);
    let mut all = Tried::default();
    let mut defects = Vec::new();
    let mut lives = 0;
    while lives < least || lives < most && defects.is_empty() && !all.gaps().is_empty() {
        let (before, some) = match least - lives.min(least) {
            0 => (all.clone(), 1),
            left => (Tried::default(), left.min(4)),
        };
        let done = std::thread::scope(|scope| {
            let runs = (lives..lives + some).map(|life| {
                // The first begins as the game does, the next in a world that ran ahead.
                let tables = [tables, ahead][usize::from(life % 2 == 1)];
                let world = stage::journey_on(tables, next, SurfaceTuning::for_radius(128));
                let (world, before) = (world.unwrap(), before.clone());
                let land = world.seed();
                next = land + 1;
                // A rescue takes as long as half of all the rest of a life.
                let rescues = u32::from(life % 2 == 0);
                scope.spawn(move || (land, lived(tables, world, before, rescues)))
            });
            let runs: Vec<_> = runs.collect();
            let done = runs.into_iter().map(|run| run.join().unwrap());
            done.collect::<Vec<_>>()
        });
        lives += some;
        for (land, lived) in done {
            match lived {
                Ok(tried) => {
                    println!("land {land}:\n{tried}\n");
                    all.add(&tried);
                }
                Err(defect) => defects.push(defect),
            }
        }
    }
    println!("{lives} lives:\n{all}");
    assert!(defects.is_empty(), "{}", defects.join("\n\n"));
    let gaps = all.gaps();
    assert!(gaps.is_empty(), "{}", gaps.join("\n"));
    assert!(all.records > 0 && all.fetched > 0);
}

/// What a caller can do to a world has to be tried above, whether it is one more kind of an order
/// that there is, which does not compile without a row, or a way in of its own, which fails here.
#[test]
fn every_way_to_change_a_world_is_known() {
    fn sources(dir: &std::path::Path, found: &mut Vec<String>) {
        for entry in std::fs::read_dir(dir).unwrap() {
            let path = entry.unwrap().path();
            if path.is_dir() {
                sources(&path, found);
            } else if path.extension().is_some_and(|end| end == "rs") {
                found.push(std::fs::read_to_string(path).unwrap());
            }
        }
    }
    let mut texts = Vec::new();
    let sim = concat!(env!("CARGO_MANIFEST_DIR"), "/../sim/src");
    sources(sim.as_ref(), &mut texts);
    let mut ways = BTreeSet::new();
    for text in &texts {
        for block in text.split("\nimpl World {\n").skip(1) {
            let block = block.split("\n}\n").next().unwrap();
            for method in block.split("\n    pub fn ").skip(1) {
                let (name, rest) = method.split_once('(').unwrap();
                if rest.trim_start().starts_with("&mut self") {
                    ways.insert(name);
                }
            }
        }
    }
    let orders = [
        "apply",
        "bag_action",
        "exchange",
        "loot_action",
        "rescue",
        "trade",
    ];
    let others = [
        // Time.
        "advance",
        // What Identify in the bag does, which is tried.
        "identify",
        // Nothing in the game teaches it yet.
        "learn_arcane_appraiser",
    ];
    assert_eq!(ways, orders.into_iter().chain(others).collect());
}
