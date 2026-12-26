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
    let ring_g = crate::explore::items::shipped::def_item_weight(&CONTENT, "silver_ring");
    assert_eq!(bag.weight_g, initial_bag.weight_g + ring_g);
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

/// Builds a seeded daylight journey with rock caves open (`cave_spacing = 40`) and returns
/// `(world, mouth_cell)` positioned south of the first discovered cave mouth.
fn world_with_caves(seed: u64) -> World {
    use crate::explore::fixture::start_text;
    use crate::explore::world::under_way::{Given, UnderWay};
    use crate::explore::{Dungeons, Start};
    const APPRAISAL: &str = include_str!("../../../../../../content/knowledge/appraisal.tsv");
    const COMBAT: &str = include_str!("../../../../../../client/combat.tsv");
    const VITALS: &str = include_str!("../../../../../../content/vitals/metabolism.tsv");
    let mut given = Given::at_midnight(&CONTENT, APPRAISAL, COMBAT, VITALS, Dungeons::built_in());
    given.start = Start::read(&start_text(12, 0)).unwrap();
    given.start.cave_spacing = Some(40);
    UnderWay::with_every_dungeon(seed, SurfaceTuning::STANDARD, &given)
        .unwrap()
        .arrive()
        .unwrap()
}

fn world_at_cave_mouth(seed: u64) -> (World, Cell) {
    use crate::explore::Feature;
    let mut w = world_with_caves(seed);
    let mouth = (0..(w.area.width() * w.area.height()) as usize)
        .map(|i| w.area.cell_at(i))
        .find(|&c| {
            w.area
                .tile(c)
                .is_some_and(|t| t.feature == Some(Feature::CaveMouth))
        })
        .expect("cave mouth on surface");
    let stand = Pos {
        x: mouth.x * UNITS_PER_TILE + UNITS_PER_TILE / 2,
        y: (mouth.y + 2) * UNITS_PER_TILE + UNITS_PER_TILE / 2,
    };
    let (area, tuning, tick) = (&w.area, w.tuning, w.tick);
    w.individuals
        .change_plane(w.control.0, Plane::default(), stand, |from, knowledge| {
            knowledge.change_plane(from, Plane::default(), area, tuning);
            knowledge.perceive(area, stand.cell(), tick);
        });
    w.refresh_objects();
    (w, mouth)
}

/// A save says no walk steps of its own: every mouth of the land gets them back when it is read.
#[test]
fn a_journey_read_back_walks_into_the_same_caves() {
    #[derive(serde::Serialize, serde::Deserialize)]
    struct Land(#[serde(with = "crate::explore::area::record")] Area);
    for seed in [3, 7, 11] {
        let land = Land(world_with_caves(seed).area.clone());
        let steps = |area: &Area| -> Vec<_> {
            let of = |p: &crate::explore::Place| Some((p.id, area.walk_steps(p.id)?));
            area.places().iter().filter_map(of).collect()
        };
        let bytes = postcard::to_allocvec(&land).unwrap();
        let read: Land = postcard::from_bytes(&bytes).unwrap();
        let kept = steps(&land.0);
        assert!(kept.len() > 25, "{} on {seed}", kept.len());
        assert_eq!(steps(&read.0), kept, "{seed}");
    }
}

/// Two lands that differ in nothing but where or how one walks in are told apart.
#[test]
fn the_mark_of_a_land_counts_its_walk_steps() {
    use crate::explore::WalkSteps;
    use std::collections::{BTreeMap, BTreeSet};
    let gates = [
        (EntityId(1), Cell::new(6, 6)),
        (EntityId(2), Cell::new(9, 9)),
    ];
    let one = WalkSteps::DOWN_NORTH;
    let other = |change: fn(&mut WalkSteps)| {
        let mut steps = one;
        change(&mut steps);
        steps
    };
    let ways = [
        vec![],
        vec![(1, one)],
        vec![(2, one)],
        vec![(1, one), (2, one)],
        vec![(1, other(|s| s.towards = (0, 1)))],
        vec![(1, other(|s| s.line += 1))],
        vec![(1, other(|s| s.half_width += 1))],
        vec![(1, other(|s| s.shift += 1))],
        vec![(1, other(|s| s.land_min += 1))],
        vec![(1, other(|s| s.land_max += 1))],
    ];
    let mark = |way: &Vec<(u32, WalkSteps)>| {
        let steps: BTreeMap<_, _> = way.iter().map(|&(id, s)| (EntityId(id), s)).collect();
        grass(Cell::new(14, 14), &gates)
            .with_walk_steps(steps)
            .mark()
    };
    assert_eq!(mark(&ways[1]), mark(&ways[1]));
    let marks: BTreeSet<_> = ways.iter().map(mark).collect();
    assert_eq!(marks.len(), ways.len());
}

#[test]
fn walked_steps_is_a_passage_property_in_all_four_directions_not_a_mouth_name() {
    use crate::explore::WalkSteps;
    use std::collections::BTreeMap;

    let full = i64::from(MOVE_FULL);
    // 1. A key-only Ruins entrance NEVER triggers by walking across it in any direction.
    let gate = Cell::new(6, 6);
    let mut plain = World::new(grass(Cell::new(14, 14), &[(EntityId(1), gate)]), 7).at_once();
    for (sx, sy, ix, iy) in [
        (0, 2, 0, -full),
        (0, -2, 0, full),
        (2, 0, -full, 0),
        (-2, 0, full, 0),
    ] {
        let start = Cell::new(gate.x + sx, gate.y + sy).center();
        walk(&mut plain, start);
        plain
            .apply(Command::SetMove(MoveIntent::new(ix, iy)))
            .unwrap();
        for _ in 0..TICKS_PER_SECOND * 3 {
            let ev = plain.advance(TICK_MICROS);
            assert!(!ev.iter().any(|e| matches!(e, Event::FloorChanged { .. })));
            assert!(plain.place_below().is_none());
        }
        plain.apply(Command::Stop).unwrap();
    }
    walk(&mut plain, gate.center());
    assert_eq!(plain.passage_walk_steps(), None);
    assert_eq!(plain.query(Query::UseStairs), Ok(()));

    // 2. The exact same Ruins entrance (no cave_mouth feature/name) given WalkSteps in any of the
    // four cardinal directions enters by walking across its line without pressing any key.
    for towards in [(0, -1), (0, 1), (1, 0), (-1, 0)] {
        let walk_prop = WalkSteps {
            towards,
            line: 564,
            half_width: 410,
            shift: 0,
            land_min: 512,
            land_max: 512,
        };
        let area = grass(Cell::new(14, 14), &[(EntityId(1), gate)])
            .with_walk_steps(BTreeMap::from([(EntityId(1), walk_prop)]));
        let mut w = World::new(area, 7).at_once();
        // Sideways outside half_width and backward across the line never trigger entry.
        let side = (-towards.1, towards.0);
        let outside_pos = Pos {
            x: gate.center().x - towards.0 * 1200 + side.0 * 480,
            y: gate.center().y - towards.1 * 1200 + side.1 * 480,
        };
        walk(&mut w, outside_pos);
        w.apply(Command::SetMove(MoveIntent::new(
            i64::from(towards.0) * full,
            i64::from(towards.1) * full,
        )))
        .unwrap();
        for _ in 0..TICKS_PER_SECOND * 3 {
            w.advance(TICK_MICROS);
            assert!(w.place_below().is_none(), "entered outside half_width");
        }
        w.apply(Command::Stop).unwrap();
        let behind_pos = Cell::new(gate.x + towards.0 * 2, gate.y + towards.1 * 2).center();
        walk(&mut w, behind_pos);
        w.apply(Command::SetMove(MoveIntent::new(
            -i64::from(towards.0) * full,
            -i64::from(towards.1) * full,
        )))
        .unwrap();
        for _ in 0..TICKS_PER_SECOND * 3 {
            w.advance(TICK_MICROS);
            assert!(w.place_below().is_none(), "entered walking backward");
        }
        w.apply(Command::Stop).unwrap();

        let before_pos = Cell::new(gate.x - towards.0 * 2, gate.y - towards.1 * 2).center();
        walk(&mut w, before_pos);
        w.apply(Command::SetMove(MoveIntent::new(
            i64::from(towards.0) * full,
            i64::from(towards.1) * full,
        )))
        .unwrap();
        let mut changed = Vec::new();
        for _ in 0..TICKS_PER_SECOND * 3 {
            for e in w.advance(TICK_MICROS) {
                if let Event::FloorChanged { .. } = e {
                    changed.push(e);
                }
            }
            if w.place_below().is_some() {
                break;
            }
        }
        assert_eq!(
            w.place_below(),
            Some(EntranceKind::Ruins),
            "towards={towards:?}"
        );
        assert_eq!(changed.len(), 1, "towards={towards:?}: {changed:?}");
        assert!(matches!(
            changed[0],
            Event::FloorChanged { from, towards: tw, down: true, .. }
            if from == gate && tw == towards
        ));
    }
}

#[test]
fn walking_across_cave_steps_never_bounces_across_speeds_steps_and_paths() {
    let full = i64::from(MOVE_FULL);
    let (base, mouth) = world_at_cave_mouth(7);
    let mx = mouth.x * UNITS_PER_TILE + UNITS_PER_TILE / 2;
    let my = mouth.y * UNITS_PER_TILE;

    // 1. Standing still, turning 360°, walking sideways outside half_width, and walking south
    // across the back of the mouth NEVER trigger entry.
    {
        let mut w = base.clone();
        walk(&mut w, Pos { x: mx, y: my + 720 });
        assert!(w.place_below().is_none());
        assert!(w.passage_walk_steps().is_some());
        for (dx, dy) in [
            (1, 0),
            (1, 1),
            (0, 1),
            (-1, 1),
            (-1, 0),
            (-1, -1),
            (0, -1),
            (1, -1),
        ] {
            w.apply(Command::SetMove(MoveIntent::new(dx * 50, dy * 50)))
                .unwrap();
            w.advance(TICK_MICROS);
            w.apply(Command::Stop).unwrap();
            w.advance(TICK_MICROS);
            assert!(w.place_below().is_none(), "turned in place and entered!");
        }
        for flank in [-UNITS_PER_TILE, UNITS_PER_TILE] {
            walk(
                &mut w,
                Pos {
                    x: mx + flank,
                    y: my + 1800,
                },
            );
            w.apply(Command::SetMove(MoveIntent::new(0, -full)))
                .unwrap();
            for _ in 0..TICKS_PER_SECOND * 3 {
                w.advance(TICK_MICROS);
                assert!(w.place_below().is_none(), "entered through rock flank");
            }
            w.apply(Command::Stop).unwrap();
        }
        walk(
            &mut w,
            Pos {
                x: mx,
                y: my - 2 * UNITS_PER_TILE - 600,
            },
        );
        w.apply(Command::SetMove(MoveIntent::new(0, full))).unwrap();
        for _ in 0..TICKS_PER_SECOND * 3 {
            w.advance(TICK_MICROS);
            assert!(w.place_below().is_none(), "entered walking backward");
        }
    }

    // 2. Across combinations of speed, diagonal angle, advance step size, time scale, and ramp:
    // walking in enters exactly once (no bounce), walking back out exits exactly once (no bounce).
    let mut cases = 0;
    for speed in [300i64, 650, full] {
        for lateral in [-120i64, 0, 140] {
            for (step_ticks, scale_num, scale_den, instant) in [
                (1u64, 1u32, 1u32, false),
                (3, 1, 1, false),
                (2, 1, 2, false),
                (5, 1, 4, true),
            ] {
                let mut w = base.clone();
                if instant {
                    w = w.at_once();
                }
                if lateral != 0 {
                    // Aim the diagonal approach so it actually passes through the mouth opening.
                    let dy = i64::from((my + 1800) - (my + 460));
                    let start_x = mx - (lateral * dy / speed).clamp(-1800, 1800) as i32;
                    walk(
                        &mut w,
                        Pos {
                            x: start_x,
                            y: my + 1800,
                        },
                    );
                }
                w.apply(Command::SetTimeScale {
                    num: scale_num,
                    den: scale_den,
                })
                .unwrap();
                let mut entries = 0;
                w.apply(Command::SetMove(MoveIntent::new(lateral, -speed)))
                    .unwrap();
                for _ in 0..TICKS_PER_SECOND * 16 {
                    for e in w.advance(TICK_MICROS * step_ticks) {
                        if let Event::FloorChanged { down, .. } = e {
                            assert!(down, "bounced back up while walking north");
                            entries += 1;
                        }
                    }
                    if entries > 0
                        && w.observe().player.cell.y < w.return_stair().unwrap().cell().y - 1
                    {
                        break;
                    }
                }
                assert_eq!(entries, 1, "speed={speed} lat={lateral} step={step_ticks}");
                assert_eq!(w.place_below(), Some(EntranceKind::RockCave));
                let mut audit = w.audit().unwrap();
                audit.check(&w).unwrap();
                let rebuilt = w.save_state().rebuild().expect("rebuild inside");
                assert_eq!(rebuilt.observe(), w.observe());

                let stair = w.return_stair().unwrap();
                walk(
                    &mut w,
                    Pos {
                        x: stair.x,
                        y: stair.y - UNITS_PER_TILE,
                    },
                );
                let mut exits = 0;
                w.apply(Command::SetMove(MoveIntent::new(0, speed)))
                    .unwrap();
                for _ in 0..TICKS_PER_SECOND * 16 {
                    for e in w.advance(TICK_MICROS * step_ticks) {
                        if let Event::FloorChanged { down, .. } = e {
                            assert!(!down, "bounced back down while walking south");
                            exits += 1;
                        }
                    }
                    if exits > 0 && w.observe().player.position.y > my + UNITS_PER_TILE + 400 {
                        break;
                    }
                }
                assert_eq!(
                    exits, 1,
                    "exit speed={speed} lat={lateral} step={step_ticks}"
                );
                assert!(w.place_below().is_none());
                audit.check_later(&w).unwrap();
                cases += 1;
            }
        }
    }
    println!("walked cave steps round trips: {cases} combinations, 0 bounces");
}

#[test]
fn click_order_chased_overloaded_turnback_and_key_at_cave_mouth() {
    use crate::explore::cart::Cart;
    let full = i64::from(MOVE_FULL);
    let (base, mouth) = world_at_cave_mouth(7);
    let mx = mouth.x * UNITS_PER_TILE + UNITS_PER_TILE / 2;
    let my = mouth.y * UNITS_PER_TILE;

    // 1. Order by click (MoveTo) across the steps from multiple approaches ends cleanly inside,
    // and inside a MoveTo up the steps ends cleanly outside.
    for (sx, sy, goal_x, goal_y) in [
        (0, 1800, 0, 350),
        (-900, 1600, 0, 350),
        (900, 1600, 0, 350),
        (0, 1800, 120, 360),
    ] {
        let mut w = base.clone();
        walk(
            &mut w,
            Pos {
                x: mx + sx,
                y: my + sy,
            },
        );
        w.apply(Command::MoveTo(Pos {
            x: mx + goal_x,
            y: my + goal_y,
        }))
        .unwrap();
        let mut floored = false;
        let mut reached = false;
        for _ in 0..TICKS_PER_SECOND * 5 {
            for e in w.advance(TICK_MICROS) {
                match e {
                    Event::FloorChanged { down: true, .. } => floored = true,
                    Event::Reached { .. } => reached = true,
                    Event::Unreachable { .. } => panic!("click order became unreachable"),
                    _ => {}
                }
            }
            if w.observe().player.destination.is_none() {
                break;
            }
        }
        assert!(
            floored && reached,
            "start=({sx},{sy}) goal=({goal_x},{goal_y})"
        );
        assert_eq!(w.place_below(), Some(EntranceKind::RockCave));
        assert_eq!(w.observe().player.destination, None);

        let stair = w.return_stair().unwrap();
        walk(
            &mut w,
            Pos {
                x: stair.x,
                y: stair.y - UNITS_PER_TILE,
            },
        );
        w.apply(Command::MoveTo(Pos {
            x: stair.x,
            y: stair.y + 150,
        }))
        .unwrap();
        let mut exited = false;
        for _ in 0..TICKS_PER_SECOND * 5 {
            for e in w.advance(TICK_MICROS) {
                if matches!(e, Event::FloorChanged { down: false, .. }) {
                    exited = true;
                }
            }
            if w.observe().player.destination.is_none() {
                break;
            }
        }
        assert!(exited && w.place_below().is_none());
    }
    // Clicking open ground behind the outcrop walks around the rock hill without entering.
    {
        let mut w = base.clone();
        let behind = Pos {
            x: mx,
            y: my - 2 * UNITS_PER_TILE - 512,
        };
        walk(&mut w, behind);
        assert!(w.place_below().is_none());
    }

    // 2. Turning back at once on the exact tick of crossing costs no control or time.
    {
        let mut w = base.clone();
        w.apply(Command::SetMove(MoveIntent::new(0, -full)))
            .unwrap();
        let mut crossed_tick = None;
        for _ in 0..TICKS_PER_SECOND * 4 {
            let ev = w.advance(TICK_MICROS);
            if ev
                .iter()
                .any(|e| matches!(e, Event::FloorChanged { down: true, .. }))
            {
                crossed_tick = Some(w.observe().tick);
                break;
            }
        }
        assert!(crossed_tick.is_some());
        assert_eq!(w.place_below(), Some(EntranceKind::RockCave));
        w.apply(Command::SetMove(MoveIntent::new(0, full))).unwrap();
        let mut saved = w.save_state().rebuild().expect("rebuild on crossing tick");
        assert_eq!(saved.observe(), w.observe());
        let mut returned = false;
        for _ in 0..TICKS_PER_SECOND * 3 {
            let ev = saved.advance(TICK_MICROS);
            if ev
                .iter()
                .any(|e| matches!(e, Event::FloorChanged { down: false, .. }))
            {
                returned = true;
                break;
            }
        }
        assert!(returned && saved.place_below().is_none());
    }

    // 3. Overloaded bag, pulled cart, and being chased by a cave foe: crossing leaves cart
    // behind, disengages foe cleanly without cross-floor damage, keeps full bag and control.
    {
        let mut w = base.clone();
        for _ in 0..12 {
            let rock = goccha_items::Item::plain("重い石".into(), 3000);
            let at = w.observe().player.position;
            w.individuals.spawn_one(crate::explore::ecs::Components {
                position: Some(at),
                plane: Some(Plane::default()),
                item: Some(rock),
                ..Default::default()
            });
            w.refresh_objects();
            if let Some(item) = w
                .objects()
                .items
                .iter()
                .find(|i| i.visible && i.name == "重い石")
            {
                let _ = w.apply(Command::PickUp(item.observed_id));
            }
        }
        assert!(
            w.objects().bag.weight_g >= 24_000,
            "not overloaded: {}",
            w.objects().bag.weight_g
        );
        let bag_before = w.objects().bag.clone();
        let cart_pos = Pos {
            x: mx,
            y: my + 2400,
        };
        let cart = w.individuals.spawn_one(crate::explore::ecs::Components {
            position: Some(cart_pos),
            plane: Some(Plane::default()),
            cart: Some(Cart {
                heading: MoveIntent::new(0, -1000),
            }),
            ..Default::default()
        });
        assert!(w.individuals.pull(w.control.0, cart));
        w.apply(Command::SetMove(MoveIntent::new(0, -full)))
            .unwrap();
        let mut audit = w.audit().unwrap();
        for _ in 0..TICKS_PER_SECOND * 5 {
            w.advance(TICK_MICROS);
            audit.check(&w).unwrap();
            if w.place_below().is_some() {
                break;
            }
        }
        assert_eq!(w.place_below(), Some(EntranceKind::RockCave));
        assert_eq!(w.objects().bag, bag_before);
        assert!(w.objects().carts.is_empty());
        w.met_below();

        // Provoke the cave foe inside, get chased, then run straight back up the steps out.
        let stair = w.return_stair().unwrap();
        let initial_foe = w
            .objects()
            .combatants
            .iter()
            .find(|c| c.observed_id != 0)
            .map(|c| (c.observed_id, c.position));
        w.apply(Command::SetMove(MoveIntent::new(0, -full)))
            .unwrap();
        let mut chased = false;
        for _ in 0..TICKS_PER_SECOND * 5 {
            w.advance(TICK_MICROS);
            if let Some((foe_id, foe_start)) = initial_foe
                && w.objects()
                    .combatants
                    .iter()
                    .any(|c| c.observed_id == foe_id && c.position != foe_start)
            {
                chased = true;
                break;
            }
        }
        assert!(chased, "cave guard never began chasing");
        let hp_before = w.objects().combatants[0].health.unwrap().0;
        // Run straight back south up the return steps while chased.
        w.apply(Command::MoveTo(Pos {
            x: stair.x,
            y: stair.y + 150,
        }))
        .unwrap();
        let mut escaped = false;
        for _ in 0..TICKS_PER_SECOND * 6 {
            for e in w.advance(TICK_MICROS) {
                if matches!(e, Event::FloorChanged { down: false, .. }) {
                    escaped = true;
                }
            }
            if escaped {
                break;
            }
        }
        assert!(escaped && w.place_below().is_none());
        let hp_after = w.objects().combatants[0].health.unwrap().0;
        // Advance several ticks on the surface: no cross-floor strike from the cave foe.
        for _ in 0..TICKS_PER_SECOND {
            let ev = w.advance(TICK_MICROS);
            assert!(!ev.iter().any(|e| matches!(e, Event::Combat { .. })));
        }
        assert!(hp_after <= hp_before && w.objects().combatants[0].health.unwrap().0 == hp_after);
        audit.check_later(&w).unwrap();
    }

    // 4. Explicit key (Command::UseStairs) still works at the cave mouth and inside, and lands
    // strictly before the walk lines so walking either way works right after pressing it.
    {
        let mut w = base.clone();
        walk(&mut w, Pos { x: mx, y: my + 700 });
        assert!(w.passage_walk_steps().is_some());
        cross(&mut w);
        assert_eq!(w.place_below(), Some(EntranceKind::RockCave));
        assert!(w.passage_walk_steps().is_some());
        w.apply(Command::SetMove(MoveIntent::new(0, full))).unwrap();
        let mut exited = false;
        for _ in 0..TICKS_PER_SECOND * 2 {
            if w.advance(TICK_MICROS)
                .iter()
                .any(|e| matches!(e, Event::FloorChanged { down: false, .. }))
            {
                exited = true;
                break;
            }
        }
        assert!(exited && w.place_below().is_none());
        walk(&mut w, Pos { x: mx, y: my + 700 });
        cross(&mut w);
        cross(&mut w);
        assert!(w.place_below().is_none());
        w.apply(Command::SetMove(MoveIntent::new(0, -full)))
            .unwrap();
        let mut reentered = false;
        for _ in 0..TICKS_PER_SECOND * 2 {
            if w.advance(TICK_MICROS)
                .iter()
                .any(|e| matches!(e, Event::FloorChanged { down: true, .. }))
            {
                reentered = true;
                break;
            }
        }
        assert!(reentered && w.place_below() == Some(EntranceKind::RockCave));
    }
}
