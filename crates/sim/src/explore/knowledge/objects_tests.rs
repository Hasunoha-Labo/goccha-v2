use super::*;
use crate::explore::identity::Ids;

#[test]
fn last_seen_is_local_to_the_witness_and_discovery_order_survives_loss() {
    let mut ids = Ids::default();
    let first = ids.allocate();
    let second = ids.allocate();
    let mut a = Sightings::default();
    let mut b = Sightings::default();
    let detection = |target, tick| Known {
        target,
        state: Seen::Resident(Sighting {
            name: "歩行者".into(),
            appearance: String::new(),
            plane: Plane::default(),
            position: Pos {
                x: tick as i32,
                y: 300,
            },
            velocity: Velocity { x: 2, y: 0 },
            visible: true,
            moves: false,
            last_seen_tick: tick,
            in_reach: true,
        }),
    };
    a.refresh([detection(second, 3)].into_iter());
    b.refresh([detection(first, 4)].into_iter());
    a.refresh(std::iter::empty());
    let id = ObservedId(1.try_into().unwrap());
    assert_eq!(a.records[&id].target, second);
    assert_eq!(b.records[&id].target, first);
    let Seen::Resident(old) = &a.records[&id].state else {
        panic!()
    };
    assert_eq!((old.position.x, old.last_seen_tick), (3, 3));
    assert!(!old.visible && !old.in_reach);
    assert_eq!(old.velocity, Velocity::default());
    let mut resumed = a.clone();
    resumed.refresh([detection(first, 12), detection(second, 12)].into_iter());
    assert_eq!(resumed.records[&id], detection(second, 12));
    assert_eq!(
        resumed.records[&ObservedId(2.try_into().unwrap())],
        detection(first, 12)
    );
    assert_eq!(b.records.len(), 1);
    // Even if a future retention policy prunes all associations, do not
    // issue an old number to a different target.
    let mut pruned = Sightings {
        high: resumed.high,
        ..Default::default()
    };
    pruned.refresh([detection(ids.allocate(), 13)].into_iter());
    assert_eq!(pruned.records.keys().next().unwrap().0.get(), 3);
}
