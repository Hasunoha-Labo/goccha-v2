//! End the writer process before loading its file. The reader has never
//! owned the writer's world, runtime entity handles or observation caches.
mod shipped;

use goccha_sim::explore::*;
use shipped::CONTENT;

fn definitions() -> Definitions<'static> {
    Definitions {
        content: Some(&CONTENT),
        ..Definitions::default()
    }
}

fn start() -> World {
    let mut w = World::seeded(
        7,
        &RegionInput::from_seed(7, SurfaceTuning::for_radius(64)),
        Some(&CONTENT),
    )
    .unwrap();
    for _ in 0..5 {
        w.advance(MAX_TICKS_PER_ADVANCE * TICK_MICROS);
    }
    let stone = &w.objects().items[0];
    w.apply(Command::MoveTo(stone.position)).unwrap();
    w.advance(TICK_MICROS + 123);
    w.apply(Command::PickUp(stone.observed_id)).unwrap();
    w
}

fn after_exit(test: &str, prepare: fn() -> World) -> Option<tempfile::TempDir> {
    const SLOT: &str = "GOCCHA_JOURNEY_TEST_DIR";
    if let Some(dir) = std::env::var_os(SLOT) {
        let slot = std::path::Path::new(&dir).join("journey");
        prepare().save_with(slot, definitions()).unwrap();
        return None;
    }
    let dir = tempfile::tempdir().unwrap();
    let status = std::process::Command::new(std::env::current_exe().unwrap())
        .env(SLOT, dir.path())
        .args(["--exact", test])
        .status()
        .unwrap();
    assert!(status.success());
    Some(dir)
}

#[test]
fn continue_after_writer_exits() {
    let Some(dir) = after_exit("continue_after_writer_exits", start) else {
        return;
    };
    let mut resumed = World::resume_with(dir.path().join("journey"), definitions()).unwrap();
    let mut uninterrupted = start();
    assert_eq!(resumed.objects().bag.items.len(), 1);
    for _ in 0..64 {
        assert_eq!(uninterrupted.observe(), resumed.observe());
        assert_eq!(uninterrupted.objects(), resumed.objects());
        assert_eq!(uninterrupted.land_since(0), resumed.land_since(0));
        let step = MAX_TICKS_PER_ADVANCE * TICK_MICROS;
        assert_eq!(uninterrupted.advance(step), resumed.advance(step));
    }
}

fn walk(w: &mut World, to: Pos) {
    w.apply(Command::MoveTo(to)).unwrap();
    for _ in 0..60 * TICKS_PER_SECOND {
        w.advance(TICK_MICROS);
        if w.observe().player.destination.is_none() {
            break;
        }
    }
    assert_eq!(w.observe().player.position, to);
}

fn underground() -> World {
    let input = RegionInput::from_seed(7, SurfaceTuning::STANDARD);
    let mut w = World::seeded(7, &input, Some(&CONTENT)).unwrap();
    w.apply(Command::PickUp(w.objects().items[0].observed_id))
        .unwrap();
    let light = w
        .observe()
        .entities
        .into_iter()
        .find(|e| e.kind == EntityKind::Landmark)
        .unwrap();
    w.apply(Command::MoveTo(light.position)).unwrap();
    for _ in 0..60 * TICKS_PER_SECOND {
        w.advance(TICK_MICROS);
        if let Some(gate) = w
            .observe()
            .entities
            .into_iter()
            .filter(|e| e.kind == EntityKind::DungeonEntrance && e.visible)
            .min_by_key(|e| e.cell.distance_squared(light.cell))
        {
            walk(&mut w, gate.position);
            break;
        }
    }
    w.apply(Command::UseStairs).unwrap();
    // Explore floor after floor from the landing using only observed walkable destinations.
    let mut visited = std::collections::BTreeSet::new();
    // The ring lies beside other goods.
    let ring = |w: &World| {
        let mut items = w.objects().items.into_iter();
        items.find(|i| i.visible && i.name == "銀の指輪")
    };
    while ring(&w).is_none() {
        if let Some(down) = w.stairs().iter().find(|s| s.leads == Leads::Down) {
            walk(&mut w, down.at);
            w.apply(Command::UseStairs).unwrap();
            visited.clear();
            continue;
        }
        let here = w.observe().player.cell;
        visited.insert(here);
        let next = w
            .land_since(0)
            .into_iter()
            .filter(|v| v.tile.walkable(v.corners) && !visited.contains(&v.cell))
            .max_by_key(|v| v.cell.distance_squared(here))
            .unwrap();
        walk(&mut w, next.cell.center());
    }
    let ring = ring(&w).unwrap();
    walk(&mut w, ring.position);
    w.apply(Command::PickUp(ring.observed_id)).unwrap();
    w.apply(Command::MoveTo(w.return_stair().unwrap())).unwrap();
    w.advance(TICK_MICROS + 17);
    assert!(w.observe().player.destination.is_some());
    w
}

fn compare(a: &World, b: &World) {
    assert_eq!(a.observe(), b.observe());
    assert_eq!(a.objects(), b.objects());
    assert_eq!(a.land_since(0), b.land_since(0));
    assert_eq!(a.area_size(), b.area_size());
    assert_eq!(a.return_stair(), b.return_stair());
    assert_eq!(a.stairs(), b.stairs());
    assert_eq!(a.place_below(), b.place_below());
    assert_eq!(a.query(Query::UseStairs), b.query(Query::UseStairs));
}

#[test]
fn resume_below_return_and_revisit_after_writer_exits() {
    let Some(dir) = after_exit(
        "resume_below_return_and_revisit_after_writer_exits",
        underground,
    ) else {
        return;
    };
    let slot = dir.path().join("journey");
    let mut a = underground();
    let mut b = World::resume_with(&slot, definitions()).unwrap();
    compare(&a, &b);
    let near_ring = a.observe().player.position;
    let bag = a.objects().bag;
    let def_weight = |id: &str| {
        CONTENT
            .items()
            .iter()
            .find(|i| i.id.as_str() == id)
            .unwrap()
            .base_weight_grams
            .get()
    };
    let expected_g = def_weight("stone_chunk") + def_weight("silver_ring");
    let row_sum: u32 = bag.items.iter().map(|i| i.weight_g).sum();
    assert_eq!(
        (bag.items.len(), bag.weight_g, row_sum),
        (2, expected_g, expected_g)
    );
    let landing = a.return_stair().unwrap();
    let origin = Cell::new(0, 0);
    assert_eq!(
        a.terrain(origin, a.area_size()),
        b.terrain(origin, b.area_size())
    );
    for _ in 0..60 * TICKS_PER_SECOND {
        assert_eq!(a.advance(TICK_MICROS), b.advance(TICK_MICROS));
        compare(&a, &b);
        if a.observe().player.destination.is_none() {
            break;
        }
    }
    assert_eq!(a.observe().player.position, landing);
    let below = a.land_since(0);
    for w in [&mut a, &mut b] {
        w.apply(Command::UseStairs).unwrap();
        assert_ne!(w.land_since(0), below);
        assert_eq!(w.objects().bag, bag);
    }
    compare(&a, &b);
    b.save_with(&slot, definitions()).unwrap();
    b = World::resume_with(&slot, definitions()).unwrap();
    compare(&a, &b);
    for w in [&mut a, &mut b] {
        w.apply(Command::UseStairs).unwrap();
        assert_eq!(w.land_since(0), below);
        assert_eq!(w.objects().bag, bag);
        walk(w, near_ring);
        let left = w.objects().items;
        assert!(!left.is_empty() && left.iter().all(|i| i.name != "銀の指輪"));
    }
    compare(&a, &b);
}
