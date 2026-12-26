use super::*;
use crate::explore::area::level_town;
use crate::explore::{Ground, Tile};
use goccha_residents::{Turn, plan};

#[test]
fn supplied_schedule_changes_departure_at_the_same_walkable_frontage() {
    let tile = |ground| Tile {
        ground,
        feature: None,
    };
    use goccha_map::Facing::{North, South};
    let houses = [
        (BuildingRole::GeneralStore, Cell::new(2, 2), South, 0),
        (BuildingRole::House, Cell::new(3, 12), North, 0),
        (BuildingRole::House, Cell::new(12, 12), North, 0),
    ];
    let (mut area, built) = level_town((24, 20), &houses);
    area.raise(built).unwrap();
    let fronts: Vec<_> = area.buildings().map(|b| b.front()).collect();
    // Nobody can stand before the nearer house.
    area.set_tile(fronts[1], tile(Ground::Water));
    let shipped = crate::explore::items::shipped::CONTENT.shopkeeper();
    let locals = settle(&area, shipped);
    let mut other = shipped.clone();
    other.schedule.departure_seconds = 2.try_into().unwrap();
    other.schedule.dwell_seconds = 4.try_into().unwrap();
    let later = settle(&area, &other);
    let (store, home) = (fronts[0].center(), fronts[2].center());
    let start = |(pos, routine, _): &(Pos, Routine, Ties)| {
        assert_eq!(pos, &home);
        plan(Turn {
            routine,
            tick: TICKS_PER_SECOND,
            position: (home.x, home.y),
        })
    };
    assert_eq!(
        start(&locals[&1]).unwrap().destination,
        Some((store.x, store.y))
    );
    assert!(start(&later[&1]).is_none());
    assert_eq!(
        later[&1].1.round.as_ref().unwrap().stops[0].stay_ticks,
        4 * TICKS_PER_SECOND
    );
    // Someone who rests at the store on the way through does not keep it.
    let mut keeper = locals[&1].1.clone();
    assert!(keeps_store(&area, &keeper));
    keeper.round.as_mut().unwrap().daily = None;
    assert!(!keeps_store(&area, &keeper));
    // No town, no population.
    let wild = Area::new(
        1,
        1,
        vec![tile(Ground::Road)],
        vec![0; 4],
        vec![],
        Cell::new(0, 0),
    );
    assert!(settle(&wild.unwrap(), shipped).is_empty());
}

/// The round of the shopkeeper that ships and the calendar go by the same day, or the hours of the
/// store would drift against the clock.
#[test]
fn the_shipped_day_is_the_calendars() {
    let own = crate::explore::items::shipped::CONTENT
        .shopkeeper()
        .schedule;
    let day = u64::from(own.day_seconds.get()) * TICKS_PER_SECOND;
    assert_eq!(day, crate::explore::time::TICKS_PER_GAME_DAY);
}

/// Neighbours in the order they were made, over many worlds: everybody has a number of their own,
/// it stays the same, and the calling does not change it.
#[test]
fn a_number_belongs_to_one_person_of_one_world() {
    let ids = crate::explore::identity::Ids::restore(200, 1..=200).unwrap();
    let ids: Vec<_> = (1..=200).map(|raw| ids.issued_id(raw).unwrap()).collect();
    let mut worlds = std::collections::BTreeSet::new();
    let mut bits = [0; 32];
    for seed in (0..64).chain([u64::MAX, 1 << 63]) {
        let numbers: Vec<_> = ids
            .iter()
            .map(|&id| PersonLook::new(seed, id, None).number)
            .collect();
        for (&id, &number) in ids.iter().zip(&numbers) {
            let keeper = PersonLook::new(seed, id, Some(Calling::Shopkeeper));
            assert_eq!(keeper.number, number);
            for (bit, count) in bits.iter_mut().enumerate() {
                *count += (number >> bit) & 1;
            }
        }
        let each: std::collections::BTreeSet<_> = numbers.iter().collect();
        assert_eq!(each.len(), ids.len(), "seed {seed}");
        worlds.insert(numbers);
    }
    assert_eq!(worlds.len(), 66);
    // Every bit is as often set as not: the number tells no order.
    let all = 66 * 200;
    assert!(
        bits.iter().all(|&n| n.abs_diff(all / 2) < all / 25),
        "{bits:?}"
    );
}
