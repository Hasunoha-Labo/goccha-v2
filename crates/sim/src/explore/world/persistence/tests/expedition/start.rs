//! The time of day a journey began at: the calendar's and the record's, and
//! nothing else's.
use super::*;
use crate::explore::fixture::start_text;
use crate::explore::{Given, Start, UnderWay};

fn journey(texts: &Texts, start: Option<&str>) -> World {
    let region = RegionInput::from_seed(7, SurfaceTuning::for_radius(64));
    let dungeons = Dungeons::laid_by(&texts.4);
    let mut given = Given::at_midnight(&texts.0, &texts.1, &texts.2, &texts.3, dungeons);
    if let Some(start) = start {
        given.start = Start::read(start).unwrap();
    }
    let begun = UnderWay::on_region(7, &region, &given).unwrap();
    begun.arrive().unwrap().with_foe_ahead()
}

fn hours(w: &World) -> (u64, u8, u8, u8, u8) {
    let c = w.calendar();
    (c.year, c.month, c.day, c.hour, c.minute)
}

/// The owner's choice (#115): a new journey opens at 08:00 in the morning.
#[test]
#[ignore = "balance: 08:00 (the owner, #115)"]
fn the_shipped_start_is_eight_in_the_morning_of_the_first_day() {
    let w = journey(&texts(), Some(&content("journey/start.json")));
    println!("year, month, day, hour, minute: {:?}", hours(&w));
    assert_eq!((w.observe().tick, hours(&w)), (0, (1, 1, 1, 8, 0)));
}

#[test]
fn a_record_keeps_its_own_minute() {
    let texts = texts();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    // Saved before the first tick as well as on the way.
    for minutes in [0, 3] {
        let mut w = journey(&texts, Some(&start_text(21, 58)));
        for _ in 0..minutes * 384 / 16 {
            w.advance(16 * TICK_MICROS);
        }
        let shown = if minutes == 0 { (21, 58) } else { (22, 1) };
        w.save_with(&path, defs(&texts)).unwrap();
        let back = World::resume_with(&path, defs(&texts)).unwrap();
        assert_eq!(hours(&back), (1, 1, 1, shown.0, shown.1));
        compare(&w, &back);
        assert_eq!(back.calendar(), w.calendar());
        // A journey begun under another start may still replace the record.
        journey(&texts, Some(&start_text(8, 0)))
            .save_with(&path, defs(&texts))
            .unwrap();
        let other = World::resume_with(&path, defs(&texts)).unwrap();
        assert_eq!(hours(&other), (1, 1, 1, 8, 0));
        std::fs::remove_file(&path).unwrap();
    }
}

/// Same seed and inputs, begun at midnight and in the morning: supplies, a
/// walk into the creature, blows, hunger and the resident's round agree on
/// every tick. Only the calendar tells them apart.
#[test]
fn the_start_changes_nothing_that_counts_ticks() {
    let texts = texts();
    let mut worlds = [
        journey(&texts, None),
        journey(&texts, Some(&start_text(8, 0))),
    ];
    let same = |[a, b]: &[World; 2]| {
        compare(a, b);
        assert_eq!(a.vitals(), b.vitals());
        assert_ne!(a.calendar(), b.calendar());
    };
    let run = |worlds: &mut [World; 2], command: Command| {
        let [a, b] = worlds.each_mut().map(|w| w.apply(command));
        assert_eq!(a, b);
    };
    let first = worlds[0].vitals().unwrap();
    let keeper = |w: &World| w.individuals.residents()[0];
    let resident = |w: &World| (w.individuals).read_character(keeper(w), |p, _, _| p);
    let (home, mut commuted, mut blows) = (resident(&worlds[0]), false, 0);
    for item in worlds[0].objects().items {
        run(&mut worlds, Command::PickUp(item.observed_id));
    }
    // Past the tenth game minute, over two boundaries of the satiety's six.
    for step in 0..5000 {
        let foe = worlds[0]
            .combatants()
            .into_iter()
            .find(|c| c.observed_id != 0 && c.phase != crate::explore::Phase::Fallen);
        if let Some(foe) = foe {
            let id = ObservedId(foe.observed_id.try_into().unwrap());
            if worlds[0].query(Query::Attack(id)).is_ok() {
                run(&mut worlds, Command::Attack(id));
            } else if step % 64 == 0 {
                run(&mut worlds, Command::MoveTo(foe.position));
            }
        }
        let [a, b] = worlds.each_mut().map(|w| w.advance(TICK_MICROS));
        assert_eq!(a, b);
        blows += a
            .iter()
            .filter(|e| matches!(e, Event::Combat { .. }))
            .count();
        commuted |= resident(&worlds[0]) != home;
        same(&worlds);
    }
    let last = worlds[0].vitals().unwrap();
    assert!(blows > 0 && commuted && last.hunger < first.hunger);
}
