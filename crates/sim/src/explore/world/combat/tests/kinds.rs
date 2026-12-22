//! What sets one kind of creature apart in a fight, all of it read from its record: the beetle
//! charges, the bat comes on faster, never charges and stays on whom it bit. Each is posted in the
//! same place before the same traveller.
use super::*;
use crate::explore::definitions::json;
use crate::explore::{CarriedItem, Content};

const BAT: &str = "cave_bat";
const BEETLE: &str = "iron_beetle";

fn posted(kind: &str, content: &Content) -> World {
    let rules = RULES.replace(BEETLE, kind);
    region().with_encounter(&rules, content).unwrap()
}

fn foe(w: &World) -> CombatantView {
    w.combatants()[1].clone()
}

fn apart(w: &World) -> i32 {
    let view = w.combatants();
    let (a, b) = (view[0].position, view[1].position);
    let square = |d: i32| i64::from(d) * i64::from(d);
    (square(a.x - b.x) + square(a.y - b.y)).isqrt() as i32
}

/// Walks at the creature until `done`, then stands.
fn walk_until(w: &mut World, done: impl Fn(&World) -> bool) {
    let view = w.combatants();
    let forward = direction(view[0].position, view[1].position);
    w.apply(Command::SetMove(forward)).unwrap();
    for _ in 0..240 {
        tick(w);
        if done(w) {
            w.apply(Command::Stop).unwrap();
            return;
        }
    }
    panic!("{:?}", w.combatants());
}

/// Lets it come to a traveller who stands from the edge of its territory on. Returns how fast it
/// came, in units a tick, and how far off it was when it raised its blow.
fn comes(w: &mut World) -> (i32, i32) {
    let home = foe(w).position;
    walk_until(w, |w| foe(w).position != home);
    let mut fastest = 0;
    for _ in 0..400 {
        let before = foe(w).position;
        tick(w);
        let now = foe(w);
        if now.phase == Phase::Windup {
            return (fastest, apart(w));
        }
        let (dx, dy) = (now.position.x - before.x, now.position.y - before.y);
        fastest = fastest.max((dx * dx + dy * dy).isqrt());
    }
    panic!("never raised: {:?}", w.combatants());
}

/// A traveller who waits is told the two apart by how they come and from where they strike.
#[test]
fn each_kind_comes_and_strikes_in_its_own_way() {
    let run = |kind: &str| {
        let mut w = posted(kind, &CONTENT);
        assert_eq!(foe(&w).kind, CombatantKind::Creature(kind.into()));
        let (speed, range) = comes(&mut w);
        let raised = foe(&w);
        let ticks = raised.phase_end_tick - raised.phase_start_tick;
        let from = raised.position;
        for _ in 0..ticks - 1 {
            tick(&mut w);
        }
        let rushed = foe(&w).position != from;
        assert_eq!(raised.armor, "", "no beast wears anything");
        (speed, range, ticks, rushed)
    };
    // The beetle stops in the middle distance and charges from there.
    let (speed, range, ticks, rushed) = run(BEETLE);
    assert!((20..=21).contains(&speed), "{speed}");
    assert_eq!((ticks, rushed), (48, true));
    assert!((2048..=2400).contains(&range), "{range}");
    // The bat comes all the way, half as fast again, and strikes on half the warning.
    let (speed, range, ticks, rushed) = run(BAT);
    assert!((28..=30).contains(&speed), "{speed}");
    assert_eq!((ticks, rushed), (24, false));
    assert!(range <= 980, "{range}");
}

/// The bat does not fall back from its blow: it stays where it bit, and raises the next one from
/// there as soon as it has recovered.
#[test]
fn a_bat_stays_on_whom_it_bit() {
    let mut w = posted(BAT, &CONTENT);
    comes(&mut w);
    let (from, first) = (foe(&w).position, foe(&w).phase_start_tick);
    for _ in 0..200 {
        tick(&mut w);
        assert_eq!(foe(&w).position, from);
        let again = foe(&w);
        if again.phase == Phase::Windup && again.phase_start_tick != first {
            println!(
                "{} ticks from one bite to the next",
                again.phase_start_tick - first
            );
            return;
        }
    }
    panic!("never raised another: {:?}", w.combatants());
}

/// A bat leaves a body and nothing beside it, with a scrap or two of its hide in it, or nothing at
/// all where its record gives it no remains. A record of the world says the same.
#[test]
fn a_bat_is_searched_for_what_its_record_gives_it() {
    let [row] = &found_in_a_bat(&CONTENT)[..] else {
        panic!("one row")
    };
    assert_eq!(
        (row.name.as_str(), row.appearance.as_str()),
        ("革の素材片", "leather_scrap")
    );
    assert!((1..=2).contains(&row.count), "{row:?}");
    assert_eq!((row.weight_g, row.identified), (300 * row.count, true));
    let bare = shipped::edited(
        &CONTENT,
        Kind::Enemy,
        Some(BAT),
        [("/remains", json!(null))],
    );
    assert_eq!(found_in_a_bat(&bare), []);
}

/// What the body of a struck down bat holds, asked of the world and of its record.
fn found_in_a_bat(content: &Content) -> Vec<CarriedItem> {
    let mut w = posted(BAT, content);
    let bat = w.individuals.fighters()[1];
    assert_eq!(w.individuals.fighter(bat).unwrap().armor, None);
    let source = ObservedId(foe(&w).observed_id.try_into().unwrap());
    let items = w.objects().items.len();
    comes(&mut w);
    let mut events = Vec::new();
    assert_eq!(w.injure(bat, u32::MAX, &mut events), Injury::Fell);
    assert!(cue(&events, foe(&w).observed_id, Cue::Fall));
    let dropped = |e: &Event| matches!(e, Event::LootDropped { .. });
    assert!(!events.iter().any(dropped));
    assert_eq!(w.objects().items.len(), items);
    w.audit().unwrap();
    let back = w.save_state().rebuild().unwrap();
    assert_eq!(back.objects(), w.objects());
    let found = w.query_loot(source).unwrap();
    assert_eq!(back.query_loot(source).unwrap(), found);
    found.items.into_iter().map(|held| held.item).collect()
}

/// No rule names a kind: another record is another creature, with whatever parts it has.
#[test]
fn a_kind_the_rules_never_heard_of_needs_only_its_record() {
    let bat = CONTENT.enemies().iter().find(|e| e.id.as_str() == BAT);
    let mut moth = json!(bat.unwrap());
    moth["id"] = json!("dust_moth");
    moth["pursuit"]["speed_permille"] = json!(400);
    moth["attack"]["windup_ticks"] = json!(80);
    moth["ram"] = json!({"near_units": 1500, "far_units": 1800, "speed_mm_per_second": 4000, "duration_ticks": 10});
    let change = Change::new(Kind::Enemy, Some("dust_moth"), "", moth);
    let content = CONTENT.with(&[change]).unwrap();
    let mut w = posted("dust_moth", &content);
    let (speed, range) = comes(&mut w);
    assert!((15..=16).contains(&speed), "{speed}");
    assert!((1500..=1800).contains(&range), "{range}");
    let raised = foe(&w);
    assert_eq!(raised.phase_end_tick - raised.phase_start_tick, 80);
}
