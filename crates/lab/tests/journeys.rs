//! `just lab-journey` from the call to what it prints.
use goccha_lab::fight::Fight;
use goccha_lab::run::run;
use goccha_lab::ways::{Ways, dungeons};
use goccha_lab::{stage, tables::Tables};

mod settled;

/// The exit code, stdout and stderr.
fn command(args: &[&str]) -> (u8, String, String) {
    let args: Vec<_> = args.iter().map(|a| a.to_string()).collect();
    let (mut out, mut err) = (Vec::new(), Vec::new());
    let code = run(Fight::new, &args, &mut out, &mut err);
    let text = |bytes| String::from_utf8(bytes).unwrap();
    (code, text(out), text(err))
}

/// Seeds 26 and 27 lead to one land, and it is counted once.
#[test]
fn each_land_is_lived_on_once_and_its_parts_add_up() {
    let args = ["journey", "--seeds=26..27", "--rounds=1"];
    let (code, out, table) = command(&args);
    assert_eq!(code, 0, "{table}");
    let told: serde_json::Value = serde_json::from_str(&out).unwrap();
    let [land] = &told["lands"].as_array().unwrap()[..] else {
        panic!("{out}");
    };
    assert_eq!(land["rounds"].as_array().unwrap().len(), 1);
    assert!(table.starts_with("1 lands."), "{table}");
    // Each kind's part of the blows and of the felled, and all of them.
    let tally = &land["rounds"][0]["tally"];
    let kinds = tally["versus"].as_object().unwrap();
    for what in ["blows_landed", "hits_taken", "felled"] {
        let parts = kinds.values().map(|one| one[what].as_u64().unwrap());
        assert_eq!(Some(parts.sum()), tally[what].as_u64(), "{what}: {tally}");
    }
    assert!(tally["felled"].as_u64() > Some(0), "{tally}");
    let far = land["dungeons_metres"].as_array().unwrap();
    assert!(far.len() > 1 && far.is_sorted_by_key(|m| m.as_f64().unwrap()));
    // Nobody finds a shorter way than the shortest: 2.4 m a second at the most, 64 ticks each. The
    // cells make that way up to a twelfth longer than the free one.
    let way = &land["ways"][0];
    let walked = way["walked_ticks"].as_f64().unwrap() / 64.0 * 2.4;
    assert!(
        walked * 13.0 / 12.0 + 1.0 > way["shortest_metres"].as_f64().unwrap(),
        "{way}"
    );
}

/// What is asked of whoever plays reaches the journey, shown among creatures that last long enough
/// to strike.
#[test]
fn another_manner_leads_to_another_journey() {
    let last = settled::settled(5);
    let dir = tempfile::tempdir().unwrap();
    let file = dir.path().join("enemies.json");
    std::fs::write(&file, serde_json::to_string(&last).unwrap()).unwrap();
    let items = format!("--items={}", file.display());
    let round = |manner: &str| {
        let (code, out, table) =
            command(&["journey", "--seeds=27..27", "--rounds=1", &items, manner]);
        assert_eq!(code, 0, "{table}");
        let told: serde_json::Value = serde_json::from_str(&out).unwrap();
        let (what, how) = manner.trim_start_matches("--").split_once('=').unwrap();
        if what == "dodges" {
            assert_eq!(told["manner"][what].to_string(), how);
        }
        let round = told["lands"][0]["rounds"][0].clone();
        assert!(round["tally"]["hits_taken"].as_u64() > Some(0), "{round}");
        round
    };
    let usual = round("--dodges=100");
    assert_ne!(round("--dodges=0"), usual);
    let bare = round("--armour=none");
    assert_ne!(bare, usual);
    let worn = |round: &serde_json::Value| round["outfit"]["worn"].as_array().unwrap().len();
    assert_eq!((worn(&usual), worn(&bare)), (2, 1), "a weapon, and armour");
}

/// On a few lands chance may outweigh either.
#[test]
#[ignore = "balance: over 24 lands, more blows taken by who steps out of none, and more health lost by who wears no armour"]
fn who_never_steps_aside_is_struck_more_and_who_wears_nothing_is_hurt_more() {
    let lived = |manner: &str| -> serde_json::Value {
        let args = ["journey", "--seeds=1..24", "--rounds=1", manner];
        let (code, out, table) = command(&args);
        assert_eq!(code, 0, "{table}");
        serde_json::from_str(&out).unwrap()
    };
    let total = |told: &serde_json::Value, what: &str| -> u64 {
        let lands = told["lands"].as_array().unwrap();
        let tallies = lands.iter().map(|land| &land["rounds"][0]["tally"][what]);
        tallies.map(|n| n.as_u64().unwrap()).sum()
    };
    let steps = lived("--dodges=100");
    let taken = [&steps, &lived("--dodges=0")].map(|told| total(told, "hits_taken"));
    let lost = [&steps, &lived("--armour=none")].map(|told| total(told, "health_lost"));
    println!(
        "blows taken: {} with steps aside, {} without",
        taken[0], taken[1]
    );
    println!("health lost: {} in armour, {} without", lost[0], lost[1]);
    assert!(taken[1] > taken[0]);
    assert!(lost[1] > lost[0]);
}

#[test]
fn a_wrong_call_says_so_and_help_is_a_result() {
    for wrong in [
        "--seeds=5",
        "--rounds=0",
        "--threads=none",
        "--dodges=101",
        "--lands=3",
    ] {
        let (code, out, err) = command(&["journey", wrong]);
        assert_eq!((code, &*out), (1, ""), "{wrong}");
        assert!(!err.is_empty());
    }
    let (code, out, err) = command(&["journey", "--help"]);
    assert_eq!((code, &*err), (0, ""));
    assert!(out.contains("just lab-journey"));
}

/// The same way there and back, and never shorter than the crow flies.
#[test]
fn the_shortest_way_is_one() {
    let world = stage::journey(&Tables::shipped().unwrap(), 7).unwrap();
    let area = world.surface();
    let start = world.observe().player.cell;
    let from = Ways::from(area, start);
    assert_eq!(from.metres_to(start), Some(0.0));
    let far = |mouth| from.metres_to(mouth).unwrap();
    let mouths = dungeons(area);
    for &mouth in &mouths {
        let (x, y) = (f64::from(mouth.x - start.x), f64::from(mouth.y - start.y));
        assert!(far(mouth) > x.hypot(y) * 0.999, "{mouth:?}");
    }
    let last = mouths
        .into_iter()
        .max_by(|a, b| far(*a).total_cmp(&far(*b)));
    let last = last.unwrap();
    assert_eq!(Ways::from(area, last).metres_to(start), Some(far(last)));
}
