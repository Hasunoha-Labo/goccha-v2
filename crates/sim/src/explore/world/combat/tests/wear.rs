//! What a landed blow does to the gear it was struck with and to the gear it was struck on.
use super::*;
use crate::explore::{Condition, Durability};
use goccha_items::{GearStats, Wear};

/// The new game with the sword and the scale armor on, and their handles.
fn dressed() -> (World, [ObservedId; 2]) {
    let mut w = expedition();
    let worn = ["sword", "scale_armor"].map(|look| {
        let id = take(&mut w, look);
        w.bag_action(BagAction::Equip(id)).unwrap();
        id
    });
    (w, worn)
}

/// In hundredths of a point.
fn left(w: &World, id: ObservedId) -> u32 {
    let bag = w.objects().bag;
    let row = bag.items.iter().find(|r| r.observed_id == id).unwrap();
    row.durability.unwrap().left
}

fn wear(w: &World, id: ObservedId) -> Wear {
    let target = w.individuals.held_target(w.control.0, id).unwrap();
    w.individuals.item(target).unwrap().wear().unwrap()
}

/// Leaves so much on a worn piece.
fn set(w: &mut World, id: ObservedId, hundredths: u32) {
    let worn = left(w, id) - hundredths;
    let actor = w.control.0;
    let target = w.individuals.held_target(actor, id).unwrap();
    w.individuals.wear_item(target, worn);
    assert_eq!(left(w, id), hundredths);
}

/// What one blow of an iron sword on a beetle takes from the sword, and one of a beetle on iron
/// scales from those.
const SWORD: u32 = 262;
const MAIL: u32 = 288;

fn told(events: &[Event]) -> Vec<(ObservedId, Condition)> {
    events
        .iter()
        .filter_map(|e| match e {
            Event::GearWorn {
                observed_id,
                condition,
                ..
            } => Some((*observed_id, *condition)),
            _ => None,
        })
        .collect()
}

/// What the traveller's swings among these were made with.
fn struck_with(events: &[Event]) -> Vec<&str> {
    let told = events.iter().filter_map(|e| match e {
        Event::Combat {
            observed_id: 0,
            weapon,
            ..
        } => weapon.as_deref(),
        _ => None,
    });
    told.collect()
}

/// Orders one blow and waits it out. Its events, and whether the arm was free for it.
fn blow(w: &mut World) -> Vec<Event> {
    let id = enemy(w);
    let mut events = Vec::new();
    for _ in 0..200 {
        if w.query(Query::Attack(id)).is_ok() {
            w.apply(Command::Attack(id)).unwrap();
            break;
        }
        events.extend(tick(w));
    }
    while w.combatants()[0].phase == Phase::Windup {
        events.extend(tick(w));
    }
    assert!(cue(&events, 0, Cue::Swing), "{events:?}");
    events
}

#[test]
fn a_blow_that_lands_wears_the_weapon_and_the_armor_and_one_that_misses_neither() {
    let (mut w, [sword, mail]) = dressed();
    assert_eq!((left(&w, sword), left(&w, mail)), (2800, 6000));
    let back = approach(&mut w);
    let mut dodged = w.clone();
    for i in 1..=48 {
        if i == 18 {
            dodged.apply(Command::SetMove(back)).unwrap();
        }
        tick(&mut w);
        tick(&mut dodged);
    }
    assert_eq!((left(&w, sword), left(&w, mail)), (2800, 6000 - MAIL));
    assert_eq!((left(&dodged, sword), left(&dodged, mail)), (2800, 6000));
    // A horn goes in like a nail.
    let holes = Wear {
        holes: MAIL,
        hardest: MAIL,
        ..Wear::default()
    };
    assert_eq!(wear(&w, mail), holes);
    let mail_before = left(&w, mail);
    let events = blow(&mut w);
    assert!(cue(&events, enemy(&w).0.get(), Cue::Hurt));
    assert_eq!(left(&w, sword), 2800 - SWORD);
    assert_eq!(wear(&w, sword).total(), wear(&w, sword).plain);
    assert_eq!(told(&events), [], "neither is nearly worn out");
    assert!(left(&w, mail) <= mail_before);
    // Out of reach the swing meets nothing.
    let (mut far, [sword, _]) = dressed();
    approach(&mut far);
    let id = enemy(&far);
    far.apply(Command::Attack(id)).unwrap();
    let foe = far.individuals.creatures()[0];
    let at = far.observe().player.position;
    let away = Pos {
        x: at.x + 4000,
        ..at
    };
    drops::place(&mut far, foe, away, (0, 1000));
    let mut events = Vec::new();
    while far.combatants()[0].phase == Phase::Windup {
        events.extend(tick(&mut far));
    }
    assert!(cue(&events, 0, Cue::Miss), "{events:?}");
    assert_eq!(struck_with(&events), ["sword"]);
    assert_eq!(left(&far, sword), 2800);
}

/// The blow that breaks a weapon counts in full, the next is the bare hand's, and only what is
/// nearly worn out or broken is told, once.
#[test]
fn a_weapon_is_told_of_as_it_wears_out_and_breaks_with_the_blow_it_still_struck() {
    let (mut w, [sword, mail]) = dressed();
    set(&mut w, sword, 1400);
    set(&mut w, mail, MAIL);
    approach(&mut w);
    let foe = w.individuals.creatures()[0];
    let hp = |w: &World| w.individuals.fighter(foe).unwrap().hp;
    let whole = hp(&w);
    let first = blow(&mut w);
    let full = whole - hp(&w);
    assert_eq!(left(&w, sword), 1400 - SWORD);
    let of = |events: &[Event], id| {
        let told = told(events).into_iter().filter(|t| t.0 == id);
        told.map(|t| t.1).collect::<Vec<_>>()
    };
    assert_eq!(of(&first, sword), [Condition::Worn]);

    set(&mut w, sword, 1);
    let last = blow(&mut w);
    assert_eq!(whole - hp(&w), 2 * full, "the blow that breaks it is whole");
    assert_eq!(of(&last, sword), [Condition::Broken]);
    assert_eq!([&first, &last].map(|e| struck_with(e)), [["sword"]; 2]);
    assert_eq!((left(&w, sword), w.equipment().weapon.as_str()), (0, ""));
    let row = w.combatants()[0].clone();
    assert_eq!(row.weapon, "", "the hand looks empty");
    let resumed = w.save_state().rebuild().unwrap();
    assert_eq!(resumed.objects(), w.objects());
    assert_eq!(resumed.equipment(), w.equipment());

    // Its next blow breaks the armor, which then shows and stops nothing.
    let mut events = Vec::new();
    while left(&w, mail) > 0 {
        events.extend(tick(&mut w));
    }
    let of_mail = of(&[first, last, events].concat(), mail);
    assert_eq!(
        of_mail,
        [Condition::Broken],
        "it was nearly worn out before"
    );
    assert_eq!(w.combatants()[0].armor, "");
    assert_eq!(w.equipment().plate, None);
    let bare = blow(&mut w);
    assert_eq!(told(&bare), []);
    assert_eq!(struck_with(&bare), [""]);
    assert!(whole - hp(&w) < 3 * full);
}

/// Armor that stops all of a blow has still taken it.
#[test]
fn a_blow_stopped_completely_wears_both() {
    // As much as twenty coats.
    let edits = [
        ("/size/height_units", 13),
        ("/kind/armor/broken_size/height_units", 13),
    ];
    let content = shipped::edited(&CONTENT, Kind::Item, Some("scale_armor"), edits);
    let mut w = expedition_of(&content);
    let mail = take(&mut w, "scale_armor");
    w.bag_action(BagAction::Equip(mail)).unwrap();
    let hp = |w: &World| w.objects().combatants[0].health.unwrap().0;
    let whole = hp(&w);
    approach(&mut w);
    let events: Vec<_> = (0..48).flat_map(|_| tick(&mut w)).collect();
    assert!(cue(&events, 0, Cue::Block) && !cue(&events, 0, Cue::Hurt));
    // What stands behind the blow goes by its force, not by what is left of it.
    let dents = Wear {
        dents: MAIL,
        hardest: MAIL,
        ..Wear::default()
    };
    assert_eq!((hp(&w), wear(&w, mail)), (whole, dents));
}

#[test]
fn a_piece_is_named_by_the_share_of_its_durability_that_is_left() {
    let struck = |left, whole, hardest| {
        Durability {
            left,
            whole,
            hardest,
        }
        .condition()
    };
    let of = |left, whole| struck(left, whole, 0);
    let at = |left| of(left, 40);
    assert_eq!([at(40), at(30)], [Condition::Good; 2]);
    assert_eq!([at(29), at(13)], [Condition::Used; 2]);
    assert_eq!([at(12), at(1)], [Condition::Worn; 2]);
    assert_eq!([at(0), of(0, 1)], [Condition::Broken; 2]);
    assert_eq!([of(27, 35), of(26, 35)], [Condition::Good, Condition::Used]);
    assert_eq!([of(10, 35), of(11, 35)], [Condition::Worn, Condition::Used]);
    // Or by the blows that are left, if those are few before that.
    let hard = [33, 32].map(|left| struck(left, 40, 8));
    assert_eq!(hard, [Condition::Good, Condition::Worn]);
}

/// What a broken piece gives now is the bare hand's blow or no plate at all, wherever its row is
/// read, while its text keeps what it gives once mended.
#[test]
fn a_broken_piece_counts_as_the_bare_hand_or_no_armor() {
    let (mut w, worn) = dressed();
    let shown = |w: &World| {
        worn.map(|id| {
            let bag = w.objects().bag;
            let row = bag.items.iter().find(|r| r.observed_id == id).unwrap();
            (row.gear_stats.unwrap(), row.description.clone())
        })
    };
    let whole = shown(&w);
    for id in worn {
        set(&mut w, id, 0);
    }
    let broken = shown(&w);
    // client/combat.tsv, the rows of the player and the fist.
    let bare = GearStats::Weapon {
        force: 18,
        hardness: 40,
        reach: 1440,
        windup_ticks: 16,
        recovery_ticks: 28,
    };
    let none = GearStats::Armor {
        thickness: 0,
        hardness: 0,
    };
    assert_eq!([broken[0].0, broken[1].0], [bare, none]);
    assert_eq!([&broken[0].1, &broken[1].1], [&whole[0].1, &whole[1].1]);
    for (id, now) in worn.into_iter().zip([bare, none]) {
        w.bag_action(BagAction::Unequip(id)).unwrap();
        w.bag_action(BagAction::Drop(id)).unwrap();
        let ground = w.individuals.ground(w.control.0).items;
        let lying = ground.iter().find(|r| r.item.observed_id == id).unwrap();
        assert_eq!(lying.item.gear_stats, Some(now));
    }
}

/// What the traveller is told they would strike with is the blow a swing of theirs makes, and what
/// they are told covers them is what the next blow meets, with every piece on, broken and off.
#[test]
fn a_person_is_told_of_the_blow_they_would_strike_and_of_what_covers_them() {
    let (mut w, worn) = dressed();
    let own = w.control.0;
    let mut told = Vec::new();
    for stage in 0..3 {
        if stage > 0 {
            for id in worn {
                match stage {
                    1 => set(&mut w, id, 0),
                    _ => w.bag_action(BagAction::Unequip(id)).unwrap(),
                }
            }
        }
        let person = w.person().unwrap();
        let swing = w.swing(own);
        let (windup, recovery) = (swing.windup as u32, swing.recovery as u32);
        let blow = GearStats::weapon(swing.striker, swing.reach, windup, recovery);
        assert_eq!(person.blow, Some(blow), "stage {stage}");
        let plate = w.equipment().plate;
        let cover = GearStats::Armor {
            thickness: plate.map_or(0, |layer| layer.depth),
            hardness: plate.map_or(0, |layer| layer.stuff.hardness()),
        };
        assert_eq!(person.cover, Some(cover), "stage {stage}");
        told.push((person.blow, person.cover));
    }
    assert_ne!(told[0], told[1]);
    assert_eq!(told[1], told[2], "a broken piece is as good as none");
}
