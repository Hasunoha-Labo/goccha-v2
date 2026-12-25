use super::*;
use crate::explore::items::shipped::CONTENT;
use crate::explore::{
    EntityKind, EntranceKind, LandView, Leads, PickupRefusal, Query, RegionInput, TICK_MICROS,
    TICKS_PER_SECOND,
};

fn walk(w: &mut World, destination: Pos) {
    w.apply(Command::MoveTo(destination)).unwrap();
    for _ in 0..TICKS_PER_SECOND * 60 {
        w.advance(TICK_MICROS);
        if w.observe().player.destination.is_none() {
            break;
        }
    }
    assert_eq!(w.observe().player.position, destination);
}

/// Walk to the nearest known floor that borders unknown land until `done`,
/// as a player exploring by sight would. Stops the order once `done`.
fn explore(w: &mut World, done: impl Fn(&World) -> bool) {
    use std::collections::BTreeSet;
    for _ in 0..400 {
        if done(w) {
            return;
        }
        let known: BTreeSet<Cell> = w.land_since(0).iter().map(|v| v.cell).collect();
        let here = w.observe().player.cell;
        let goal = w
            .land_since(0)
            .into_iter()
            .filter(|v| v.tile.walkable(v.corners))
            .map(|v| v.cell)
            .filter(|c| {
                [(1, 0), (0, 1), (-1, 0), (0, -1)]
                    .iter()
                    .any(|(dx, dy)| !known.contains(&Cell::new(c.x + dx, c.y + dy)))
            })
            .min_by_key(|c| (c.distance_squared(here), *c))
            .expect("unexplored floor remains");
        w.apply(Command::MoveTo(goal.center())).unwrap();
        for _ in 0..TICKS_PER_SECOND * 60 {
            w.advance(TICK_MICROS);
            if done(w) {
                w.apply(Command::Stop).unwrap();
                return;
            }
            if w.observe().player.destination.is_none() {
                break;
            }
        }
    }
    panic!("explored without finding it");
}

fn denied(w: &mut World) {
    let before = w.clone();
    assert_eq!(w.query(Query::UseStairs), Err(Rejected::NoStairs));
    assert_eq!(w.apply(Command::UseStairs), Err(Rejected::NoStairs));
    assert_eq!(*w, before);
}

fn cross(w: &mut World) {
    assert_eq!(w.query(Query::UseStairs), Ok(()));
    let before = w.observe();
    w.apply(Command::UseStairs).unwrap();
    let after = w.observe();
    assert_eq!(after.tick, before.tick);
    assert_eq!(after.player.velocity, Velocity::default());
    assert_eq!(after.player.intent, MoveIntent::STOP);
    assert_eq!(after.player.destination, None);
}

#[test]
fn default_journey_keeps_the_character_bag_and_both_memories() {
    let input = RegionInput::from_seed(7, SurfaceTuning::STANDARD);
    let mut w = World::seeded(7, &input, Some(&CONTENT)).unwrap();
    let player = w.control;
    let stone = w.objects().items[0].observed_id;
    w.apply(Command::PickUp(stone)).unwrap();
    let initial_bag = w.objects().bag;
    let first = w.observe();
    denied(&mut w);
    // Follow the observed distant landmark until an entrance is in view.
    let light = first
        .entities
        .iter()
        .find(|e| e.kind == EntityKind::Landmark)
        .unwrap();
    w.apply(Command::MoveTo(light.position)).unwrap();
    let mut found = None;
    for _ in 0..TICKS_PER_SECOND * 60 {
        w.advance(TICK_MICROS);
        found = w
            .observe()
            .entities
            .into_iter()
            .filter(|e| e.kind == EntityKind::DungeonEntrance && e.visible)
            .min_by_key(|e| e.cell.distance_squared(w.observe().player.cell));
        if found.is_some() {
            break;
        }
    }
    let gate = found.unwrap();
    denied(&mut w);
    walk(&mut w, gate.position);
    let surface = w.land_since(0);
    let size = w.area_size();
    w.apply(Command::MoveTo(first.player.position)).unwrap();
    cross(&mut w);
    assert_eq!(w.place_below(), Some(EntranceKind::Crypt));
    assert_eq!(w.control, player);
    assert_eq!(w.objects().bag, initial_bag);
    assert_ne!(w.area_size(), size);
    assert!(w.terrain(gate.cell, Cell::new(1, 1)).is_none());
    // Down to the last floor, each time by stairs come upon there, to the ring it is all for.
    let mut floors: Vec<(Pos, Vec<LandView>, Pos)> = Vec::new();
    let landing = loop {
        let landing = w.return_stair().unwrap();
        assert_eq!(w.observe().player.position, landing);
        let here = w.objects();
        assert!(here.items.is_empty() && here.residents.is_empty());
        let entities = w.observe().entities;
        assert!(entities.iter().all(|e| e.kind == EntityKind::Stair));
        assert_eq!(entities.len(), w.stairs().len());
        assert!(led(&w, Leads::Down).is_none(), "seen from the landing");
        w = w.save_state().rebuild().expect("underground");
        explore(&mut w, |w| {
            led(w, Leads::Down).is_some() || ring(w).is_some()
        });
        denied(&mut w);
        let Some(down) = led(&w, Leads::Down) else {
            break landing;
        };
        walk(&mut w, down);
        let known = w.land_since(0);
        cross(&mut w);
        floors.push((landing, known, down));
    };
    assert!((1..=2).contains(&floors.len()), "{}", floors.len());
    let ring = ring(&w).unwrap();
    assert_eq!(
        w.query(Query::PickUp(ring.observed_id)),
        Err(Rejected::Pickup(PickupRefusal::OutOfReach))
    );
    w = w.save_state().rebuild().expect("on the last floor");
    walk(&mut w, ring.position);
    w.apply(Command::PickUp(ring.observed_id)).unwrap();
    let bag = w.objects().bag;
    assert_eq!(bag.weight_g, initial_bag.weight_g + 200);
    assert_eq!(bag.items[0].observed_id, stone);
    assert_eq!(bag.items[1].observed_id, ring.observed_id);
    walk(&mut w, landing);
    let below = w.land_since(0);
    cross(&mut w);
    // All the way up, every floor as it was left.
    let depth = floors.len();
    for (landing, known, down) in floors.into_iter().rev() {
        assert_eq!(w.observe().player.position, down);
        assert_eq!(w.land_since(0), known);
        walk(&mut w, landing);
        cross(&mut w);
    }
    assert_eq!(w.control, player);
    assert_eq!(w.observe().player.position, gate.position);
    assert_eq!(w.area_size(), size);
    assert_eq!(w.land_since(0), surface);
    assert_eq!(w.objects().bag, bag);
    assert_eq!((w.return_stair(), w.place_below()), (None, None));
    w = w.save_state().rebuild().expect("back on surface");
    for _ in 0..depth {
        cross(&mut w);
        let down = led(&w, Leads::Down).unwrap();
        walk(&mut w, down);
    }
    cross(&mut w);
    assert_eq!(w.land_since(0), below);
    walk(&mut w, ring.position);
    let left = w.objects().items;
    assert!(!left.is_empty() && left.iter().all(|i| i.name != ring.name));
    assert_eq!(w.objects().bag, bag);
    println!(
        "default: {:?} via {:?} to {:?}, ring {:?} {depth} floors further down, {} g returned",
        first.player.cell, light.cell, gate.cell, ring.position, bag.weight_g
    );
}

fn ring(w: &World) -> Option<crate::explore::ItemView> {
    let mut items = w.objects().items.into_iter();
    items.find(|i| i.visible && i.name == "銀の指輪")
}

/// The way of that sort seen so far on this floor.
fn led(w: &World, leads: Leads) -> Option<Pos> {
    let stairs = w.stairs().into_iter();
    stairs.filter(|s| s.leads == leads).map(|s| s.at).next()
}

/// A level grass surface with entrances to ruins at `gates`.
fn grass(size: Cell, gates: &[(EntityId, Cell)]) -> Area {
    use crate::explore::{EntranceKind, Ground, Place, SiteRole, Tile};
    let places = gates
        .iter()
        .map(|&(id, c)| Place {
            id,
            kind: EntityKind::DungeonEntrance,
            position: c.center(),
        })
        .collect();
    let roles = gates
        .iter()
        .map(|&(id, _)| (id, SiteRole::Entrance(EntranceKind::Ruins)))
        .collect();
    Area::new(
        size.x,
        size.y,
        vec![
            Tile {
                ground: Ground::Grass,
                feature: None
            };
            (size.x * size.y) as usize
        ],
        vec![0; ((size.x + 1) * (size.y + 1)) as usize],
        places,
        gates[0].1,
    )
    .unwrap()
    .with_roles(roles)
}

#[test]
fn identical_xy_separates_observation_reach_and_last_sightings() {
    let id = EntityId(42);
    let size = Cell::new(48, 40);
    // The floor depends on the world seed and the entrance, not on where
    // the gate stands, so put the gate above the generated landing.
    let mut probe = grass(size, &[(id, Cell::new(1, 1))]);
    crate::explore::dungeon::excavate(&mut probe, 7, &FloorLaws::built_in());
    let gate = Plane::below(id).area(&probe).unwrap().start();
    let surface = grass(size, &[(id, gate)]);
    let at = gate.center();
    let mut w = World::from_definitions(
        surface,
        7,
        &format!("1\t{}\t{}\t地上\t1", at.x, at.y),
        &[crate::explore::fixture::resident(1, (at.x, at.y), "人")],
    )
    .unwrap();
    w.individuals
        .spawn_batch([(1, ())].into(), |_| crate::explore::ecs::Components {
            position: Some(gate.center()),
            plane: Some(Plane::below(id)),
            item: Some(goccha_items::Item::plain("地下".into(), 2)),
            ..Default::default()
        });
    let top = w.objects();
    assert_eq!(top.items.len(), 1);
    assert_eq!(top.residents.len(), 1);
    let above = top.items[0].observed_id;
    assert_eq!(w.query(Query::PickUp(above)), Ok(()));
    cross(&mut w);
    assert_eq!(w.observe().player.position, gate.center());
    assert!(w.objects().residents.is_empty());
    assert_eq!(w.objects().items.len(), 1);
    let below = w.objects().items[0].observed_id;
    assert_ne!(above, below);
    let unavailable = Err(Rejected::Pickup(PickupRefusal::Unavailable));
    assert_eq!(w.query(Query::PickUp(above)), unavailable);
    assert_eq!(w.apply(Command::PickUp(above)), unavailable);
    assert_eq!(w.query(Query::PickUp(below)), Ok(()));
    cross(&mut w);
    // Who was out of sight meanwhile is met anew.
    let mut again = w.objects();
    assert_ne!(again.residents[0].observed_id, top.residents[0].observed_id);
    again.residents[0].observed_id = top.residents[0].observed_id;
    assert_eq!(again, top);
    assert_eq!(w.apply(Command::PickUp(below)), unavailable);
    let mut edge = gate.center();
    edge.x += UNITS_PER_TILE + 1;
    walk(&mut w, edge);
    denied(&mut w);
    edge.x -= 1;
    walk(&mut w, edge);
    cross(&mut w);
    assert_eq!(w.objects().items[0].observed_id, below);
    w.apply(Command::PickUp(below)).unwrap();
    cross(&mut w);
    assert_eq!(w.objects().items.len(), 1);
    assert_eq!(w.objects().items[0].observed_id, above);
    assert_eq!(w.objects().items[0].last_seen_tick, w.observe().tick);
    assert_eq!(w.objects().bag.items[0].observed_id, below);
}

/// A cart takes no stairs. It stays at the top for all to see and search, and nobody pulls it from
/// below, not even from straight under it.
#[test]
fn whoever_takes_the_stairs_leaves_their_cart_at_the_top() {
    use crate::explore::cart::Cart;
    let id = EntityId(42);
    let size = Cell::new(48, 40);
    let mut probe = grass(size, &[(id, Cell::new(1, 1))]);
    crate::explore::dungeon::excavate(&mut probe, 7, &FloorLaws::built_in());
    let gate = Plane::below(id).area(&probe).unwrap().start();
    let at = gate.center();
    let mut w = World::from_definitions(
        grass(size, &[(id, gate)]),
        7,
        "",
        &[crate::explore::fixture::resident(1, (at.x, at.y), "人")],
    )
    .unwrap();
    let stands = Pos {
        x: at.x + 300,
        ..at
    };
    let cart = w.individuals.spawn_one(crate::explore::ecs::Components {
        position: Some(stands),
        plane: Some(Plane::default()),
        cart: Some(Cart {
            heading: MoveIntent::new(-1000, 0),
        }),
        ..Default::default()
    });
    assert!(w.individuals.pull(w.control.0, cart));
    w.refresh_objects();
    let mut audit = w.audit().unwrap();
    assert!(w.objects().carts[0].pulled);
    cross(&mut w);
    // At once: the one who stayed has seen it let go of, too.
    audit.check(&w).unwrap();
    let mut back = w.save_state().rebuild().unwrap();
    assert!(back.objects().carts.is_empty());
    cross(&mut back);
    let carts = back.objects().carts;
    assert_eq!((carts.len(), carts[0].position), (1, stands));
    assert!(!carts[0].pulled && back.query_loot(carts[0].observed_id).is_ok());
    w.individuals.grasp(w.control.0, cart);
    w.refresh_objects();
    assert!(audit.check(&w).is_err() && w.save_state().rebuild().is_none());
}

#[test]
fn different_entrances_do_not_share_the_same_basement_items_or_memories() {
    let gates = [Cell::new(4, 4), Cell::new(9, 4)].map(|c| (EntityId(c.x as u32), c));
    let (land, tuning) = (grass(Cell::new(12, 8), &gates), SurfaceTuning::STANDARD);
    let mut w = World::with_floors(land, 7, tuning, &FloorLaws::built_in(), Some(&CONTENT));
    assert!(Plane::below(EntityId(8)).area(&w.area).is_none());
    let mut first = None;
    let mut floors = Vec::new();
    for (_, gate) in gates {
        walk(&mut w, gate.center());
        cross(&mut w);
        let landing = w.return_stair().unwrap();
        assert!(w.objects().items.is_empty());
        let size = w.area_size();
        floors.push(w.terrain(Cell::new(0, 0), size));
        explore(&mut w, |w| !w.objects().items.is_empty());
        let seen = w.objects().items;
        assert_eq!(seen.len(), 1);
        if let Some(stale) = first {
            assert_ne!(seen[0].observed_id, stale);
            assert_eq!(
                w.apply(Command::PickUp(stale)),
                Err(Rejected::Pickup(PickupRefusal::Unavailable))
            );
        }
        first = Some(seen[0].observed_id);
        walk(&mut w, landing);
        cross(&mut w);
        assert_eq!(w.observe().player.position, gate.center());
    }
    assert_ne!(floors[0], floors[1]);
}
