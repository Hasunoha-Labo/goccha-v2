//! Dense, row-major reference memory. Recompute sight independently and scan
//! all tiles and places, without the spatial or revision indexes.
use super::*;
use std::collections::BTreeMap;

#[derive(Default)]
struct Reference {
    tiles: Vec<Option<LandView>>,
    changed_at: Vec<u64>,
    revision: u64,
    entities: BTreeMap<EntityId, EntityView>,
}

impl Reference {
    fn perceive(&mut self, area: &Area, eye: Cell, tick: u64) {
        let detail = seen_in_detail(area, eye);
        let tall = silhouettes(area, eye);
        let size = (area.width() * area.height()) as usize;
        self.tiles.resize(size, None);
        self.changed_at.resize(size, 0);
        let next = self.revision + 1;
        for (i, cell) in all_cells(area).enumerate() {
            let old = self.tiles[i];
            let now = if detail.contains(&cell) || tall.contains(&cell) {
                Some(LandView {
                    cell,
                    tile: area.tile(cell).unwrap(),
                    corners: area.corners(cell).unwrap(),
                    visible: true,
                })
            } else {
                old.map(|l| LandView {
                    visible: false,
                    ..l
                })
            };
            if now != old {
                self.tiles[i] = now;
                self.changed_at[i] = next;
                self.revision = next;
            }
        }
        for place in area.places() {
            let cell = place.position.cell();
            if detail.contains(&cell)
                || (place.kind == EntityKind::Landmark && tall.contains(&cell))
            {
                self.entities.insert(
                    place.id,
                    EntityView {
                        detail: None,
                        id: place.id,
                        kind: place.kind,
                        cell,
                        position: place.position,
                        visible: true,
                        last_seen_tick: tick,
                    },
                );
            } else if let Some(entry) = self.entities.get_mut(&place.id) {
                // Between eye changes the last visible tick is the one
                // immediately before crossing the boundary.
                if entry.visible {
                    entry.last_seen_tick = tick - 1;
                }
                entry.visible = false;
            }
        }
    }

    fn land_since(&self, since: u64) -> Vec<LandView> {
        self.tiles
            .iter()
            .zip(&self.changed_at)
            .filter(|&(_, &rev)| rev > since)
            .filter_map(|(&tile, _)| tile)
            .collect()
    }

    fn compare(&mut self, area: &Area, w: &World) -> usize {
        let o = w.observe();
        self.perceive(area, o.player.cell, o.tick);
        let context = format!(
            "seed={} {}x{} tick={}",
            w.seed(),
            area.width(),
            area.height(),
            o.tick
        );
        assert_eq!(o.land_revision, self.revision, "{context}");
        assert_eq!(
            o.entities,
            self.entities.values().copied().collect::<Vec<_>>(),
            "{context}"
        );
        for since in 0..=self.revision + 1 {
            assert_eq!(
                w.land_since(since),
                self.land_since(since),
                "{context} since={since}"
            );
        }
        self.revision as usize + 2
    }
}

#[test]
fn every_revision_matches_the_dense_scan_on_return_walks() {
    let mut comparisons = 0;
    for seed in SEEDS {
        for (width, height) in SHAPES {
            let area = field(seed, width, height);
            let mut w = World::new(area.clone(), seed);
            let mut reference = Reference::default();
            comparisons += reference.compare(&area, &w);
            let (dx, dy) = if width >= height {
                (FULL, 0)
            } else {
                (0, FULL)
            };
            for sign in [1, -1] {
                w.apply(Command::SetMove(MoveIntent::new(dx * sign, dy * sign)))
                    .unwrap();
                for _ in 0..ticks_to_walk(10 * i64::from(UNITS_PER_TILE)) {
                    let before = w.observe().player.cell;
                    w.advance(TICK_MICROS);
                    if w.observe().player.cell != before {
                        comparisons += reference.compare(&area, &w);
                    }
                }
                let home = w
                    .land_since(0)
                    .into_iter()
                    .find(|l| l.cell == area.start())
                    .unwrap();
                assert_eq!(home.visible, sign < 0, "seed={seed} {width}x{height}");
            }
            assert_eq!(w.observe().player.cell, area.start());
        }
    }
    println!("ordered land comparisons {comparisons}");
}

fn shared_places(c: Cell) -> Vec<Place> {
    [
        EntityKind::Landmark,
        EntityKind::DungeonEntrance,
        EntityKind::Landmark,
    ]
    .into_iter()
    .enumerate()
    .map(|(i, kind)| Place {
        id: EntityId(7 - i as u32),
        kind,
        position: c.center(),
    })
    .collect()
}

#[test]
fn edge_landmarks_match_an_unfiltered_scan() {
    let r = FAR_SIGHT_RADIUS;
    for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
        for distance in [r - 1, r, r + 1] {
            let side = r + 3;
            let landmark = Cell::new(
                if dx < 0 { side - 1 } else { 0 },
                if dy < 0 { side - 1 } else { 0 },
            );
            let eye = Cell::new(landmark.x + dx * distance, landmark.y + dy * distance);
            let mut rows = vec![".".repeat(side as usize); side as usize];
            for (cell, symbol) in [(eye, "S"), (landmark, "L")] {
                rows[cell.y as usize].replace_range(cell.x as usize..cell.x as usize + 1, symbol);
            }
            let area = rebuild(&build_owned(&rows), eye, shared_places(landmark));
            let w = World::new(area.clone(), SEED);
            Reference::default().compare(&area, &w);
            assert_eq!(
                w.observe().entities.len(),
                if distance <= r { 2 } else { 0 }
            );
        }
    }
}

#[test]
fn standing_still_refreshes_every_visible_place_on_the_same_cell() {
    let cell = Cell::new(1, 0);
    let area = rebuild(&build(&["S."]), Cell::new(0, 0), shared_places(cell));
    let mut w = World::new(area.clone(), SEED);
    let mut reference = Reference::default();
    for tick in 0..=3 {
        if tick > 0 {
            w.advance(TICK_MICROS);
        }
        reference.compare(&area, &w);
        let o = w.observe();
        assert_eq!(o.entities.len(), 3);
        assert!(o.entities.iter().all(|e| e.last_seen_tick == tick));
    }
}

#[test]
fn editing_visible_ground_invalidates_stationary_sight() {
    let mut w = World::new(build(&["S.E"]), SEED);
    let cell = Cell::new(1, 0);
    assert!(w.observe().entities[0].visible);
    for ground in [Ground::Rock, Ground::Grass] {
        let rev = w.observe().land_revision;
        w.area_mut().set_tile(
            cell,
            Tile {
                ground,
                feature: None,
            },
        );
        w.advance(TICK_MICROS);
        assert_eq!(w.observe().player.cell, Cell::new(0, 0));
        let delta = w.land_since(rev);
        assert_eq!(delta.len(), 2);
        assert_eq!(delta[0].tile.ground, ground);
        assert_eq!(delta[1].visible, ground == Ground::Grass);
        assert_eq!(w.observe().entities[0].visible, ground == Ground::Grass);
    }
}

#[test]
fn full_block_with_mixed_revisions_matches_the_dense_scan() {
    // The landmark is the first observation in the second block of row 1.
    // It stays visible while ordinary cells leave and re-enter sight.
    let mut rows = vec![".".repeat(128); 2];
    rows[0].replace_range(50..51, "S");
    rows[1].replace_range(119..120, "L");
    let area = build_owned(&rows);
    let mut w = World::new(area.clone(), SEED);
    let mut reference = Reference::default();
    reference.perceive(&area, area.start(), 0);
    let block = 128 + 64..128 + 128;
    assert!(reference.tiles[block.clone()].iter().all(Option::is_none));
    let mut first = None;
    for x in [127, 80] {
        let goal = Cell::new(x, 0);
        w.apply(Command::MoveTo(goal.center())).unwrap();
        for _ in 0..3000 {
            let before = w.observe().player.cell;
            w.advance(TICK_MICROS);
            let o = w.observe();
            if before != o.player.cell {
                reference.perceive(&area, o.player.cell, o.tick);
                if reference.tiles[block.clone()].iter().any(Option::is_some) {
                    first.get_or_insert(reference.revision);
                }
            }
            if o.player.destination.is_none() {
                break;
            }
        }
        assert_eq!(w.observe().player.position, goal.center());
    }
    let first = first.unwrap();
    assert!(reference.tiles[block.clone()].iter().all(Option::is_some));
    let revisions = &reference.changed_at[block];
    assert!(revisions.contains(&first));
    assert!(revisions.iter().any(|&r| r > first + 1));
    // compare includes first - 1, first and first + 1, in row order.
    reference.compare(&area, &w);
}
