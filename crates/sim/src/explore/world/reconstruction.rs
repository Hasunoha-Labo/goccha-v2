use super::*;
use crate::explore::items::shipped::CONTENT;
use crate::explore::{ObservedId, Query, RegionInput, TICK_MICROS, fixture, step};
use crate::scenario::{self, Input};

fn id(n: u32) -> ObservedId {
    ObservedId(n.try_into().unwrap())
}

fn resume(w: &World) -> World {
    let mut state = w.save_state();
    state.population.rows.reverse();
    let fresh = state.rebuild().unwrap();
    assert_eq!(fresh.seed(), w.seed());
    assert_eq!(fresh.area, w.area);
    assert_eq!(fresh.tuning, w.tuning);
    assert_eq!(
        fresh.individuals.save_rows(fresh.control),
        w.individuals.save_rows(w.control)
    );
    compare(w, &fresh);
    fresh
}

fn compare(a: &World, b: &World) {
    assert_eq!(a.observe(), b.observe());
    assert_eq!(a.objects(), b.objects());
    let rev = a.observe().land_revision;
    for since in [0, rev.saturating_sub(2), rev.saturating_sub(1), rev] {
        assert_eq!(a.land_since(since), b.land_since(since));
    }
    for n in [1, 2, 3, 4, 5, u32::MAX] {
        let query = Query::PickUp(id(n));
        assert_eq!(a.query(query), b.query(query));
    }
}

fn add_item(w: &mut World, name: &str) {
    let at = w.observe().player.position;
    let item = goccha_items::Item::plain(name.into(), 1);
    step::populate(
        &mut w.individuals,
        &w.area,
        SurfaceTuning::STANDARD,
        [(1, (at, item))].into(),
        Default::default(),
    );
    w.refresh_objects();
}

fn walk(w: &mut World, x: i64) {
    w.apply(Command::SetMove(MoveIntent::new(x, 0))).unwrap();
}

#[test]
fn reversed_rows_preserve_reach_discovery_and_each_witness_after_movement() {
    let mut w = World::from_definitions(
        fixture::frontier(),
        7,
        "1\t12801\t35328\t先\t50\n2\t5633\t35328\t外\t80\n3\t5632\t35328\t端\t90",
        &[fixture::resident(1, (12801, 35328), "住民")],
    )
    .unwrap();
    let player = w.control;
    let other = Control(w.individuals.residents()[0]);
    let mut b = resume(&w);
    assert_eq!(b.objects().items.len(), 2);
    assert_eq!(b.objects().items[0].name, "外");
    assert_eq!(
        b.query(Query::PickUp(id(1))),
        Err(Rejected::Pickup(crate::explore::PickupRefusal::OutOfReach))
    );
    assert_ne!(b.query(Query::PickUp(id(1))), b.query(Query::PickUp(id(2))));
    for world in [&mut w, &mut b] {
        world.control = other;
        assert_eq!(world.objects().items[0].name, "先");
        world.control = player;
        walk(world, 1000);
    }
    for i in 0..280 {
        assert_eq!(w.advance(TICK_MICROS), b.advance(TICK_MICROS));
        for observer in [other, player] {
            w.control = observer;
            b.control = observer;
            compare(&w, &b);
        }
        if i == 0 {
            assert_eq!(b.objects().items[2].observed_id, id(3));
            assert_eq!(b.objects().residents[0].observed_id, id(4));
        }
    }
    assert!(!w.objects().items[0].visible);
    let mut b = resume(&w);
    for world in [&mut w, &mut b] {
        walk(world, -1000);
    }
    for _ in 0..280 {
        assert_eq!(w.advance(TICK_MICROS), b.advance(TICK_MICROS));
        compare(&w, &b);
    }
    assert!(b.objects().items[0].visible);
}

#[test]
fn carried_item_and_deleted_last_id_do_not_update_a_witness_or_steal_an_id() {
    let mut w = World::from_definitions(
        fixture::frontier(),
        7,
        "1\t4608\t35328\t鉄\t1\n2\t4608\t35328\t鉄\t1",
        &[
            fixture::resident(1, (4700, 35328), "人"),
            fixture::resident(2, (4800, 35328), "旅人"),
        ],
    )
    .unwrap();
    let player = w.control;
    let [other, gone] = w.individuals.residents().try_into().unwrap();
    let plan = step::pickup(&w.individuals, player.0, id(1), None, |_| {
        Ok(goccha_items::Transfer {
            bag: goccha_items::Bag {
                used_slots: 1,
                weight_g: 1,
                max_slots: 2,
                max_weight_g: 10,
            },
        })
    })
    .unwrap();
    w.commit_pickup(plan);
    w.individuals.forget_entity(gone);
    w.advance(TICK_MICROS);
    w.control = Control(other);
    let mut b = resume(&w);
    assert!(b.objects().bag.items.is_empty());
    assert!(!b.objects().items[0].visible);
    assert!(!b.objects().residents[0].visible);
    for world in [&mut w, &mut b] {
        world.control = player;
        assert_eq!(world.objects().bag.items[0].observed_id, id(1));
        assert_eq!(world.objects().items[0].observed_id, id(2));
        add_item(world, "新");
        assert!(world.individuals.projection().1.last().unwrap().0 > gone);
        assert_eq!(world.objects().items[1].observed_id, id(5));
    }
    compare(&w, &b);
}

#[test]
fn generated_land_preserves_deltas_and_places() {
    let input = RegionInput {
        tuning: SurfaceTuning::for_radius(64),
        ..Default::default()
    };
    let mut w = World::seeded(7, &input, Some(CONTENT.shopkeeper())).unwrap();
    add_item(&mut w, "銅");
    walk(&mut w, 1000);
    for _ in 0..128 {
        w.advance(TICK_MICROS);
    }
    assert!(w.observe().land_revision > 1);
    assert!(!w.observe().entities.is_empty());
    let mut b = resume(&w);
    for since in 0..=w.observe().land_revision {
        assert_eq!(w.land_since(since), b.land_since(since));
    }
    for world in [&mut w, &mut b] {
        walk(world, -1000);
    }
    for _ in 0..128 {
        assert_eq!(w.advance(TICK_MICROS), b.advance(TICK_MICROS));
        compare(&w, &b);
    }
}

#[test]
fn hidden_movement_and_velocity_stay_private_until_seen_again() {
    let mut w = World::from_definitions(
        fixture::frontier(),
        7,
        "",
        &[fixture::resident(1, (12799, 35328), "旅人")],
    )
    .unwrap();
    let player = w.control;
    let traveler = Control(w.individuals.residents()[0]);
    let first = w.objects().residents.remove(0);
    w.control = traveler;
    walk(&mut w, 1000);
    w.control = player;
    for _ in 0..64 {
        w.advance(TICK_MICROS);
    }
    let mut b = resume(&w);
    let old = &b.objects().residents[0];
    assert!(!old.visible);
    assert_eq!((old.position, old.last_seen_tick), (first.position, 0));
    assert_eq!(old.velocity, Velocity::default());
    for world in [&mut w, &mut b] {
        world.control = traveler;
        walk(world, -1000);
        world.control = player;
    }
    for _ in 0..65 {
        assert_eq!(w.advance(TICK_MICROS), b.advance(TICK_MICROS));
        compare(&w, &b);
    }
    let back = &b.objects().residents[0];
    assert!(back.visible && back.velocity.x < 0);
    assert_eq!(back.observed_id, first.observed_id);
}

fn replay(a: &mut World, b: &mut World, input: Input) -> Result<Vec<Event>, Rejected> {
    let since = a.observe().land_revision;
    let result = input.run(a);
    assert_eq!(input.run(b), result, "{input:?}");
    compare(a, b);
    assert_eq!(a.land_since(since), b.land_since(since));
    result
}

#[test]
fn named_walk_resumes_after_each_input_including_held_motion_and_refusals() {
    let scenario::Scenario { mut world, inputs } =
        scenario::load("region_walk", Some(CONTENT.shopkeeper()), |file| {
            std::fs::read(format!("../../client/scenarios/{file}")).ok()
        })
        .unwrap();
    let mut b = resume(&world);
    let mut moving = false;
    let mut refused = 0;
    for input in inputs {
        if replay(&mut world, &mut b, input).is_err() {
            refused += 1;
        }
        let player = b.observe().player;
        moving |= player.intent != MoveIntent::STOP && player.velocity != Velocity::default();
        b = resume(&b);
        compare(&world, &b);
    }
    assert!(moving);
    assert_eq!(refused, 2);
    assert_eq!(b.observe().tick, 10);
}

#[test]
fn last_fraction_and_both_clock_remainders_survive_a_paused_order() {
    // Westward at 2461 mm/s covers 1023.776 units in 26 ticks. The
    // displayed position rounds down to the goal one tick too early.
    let tuning = SurfaceTuning {
        walk_mm_per_second: 2461,
        ..SurfaceTuning::STANDARD
    };
    let mut a = World::with_tuning(fixture::frontier(), 9, tuning).unwrap();
    let goal = Cell::new(3, 34).center();
    a.apply(Command::MoveTo(goal)).unwrap();
    for _ in 0..26 {
        assert!(a.advance(TICK_MICROS).is_empty());
    }
    assert_eq!(a.observe().player.position, goal);
    assert_eq!(a.observe().player.destination, Some(goal));
    a.individuals
        .read_character(a.control.0, |_, m, _| assert!(m.fraction.0 > 0));
    a.apply(Command::SetTimeScale { num: 1, den: 2 }).unwrap();
    assert!(a.advance(2 * TICK_MICROS - 1).is_empty());
    a.apply(Command::SetPaused(true)).unwrap();
    let clock = a.clock.state();
    assert_eq!((clock.scaled_rest, clock.sim_rest), (1, TICK_MICROS - 1));
    let mut b = resume(&a);
    for input in [
        Input::Advance(u64::MAX),
        Input::Command(Command::SetPaused(false)),
    ] {
        assert!(replay(&mut a, &mut b, input).unwrap().is_empty());
        assert_eq!(b.observe().tick, 26);
    }
    assert_eq!(
        replay(&mut a, &mut b, Input::Advance(1)).unwrap(),
        [Event::Reached {
            position: goal,
            tick: 27
        }]
    );
    assert_ne!(b.observe().player.velocity, Velocity::default());
    assert!(
        replay(&mut a, &mut b, Input::Advance(u64::MAX))
            .unwrap()
            .is_empty()
    );
    assert_eq!(b.observe().tick, 27 + crate::explore::MAX_TICKS_PER_ADVANCE);
}

#[test]
fn generated_route_uses_the_actual_surface_and_reaches_on_the_same_tick() {
    let input = RegionInput::from_seed(7, SurfaceTuning::for_radius(64));
    let mut a = World::seeded(7, &input, Some(CONTENT.shopkeeper())).unwrap();
    let start = a.observe().player.cell;
    let goal = Cell::new(start.x + 1, start.y).center();
    a.apply(Command::MoveTo(goal)).unwrap();
    assert!(a.advance(7 * TICK_MICROS).is_empty());
    assert_ne!(a.observe().player.velocity, Velocity::default());
    let mut b = resume(&a);
    for _ in 8..27 {
        assert!(
            replay(&mut a, &mut b, Input::Advance(TICK_MICROS))
                .unwrap()
                .is_empty()
        );
    }
    assert_eq!(
        replay(&mut a, &mut b, Input::Advance(TICK_MICROS)).unwrap(),
        [Event::Reached {
            position: goal,
            tick: 27
        }]
    );
}

#[test]
fn frontier_keeps_partial_legs_then_replans_and_enters_the_dungeon_cell() {
    let mut a = World::new(fixture::frontier(), 13);
    let goal = Cell::new(8, 5).center();
    a.apply(Command::MoveTo(goal)).unwrap();
    a.advance(7 * TICK_MICROS);
    a.individuals.read_character(a.control.0, |_, m, _| {
        let route = &m.travel.as_ref().unwrap().route;
        assert!(route.next > 0 && !route.at_goal());
        assert_ne!(m.fraction, (0, 0));
    });
    a.apply(Command::SetPaused(true)).unwrap();
    let mut b = resume(&a);
    replay(&mut a, &mut b, Input::Command(Command::SetPaused(false))).unwrap();
    let mut entered = false;
    let mut saved_replan = false;
    for _ in 0..4800 {
        let events = replay(&mut a, &mut b, Input::Advance(TICK_MICROS)).unwrap();
        if !saved_replan && b.plans > 0 {
            b = resume(&b);
            compare(&a, &b);
            saved_replan = true;
        }
        for event in events {
            match event {
                Event::Arrived {
                    entity: fixture::DUNGEON_ENTRANCE,
                    ..
                } => entered = true,
                Event::Reached { position, tick } => {
                    assert!(entered);
                    assert!(saved_replan);
                    assert_eq!((position, tick), (goal, b.observe().tick));
                    println!("frontier reached at {tick} after {} replans", a.plans - 1);
                    return;
                }
                _ => (),
            }
        }
    }
    panic!("did not reach entrance");
}
