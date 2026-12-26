//! Where a fallen creature's armor lands, and who is told.
use super::super::armor_drop::{APART, OFF_STAIRS, beside, landing};
use super::*;
use crate::explore::{
    Feature, Ground, Tile, ecs::CarriedBy, observation::PICKUP_REACH, spatial::Plane,
};

pub(super) const GRASS: (Ground, Option<Feature>) = (Ground::Grass, None);

/// Level ground of one tile per cell, starting at `start`.
pub(super) fn ground(
    side: i32,
    start: Cell,
    tile: impl Fn(Cell) -> (Ground, Option<Feature>),
) -> Area {
    let tiles = (0..side)
        .flat_map(|y| (0..side).map(move |x| Cell::new(x, y)))
        .map(|cell| {
            let (ground, feature) = tile(cell);
            Tile { ground, feature }
        })
        .collect();
    let corners = ((side + 1) * (side + 1)) as usize;
    Area::new(side, side, tiles, vec![1; corners], vec![], start).unwrap()
}

fn facings() -> [MoveIntent; 8] {
    [
        (1000, 0),
        (0, 1000),
        (-1000, 0),
        (0, -1000),
        (707, 707),
        (-300, 450),
        (1, -1),
        (0, 0),
    ]
    .map(|(x, y)| MoveIntent::new(x, y))
}

#[test]
fn on_open_ground_armor_lands_beside_the_body_in_reach_of_whoever_it_faced() {
    let area = ground(9, Cell::new(4, 4), |_| GRASS);
    let body = Cell::new(4, 4).center();
    for facing in facings() {
        let at = landing(|c| area.walkable(c), &[], &[], body, facing);
        assert!(
            within(body, at, 641) && !within(body, at, 636),
            "{facing:?}: {at:?}"
        );
        for stood in [0, 500, 980, PICKUP_REACH] {
            let striker = beside(body, facing, (stood.into(), 0));
            assert!(
                within(striker, at, PICKUP_REACH),
                "{facing:?} from {stood}: {at:?}"
            );
        }
    }
}

/// Walls close in one by one. The armor never lands in or beyond them, and
/// without a free side it stays with the body.
#[test]
fn obstacles_push_the_armor_round_the_body_and_a_sealed_one_keeps_it() {
    let body = Cell::new(2, 2).center();
    let east = MoveIntent::new(1000, 0);
    for wall in [
        (Ground::Rock, None),
        (Ground::Water, None),
        (Ground::Grass, Some(Feature::Tree)),
        (Ground::Grass, Some(Feature::Fence)),
        (Ground::Road, Some(Feature::House)),
    ] {
        let mut walls = Vec::new();
        for (next, expected) in [
            (None, beside(body, east, (384, 512))),
            (Some(Cell::new(2, 3)), beside(body, east, (384, -512))),
            (Some(Cell::new(2, 1)), beside(body, east, (640, 0))),
            (Some(Cell::new(3, 2)), beside(body, east, (-640, 0))),
            (Some(Cell::new(1, 2)), body),
        ] {
            walls.extend(next);
            let area = ground(5, Cell::new(2, 2), |cell| {
                if walls.contains(&cell) { wall } else { GRASS }
            });
            let at = landing(|c| area.walkable(c), &[], &[], body, east);
            assert_eq!(at, expected, "{wall:?} at {walls:?}");
            // Whoever comes for it can stand right at it.
            let open = |cell| area.walkable(cell);
            assert!(motion::sweep_clear(open, BODY_RADIUS_UNITS, at, at));
        }
    }
}

#[test]
fn armor_lands_clear_of_stairs_and_of_what_already_lies_there() {
    let area = ground(9, Cell::new(4, 4), |_| GRASS);
    let body = Cell::new(4, 4).center();
    for facing in facings() {
        for spot in [(980, 0), (0, 640), (384, -512)] {
            let stairs = beside(body, facing, spot);
            let at = landing(|c| area.walkable(c), &[stairs], &[], body, facing);
            assert!(
                at != body && !within(stairs, at, OFF_STAIRS),
                "{facing:?}, stairs {spot:?}: {at:?}"
            );
        }
        assert_eq!(
            landing(|c| area.walkable(c), &[body], &[], body, facing),
            body
        );
        // One creature after another falls on the same spot.
        let mut lying = Vec::new();
        loop {
            let at = landing(|c| area.walkable(c), &[], &lying, body, facing);
            if at == body {
                break;
            }
            assert!(lying.iter().all(|&old| !within(old, at, APART)));
            lying.push(at);
        }
        assert_eq!(lying.len(), 6, "{facing:?}: {lying:?}");
    }
}

/// An encounter on level ground, the traveller at the middle of it.
pub(super) fn arena(tile: impl Fn(Cell) -> (Ground, Option<Feature>)) -> World {
    arena_of(&OWN, tile)
}

/// The same against a beetle that wears an armor.
pub(super) fn clad_arena(tile: impl Fn(Cell) -> (Ground, Option<Feature>)) -> World {
    arena_of(&CLAD, tile)
}

pub(super) fn arena_of(
    content: &Content,
    tile: impl Fn(Cell) -> (Ground, Option<Feature>),
) -> World {
    World::from_definitions(ground(40, Cell::new(20, 20), tile), 7, "", &[])
        .unwrap()
        .with_encounter(RULES, content)
        .unwrap()
}

pub(super) fn place(w: &mut World, id: PersistentId, to: Pos, facing: (i64, i64)) {
    let area = &w.area;
    let tick = w.tick;
    w.individuals.move_character(id, |at, motion, knowledge| {
        *at = to;
        motion.face(MoveIntent::new(facing.0, facing.1));
        knowledge.perceive(area, to.cell(), tick);
    });
    w.refresh_objects();
}

/// A second creature like `of`, wearing its own armor.
pub(super) fn twin(w: &mut World, of: PersistentId) -> PersistentId {
    let rows: Vec<_> = w.individuals.projection().1.collect();
    let parts = |id| rows.iter().find(|row| row.0 == id).unwrap().1.clone();
    let mut body = parts(of);
    let mut worn = parts(body.fighter.as_ref().unwrap().armor.unwrap());
    body.sightings = Some(Default::default());
    let id = w.individuals.spawn_one(body);
    let CarriedBy(owner, _) = worn.carried_by.as_mut().unwrap();
    *owner = id;
    let armor = w.individuals.spawn_one(worn);
    w.individuals.fighter_mut(id).armor = Some(armor);
    w.individuals.remember_carried(id, armor);
    id
}

fn armor_of(w: &World, id: PersistentId) -> PersistentId {
    w.individuals.fighter(id).unwrap().armor.unwrap()
}

/// The traveller's handles for a creature and an item in sight.
pub(super) fn body_handle(w: &World, id: PersistentId) -> Option<u32> {
    w.visible_id(w.control.0, id).map(|handle| handle.0.get())
}

pub(super) fn item_handle(w: &World, id: PersistentId) -> Option<u32> {
    w.individuals
        .read_observer(w.control.0, |s, _| s?.visible_item(id))
        .map(|handle| handle.0.get())
}

pub(super) fn fell(w: &mut World, id: PersistentId) -> Vec<Event> {
    let mut events = Vec::new();
    assert_eq!(w.injure(id, u32::MAX, &mut events), Injury::Fell);
    events
}

fn drops(events: &[Event]) -> Vec<(u32, Option<u32>)> {
    events
        .iter()
        .filter_map(|e| match e {
            Event::LootDropped {
                observed_id,
                source_observed_id,
                ..
            } => Some((*observed_id, *source_observed_id)),
            _ => None,
        })
        .collect()
}

/// The fall and the drop are seen separately: the drop is announced only if
/// the item is in sight, and names the body only if its fall was too.
#[test]
fn a_drop_names_its_source_only_when_both_were_seen() {
    // The traveller stands at the centre of (20, 20) and sees everything within 8 tiles. Bodies
    // and pieces have reaches of their own beyond that, which would hide the edge.
    let edge = Cell::new(20, 12).center();
    let beyond = Pos {
        y: edge.y - 100,
        ..edge
    };
    let (away, toward) = ((0, -1000), (0, 1000));
    for (body, facing, body_seen, item_seen) in [
        (Cell::new(20, 16).center(), toward, true, true),
        (edge, away, true, false),
        (beyond, toward, false, true),
        (Cell::new(20, 5).center(), toward, false, false),
    ] {
        let mut w = clad_arena(|_| GRASS).near_sighted();
        let beetle = w.individuals.creatures()[0];
        let armor = armor_of(&w, beetle);
        place(&mut w, beetle, body, facing);
        let source = body_handle(&w, beetle);
        assert_eq!(source.is_some(), body_seen, "{body:?}");
        let events = fell(&mut w, beetle);
        let item = item_handle(&w, armor);
        assert_eq!(item.is_some(), item_seen, "{body:?}");
        let expected: Vec<_> = item.map(|item| (item, source)).into_iter().collect();
        assert_eq!(drops(&events), expected, "{body:?}");
        let falls = events.len() - expected.len();
        assert_eq!(falls, usize::from(body_seen), "{events:?}");
        // Neither a file nor a step that brings it into sight tells it again.
        let mut resumed = w.save_state().rebuild().unwrap();
        assert_eq!(resumed.objects(), w.objects());
        for w in [&mut w, &mut resumed] {
            let near = Pos {
                y: body.y + 2 * UNITS_PER_TILE,
                ..body
            };
            let traveller = w.control.0;
            place(w, traveller, near, away);
            assert!(item_handle(w, armor).is_some() && body_handle(w, beetle).is_some());
            for _ in 0..20 {
                assert!(tick(w).is_empty());
            }
        }
    }
}

/// What fell off a body and what the traveller laid down lie there like anything else: noticed by
/// their size, on and on as after a file. Near or not at all is told that something fell.
#[test]
fn what_fell_or_was_laid_down_is_noticed_by_its_size() {
    let put = |mut w: World, body: Cell| {
        let beetle = w.individuals.creatures()[0];
        place(&mut w, beetle, body.center(), (0, 1000));
        (w, beetle)
    };
    let (mut fallen, beetle) = put(clad_arena(|_| GRASS), Cell::new(1, 1));
    fell(&mut fallen, beetle);
    let mut laid = fallen.clone();
    let me = laid.control.0;
    place(&mut laid, me, Cell::new(1, 1).center(), (0, 1000));
    let armor = laid.objects().items[0].observed_id;
    laid.apply(Command::PickUp(armor)).unwrap();
    laid.bag_action(BagAction::Drop(armor)).unwrap();
    for mut w in [fallen, laid] {
        let me = w.control.0;
        let mut lying = w.individuals.projection().1.filter_map(|(id, parts)| {
            let long = parts.item?.longest();
            Some((id, parts.position?, 73 * long))
        });
        let (piece, lies, reach) = lying.next().unwrap();
        assert!(lying.next().is_none());
        drop(lying);
        assert!((10 * UNITS_PER_TILE..50 * UNITS_PER_TILE).contains(&reach));
        let mut told = [0; 2];
        for i in 0..60 {
            // Up and down over all distances, and close about the edge of its reach.
            let far = match i % 3 {
                0 => reach - 40 * i,
                1 => reach + UNITS_PER_TILE + 40 * i,
                _ => 2 * UNITS_PER_TILE + 700 * i,
            };
            let on = |v: i32| v + (f64::from(far) * 0.5f64.sqrt()) as i32;
            let at = Pos {
                x: on(lies.x),
                y: on(lies.y),
            };
            place(&mut w, me, at, (0, 1000));
            let mut resumed = w.save_state().rebuild().unwrap();
            for _ in 0..17 {
                tick(&mut w);
                tick(&mut resumed);
            }
            assert_eq!(w.objects(), resumed.objects(), "{far} away");
            let seen = item_handle(&w, piece).is_some();
            if !(reach - 2..=reach + UNITS_PER_TILE).contains(&far) {
                assert_eq!(seen, far < reach, "{far} away of {reach}");
            }
            told[usize::from(seen)] += 1;
        }
        assert!(told[0] > 10 && told[1] > 10, "{told:?}");
    }
    // Even an already labelled and broken piece keeps its material and durability hidden when
    // first noticed from afar, and reveals them only once seen within 8 m.
    let mut broken = World::new(ground(40, Cell::new(20, 20), |_| GRASS), 7);
    let lies = Cell::new(1, 1).center();
    let mut armor = crate::explore::catalog(&OWN)
        .equipment("scale_armor", "iron")
        .unwrap()
        .with_label(true);
    armor.damage(u32::MAX);
    let reach = 73 * armor.longest();
    broken
        .individuals
        .spawn_one(crate::explore::ecs::Components {
            position: Some(lies),
            plane: Some(Plane::default()),
            item: Some(armor),
            ..Default::default()
        });
    let me = broken.control.0;
    let (mut far_seen, mut near_seen) = (0, 0);
    for step in 2..=24 {
        let far = step * UNITS_PER_TILE;
        if far >= reach - UNITS_PER_TILE {
            continue;
        }
        let on = |v: i32| v + (f64::from(far) * 0.5f64.sqrt()) as i32;
        broken.individuals.remember(me, Default::default());
        place(
            &mut broken,
            me,
            Pos {
                x: on(lies.x),
                y: on(lies.y),
            },
            (0, 1000),
        );
        for _ in 0..17 {
            tick(&mut broken);
        }
        let [item] = broken.objects().items.try_into().unwrap();
        let near = far <= 8 * UNITS_PER_TILE;
        assert_eq!(!item.name.is_empty(), near, "step {step}");
        assert_eq!(
            item.material.as_deref(),
            near.then_some("iron"),
            "step {step}"
        );
        assert_eq!(item.durability.is_some(), near, "step {step}");
        assert_eq!(
            broken.save_state().rebuild().unwrap().objects(),
            broken.objects(),
            "step {step}"
        );
        far_seen += usize::from(!near);
        near_seen += usize::from(near);
    }
    assert!(far_seen > 5 && near_seen > 5, "{far_seen} {near_seen}");
    // Whatever the tick, and so whoever has their turn in it.
    for ticks in 0..17 {
        let (mut w, beetle) = put(clad_arena(|_| GRASS), Cell::new(20, 8));
        let armor = armor_of(&w, beetle);
        for _ in 0..ticks {
            tick(&mut w);
        }
        place(&mut w, beetle, Cell::new(20, 8).center(), (0, 1000));
        assert_eq!(drops(&fell(&mut w, beetle)), [], "tick {ticks}");
        for _ in 0..17 {
            tick(&mut w);
        }
        assert!(item_handle(&w, armor).is_some());
    }
}

/// Two creatures fall on one spot in one tick, a third out of sight. Each
/// visible drop names its own body, and they do not cover each other.
#[test]
fn drops_of_one_tick_keep_their_own_sources_and_places() {
    let mut w = clad_arena(|_| GRASS);
    let first = w.individuals.creatures()[0];
    let (second, hidden) = (twin(&mut w, first), twin(&mut w, first));
    let spot = Cell::new(20, 16).center();
    for (id, at) in [
        (first, spot),
        (second, spot),
        (hidden, Cell::new(20, 5).center()),
    ] {
        place(&mut w, id, at, (0, 1000));
    }
    let armor = [first, second].map(|id| armor_of(&w, id));
    let unseen = armor_of(&w, hidden);
    let mut events = Vec::new();
    for id in [hidden, second, first] {
        events.extend(fell(&mut w, id));
    }
    let pair = |i: usize| {
        let body = [first, second][i];
        (
            item_handle(&w, armor[i]).unwrap(),
            Some(body_handle(&w, body).unwrap()),
        )
    };
    assert_eq!(drops(&events), [pair(1), pair(0)]);
    assert_ne!(pair(0).1, pair(1).1);
    assert!(item_handle(&w, unseen).is_none());
    let at = w
        .objects()
        .items
        .iter()
        .map(|i| i.position)
        .collect::<Vec<_>>();
    let [a, b] = at[..] else {
        panic!("two drops in sight, got {at:?}")
    };
    assert!(!within(a, b, APART) && !within(a, spot, APART) && !within(b, spot, APART));
    assert_eq!(w.save_state().rebuild().unwrap().objects(), w.objects());
}

/// Water on every side: in sight, but nowhere to fall.
#[test]
fn a_hemmed_in_body_keeps_its_armor_where_it_fell() {
    let pocket = Cell::new(20, 17);
    let mut w = clad_arena(|cell| {
        let ring = cell != pocket && cell.distance_squared(pocket) <= 2;
        if ring { (Ground::Water, None) } else { GRASS }
    });
    let beetle = w.individuals.creatures()[0];
    let armor = armor_of(&w, beetle);
    place(&mut w, beetle, pocket.center(), (0, 1000));
    let source = body_handle(&w, beetle);
    assert!(source.is_some());
    let events = fell(&mut w, beetle);
    assert_eq!(drops(&events), [(item_handle(&w, armor).unwrap(), source)]);
    assert_eq!(w.objects().items[0].position, pocket.center());
}

/// In the generated game, above and below ground: the traveller who fought
/// the creature takes the armor without a step, and a world restored before
/// the fall drops it on the same spot.
#[test]
fn armor_falls_in_reach_beside_the_creature_on_the_surface_and_below() {
    for below in [false, true] {
        let mut w = clad();
        if below {
            let gate = crate::explore::dungeon::nearest_rooms(&w.area);
            walk(&mut w, gate);
            w.apply(Command::UseStairs).unwrap();
            w.met_below();
        }
        approach(&mut w);
        let id = enemy(&w);
        let beetle = w.attack_plan(id).unwrap();
        let armor = armor_of(&w, beetle);
        let weight = w.individuals.item(armor).unwrap().weight_g();
        let mut resumed = w.save_state().rebuild().unwrap();
        let events = fell(&mut w, beetle);
        assert_eq!(fell(&mut resumed, beetle), events);
        assert_eq!(resumed.objects(), w.objects());
        let item = item_handle(&w, armor).unwrap();
        assert_eq!(drops(&events), [(item, Some(id.0.get()))]);

        let plane = w.individuals.plane(beetle);
        assert_eq!(plane == Plane::default(), !below);
        assert_eq!(w.individuals.plane(armor), plane);
        let body = w.combatants()[1].position;
        let handle = ObservedId(item.try_into().unwrap());
        let row = w
            .objects()
            .items
            .into_iter()
            .find(|i| i.observed_id == handle)
            .unwrap();
        assert!(!within(body, row.position, APART), "{below}: {row:?}");
        let area = w.current_area();
        assert!(motion::sweep_clear(
            |c| area.walkable(c),
            BODY_RADIUS_UNITS,
            body,
            row.position
        ));
        if let Some(stairs) = w.return_stair() {
            assert!(!within(stairs, row.position, OFF_STAIRS));
        }
        w.apply(Command::PickUp(handle)).unwrap();
        assert_eq!(w.objects().bag.weight_g, weight);
        assert!(w.apply(Command::PickUp(handle)).is_err());
        assert_eq!(w.objects(), w.save_state().rebuild().unwrap().objects());
    }
}
