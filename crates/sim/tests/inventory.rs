mod shipped;

use goccha_items::{Bag, Item, Pickup, plan};
use goccha_sim::explore::{
    CarriedItem, Command, ObservedId, PickupRefusal, Query, RegionInput, Rejected, SurfaceTuning,
    TICK_MICROS, World, fixture,
};
use shipped::CONTENT;

fn pile(weights: impl IntoIterator<Item = u32>) -> World {
    let area = fixture::frontier();
    let at = area.start().center();
    let rows = weights
        .into_iter()
        .enumerate()
        .map(|(key, g)| format!("{key}\t{}\t{}\t石\t{g}\n", at.x, at.y))
        .collect::<String>();
    World::from_definitions(area, 7, &rows, &[]).unwrap()
}

fn attempt(world: &mut World, id: ObservedId, result: Result<(), PickupRefusal>) {
    let before = world.clone();
    let expected = result.map_err(Rejected::Pickup);
    assert_eq!(world.query(Query::PickUp(id)), expected);
    assert_eq!(*world, before);
    assert_eq!(world.apply(Command::PickUp(id)), expected);
    if expected.is_err() {
        assert_eq!(*world, before);
    }
}

#[test]
fn co_located_copies_move_once_each_even_when_picked_in_reverse_order() {
    let mut w = pile([700, 300]);
    let [a, b] = w.objects().items.try_into().unwrap();
    assert_ne!(a.observed_id, b.observed_id);
    let carried = |id, weight_g, x| CarriedItem {
        count: 1,
        slot: "",
        equipped: false,
        identified: true,
        description: String::new(),
        gear_stats: None,
        durability: None,
        refill_key: None,
        retry_tick: None,
        appearance: String::new(),
        material: None,
        actions: vec![
            goccha_sim::explore::ItemAction::Move,
            goccha_sim::explore::ItemAction::Drop,
        ],
        x,
        y: 0,
        width: 1,
        height: 1,
        rotated: false,
        observed_id: id,
        name: "石".into(),
        weight_g,
    };
    attempt(&mut w, b.observed_id, Ok(()));
    assert_eq!(w.objects().items, std::slice::from_ref(&a));
    assert_eq!(w.objects().bag.items, [carried(b.observed_id, 300, 0)]);
    attempt(&mut w, b.observed_id, Err(PickupRefusal::Unavailable));
    attempt(&mut w, a.observed_id, Ok(()));
    w.advance(TICK_MICROS);
    let view = w.objects();
    assert!(view.items.is_empty());
    assert_eq!(
        view.bag.items,
        [
            carried(a.observed_id, 700, 1),
            carried(b.observed_id, 300, 0)
        ]
    );
    assert_eq!((view.bag.used_slots, view.bag.weight_g), (2, 1000));
    attempt(&mut w, a.observed_id, Err(PickupRefusal::Unavailable));
}

#[test]
fn empty_capacity_is_real_and_both_limits_can_be_met_exactly() {
    let initial = pile([]).objects().bag;
    assert_eq!((initial.used_slots, initial.weight_g), (0, 0));
    assert!(initial.max_slots > 1 && initial.max_weight_g > initial.max_slots);
    let grams = initial.max_weight_g - (initial.max_slots - 1);
    let mut w = pile(std::iter::repeat_n(1, initial.max_slots as usize - 1).chain([grams]));
    assert_eq!(w.objects().bag, initial);
    for item in w.objects().items {
        attempt(&mut w, item.observed_id, Ok(()));
    }
    let full = w.objects().bag;
    assert_eq!(
        (full.max_slots, full.max_weight_g),
        (initial.max_slots, initial.max_weight_g)
    );
    assert_eq!(
        (full.used_slots, full.weight_g),
        (initial.max_slots, initial.max_weight_g)
    );
    assert_eq!(full.items.len(), initial.max_slots as usize);
    assert!(w.objects().items.is_empty());
}

#[test]
fn one_gram_over_or_one_slot_over_leaves_the_item_on_the_ground() {
    let limits = pile([]).objects().bag;
    let mut heavy = pile([1, limits.max_weight_g, u32::MAX]);
    let [first, over, huge] = heavy.objects().items.try_into().unwrap();
    attempt(&mut heavy, first.observed_id, Ok(()));
    for item in [over, huge] {
        attempt(&mut heavy, item.observed_id, Err(PickupRefusal::TooHeavy));
    }

    let mut crowded = pile(std::iter::repeat_n(1, limits.max_slots as usize + 1));
    let mut items = crowded.objects().items;
    let extra = items.pop().unwrap();
    for item in items {
        attempt(&mut crowded, item.observed_id, Ok(()));
    }
    attempt(&mut crowded, extra.observed_id, Err(PickupRefusal::NoSpace));
    assert_eq!(crowded.objects().items, [extra]);
}

#[test]
fn slot_counter_cannot_wrap_even_with_headroom_for_weight() {
    let bag = Bag {
        max_slots: u32::MAX,
        used_slots: u32::MAX,
        max_weight_g: 500,
        weight_g: 100,
    };
    let item = Item::plain("石".into(), 1);
    assert_eq!(
        plan(Pickup {
            bag: &bag,
            item: &item
        })
        .err(),
        Some(PickupRefusal::NoSpace)
    );
}

#[test]
fn generated_starts_offer_a_reachable_item_and_fixtures_stay_empty() {
    assert!(
        World::new(fixture::frontier(), 7)
            .objects()
            .items
            .is_empty()
    );
    assert!(pile([]).objects().items.is_empty());
    for (seed, radius) in [
        (7, SurfaceTuning::STANDARD.radius_m),
        (0, 64),
        (u64::MAX, 128),
    ] {
        let input = RegionInput::from_seed(seed, SurfaceTuning::for_radius(radius));
        let mut w = World::seeded(seed, &input, Some(CONTENT.shopkeeper())).unwrap();
        if radius == 64 {
            assert_eq!(
                w,
                World::seeded(seed, &input, Some(CONTENT.shopkeeper())).unwrap()
            );
        }
        let initial = w.objects().bag;
        let [item] = w.objects().items.try_into().unwrap();
        assert!(item.visible);
        assert_ne!(item.position, w.observe().player.position);
        attempt(&mut w, item.observed_id, Ok(()));
        let view = w.objects();
        assert!(view.items.is_empty());
        let [carried] = view.bag.items.try_into().unwrap();
        assert_eq!(carried.observed_id, item.observed_id);
        assert_eq!(carried.name, item.name);
        assert!(carried.weight_g > 0);
        assert_eq!(view.bag.max_slots, initial.max_slots);
        assert_eq!(view.bag.max_weight_g, initial.max_weight_g);
        assert_eq!(view.bag.used_slots, 1);
        assert_eq!(view.bag.weight_g, carried.weight_g);
    }
}

#[test]
fn memory_of_an_item_is_unavailable_until_seen_again() {
    use goccha_sim::explore::{Cell, SIGHT_RADIUS, TICKS_PER_SECOND};

    let mut w = pile([1]);
    let start = w.observe().player.position;
    let id = w.objects().items[0].observed_id;
    let away = Cell::new(start.cell().x + SIGHT_RADIUS + 1, start.cell().y).center();
    for destination in [away, start] {
        w.apply(Command::MoveTo(destination)).unwrap();
        for _ in 0..10 * TICKS_PER_SECOND {
            if w.observe().player.position == destination {
                break;
            }
            w.advance(TICK_MICROS);
        }
        assert_eq!(w.observe().player.position, destination);
        let remembered = &w.objects().items[0];
        assert_eq!(remembered.observed_id, id);
        assert_eq!(remembered.visible, destination == start);
        if destination == away {
            attempt(&mut w, id, Err(PickupRefusal::Unavailable));
        }
    }
    attempt(&mut w, id, Ok(()));
}
