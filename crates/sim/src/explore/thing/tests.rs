//! What a thing that stays does to those about it, and that it does nothing before it is seen.
//! The things are of the shipped furniture, in worlds made by hand.
use crate::explore::items::shipped::CONTENT;
use crate::explore::spatial::Plane;
use crate::explore::thing::Placed;
use crate::explore::{
    Area, BODY_RADIUS_UNITS, Cell, Command, Event, Feature, Ground, MoveIntent, Pos, TICK_MICROS,
    ThingView, Tile, World, motion,
};
use std::sync::Arc;

const START: Cell = Cell::new(20, 20);
/// Two cells, blocks.
const LONG: &str = "long_table";
/// One cell, walked over.
const RUG: &str = "kilim_rug";

/// Level grass with a hedge across it from 14 to 23, which hides what is behind, and an opening.
fn hedged(c: Cell) -> Option<Feature> {
    (c.y == 17 && (14..=23).contains(&c.x)).then_some(Feature::Tree)
}

fn meadow(feature: impl Fn(Cell) -> Option<Feature>) -> Area {
    land(|cell| Tile {
        ground: Ground::Grass,
        feature: feature(cell),
    })
}

fn land(tile: impl Fn(Cell) -> Tile) -> Area {
    let cells = (0..40).flat_map(|y| (0..40).map(move |x| Cell::new(x, y)));
    let tiles = cells.map(tile).collect();
    Area::new(40, 40, tiles, vec![1; 41 * 41], vec![], START).unwrap()
}

fn placed(piece: &str, facing: (i8, i8)) -> Placed {
    let mut things = CONTENT.things().records.iter();
    let thing = things.find(|thing| thing.id.as_str() == piece).unwrap();
    Placed {
        piece: Arc::new(thing.into()),
        facing,
    }
}

type Put<'a> = (&'a str, (i32, i32), (i8, i8));

fn world(area: Area, things: &[Put]) -> World {
    let mut w = World::from_definitions(area, 7, "", &[]).unwrap();
    let things = things
        .iter()
        .map(|&(piece, (x, y), facing)| (Cell::new(x, y), placed(piece, facing)));
    let plane = Plane::default();
    w.individuals.put_down(&w.area, plane, things).unwrap();
    w.refresh_objects();
    w
}

fn found(w: &World) -> Vec<ThingView> {
    w.things_after(None)
}

fn tick(w: &mut World) -> Vec<Event> {
    w.advance(TICK_MICROS)
}

/// All a client can ask of the world.
fn told(w: &World) -> impl PartialEq + std::fmt::Debug {
    (w.observe(), w.objects(), w.land_since(0), found(w))
}

fn cells_of(piece: &str, at: (i32, i32), facing: (i8, i8)) -> Vec<(i32, i32)> {
    let mut cells: Vec<_> = placed(piece, facing)
        .cells(Cell::new(at.0, at.1))
        .map(|c| (c.x, c.y))
        .collect();
    cells.sort_unstable();
    cells
}

#[test]
fn a_thing_takes_its_cells_as_it_is_turned() {
    // The table reaches one cell to the right of the one who sits before it.
    assert_eq!(cells_of(LONG, (5, 5), (0, 1)), [(5, 5), (6, 5)]);
    assert_eq!(cells_of(LONG, (5, 5), (1, 0)), [(5, 4), (5, 5)]);
    assert_eq!(cells_of(LONG, (5, 5), (0, -1)), [(4, 5), (5, 5)]);
    assert_eq!(cells_of(LONG, (5, 5), (-1, 0)), [(5, 5), (5, 6)]);
}

#[test]
fn a_thing_is_put_down_only_where_there_is_room_for_all_of_it() {
    let put = |things: &[Put]| {
        let mut w = world(meadow(hedged), &[(LONG, (10, 10), (0, 1))]);
        let things = things
            .iter()
            .map(|&(piece, (x, y), facing)| (Cell::new(x, y), placed(piece, facing)));
        let plane = Plane::default();
        w.individuals.put_down(&w.area, plane, things)
    };
    assert_eq!(put(&[(LONG, (12, 10), (0, 1))]), Some(()));
    // In the hedge with one of its cells, out of the land, on the other table, looking nowhere.
    assert_eq!(put(&[(LONG, (13, 17), (0, 1))]), None);
    assert_eq!(put(&[(LONG, (39, 0), (0, 1))]), None);
    assert_eq!(put(&[(LONG, (9, 10), (0, 1))]), None);
    assert_eq!(put(&[(RUG, (3, 3), (1, 1))]), None);
    // What is walked over may lie under another.
    assert_eq!(put(&[(RUG, (10, 10), (0, 1))]), Some(()));
    // And in water, where nobody walks anyway.
    let pond = land(|c| Tile {
        ground: match c.x {
            30.. => Ground::Water,
            _ => Ground::Grass,
        },
        feature: None,
    });
    let fits = |piece, x| placed(piece, (0, 1)).fits(&pond, Cell::new(x, 10));
    assert!(fits(RUG, 30) && fits(LONG, 28));
    assert!(!fits(LONG, 29) && !fits(LONG, 30));
}

#[test]
fn a_thing_is_seen_with_the_first_of_its_cells_and_remembered() {
    // The far cell of the table is behind the end of the hedge.
    let mut w = world(
        meadow(hedged),
        &[(LONG, (23, 15), (0, 1)), (RUG, (18, 15), (0, 1))],
    );
    assert_eq!(found(&w), []);
    let known = |w: &World, x, y| w.land_at(Cell::new(x, y)).is_some_and(|land| land.visible);
    w.apply(Command::SetMove(MoveIntent::new(1000, 0))).unwrap();
    while found(&w).is_empty() {
        tick(&mut w);
    }
    let table = found(&w);
    assert_eq!(table.len(), 1);
    assert_eq!(
        (table[0].piece.as_str(), table[0].cell),
        (LONG, Cell::new(23, 15))
    );
    assert!(known(&w, 24, 15) && !known(&w, 23, 15));
    // Seen from the other side of the hedge, then out of sight and still known.
    w.apply(Command::MoveTo(Cell::new(20, 14).center()))
        .unwrap();
    while w.observe().player.destination.is_some() {
        tick(&mut w);
    }
    let both = found(&w);
    assert_eq!((both.len(), &both[..1]), (2, &table[..]));
    assert_eq!(w.things_after(Some(both[0].observed_id)), both[1..]);
    w.apply(Command::MoveTo(Cell::new(2, 38).center())).unwrap();
    while w.observe().player.destination.is_some() {
        tick(&mut w);
    }
    assert!(!known(&w, 18, 15) && !known(&w, 24, 15));
    assert_eq!(found(&w), both);
}

/// Two worlds that differ in one thing nobody has seen are the same to whoever is in them: what
/// is told of the land, where a click leads and where a held direction takes the body, tick by
/// tick until the thing is seen. Then each knows only its own.
#[test]
fn an_unseen_thing_tells_of_itself_in_nothing() {
    let away = Cell::new(20, 12).center();
    let orders = [
        Command::MoveTo(away),
        // On the thing itself.
        Command::MoveTo(Cell::new(20, 15).center()),
        Command::SetMove(MoveIntent::new(1000, 0)),
        Command::SetMove(MoveIntent::new(707, -707)),
        Command::SetMove(MoveIntent::new(0, -1000)),
    ];
    for (nth, order) in orders.into_iter().enumerate() {
        let mut bare = world(meadow(hedged), &[]);
        let mut own = world(meadow(hedged), &[(LONG, (20, 15), (0, 1))]);
        assert_eq!(told(&own), told(&bare));
        assert_eq!(own.apply(order), bare.apply(order));
        let mut alike = 0;
        for _ in 0..64 * 12 {
            assert_eq!(told(&own), told(&bare), "{order:?} after {alike} ticks");
            let events = (tick(&mut own), tick(&mut bare));
            if !found(&own).is_empty() {
                break;
            }
            assert_eq!(events.0, events.1, "{order:?} after {alike} ticks");
            alike += 1;
        }
        println!(
            "{order:?}: {alike} ticks alike, then found {:?}",
            found(&own).len()
        );
        // These lead round the hedge to where it is seen, the others along it and into it.
        assert_eq!(found(&own).len(), usize::from([0, 1, 3].contains(&nth)));
        assert!(alike > 64 && found(&bare).is_empty());
    }
}

/// The wall behind a shelf shows from farther along it than the floor before the shelf does.
#[test]
fn a_seen_wall_tells_nothing_of_what_stands_before_it() {
    // A nook in the far side of a hall whose floor one cannot look into from the start.
    let wall = |c: Cell| {
        let hall = (15..=19).contains(&c.y) && (10..=30).contains(&c.x);
        let nook = c.y == 14 && c.x == 26;
        (!hall && !nook && c != START).then_some(Feature::House)
    };
    let mut own = world(meadow(wall), &[(RUG, (26, 14), (0, 1))]);
    let bare = world(meadow(wall), &[]);
    let known = |w: &World, x, y| w.land_at(Cell::new(x, y));
    let shows = |w: &World| known(w, 27, 14).is_some() || known(w, 25, 14).is_some();
    assert!(shows(&own) && known(&own, 26, 14).is_none());
    assert_eq!(told(&own), told(&bare));
    own.apply(Command::MoveTo(Cell::new(26, 16).center()))
        .unwrap();
    while known(&own, 26, 14).is_none() {
        assert_eq!(found(&own), []);
        tick(&mut own);
    }
    assert_eq!(found(&own).len(), 1);
}

fn walk(w: &mut World, to: Pos) -> (Vec<Pos>, Vec<Event>) {
    let mut trail = vec![w.observe().player.position];
    let mut events = Vec::new();
    w.apply(Command::MoveTo(to)).unwrap();
    while w.observe().player.destination.is_some() {
        events.extend(tick(w));
        trail.push(w.observe().player.position);
        assert!(trail.len() < 64 * 40, "still walking");
    }
    (trail, events)
}

#[test]
fn a_thing_that_blocks_is_walked_round_and_any_other_over() {
    let to = Cell::new(20, 12).center();
    let blocked = |w: &World| {
        let taken = cells_of(LONG, (20, 15), (0, 1));
        let open = move |c: Cell| !taken.contains(&(c.x, c.y));
        let from = w.observe().player.position;
        (open, from)
    };
    // In sight from the start, then found on the way behind the hedge.
    for (hedge, plans) in [(false, 1), (true, 2)] {
        let area = || meadow(move |c| hedged(c).filter(|_| hedge));
        let mut w = world(area(), &[(LONG, (20, 15), (0, 1))]);
        assert_eq!(found(&w).is_empty(), hedge);
        let before = w.plans;
        let (trail, events) = walk(&mut w, to);
        let (open, end) = blocked(&w);
        assert_eq!(end, to);
        assert!(
            !events
                .iter()
                .any(|e| matches!(e, Event::Unreachable { .. }))
        );
        for leg in trail.windows(2) {
            assert!(motion::sweep_clear(
                &open,
                BODY_RADIUS_UNITS,
                leg[0],
                leg[1]
            ));
        }
        println!("hedge {hedge}: {} plans", w.plans - before);
        assert!(w.plans - before >= plans);
    }
    // Straight over a rug, as if it were not there.
    let plain = walk(&mut world(meadow(|_| None), &[]), to);
    let over = walk(&mut world(meadow(|_| None), &[(RUG, (20, 15), (0, 1))]), to);
    assert_eq!(over, plain);
    // A held direction stops at the table and a click on it at the nearest floor.
    let mut w = world(meadow(|_| None), &[(LONG, (20, 15), (0, 1))]);
    w.apply(Command::SetMove(MoveIntent::new(0, -1000)))
        .unwrap();
    for _ in 0..64 * 6 {
        tick(&mut w);
    }
    assert_eq!(w.observe().player.cell, Cell::new(20, 16));
    walk(&mut w, Cell::new(20, 15).center());
    assert_ne!(w.observe().player.cell, Cell::new(20, 15));
}

fn saved(w: &World) -> impl PartialEq + std::fmt::Debug {
    w.individuals.save_rows(w.control)
}

/// The state of a journey says all about its things: where they are, what each is a piece of and
/// who has seen them.
#[test]
fn things_and_what_is_known_of_them_come_back_from_a_save() {
    let things: &[Put] = &[
        (LONG, (23, 15), (0, 1)),
        (LONG, (30, 30), (-1, 0)),
        (RUG, (21, 22), (1, 0)),
    ];
    let mut w = world(meadow(hedged), things);
    let mut audit = w.audit().unwrap();
    w.apply(Command::MoveTo(Cell::new(20, 12).center()))
        .unwrap();
    for _ in 0..64 * 9 {
        tick(&mut w);
        audit.check(&w).unwrap();
        let mut again = w.save_state().rebuild().unwrap();
        assert_eq!(saved(&again), saved(&w));
        assert_eq!(told(&again), told(&w));
        assert_eq!(tick(&mut again), tick(&mut w));
        assert_eq!(saved(&again), saved(&w));
        audit.check(&w).unwrap();
    }
    // The table in the corner was too far off all the way.
    assert_eq!(found(&w).len(), 2);
}

#[test]
fn what_falls_never_lands_under_a_thing() {
    // Asked of the standing itself: gear lands by the same question a step asks.
    let w = world(
        meadow(|_| None),
        &[(LONG, (23, 15), (0, 1)), (RUG, (21, 22), (1, 0))],
    );
    let standing = w.individuals.standing(w.control.0);
    let stops = |x, y| standing.stops(Cell::new(x, y));
    assert!(stops(23, 15) && stops(24, 15) && !stops(22, 15) && !stops(21, 22));
}

/// On the surface, a cell with a standing feature can be noticed from beyond near sight; any
/// placed thing on it stays unknown and out of pathfinding until one of its cells is seen near.
#[test]
fn a_thing_on_a_cell_noticed_from_afar_is_found_only_close_by() {
    let stones =
        |c: Cell| matches!((c.x, c.y), (20, 11) | (20, 5) | (21, 5)).then_some(Feature::Stones);
    let things: &[Put] = &[(RUG, (20, 11), (0, 1)), (LONG, (20, 5), (0, 1))];
    let bare = world(meadow(stones), &[]);
    let mut own = world(meadow(stones), things);
    let mut audit = own.audit().unwrap();
    let open = |w: &World, cell| {
        w.individuals
            .read_character(w.control.0, |_, _, k| k.walkable(&w.area, cell))
    };

    // Both cells are visible from afar at the start (9 and 15 tiles north), neither is near.
    for cell in [Cell::new(20, 11), Cell::new(20, 5), Cell::new(21, 5)] {
        assert!(own.land_at(cell).is_some_and(|land| land.visible));
        assert!(!own.land_is_near(cell));
    }
    assert_eq!(found(&own), []);
    assert_eq!(told(&own), told(&bare));
    assert!(open(&own, Cell::new(20, 5)) && open(&own, Cell::new(21, 5)));

    // Saving and resuming while those cells are only seen from afar keeps the things unknown.
    let mut resumed = own.save_state().rebuild().unwrap();
    assert_eq!(saved(&resumed), saved(&own));
    assert_eq!(told(&resumed), told(&own));

    // Walking north brings the rug (9 tiles away) into near sight first, then the table (15 away).
    for w in [&mut own, &mut resumed] {
        w.apply(Command::SetMove(MoveIntent::new(0, -1000)))
            .unwrap();
    }
    while !own.land_is_near(Cell::new(20, 11)) {
        assert_eq!(found(&own), []);
        assert_eq!(tick(&mut own), tick(&mut resumed));
        audit.check(&own).unwrap();
    }
    let first = found(&own);
    assert_eq!(first.len(), 1);
    assert_eq!(
        (first[0].piece.as_str(), first[0].cell),
        (RUG, Cell::new(20, 11))
    );
    assert!(!own.land_is_near(Cell::new(20, 5)));
    assert!(open(&own, Cell::new(20, 5)) && open(&own, Cell::new(21, 5)));
    assert_eq!(told(&resumed), told(&own));
    assert_eq!(saved(&own.save_state().rebuild().unwrap()), saved(&own));

    while !own.land_is_near(Cell::new(20, 5)) {
        assert_eq!(found(&own).len(), 1);
        assert_eq!(tick(&mut own), tick(&mut resumed));
        audit.check(&own).unwrap();
    }
    let both = found(&own);
    assert_eq!(both.len(), 2);
    assert_eq!(
        (both[1].piece.as_str(), both[1].cell),
        (LONG, Cell::new(20, 5))
    );
    assert!(!open(&own, Cell::new(20, 5)) && !open(&own, Cell::new(21, 5)));
    assert_eq!(told(&resumed), told(&own));
    assert_eq!(saved(&own.save_state().rebuild().unwrap()), saved(&own));
}
