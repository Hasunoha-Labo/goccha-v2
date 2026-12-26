mod shipped;

use goccha_sim::explore::definitions::content::{
    ABILITIES, ANIMALS, CARAVAN, CHESTS, DEPARTURE, DWELLERS, ENEMIES, ITEMS, LOOT, MATERIALS,
    PEOPLE, PRICES, RESCUE, SHOP, SHOPKEEPER, SUBSTANCES, THINGS, TRADING_HOUSE,
};
use goccha_sim::explore::{
    Cell, Command, MoveIntent, Observation, ObservedId, PickupRefusal, RegionInput, Rejected,
    SurfaceTuning, World,
};
use goccha_sim::scenario::{self, Error, Input};
use shipped::CONTENT;
use std::process::Command as Process;

fn named(name: &str) -> scenario::Scenario {
    scenario::load(name, Some(&CONTENT), |file| {
        std::fs::read(format!("../../client/scenarios/{file}")).ok()
    })
    .unwrap()
}

fn same_view(a: &World, b: &World) {
    assert_eq!(a.observe(), b.observe());
    assert_eq!(a.objects(), b.objects());
    assert_eq!(a.land_since(0), b.land_since(0));
}

#[test]
fn region_walk_matches_live_world_after_every_input() {
    let region = RegionInput::from_seed(7, SurfaceTuning::for_radius(64));
    let mut live = World::seeded(7, &region, Some(&CONTENT)).unwrap();
    let scenario::Scenario {
        mut world,
        mut inputs,
    } = named("region_walk");
    same_view(&world, &live);
    let size = Cell::new(128, 128);
    assert_eq!(world.area_size(), size);
    assert_eq!(
        world.terrain(Cell::new(0, 0), size),
        live.terrain(Cell::new(0, 0), size)
    );
    let start = live.observe().player.position;
    let mut step = |command: Input| {
        let expected = match command {
            Input::Command(cmd) => live.apply(cmd).map(|()| Vec::new()),
            Input::Advance(usec) => Ok(live.advance(usec)),
        };
        let actual = inputs.next().unwrap().run(&mut world);
        assert_eq!(actual, expected);
        same_view(&world, &live);
        (world.observe(), actual)
    };
    use Command::*;
    use Input::{Advance, Command as Apply};
    step(Apply(SetMove(MoveIntent::new(1000, 0)))).1.unwrap();
    let moved = step(Advance(50000)).0;
    assert_ne!(moved.player.position, start);
    let paused = step(Apply(SetPaused(true))).0;
    assert_eq!(paused, step(Advance(250000)).0);
    step(Apply(SetPaused(false))).1.unwrap();
    let resumed = step(Advance(75000)).0;
    assert_eq!(resumed.tick, 8);
    assert_ne!(moved.player.position, resumed.player.position);
    step(Apply(Stop)).1.unwrap();
    let stopped = step(Advance(15625)).0;
    // Let go, it slows down before it stands.
    let gone = |a: &Observation, b: &Observation| b.player.position.x - a.player.position.x;
    assert!((1..gone(&moved, &resumed)).contains(&gone(&resumed, &stopped)));
    assert_eq!(
        step(Apply(SetTimeScale { num: 2, den: 1 })),
        (stopped.clone(), Err(Rejected::TimeScaleOutOfRange))
    );
    assert_eq!(
        step(Apply(PickUp(ObservedId(999.try_into().unwrap())))),
        (stopped, Err(Rejected::Pickup(PickupRefusal::Unavailable)))
    );
    assert_eq!(step(Advance(15625)).0.tick, 10);
    assert_eq!(inputs.len(), 0);
}

#[test]
fn bad_inputs_fail_before_playback() {
    assert!(matches!(
        scenario::load("missing", None, |_| None),
        Err(Error::Read)
    ));
    for bad in ["", "../other", "a/b", "a.b", "/tmp"] {
        assert!(matches!(
            scenario::load(bad, None, |_| panic!()),
            Err(Error::Name)
        ));
    }
    for bad in [
        "",
        "v2 frontier 1 0",
        "v1 region 7 0 0",
        "v1 frontier 1 -1",
        "v1 frontier 1 0\nadvance -1",
        "v1 frontier 1 0\nstop extra",
        "v1 frontier 1 0\npick_up 0",
        "v1 frontier 1 0\nmove 1 0\nmisspelled",
        "v1 region 7 64 0\nitem\t1\t0\t0\tsecret\toops",
        "v1 frontier 1 0\nresident\t{\"id\": 1, \"name\": \"secret\", \"position\": {\"x\": -5000, \"y\": 0}, \"commute\": null}",
        "v1 frontier 1 0\nresident\t{\"id\": 1}",
    ] {
        assert!(scenario::parse(bad, None).is_err(), "{bad}");
    }
}

#[test]
fn a_refused_resident_is_named_by_scenario_line_and_field() {
    let refused = |row: &str| {
        let text = format!("v1 frontier 1 0\n# two\nresident\t{row}\npause");
        match scenario::load("trial", None, |_| Some(text.into_bytes())) {
            Err(scenario::Error::Resident(refusal)) => refusal.to_string(),
            _ => panic!("{row} was accepted"),
        }
    };
    let row = r#"{"id": 1, "name": "x", "position": {"x": -1, "y": 0}, "commute": null}"#;
    let told = "trial.scenario line 3: position: outside the land";
    assert_eq!(refused(row), told);
    let told = refused(&row.replace("name", "nom"));
    let expected = "trial.scenario line 3: nom: unknown field";
    assert!(told.starts_with(expected), "{told}");
}

#[test]
fn cli_reads_runtime_data_and_only_prints_observations() {
    let run = |name: &str| {
        Process::new(env!("CARGO_BIN_EXE_scenario"))
            .current_dir("../..")
            .arg(name)
            .output()
            .unwrap()
    };
    let missing = run("absent");
    assert!(!missing.status.success());
    assert!(missing.stdout.is_empty());
    let start = run("region_start");
    assert!(start.status.success());
    let log = String::from_utf8(start.stdout).unwrap();
    assert!(log.contains("Pebble"));
    assert!(!log.contains("Hidden"));
    let output = run("frontier_stop");
    assert!(output.status.success());
    let log = String::from_utf8(output.stdout).unwrap();
    assert!(!log.contains("Hidden"));
    assert!(log.contains("tick: 3"));
    assert!(log.contains("Reached"));
    let walk = run("region_walk");
    assert!(walk.status.success());
    assert_eq!(walk.stdout, run("region_walk").stdout);
    let log = String::from_utf8(walk.stdout).unwrap();
    assert!(log.contains("TimeScaleOutOfRange"));
    assert!(log.contains("Unavailable"));
}

/// The binary holds no definition of its own: an edited file counts at the next start.
#[test]
fn cli_reads_the_json_definitions_when_it_starts() {
    let dir = tempfile::tempdir().unwrap();
    let put = |file: &str, text: &str| {
        let path = dir.path().join(file);
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(path, text).unwrap();
    };
    let shipped = |file: &str| std::fs::read_to_string(format!("../../{file}")).unwrap();
    for file in [
        MATERIALS,
        SUBSTANCES,
        ITEMS,
        ENEMIES,
        ANIMALS,
        PEOPLE,
        ABILITIES,
        DWELLERS,
        CHESTS,
        LOOT,
        DEPARTURE,
        SHOPKEEPER,
        PRICES,
        SHOP,
        CARAVAN,
        TRADING_HOUSE,
        RESCUE,
        THINGS,
    ] {
        put(file, &shipped(file));
    }
    // The mason's stone lies where a journey begins.
    let scene = "v1 region 7 64 0\nadvance 15625\n";
    put("client/scenarios/trial.scenario", scene);
    let run = || {
        Process::new(env!("CARGO_BIN_EXE_scenario"))
            .current_dir(dir.path())
            .arg("trial")
            .output()
            .unwrap()
    };
    let before = String::from_utf8(run().stdout).unwrap();
    assert!(before.contains("石材") && !before.contains("石板"));

    let edit = |file: &str, from: &str, to: &str, once: bool| {
        let text = shipped(file);
        if once {
            assert_eq!(text.matches(from).count(), 1, "{from}");
        } else {
            assert!(text.contains(from), "{from}");
        }
        put(file, &text.replacen(from, to, 1));
    };
    edit(ITEMS, "石材", "石板", true);
    let after = String::from_utf8(run().stdout).unwrap();
    assert_eq!(after, before.replace("石材", "石板"));

    edit(ENEMIES, "\"chitin_scrap\"", "\"chitin_crumb\"", false);
    let refused = run();
    assert!(!refused.status.success() && refused.stdout.is_empty());
    assert_eq!(
        String::from_utf8(refused.stderr).unwrap(),
        "content/enemies/enemies.json: records[0].remains.item: no item has the id chitin_crumb\n"
    );
}

#[test]
fn runtime_changes_affect_motion_but_remote_definitions_stay_private() {
    let load = |rows: &str, direction: i32| {
        let text = format!("v1 region 23 96 19\n{rows}move {direction} 0\nadvance 62500");
        scenario::load("trial", None, |path| {
            assert_eq!(path, "trial.scenario");
            Some(text.into_bytes())
        })
        .unwrap()
    };

    // Both scenarios replace the live population. Hidden rows precede the
    // visible item so even a shift in its observed ID would be a leak.
    let nearby = "item\t3\t130560\t98816\tMarker\t20\n";
    let with_remote = [
        "item\t1\t512\t512\tSecret\t1\n",
        "resident\t{\"id\": 2, \"name\": \"Remote\", \"position\": {\"x\": 512, \"y\": 512}, \"commute\": null}\n",
        nearby,
    ]
    .concat();
    let mut baseline = load(nearby, 1000);
    let mut hidden = load(&with_remote, 1000);
    let mut changed = load(nearby, -1000);
    let start = baseline.world.observe();
    assert_eq!(start.tick, 19);
    let objects = baseline.world.objects();
    assert_eq!(objects.items.len(), 1);
    assert_eq!(objects.items[0].name, "Marker");
    assert!(objects.items[0].visible);
    assert!(objects.residents.is_empty());
    assert_ne!(baseline.world, hidden.world);
    same_view(&baseline.world, &hidden.world);
    assert_eq!(baseline.world, changed.world);

    assert_eq!(baseline.inputs.len(), 2);
    assert_eq!(hidden.inputs.len(), baseline.inputs.len());
    for (input, other) in baseline.inputs.zip(hidden.inputs) {
        let events = input.run(&mut baseline.world).unwrap();
        assert_eq!(events, other.run(&mut hidden.world).unwrap());
        assert_ne!(baseline.world, hidden.world);
        same_view(&baseline.world, &hidden.world);
    }
    let moved = baseline.world.observe();
    assert_eq!(moved.tick, 23);
    assert_ne!(moved.player.position, start.player.position);

    for input in changed.inputs {
        input.run(&mut changed.world).unwrap();
    }
    assert_eq!(changed.world.observe().tick, 23);
    assert_ne!(
        moved.player.position,
        changed.world.observe().player.position
    );
}

#[test]
fn definitions_are_observed_selectively_at_tick_zero() {
    let generated = named("region_start").world;
    let fixture = World::from_definitions(
        goccha_sim::explore::fixture::frontier(),
        13,
        "1\t38400\t2560\tHidden stone\t100\n2\t4608\t35328\tPebble\t20",
        &[],
    )
    .unwrap();
    for world in [generated, fixture] {
        let initial = world.observe();
        assert_eq!(initial.tick, 0);
        let objects = world.objects();
        assert_eq!(
            objects.items.len(),
            1,
            "expected one visible item at tick 0"
        );
        let item = &objects.items[0];
        assert_eq!(item.position, initial.player.position);
        assert_eq!(item.name, "Pebble");
        assert!(item.visible);
        assert_eq!(item.last_seen_tick, 0);
    }
}
