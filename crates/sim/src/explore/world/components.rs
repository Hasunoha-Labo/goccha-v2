use super::*;
use crate::explore::identity::PersistentId;
use crate::explore::step::{Known, Seen, Sighting};
use crate::explore::{
    DefinitionError, Objects, ObservedId, PickupRefusal, Query, TICK_MICROS, fixture,
    fixture::resident,
};
use goccha_definitions::Seconds;
use goccha_definitions::resident::{Commute, Placement, Point, Schedule};
use goccha_items::{Bag, Transfer};

const A: &str = "9\t4608\t35328\t銅\t300";
const B: &str = "2\t4608\t35328\t鉄\t500";

fn r() -> [Placement; 1] {
    [resident(2, (5632, 35328), "住民")]
}

fn far(x: i32) -> [Placement; 1] {
    [resident(2, (x, 35328), "住民")]
}

fn world(goods: &str, residents: &[Placement]) -> World {
    World::from_definitions(fixture::frontier(), 7, goods, residents).unwrap()
}

fn observed(id: u32) -> ObservedId {
    ObservedId(id.try_into().unwrap())
}

fn denied(w: &mut World, id: ObservedId, reason: PickupRefusal) {
    let before = w.clone();
    let expected = Err(Rejected::Pickup(reason));
    assert_eq!(w.query(Query::PickUp(id)), expected);
    assert_eq!(*w, before);
    assert_eq!(w.apply(Command::PickUp(id)), expected);
    assert_eq!(*w, before);
}

#[test]
fn runtime_definitions_and_mixed_projection_preserve_identity_and_optional_parts() {
    let input = format!("{A}\n{B}");
    let w = world(&input, &r());
    let copy = w.clone();
    assert_eq!(copy, w);
    assert_eq!(copy, world(&format!("{B}\n{A}"), &r()));
    assert_ne!(copy, world(&input.replace("300", "301"), &r()));
    assert_ne!(copy, world(&input, &[resident(2, (5632, 35328), "職人")]));
    let rows = copy.individuals.projection().1.collect::<Vec<_>>();
    assert_eq!(rows.len(), 4);
    assert!(rows.windows(2).all(|p| p[0].0 < p[1].0));
    assert_eq!(rows[0].0, w.control.0);
    assert!(rows[0].1.routine.is_none());
    assert_eq!(rows[1].1.item.as_ref().unwrap().weight_g(), 500);
    assert_eq!(rows[2].1.item.as_ref().unwrap().weight_g(), 300);
    assert!(rows[2].1.knowledge.is_none());
    assert!(rows[3].1.routine.as_ref().unwrap().round.is_none());
    assert!(rows[3].1.motion.is_some() && rows[3].1.knowledge.is_some());
}

#[test]
fn malformed_or_ambiguous_definitions_are_rejected() {
    let load = |goods: &str, residents: &[Placement]| {
        World::from_definitions(fixture::frontier(), 7, goods, residents)
    };
    assert_eq!(
        load(&format!("{A}\n{A}"), &r()),
        Err(DefinitionError::Item(2))
    );
    let [one, mut late, mut lost] = ["a", "b", "c"].map(|name| resident(1, (0, 0), name));
    let seconds = |n: u32| Seconds::try_from(n).unwrap();
    let mut commute = Commute {
        store: Point { x: 0, y: -1 },
        schedule: Schedule {
            departure_seconds: seconds(1),
            dwell_seconds: seconds(1),
            day_seconds: seconds(8),
            retry_seconds: seconds(1),
        },
    };
    lost.commute = Some(commute);
    commute.schedule.retry_seconds = seconds(8);
    late.commute = Some(commute);
    for (bad, field) in [
        (vec![resident(1, (-1, 0), "a")], (0, "position")),
        (vec![one.clone(), one], (1, "id")),
        (vec![late], (0, "commute.schedule.retry_seconds")),
        (vec![lost], (0, "commute.store")),
    ] {
        let Err(DefinitionError::Resident(at, fault)) = load(A, &bad) else {
            panic!("{field:?} was accepted");
        };
        assert_eq!((at, fault.field.as_str()), field);
    }
}

#[test]
fn absent_and_undiscovered_are_indistinguishable_even_during_movement() {
    let mut empty = world("", &[]);
    assert_eq!(empty, World::new(fixture::frontier(), 7));
    assert_eq!(empty.objects(), Objects::default());
    let far_item = A.replace("4608", "41000");
    let far_resident = far(42000);
    for mut hidden in [
        world(&far_item, &[]),
        world("", &far_resident),
        world(&far_item, &far_resident),
    ] {
        empty = world("", &[]);
        assert_ne!(empty, hidden);
        (empty, hidden) = (empty.near_sighted(), hidden.near_sighted());
        for w in [&mut empty, &mut hidden] {
            w.apply(Command::MoveTo(Cell::new(8, 34).center())).unwrap();
            w.advance(TICK_MICROS - 1);
            for guess in [1, 2, 3, u32::MAX] {
                denied(w, observed(guess), PickupRefusal::Unavailable);
            }
        }
        for _ in 0..8 {
            assert_eq!(
                empty.advance(16 * TICK_MICROS),
                hidden.advance(16 * TICK_MICROS)
            );
            assert_eq!(empty.observe(), hidden.observe());
            assert_eq!(empty.objects(), hidden.objects());
            assert_eq!(empty.land_since(0), hidden.land_since(0));
        }
    }
}

fn remember(w: &mut World, visible: bool, in_reach: bool) -> PersistentId {
    let item = w
        .individuals
        .projection()
        .1
        .find(|(_, c)| c.item.is_some())
        .unwrap()
        .0;
    let resident = w.individuals.residents()[0];
    let seen = Sighting {
        plane: Default::default(),
        name: "銅".into(),
        appearance: String::new(),
        position: Cell::new(4, 34).center(),
        velocity: Velocity { x: 22, y: 23 },
        visible,
        moves: false,
        last_seen_tick: 0,
        in_reach,
    };
    w.individuals.remember(
        w.control.0,
        [
            (
                observed(99),
                Known {
                    target: item,
                    state: Seen::Item(seen.clone()),
                },
            ),
            (
                observed(12),
                Known {
                    target: resident,
                    state: Seen::Resident(Sighting {
                        name: "住民".into(),
                        ..seen
                    }),
                },
            ),
        ]
        .into(),
    );
    item
}

#[test]
fn a_memory_does_not_follow_live_movement_ownership_or_removal() {
    let far_resident = far(42000);
    let mut a = world(&A.replace("4608", "41000"), &far_resident).near_sighted();
    let item = remember(&mut a, false, true);
    let resident = a.individuals.residents()[0];
    let mut moved = world(&A.replace("4608", "40000"), &far_resident).near_sighted();
    remember(&mut moved, false, false);
    let mut b = a.clone();
    b.individuals.forget_entity(item);
    b.individuals.forget_entity(resident);
    let start = Cell::new(33, 34).center();
    a.individuals.move_character(resident, |pos, motion, _| {
        *pos = start;
        motion.velocity = Velocity { x: 3, y: -5 };
        motion.intent = MoveIntent::new(1000, 0);
    });
    for w in [&mut a, &mut b, &mut moved] {
        assert!(w.advance(4 * TICK_MICROS).is_empty());
    }
    assert_ne!(
        start,
        a.individuals.read_character(resident, |pos, _, _| pos)
    );
    let view = a.objects();
    assert_eq!(view, moved.objects());
    assert_eq!(view, b.objects());
    assert_eq!(view.residents[0].velocity, Velocity::default());
    assert_eq!(view.residents[0].position, Cell::new(4, 34).center());
    assert_eq!(view.items[0].observed_id, observed(99));
    for w in [&mut a, &mut b, &mut moved] {
        denied(w, observed(99), PickupRefusal::Unavailable);
    }
}

#[test]
fn visible_decision_and_domain_commit_use_the_same_reference_once() {
    let mut w = world(A, &r());
    let target = remember(&mut w, true, false);
    denied(&mut w, observed(99), PickupRefusal::OutOfReach);
    denied(&mut w, observed(12), PickupRefusal::Unavailable);
    assert_eq!(w.objects().residents[0].velocity, Velocity { x: 22, y: 23 });
    remember(&mut w, true, true);
    // Exercise the commit side with a synthetic I decision, without shipping
    // a gameplay rule or bypassing visibility in the public command.
    let resident = w.individuals.residents()[0];
    let previous = w.control;
    w.control = Control(resident);
    remember(&mut w, false, true);
    let other_memory = w.objects();
    w.control = previous;
    let before = w.objects();
    let plan =
        crate::explore::step::pickup(&w.individuals, w.control.0, observed(99), None, |input| {
            assert_eq!(input.item.weight_g(), 300);
            Ok(Transfer {
                bag: Bag {
                    used_slots: 1,
                    weight_g: 300,
                    max_slots: 2,
                    max_weight_g: 800,
                },
            })
        })
        .unwrap();
    assert_eq!(w.objects(), before);
    w.individuals.commit(plan);
    w.control = Control(resident);
    assert_eq!(w.objects(), other_memory);
    denied(&mut w, observed(99), PickupRefusal::Unavailable);
    w.control = previous;
    let copy = w.clone();
    assert_eq!(copy, w);
    let after = copy.objects();
    assert_eq!(after.residents, before.residents);
    assert!(after.items.is_empty());
    assert_eq!(after.bag.items.len(), 1);
    assert_eq!(after.bag.items[0].observed_id, observed(99));
    assert_eq!(after.bag.items[0].weight_g, 300);
    let (_, parts) = copy
        .individuals
        .projection()
        .1
        .find(|(id, _)| *id == target)
        .unwrap();
    assert!(parts.position.is_none());
    assert_eq!(parts.carried_by.unwrap().0, w.control.0);
    denied(&mut w, observed(99), PickupRefusal::Unavailable);
}

#[path = "../items/performance.rs"]
mod performance;
