//! The lab against hand-worked cases of the game's own rule.
use goccha_items::Item;
use goccha_lab::bot::Style;
use goccha_lab::fight::{End, Fight, Hands, Outcome};
use goccha_lab::play::Run;
use goccha_lab::report::{NEW_GAME, Report};
use goccha_lab::sweep::{self, Results, Scene, Setup};
use goccha_lab::tables::{Change, Rows, Tables};
use goccha_lab::{cli, stage};
use goccha_sim::explore::definitions::{Value, json};
use goccha_sim::explore::{Change as Edit, Kind, World};
use std::sync::LazyLock;

const REGION: u64 = 1;
/// The enemy, gear and materials the hand-worked cases below are worked out for, whatever the game
/// ships.
static TABLES: LazyLock<Tables> = LazyLock::new(|| {
    let beetle = |field, value: u32| Edit::new(Kind::Enemy, Some("iron_beetle"), field, value);
    let item = |id, field, value: Value| Edit::new(Kind::Item, Some(id), field, value);
    let mat = |id, field, value: u32| Edit::new(Kind::Material, Some(id), field, value);
    let flesh = |field, value: u32| Edit::new(Kind::Substance, Some("flesh"), field, value);
    // No shell of its own under what it wears.
    let soft = json!([{"of": "flesh", "depth_hundredths_mm": 120}]);
    let items = vec![
        beetle("/hp_points", 28),
        beetle("/attack/power_points", 11),
        beetle("/attack/reach_units", 980),
        beetle("/attack/windup_ticks", 48),
        beetle("/attack/recovery_ticks", 44),
        clad("iron"),
        Edit::new(Kind::Enemy, Some("iron_beetle"), "/layers", soft),
        Edit::new(Kind::Enemy, Some("iron_beetle"), "/remains", Value::Null),
        flesh("/properties_percent/hardness", 12),
        flesh("/properties_percent/brittle", 0),
        flesh("/properties_percent/absorbent", 35),
        item("sword", "/base_weight_grams", json!(1200)),
        item("sword", "/kind/weapon/swing_radius_units", json!(208)),
        item("sword", "/kind/weapon/strikes_at_units", json!(294)),
        item(
            "sword",
            "/kind/weapon/form",
            json!({"width_mm": 160, "thickness_mm": 2}),
        ),
        item("scale_armor", "/base_weight_grams", json!(10000)),
        item(
            "scale_armor",
            "/size",
            json!({"width_units": 448, "height_units": 256, "thickness_units": 288}),
        ),
        mat("iron", "/multipliers_permille/weight", 1000),
        mat("iron", "/multipliers_permille/attack", 1000),
        mat("iron", "/properties_percent/hardness", 60),
        mat("iron", "/properties_percent/brittle", 5),
        mat("iron", "/properties_percent/absorbent", 0),
        mat("paper", "/multipliers_permille/weight", 150),
        mat("paper", "/multipliers_permille/attack", 550),
        mat("paper", "/properties_percent/hardness", 2),
        mat("paper", "/properties_percent/brittle", 20),
        mat("paper", "/properties_percent/absorbent", 95),
        mat("mithril", "/multipliers_permille/weight", 600),
        mat("mithril", "/multipliers_permille/attack", 1300),
        mat("mithril", "/properties_percent/hardness", 80),
        mat("mithril", "/properties_percent/brittle", 0),
        mat("mithril", "/properties_percent/absorbent", 0),
        mat("cursed_iron", "/multipliers_permille/weight", 1250),
        mat("cursed_iron", "/multipliers_permille/attack", 1450),
        mat("cursed_iron", "/properties_percent/hardness", 85),
        mat("cursed_iron", "/properties_percent/brittle", 10),
        mat("cursed_iron", "/properties_percent/absorbent", 0),
    ];
    changed(&Tables::shipped().unwrap(), items).unwrap()
});

/// The shipped beetle wears nothing.
fn clad(material: &str) -> Edit {
    let gear = json!({"item": "scale_armor", "material": material});
    Edit::new(Kind::Enemy, Some("iron_beetle"), "/gear", gear)
}

fn changed(tables: &Tables, items: Vec<Edit>) -> Result<Tables, String> {
    tables.clone().with_rows(&Rows {
        items,
        ..Rows::default()
    })
}

/// The shipped record of `id` with some of its fields replaced.
fn like(kind: Kind, id: &str, edits: &[(&str, Value)]) -> Edit {
    let content = TABLES.content().unwrap();
    let mut record = match kind {
        Kind::Material => json!(content.materials().iter().find(|m| m.id.as_str() == id)),
        Kind::Item => json!(content.items().iter().find(|i| i.id.as_str() == id)),
        Kind::Enemy => json!(content.enemies().iter().find(|e| e.id.as_str() == id)),
        _ => unreachable!("not a list of records"),
    };
    for (field, value) in edits {
        *record.pointer_mut(field).unwrap() = value.clone();
    }
    let id = record["id"].as_str().unwrap().to_owned();
    Edit::new(kind, Some(&id), "", record)
}

/// Departures with a new sword of each material the cases need, made once.
static DEPARTED: LazyLock<Vec<(&str, Tables, World)>> = LazyLock::new(|| {
    ["iron", "paper", "cursed_iron"]
        .map(|material| {
            let tables = TABLES.issue("sword", material);
            let world = stage::depart(&tables, REGION).unwrap();
            (material, tables, world)
        })
        .into()
});

fn hp(hp: u32) -> Change {
    Change {
        hp: Some(hp),
        ..Change::default()
    }
}

fn sword(tables: &Tables, material: &str) -> Item {
    let catalog = tables.catalog().unwrap();
    catalog.equipment("sword", material).unwrap()
}

fn ready(material: &str, armor: &str, change: Change) -> World {
    let (_, issued, departed) = DEPARTED.iter().find(|(m, ..)| *m == material).unwrap();
    let tables = issued.enemy_armor(armor).unwrap().change(change).unwrap();
    let mut world = stage::meet(departed, &tables).unwrap();
    stage::put_on(&mut world, &sword(&tables, material)).unwrap();
    world
}

fn hands(reaction: u64, hesitation: u64) -> Hands {
    Hands::drawn(1, (reaction, reaction), (hesitation, hesitation))
}

fn fight(world: &World, style: Style, hands: Hands) -> Outcome {
    let run = Run::new(world.clone(), Fight::new(style, hands)).unwrap();
    run.finish().unwrap().0
}

fn sweep(tables: &Tables, setup: &Setup) -> Result<Results, String> {
    sweep::run(tables, setup, Fight::new)
}

/// In hundredths of a point. A sword brings 1800 of the arm and 600 g / 0.5 times how well its
/// material strikes: 3000 of iron. To cut 0.88 mm of iron (60) with iron takes 150 x 60 x 100 x 88
/// x 2 / 240,000 = 660, and 1.2 mm of flesh (12) takes 150 x 12 x 20 x 120 x 2 / 240,000 = 36. What
/// is left, 2304, is 23 points.
#[test]
fn blows_to_fell_match_the_rule_worked_by_hand() {
    for (material, armor, hp, blows) in [
        ("iron", "iron", 28, 2),
        ("iron", "iron", 46, 2),        // exactly 2 x 23
        ("iron", "iron", 47, 3),        // one more
        ("paper", "mithril", 27, 3),    // 2460 - 1320 - 270 = 870, exactly 3 x 9
        ("paper", "mithril", 28, 4),    // one more
        ("paper", "mithril", 44, 5),    // 45
        ("cursed_iron", "iron", 44, 2), // 3540 - 462 - 25 = 3053
        ("cursed_iron", "iron", 63, 3), // one more than 2 x 31
    ] {
        let world = ready(material, armor, self::hp(hp));
        for style in Style::ALL {
            let out = fight(&world, style, hands(16, 8));
            assert_eq!(
                (out.end, out.blows, out.missed, out.stopped),
                (End::Felled, blows, 0, 0),
                "{material} against {armor} at {hp} HP, {style:?}"
            );
        }
    }
}

/// Windup 10, strike 6 and recovery 16 make 32 ticks a blow, and the second
/// one lands 10 ticks later: 42, before the beetle's 48-tick windup is over.
#[test]
fn a_prompt_sword_beats_the_first_windup_and_a_slow_one_is_hit() {
    let world = ready("iron", "iron", Change::default());
    let prompt = fight(&world, Style::Stand, hands(0, 0));
    assert_eq!(
        prompt,
        Outcome {
            end: End::Felled,
            blows: 2,
            missed: 0,
            stopped: 0,
            hits_taken: 0,
            hp_left: 36,
            ticks: 42,
        }
    );
    // The beetle's blow of 11 on an unprotected traveller of 36.
    let slow = fight(&world, Style::Stand, hands(16, 32));
    assert_eq!(
        (slow.end, slow.hits_taken, slow.hp_left),
        (End::Felled, 1, 25)
    );
    let aside = fight(&world, Style::Sidestep, hands(16, 32));
    assert_eq!(
        (aside.end, aside.hits_taken, aside.hp_left),
        (End::Felled, 0, 36)
    );
}

#[test]
fn a_lost_fight_and_a_blow_the_armour_stops_are_counted_as_such() {
    let strong = Change {
        blow: Some(18),
        ..hp(200)
    };
    let lost = fight(&ready("iron", "iron", strong), Style::Stand, hands(16, 32));
    assert_eq!((lost.end, lost.hits_taken, lost.hp_left), (End::Fell, 2, 0));

    // Of something no sword gets through.
    let hard = json!([{"of": "adamantite", "depth_hundredths_mm": 2000}]);
    let rows = Rows {
        items: vec![Edit::new(Kind::Enemy, Some("iron_beetle"), "/layers", hard)],
        ..Rows::default()
    };
    let (_, issued, departed) = &DEPARTED[0];
    let tables = issued.clone().with_rows(&rows).unwrap();
    let mut world = stage::meet(departed, &tables).unwrap();
    stage::put_on(&mut world, &sword(&tables, "iron")).unwrap();
    let stopped = fight(&world, Style::Stand, hands(16, 8));
    assert_eq!(
        (stopped.end, stopped.blows, stopped.missed),
        (End::Fell, 0, 0)
    );
    assert!(stopped.stopped > 0);
}

#[test]
fn the_loaders_refuse_a_bad_override_with_what_they_know() {
    let tin = |tier: u32| {
        let edits = [
            ("/id", json!("tin")),
            ("/name", json!("錫製")),
            ("/tier", json!(tier)),
            ("/multipliers_permille/attack", json!(2000)),
        ];
        changed(&TABLES, vec![like(Kind::Material, "iron", &edits)])
    };
    let attack = |tables: &Tables, id: &str| {
        let catalog = tables.catalog().unwrap();
        catalog.material(id).unwrap().attack.get()
    };
    assert_eq!(attack(&tin(1).unwrap(), "tin"), 2000);
    // An id that is there already replaces the record.
    let edits = [("/multipliers_permille/attack", json!(1200))];
    let iron = changed(&TABLES, vec![like(Kind::Material, "iron", &edits)]).unwrap();
    let count = |tables: &Tables| tables.content().unwrap().materials().len();
    assert_eq!(count(&iron), count(&TABLES));
    assert_eq!(attack(&iron, "iron"), 1200);

    let reason = tin(9).unwrap_err();
    assert!(reason.starts_with("change 1: tier: "), "{reason}");
    let reason = TABLES.issue("sword", "adamantite").catalog().unwrap_err();
    assert!(
        reason.contains("goods[0].gear.material: adamantite is of tier 4"),
        "{reason}"
    );

    let refused = |change: Change| {
        let setup = Setup {
            scenes: vec![Scene {
                name: "bad".into(),
                change,
            }],
            ..small()
        };
        sweep(&TABLES, &setup).unwrap_err()
    };
    let reason = refused(hp(0));
    assert!(reason.contains("hp_points: "), "{reason}");
    // The charge takes the last 16 ticks of a windup, so it must be longer.
    let reason = refused(Change {
        windup: Some(16),
        ..Change::default()
    });
    assert!(
        reason.ends_with("ram.duration_ticks: 16 is not less than attack.windup_ticks, 16"),
        "{reason}"
    );
}

/// Numbers given twice are refused, whichever are first. Taking one of them would compare
/// numbers nobody chose.
#[test]
fn a_record_or_row_given_twice_is_refused() {
    let weighing = |grams: u32| {
        let edits = [("/base_weight_grams", json!(grams))];
        like(Kind::Item, "sword", &edits)
    };
    let base_g = TABLES
        .content()
        .unwrap()
        .items()
        .iter()
        .find(|i| i.id.as_str() == "sword")
        .unwrap()
        .base_weight_grams
        .get();
    let (mine, shipped) = (weighing(base_g - 200), weighing(base_g));
    let run = |items: &[&Edit], combat: &[&str]| {
        let rows = Rows {
            items: items.iter().map(|&edit| edit.clone()).collect(),
            combat: combat.iter().map(|row| row.to_string()).collect(),
        };
        sweep(&TABLES.clone().with_rows(&rows)?, &small())
    };
    // The enemy's own record too, which every comparison edits.
    let enemy = like(Kind::Enemy, "iron_beetle", &[]);
    for pair in [[&mine, &shipped], [&shipped, &mine], [&enemy, &enemy]] {
        let reason = run(&pair, &[]).unwrap_err();
        assert_eq!(reason, "change 2: .: replaces an earlier change");
    }
    let row = "impact\t6\t10";
    let reason = run(&[], &[row, row]).unwrap_err();
    assert!(reason.contains("the game refuses to start"), "{reason}");
    assert!(run(&[&mine, &enemy], &[row]).is_ok());
}

/// The report says which game its numbers are of, and claims nothing under other rows.
#[test]
fn the_report_names_the_new_game_under_its_own_rows_alone() {
    let game = Tables::shipped().unwrap();
    assert_eq!(game.enemy, NEW_GAME.enemy);
    let setup = Setup {
        armor_materials: Vec::new(),
        ..small()
    };
    let results = sweep(&game, &setup).unwrap();
    let named = |rows: &Rows| {
        let json = Report::new(&setup, rows, &results).json();
        serde_json::from_str::<Value>(&json).unwrap()["new_game"].clone()
    };
    let shipped = json!({"region_seed": 7, "enemy": "iron_beetle"});
    assert_eq!(named(&Rows::default()), shipped);
    let other = Edit::new(Kind::Loot, None, "/quality/points_per_floor", 9);
    let rows = Rows {
        items: vec![other],
        ..Rows::default()
    };
    assert!(named(&rows).is_null());
}

#[test]
fn a_piece_that_cannot_be_used_is_refused_by_name() {
    let run = |setup| sweep(&TABLES, &setup).unwrap_err();
    let weapons = |piece: &str| Setup {
        weapons: vec![piece.into()],
        ..small()
    };
    assert_eq!(run(weapons("vest")), "vest is no weapon");
    let reason = run(weapons("club"));
    assert!(
        reason.ends_with("gear.item: no item has the id club"),
        "{reason}"
    );
    let materials = vec!["tin".into()];
    let unknown = Setup {
        materials,
        ..small()
    };
    assert_eq!(run(unknown), "unknown material: tin");
    let worn = Some("cap".into());
    let missing = Setup { worn, ..small() };
    assert_eq!(run(missing), "the traveller is issued no cap");
    // Worn in the same hand, it would take the place of the weapon compared.
    let worn = Some("spear".into());
    let armed = Setup { worn, ..small() };
    assert_eq!(run(armed), "spear is no armour to wear");
}

/// Another creature needs its record and nothing else: no part of the lab knows
/// which enemy it fights.
#[test]
fn an_enemy_only_the_given_changes_define_gets_the_same_tables() {
    let edits = [
        ("/id", json!("marsh_crab")),
        ("/name", json!("沼蟹")),
        ("/hp_points", json!(60)),
        ("/layers/0/depth_hundredths_mm", json!(40)),
        ("/attack/power_points", json!(7)),
        ("/attack/windup_ticks", json!(30)),
    ];
    let mut crab = like(Kind::Enemy, "iron_beetle", &edits);
    let rows = Rows {
        items: vec![crab.clone()],
        ..Rows::default()
    };
    let setup = |enemy: &[&str]| {
        let mut args: Vec<_> = enemy.iter().map(|a| a.to_string()).collect();
        args.extend(["--weapons=sword", "--armor=iron", "--materials=iron"].map(String::from));
        args.extend(["--seeds=2", "--change=hp:20"].map(String::from));
        cli::parse(&args, |_| unreachable!()).unwrap().0
    };
    let tables = TABLES.clone().with_rows(&rows).unwrap();
    let against_crab = setup(&["--enemy=marsh_crab"]);
    let results = sweep(&tables, &against_crab).unwrap();
    // 3000 - 657 - 12 = 2331: three blows for 60, one for 20.
    for cell in &results.cells {
        let blows = [3, 1][cell.scene];
        for fight in &cell.fights {
            assert_eq!((fight.end, fight.blows), (End::Felled, blows), "{cell:?}");
        }
    }
    let report = Report::new(&against_crab, &rows, &results);
    let json: serde_json::Value = serde_json::from_str(&report.json()).unwrap();
    let named = serde_json::json!({"id": "marsh_crab", "name": "沼蟹"});
    assert_eq!(json["enemy"], named);
    let printed: Value =
        serde_json::from_str(json["scenes"][1]["enemy_row"].as_str().unwrap()).unwrap();
    crab.value["hp_points"] = json!(20);
    assert_eq!(printed, crab.value);
    assert!(json["new_game"].is_null());
    let table = report.table();
    assert!(table.contains("Against 沼蟹 (marsh_crab)"), "{table}");

    // The same rows change nothing for the shipped enemy, and the tables have
    // the same shape.
    let shipped = setup(&[]);
    let beetle = sweep(&tables, &shipped).unwrap();
    let plain = sweep(&TABLES, &shipped).unwrap();
    assert_eq!(format!("{beetle:?}"), format!("{plain:?}"));
    let other = Report::new(&shipped, &rows, &beetle).table();
    assert_eq!(table.lines().count(), other.lines().count());

    // Without the record, the refusal names what there is.
    let content = TABLES.content().unwrap();
    let known: Vec<_> = content
        .enemies()
        .iter()
        .map(|enemy| enemy.id.as_str())
        .collect();
    let known = known.join(", ");
    assert_eq!(
        sweep(&TABLES, &against_crab).unwrap_err(),
        format!(r#"no enemy "marsh_crab", there is: {known}"#)
    );
    // Named by the posting and not by the run, it says so.
    let rows = Rows {
        combat: vec!["posting\tmarsh_crab\t6".into()],
        ..Rows::default()
    };
    let posted = TABLES.clone().with_rows(&rows).unwrap();
    assert_eq!(
        sweep(&posted, &shipped).unwrap_err(),
        format!(r#"client/combat.tsv: posting: no enemy "marsh_crab", there is: {known}"#)
    );
}

/// A candidate may keep the name of the piece it is to replace.
#[test]
fn a_candidate_that_shares_a_name_fights_with_its_own_numbers() {
    // 3 kg behind the blow instead of 0.6: 7800 - 660 - 36 = 7104, one blow.
    let edits = [
        ("/id", json!("sword_test")),
        ("/base_weight_grams", json!(3000)),
        ("/kind/weapon/swing_radius_units", json!(1)),
        ("/kind/weapon/strikes_at_units", json!(1)),
    ];
    let tables = changed(&TABLES, vec![like(Kind::Item, "sword", &edits)]).unwrap();
    let setup = Setup {
        weapons: vec!["sword".into(), "sword_test".into()],
        materials: vec!["iron".into()],
        armor_materials: vec!["iron".into()],
        ..small()
    };
    let results = sweep(&tables, &setup).unwrap();
    assert_eq!(results.cells.len(), 8);
    for cell in &results.cells {
        let blows = [[2, 1], [2, 1]][cell.scene][cell.weapon];
        assert!(cell.fights.iter().all(|f| f.blows == blows), "{cell:?}");
    }
}

fn small() -> Setup {
    let args = [
        "--weapons=sword",
        "--materials=iron,paper",
        "--armor=mithril",
        "--seeds=3",
        "--change=hp:44",
    ]
    .map(String::from);
    cli::parse(&args, |_| unreachable!()).unwrap().0
}

#[test]
fn the_same_run_prints_the_same_bytes() {
    let rows = Rows::default();
    let setup = small();
    let print = || {
        let results = sweep(&TABLES, &setup).unwrap();
        let report = Report::new(&setup, &rows, &results);
        (report.json(), report.table())
    };
    let (json, table) = print();
    assert_eq!((json.clone(), table.clone()), print());
    let json: serde_json::Value = serde_json::from_str(&json).unwrap();
    let pairings = json["pairings"].as_array().unwrap();
    // Two scenes, two materials, one armour, two styles.
    assert_eq!(pairings.len(), 8);
    let paper = pairings
        .iter()
        .find(|p| p["scene"] == "HP 44" && p["material"] == "paper")
        .unwrap();
    assert_eq!(paper["fights"], 3);
    assert_eq!(paper["blows"], serde_json::json!([5, 5, 5]));
    assert_eq!(json["scenes"][0]["candidate"], false);
    assert_eq!(json["scenes"][1]["candidate"], true);
    assert!(table.contains("no dice") && table.contains("not a proposal"));
    println!("{table}");
}

#[test]
fn arguments_are_checked_before_anything_runs() {
    let parse = |args: &[&str]| {
        let args: Vec<_> = args.iter().map(|a| a.to_string()).collect();
        cli::parse(&args, |path| match path {
            "rows.tsv" => Ok("# note\n\nimpact\t6\t9\n".into()),
            "spear.json" => Ok(r#"[{
                "kind": "item", "id": "spear",
                "field": "/kind/weapon/reach_units", "value": 9
            }]"#
            .into()),
            "loot.json" => {
                Ok(r#"[{ "kind": "loot", "field": "/local_tier_distance", "value": 2 }]"#.into())
            }
            _ => Err(format!("{path}: missing")),
        })
    };
    let (setup, _) = parse(&[]).unwrap();
    assert_eq!((setup.reaction, setup.hesitation), ((10, 24), (0, 32)));
    assert_eq!(setup.scenes[0].change, Change::default());
    assert_eq!(setup.region, NEW_GAME.region_seed);
    // The standard comparisons are numbers for the shipped enemy only.
    assert_eq!((setup.enemy, setup.scenes.len()), (None, 6));
    let scenes = |enemy: &str| parse(&[enemy]).unwrap().0.scenes.len();
    assert_eq!(scenes(&format!("--enemy={}", NEW_GAME.enemy)), 6);
    assert_eq!(scenes("--enemy=marsh_crab"), 1);
    let (setup, rows) = parse(&["--change=hp:44,blow:16", "--combat=rows.tsv"]).unwrap();
    assert_eq!(setup.scenes[1].name, "HP 44 + blow 16");
    assert_eq!(setup.scenes[0].name, "tables as given");
    assert_eq!(rows.combat, ["impact\t6\t9"]);
    let (_, rows) = parse(&["--items=spear.json"]).unwrap();
    let edit = Edit::new(Kind::Item, Some("spear"), "/kind/weapon/reach_units", 9);
    assert_eq!(rows.items, [edit]);
    // One without an id says so with null, as every definition does.
    let reason = parse(&["--items=loot.json"]).unwrap_err();
    assert!(reason.starts_with("loot.json: [0]"), "{reason}");
    for bad in [
        &["--seeds=0"][..],
        &["--seeds"],
        &["--seeds="],
        &["--seeds=2", "--seeds=3"],
        &["--reaction=9..3"],
        &["--reaction=5"],
        &["--weapons=sword,sword"],
        &["--change=speed:3"],
        &["--change=hp:3,hp:4"],
        &["--change=hp:36", "--change=hp:36"],
        &["--combat=absent.tsv"],
        &["--items=rows.tsv"],
        &["--other=1"],
    ] {
        assert!(parse(bad).is_err(), "{bad:?}");
    }
}
