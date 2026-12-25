use super::*;
use crate::explore::{EntityId, EntityKind, Ground, Place, Tile};
use goccha_residents::{Turn, plan};

#[test]
fn supplied_schedule_changes_departure_at_the_same_walkable_frontage() {
    let building = |id, x, y, role, dy| {
        let place = Place {
            id: EntityId(id),
            kind: EntityKind::Site,
            position: Cell::new(x, y).center(),
        };
        let site = crate::explore::SiteRole::Building {
            settlement: Settlement::Town,
            role,
            frontage: (0, dy),
        };
        (place, (place.id, site))
    };
    let (places, roles) = [
        building(1, 1, 0, BuildingRole::GeneralStore, 1),
        building(2, 1, 4, BuildingRole::House, -1),
        building(3, 4, 4, BuildingRole::House, -1),
    ]
    .into_iter()
    .unzip();
    let tile = |ground| Tile {
        ground,
        feature: None,
    };
    let mut tiles = vec![tile(Ground::Road); 25];
    tiles[3 * 5 + 1].ground = Ground::Water;
    let area = Area::new(5, 5, tiles, vec![0; 36], places, Cell::new(2, 2))
        .unwrap()
        .with_roles(roles);
    let shipped = crate::explore::items::shipped::CONTENT.shopkeeper();
    let locals = settle(&area, shipped);
    let mut other = shipped.clone();
    other.schedule.departure_seconds = 2.try_into().unwrap();
    other.schedule.dwell_seconds = 4.try_into().unwrap();
    let later = settle(&area, &other);
    let home = Cell::new(4, 3).center();
    let store = Cell::new(1, 1).center();
    let start = |(pos, routine): &(Pos, Routine)| {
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
