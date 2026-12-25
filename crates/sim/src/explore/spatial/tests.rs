use super::*;
use crate::explore::identity::Ids;

#[test]
fn exact_disk_includes_boundary_and_keeps_coincident_targets_on_one_plane() {
    let mut ids = Ids::default();
    let mut index = Index::default();
    let plane = Plane::default();
    let eye = Pos { x: 1000, y: 512 };
    let mut points = BTreeMap::new();
    for (x, layer) in [
        (975, plane),
        (1023, plane),
        (1023, plane),
        (1024, plane),
        (1025, plane),
        (1023, Plane { floor: 1, ..plane }),
        (1023, Plane { region: 1, ..plane }),
    ] {
        let id = ids.allocate();
        points.insert(id, (layer, Pos { x, ..eye }));
    }
    for (&id, &(layer, at)) in points.iter().rev() {
        index.insert(id, layer, at, 1024);
    }
    let found = |index: &Index| {
        index
            .near(plane, eye, 24)
            .into_iter()
            .filter(|id| within(eye, points[id].1, 24))
            .collect::<Vec<_>>()
    };
    let keys = points.keys().copied().collect::<Vec<_>>();
    assert_eq!(found(&index), keys[1..4]);
    index.remove(keys[1], plane, points[&keys[1]].1);
    assert_eq!(found(&index), keys[2..4]);
    assert!(within(eye, Pos { x: 1003, y: 516 }, 5));
    assert!(!within(eye, Pos { x: 1004, y: 516 }, 5));
}

#[test]
fn segment_uses_subcell_endpoints_in_both_directions_and_checks_corner_gaps() {
    let a = Cell::new(0, 0).center();
    let b = Cell::new(2, 1).center();
    let wall = Cell::new(1, 0);
    let open = |from, to| clear_segment(from, to, |c| c == wall);
    let above = Pos { y: 2047, ..b };
    assert!(!open(a, b));
    assert!(!open(b, a));
    let high = Pos { y: 1023, ..a };
    assert!(open(high, above));
    assert!(open(above, high));
    let diagonal = Cell::new(1, 1).center();
    assert!(open(a, diagonal));
    assert!(!clear_segment(a, diagonal, |c| c == wall || c == Cell::new(0, 1)));
    assert!(!open(a, wall.center()));
    assert!(open(a, a));
    // A boundary endpoint belongs to the cell selected by Pos::cell().
    let corner = Pos { x: 1024, y: 1024 };
    assert!(open(corner, Cell::new(0, 1).center()));
    assert!(open(Cell::new(0, 1).center(), corner));
}

#[test]
fn moving_between_buckets_touches_old_and_new_only() {
    use crate::explore::tests::budget::WORK;
    let plane = Plane::default();
    let id = Ids::default().allocate();
    let mut index = Index::default();
    let from = Pos {
        x: SIDE - 2,
        y: SIDE - 1,
    };
    let edge = Pos {
        x: SIDE - 1,
        ..from
    };
    let to = Pos { x: SIDE, ..from };
    index.insert(id, plane, from, 1024);
    WORK.set(0);
    index.moved(id, plane, from, edge);
    assert_eq!(WORK.get(), 0);
    index.moved(id, plane, edge, to);
    assert_eq!(WORK.get(), 2);
    assert!(index.near(plane, from, 0).is_empty());
    assert_eq!(index.near(plane, to, 0), [id]);
    assert_eq!(index.near(plane, from, 2), [id]);
    assert_eq!(index.longest(plane, id), Some(1024));
}
