use super::*;
use crate::explore::fixture::resident;
use crate::explore::tests::budget::WORK;
use crate::explore::{ItemView, Objects, ObservedId, PickupRefusal, Query, TICK_MICROS, fixture};
use goccha_definitions::resident::Placement;

fn scene(items: &str, residents: &[Placement]) -> World {
    World::from_definitions(fixture::frontier(), 7, items, residents).unwrap()
}

fn id(n: u32) -> ObservedId {
    ObservedId(n.try_into().unwrap())
}

#[test]
fn discovery_skips_hidden_rows_and_queries_recheck_exact_reach_after_subcell_motion() {
    let rows = "2\t5631\t35328\t内\t1\n3\t5632\t35328\t端\t1\n4\t5633\t35328\t外\t1";
    let resident = &[resident(1, (5632, 35328), "人")];
    let mut w = scene(&format!("1\t41000\t35328\t秘密\t1\n{rows}"), resident);
    let public = scene(rows, resident);
    let seen = w.objects();
    // One more thing in the world numbers the person anew, and so dresses them otherwise. Whoever
    // has the world's seed learns from that how many things there are, and nothing else.
    let mut same = public.objects();
    same.residents[0].look = seen.residents[0].look;
    assert!(same.residents[0].look.is_some());
    assert_eq!(seen, same);
    assert_eq!(
        seen.items.iter().map(|s| s.observed_id).collect::<Vec<_>>(),
        [id(1), id(2), id(3)]
    );
    assert_eq!(seen.residents[0].observed_id, id(4));
    let before = w.clone();
    let out = Err(Rejected::Pickup(PickupRefusal::OutOfReach));
    let unavailable = Err(Rejected::Pickup(PickupRefusal::Unavailable));
    for (n, expected) in [
        (1, Ok(())),
        (2, Ok(())),
        (3, out),
        (4, unavailable),
        (5, unavailable),
    ] {
        assert_eq!(w.query(Query::PickUp(id(n))), expected);
        assert_eq!(w, before);
        // Keep the original three targets for the movement check below.
        let mut trial = w.clone();
        assert_eq!(trial.apply(Command::PickUp(id(n))), expected);
        if expected.is_ok() {
            assert_eq!(trial.objects().bag.items[0].observed_id, id(n));
        } else {
            assert_eq!(trial, before);
        }
    }
    w.apply(Command::SetMove(MoveIntent::new(1000, 0))).unwrap();
    w.advance(TICK_MICROS);
    assert_eq!(w.observe().land_revision, before.observe().land_revision);
    assert_eq!(w.objects().items[2].last_seen_tick, 1);
    let moved = w.clone();
    assert_eq!(w.query(Query::PickUp(id(3))), Ok(()));
    assert_eq!(w, moved);
    w.apply(Command::PickUp(id(3))).unwrap();
    assert_eq!(w.objects().bag.items[0].observed_id, id(3));
}

#[test]
fn stationary_eye_sees_crossing_loss_and_reentry_with_private_last_sample() {
    // One unit outside detail sight, in the same cell as the boundary.
    let mut w = scene("", &[resident(1, (12801, 35328), "旅人")]).near_sighted();
    let observer = w.control;
    let target = Control(w.individuals.residents()[0]);
    let steer = |w: &mut World, x| {
        w.control = target;
        w.apply(Command::SetMove(MoveIntent::new(x, 0))).unwrap();
        w.control = observer;
    };
    assert_eq!(w.objects(), Objects::default());
    let revision = w.observe().land_revision;
    steer(&mut w, -1000);
    w.advance(TICK_MICROS);
    let first = w.objects().residents.remove(0);
    assert_eq!(first.observed_id, id(1));
    assert!(first.visible && first.velocity.x < 0);
    assert_eq!(first.position.cell(), Cell::new(12, 34));
    assert_eq!(first.last_seen_tick, 1);
    steer(&mut w, 1000);
    w.advance(TICK_MICROS);
    // Nothing stays behind of who walks about.
    assert_eq!(w.objects(), Objects::default());
    let mut gone = w.clone();
    gone.individuals.forget_entity(target.0);
    for _ in 0..9 {
        w.advance(TICK_MICROS * 16);
        gone.advance(TICK_MICROS * 16);
        assert_eq!(w.objects(), gone.objects());
        assert_eq!(w.objects(), Objects::default());
    }
    // Cross a bucket boundary on the way back. Sample every completed tick.
    steer(&mut w, -1000);
    for _ in 0..146 {
        w.advance(TICK_MICROS);
    }
    let again = w.objects().residents.remove(0);
    assert!(again.visible && again.velocity.x < 0);
    assert_eq!(again.observed_id, id(2));
    assert_eq!(again.last_seen_tick, w.tick);
    assert_eq!(w.observe().land_revision, revision);
}

#[test]
fn a_witness_cannot_learn_who_now_carries_a_missing_item() {
    let mut w = scene("1\t4608\t35328\t鉄\t1", &[resident(1, (4700, 35328), "人")]);
    let actor = w.control;
    let witness = Control(w.individuals.residents()[0]);
    let transfer = crate::explore::step::pickup(&w.individuals, actor.0, id(1), None, |_| {
        Ok(goccha_items::Transfer {
            bag: Default::default(),
        })
    })
    .unwrap();
    let mut gone = w.clone();
    gone.individuals.forget_entity(transfer.target);
    gone.refresh_objects();
    w.commit_pickup(transfer);
    let result = w.objects();
    assert!(result.items.is_empty());
    assert_eq!(result.bag.items[0].observed_id, id(1));
    w.control = witness;
    gone.control = witness;
    assert_eq!(w.objects(), gone.objects());
    assert!(w.objects().bag.items.is_empty());
    assert!(!w.objects().items[0].visible);
    assert_eq!(
        w.query(Query::PickUp(id(1))),
        Err(Rejected::Pickup(PickupRefusal::Unavailable))
    );
}

#[test]
fn occluded_movement_does_not_affect_the_other_observer() {
    // Houses occupy columns 2..5, rows 30..32. Only the northern
    // observer sees the nearby item. The player sees neither.
    let mut a = scene("1\t4608\t29184\t鉄\t5", &[resident(1, (4608, 29184), "人")]);
    let mut b = a.clone();
    let observer = a.control;
    let other = Control(a.individuals.residents()[0]);
    a.control = other;
    assert_eq!(a.objects().items[0].observed_id, id(1));
    a.apply(Command::SetMove(MoveIntent::new(1000, 0))).unwrap();
    a.control = observer;
    for _ in 0..16 {
        a.advance(TICK_MICROS);
        b.advance(TICK_MICROS);
        assert_eq!(a.objects(), Objects::default());
        assert_eq!(a.objects(), b.objects());
        assert_eq!(a.observe(), b.observe());
    }
    assert_ne!(a, b);
}

#[test]
fn local_perception_work_does_not_follow_distant_population() {
    let mut rows = String::from("1\t4608\t35328\t近\t1");
    let mut small = scene(&rows, &[]);
    for key in 2..=4097 {
        rows.push_str(&format!("\n{key}\t41000\t35328\t遠\t1"));
    }
    let mut large = scene(&rows, &[]);
    let count = |w: &mut World| {
        WORK.set(0);
        w.advance(TICK_MICROS);
        WORK.get()
    };
    let baseline = count(&mut small);
    let populated = count(&mut large);
    println!("stationary probes: 1 item = {baseline}, 4097 items = {populated}");
    assert!(baseline >= 9);
    assert_eq!(baseline, populated);
    assert_eq!(small.objects(), large.objects());
}

// Independent exhaustive oracle on the unobstructed east-west road.
// Scan every item, including ones in buckets the implementation skips.
#[test]
fn full_scan_matches_discovery_order_and_last_seen_on_a_round_trip() {
    let points: Vec<_> = (0..65)
        .map(|i| Pos {
            x: 512 + i * 731,
            y: 35328,
        })
        .collect();
    let rows = points
        .iter()
        .enumerate()
        .map(|(i, p)| format!("{i}\t{}\t{}\t{i}\t1", p.x, p.y))
        .collect::<Vec<_>>()
        .join("\n");
    let mut w = scene(&rows, &[]);
    let mut memory = Vec::<ItemView>::new();
    for direction in [1000, -1000] {
        w.apply(Command::SetMove(MoveIntent::new(direction, 0)))
            .unwrap();
        for _ in 0..500 {
            let eye = w.observe().player.position;
            for item in &mut memory {
                item.visible = false;
            }
            for (i, &position) in points.iter().enumerate() {
                if eye.x.abs_diff(position.x) > 8192 {
                    continue;
                }
                if let Some(item) = memory.iter_mut().find(|item| item.position == position) {
                    item.visible = true;
                    item.last_seen_tick = w.tick;
                } else {
                    memory.push(ItemView {
                        observed_id: id(memory.len() as u32 + 1),
                        name: i.to_string(),
                        appearance: String::new(),
                        material: None,
                        durability: None,
                        position,
                        visible: true,
                        last_seen_tick: w.tick,
                    });
                }
            }
            assert_eq!(w.objects().items, memory, "tick {}", w.tick);
            w.advance(TICK_MICROS);
        }
    }
    assert!(memory.len() > 40 && memory.len() < points.len());
}

#[test]
fn full_scan_of_moving_residents_matches_every_tick_across_a_stationary_observer() {
    use crate::explore::{PersonLook, ResidentView};
    let mut w = scene(
        "",
        &[
            resident(1, (18000, 35328), "中"),
            resident(2, (4300, 35328), "東へ"),
            resident(3, (30000, 35328), "西へ"),
        ],
    );
    let [eye, east, west] = w.individuals.residents().try_into().unwrap();
    for (actor, x) in [(east, 1000), (west, -1000)] {
        w.control = Control(actor);
        w.apply(Command::SetMove(MoveIntent::new(x, 0))).unwrap();
    }
    w.control = Control(eye);
    let mut expected = Vec::<ResidentView>::new();
    let (mut crossed, mut met) = (false, 0);
    for _ in 0..640 {
        w.advance(TICK_MICROS);
        expected.retain(|old| {
            let who = if old.name == "東へ" { east } else { west };
            let at = w.individuals.read_character(who, |p, _, _| p);
            at.x.abs_diff(18000) <= 8192
        });
        for (target, name) in [(east, "東へ"), (west, "西へ")] {
            let (position, velocity) = w
                .individuals
                .read_character(target, |p, m, _| (p, m.velocity));
            if position.x.abs_diff(18000) > 8192 {
                continue;
            }
            if let Some(old) = expected.iter_mut().find(|s| s.name == name) {
                old.visible = true;
                old.look = Some(PersonLook::new(w.seed, target, None));
                old.position = position;
                old.velocity = velocity;
                old.last_seen_tick = w.tick;
            } else {
                met += 1;
                expected.push(ResidentView {
                    observed_id: id(met),
                    name: name.into(),
                    position,
                    velocity,
                    visible: true,
                    last_seen_tick: w.tick,
                    look: Some(PersonLook::new(w.seed, target, None)),
                    pose: None,
                });
            }
        }
        crossed |=
            expected.len() == 2 && expected[0].position.x < 18000 && expected[1].position.x > 18000;
        assert_eq!(w.objects().residents, expected, "tick {}", w.tick);
        if expected.len() == 1 && met == 1 {
            assert_eq!(expected[0].name, "西へ"); // Later internal ID discovered first.
        }
    }
    assert!(crossed && met == 2 && expected.is_empty());
}
