use super::support::{
    Lcg, SEED, advance_ticks, all_cells, build, build_owned, random_rows, rebuild,
};
use crate::explore::items::shipped::CONTENT;
use crate::explore::knowledge::Knowledge;
use crate::explore::*;

fn check_rectangle(area: &Area, t: &Terrain, origin: Cell, size: Cell) {
    assert_eq!((t.origin, t.size), (origin, size));
    let (w, h) = (size.x as usize, size.y as usize);
    assert_eq!(t.heights.len(), (w + 1) * (h + 1));
    assert_eq!(t.ground.len(), w * h);
    assert_eq!(t.natural.len(), w * h);
    for i in 0..w * h {
        let c = Cell::new(origin.x + (i % w) as i32, origin.y + (i / w) as i32);
        let tile = area.tile(c).unwrap();
        assert_eq!(Terrain::GROUNDS[t.ground[i] as usize], tile.ground, "{c:?}");
        let natural = if tile.feature == Some(Feature::Tree) {
            1
        } else {
            0
        };
        assert_eq!(t.natural[i], natural, "{c:?}");
        let j = i + i / w;
        let corners = Corners {
            nw: t.heights[j],
            ne: t.heights[j + 1],
            sw: t.heights[j + w + 1],
            se: t.heights[j + w + 2],
        };
        assert_eq!(Some(corners), area.corners(c), "{c:?}");
    }
}

#[test]
fn terrain_tiles_cover_every_cell_and_shared_corner() {
    for mut world in [
        World::new(fixture::frontier(), SEED),
        World::seeded(SEED, &RegionInput::default(), Some(CONTENT.shopkeeper())).unwrap(),
    ] {
        let area = world.area_mut().clone();
        let size = Cell::new(area.width(), area.height());
        assert_eq!(world.area_size(), size);
        let mut count = 0;
        for y in (0..size.y).step_by(31) {
            for x in (0..size.x).step_by(43) {
                let origin = Cell::new(x, y);
                let t = world.terrain(origin, Cell::new(43, 31)).unwrap();
                let clipped = Cell::new(43.min(size.x - x), 31.min(size.y - y));
                check_rectangle(&area, &t, origin, clipped);
                count += t.ground.len();
            }
        }
        assert_eq!(count, (size.x * size.y) as usize);
        println!("terrain seed={SEED} {size:?} cells={count}");
        let t = world.terrain(Cell::new(-2, -3), Cell::new(16, 12)).unwrap();
        check_rectangle(&area, &t, Cell::new(0, 0), Cell::new(14, 9));
    }
}

#[test]
fn generated_regions_expose_each_ground_and_tree_they_grew() {
    // Issue #20, S1-seeded-coverage: the empty input above grows grass
    // alone. Regions from a seed have more for the public terrain to carry.
    let mut grounds = std::collections::BTreeSet::new();
    let (mut trees, mut grown, mut cells) = (0, 0, 0);
    for seed in [1, SEED, 42] {
        let input = RegionInput::from_seed(seed, SurfaceTuning::for_radius(64));
        let mut world = World::seeded(seed, &input, Some(CONTENT.shopkeeper())).unwrap();
        let area = world.area_mut().clone();
        let size = world.area_size();
        for y in (0..size.y).step_by(31) {
            for x in (0..size.x).step_by(43) {
                let origin = Cell::new(x, y);
                let t = world.terrain(origin, Cell::new(43, 31)).unwrap();
                let clipped = Cell::new(43.min(size.x - x), 31.min(size.y - y));
                check_rectangle(&area, &t, origin, clipped);
                grounds.extend(t.ground.iter().copied());
                trees += t.natural.iter().filter(|&&n| n == 1).count();
                cells += t.ground.len();
            }
        }
        // Independent of terrain(): the trees the area itself holds.
        grown += all_cells(&area)
            .filter(|&c| area.tile(c).unwrap().feature == Some(Feature::Tree))
            .count();
    }
    println!("terrain generated cells={cells} grounds={grounds:?} trees={trees}");
    assert_eq!(trees, grown);
    assert!(grounds.len() >= 2 && trees > 0);
}

#[test]
fn only_trees_distinguish_terrain_from_bare_ground() {
    // All six features begin beyond even the landmark's sight radius.
    let row = format!("S{}HFoLET", ".".repeat(FAR_SIGHT_RADIUS as usize));
    let area = build(&[&row]);
    let mut bare = rebuild(&area, area.start(), vec![]);
    for c in all_cells(&area) {
        bare.set_tile(
            c,
            Tile {
                feature: None,
                ..area.tile(c).unwrap()
            },
        );
    }
    let origin = Cell::new(0, 0);
    let mut world = World::new(area, SEED);
    let size = world.area_size();
    let before = world.observe();
    let land = world.land_since(0);
    assert!(land.iter().all(|l| l.tile.feature.is_none()));
    assert!(before.entities.is_empty());
    let t = world.terrain(origin, size).unwrap();
    assert_eq!(world.observe(), before);
    assert_eq!(world.land_since(0), land);
    let mut expected = World::new(bare, SEED).terrain(origin, size).unwrap();
    assert!(expected.natural.iter().all(|&n| n == 0));
    *expected.natural.last_mut().unwrap() = 1;
    assert_eq!(t, expected);

    world
        .apply(Command::SetMove(MoveIntent::new(1000, 0)))
        .unwrap();
    advance_ticks(&mut world, TICKS_PER_SECOND);
    let after = world.observe();
    assert!(after.tick > before.tick);
    assert_ne!(after.player.cell, before.player.cell);
    assert!(after.land_revision > before.land_revision);
    assert_eq!(world.terrain(origin, size).unwrap(), t);
}

#[test]
fn terrain_rejects_invalid_sizes_before_clipping_and_handles_extreme_origins() {
    let w = World::new(fixture::frontier(), SEED);
    let zero = Cell::new(0, 0);
    let max = Cell::new(128, 128);
    assert_eq!(w.terrain(zero, max).unwrap().size, w.area_size());
    assert_eq!(
        w.terrain(Cell::new(-127, -127), max),
        w.terrain(zero, Cell::new(1, 1))
    );
    for n in [i32::MIN, -1, 0, 129, i32::MAX] {
        for size in [Cell::new(n, 1), Cell::new(1, n)] {
            assert_eq!(w.terrain(zero, size), None, "{size:?}");
        }
    }
    for n in [
        i32::MIN,
        i32::MIN + 1,
        -128,
        100_000,
        i32::MAX - 1,
        i32::MAX,
    ] {
        for origin in [Cell::new(n, 0), Cell::new(0, n)] {
            assert_eq!(w.terrain(origin, max), None, "{origin:?}");
        }
    }
}

/// What underground terrain may say: the remembered land and nothing else.
/// A corner no remembered tile touches and a tile nobody saw say nothing.
fn from_memory(land: &[LandView], size: Cell) -> Terrain {
    let (w, h) = (size.x as usize, size.y as usize);
    let mut t = Terrain {
        origin: Cell::new(0, 0),
        size,
        heights: vec![0; (w + 1) * (h + 1)],
        ground: vec![Terrain::UNKNOWN; w * h],
        natural: vec![0; w * h],
    };
    for l in land {
        let (x, y) = (l.cell.x as usize, l.cell.y as usize);
        let i = y * w + x;
        let known = Terrain::GROUNDS.iter().position(|&g| g == l.tile.ground);
        t.ground[i] = known.unwrap() as u8;
        t.natural[i] = u8::from(l.tile.feature == Some(Feature::Tree));
        let j = y * (w + 1) + x;
        t.heights[j] = l.corners.nw;
        t.heights[j + 1] = l.corners.ne;
        t.heights[j + w + 1] = l.corners.sw;
        t.heights[j + w + 2] = l.corners.se;
    }
    t
}

/// The part of `t` a request for `origin` and `size` has to answer with.
fn cut(t: &Terrain, origin: Cell, size: Cell) -> Terrain {
    let rows = |values: &[u8], stride: i32, w: i32, h: i32| -> Vec<u8> {
        (origin.y..origin.y + h)
            .flat_map(|y| (origin.x..origin.x + w).map(move |x| (y * stride + x) as usize))
            .map(|i| values[i])
            .collect()
    };
    Terrain {
        origin,
        size,
        heights: rows(&t.heights, t.size.x + 1, size.x + 1, size.y + 1),
        ground: rows(&t.ground, t.size.x, size.x, size.y),
        natural: rows(&t.natural, t.size.x, size.x, size.y),
    }
}

/// Terrain below ground equals what the remembered land alone gives, asked
/// for whole or in pieces whose edges cut through it. Returns it.
fn check_memory(w: &World) -> Terrain {
    let (origin, size) = (Cell::new(0, 0), w.area_size());
    let expected = from_memory(&w.land_since(0), size);
    assert_eq!(w.terrain(origin, size).unwrap(), expected);
    let piece = Cell::new(5, 4);
    for y in (0..size.y - piece.y).step_by(3) {
        for x in (0..size.x - piece.x).step_by(3) {
            let at = Cell::new(x, y);
            assert_eq!(w.terrain(at, piece).unwrap(), cut(&expected, at, piece));
        }
    }
    expected
}

fn unknown(t: &Terrain) -> usize {
    t.ground.iter().filter(|&&g| g == Terrain::UNKNOWN).count()
}

/// Every cell known in `before` reads the same in `after`.
fn keeps(before: &Terrain, after: &Terrain) {
    for (i, &g) in before.ground.iter().enumerate() {
        if g != Terrain::UNKNOWN {
            assert_eq!((after.ground[i], after.natural[i]), (g, before.natural[i]));
        }
    }
}

#[test]
fn underground_terrain_is_the_remembered_land_and_stays_remembered() {
    let gate = Cell::new(6, 5);
    let id = EntityId(42);
    let grass = Tile {
        ground: Ground::Grass,
        feature: None,
    };
    let place = Place {
        id,
        kind: EntityKind::DungeonEntrance,
        position: gate.center(),
    };
    let surface = Area::new(12, 10, vec![grass; 120], vec![0; 143], vec![place], gate)
        .unwrap()
        .with_roles([(id, SiteRole::Entrance(EntranceKind::Crypt))].into());
    let mut w = World::new(surface, SEED);
    let above = w.terrain(Cell::new(0, 0), w.area_size()).unwrap();
    assert_eq!(unknown(&above), 0);

    w.apply(Command::UseStairs).unwrap();
    let first = check_memory(&w);
    let mut seen = first.clone();
    assert!(unknown(&first) > 0, "the landing overlooks the whole floor");
    // Walk to whatever remembered floor borders land not yet seen, until
    // none does. Corners between seen and unseen tiles change on the way.
    for _ in 0..200 {
        let land = w.land_since(0);
        let edge = land.iter().find(|l| {
            l.tile.walkable(l.corners)
                && [(1, 0), (0, 1), (-1, 0), (0, -1)].iter().any(|(dx, dy)| {
                    let side = Cell::new(l.cell.x + dx, l.cell.y + dy);
                    land.iter().all(|l| l.cell != side)
                })
        });
        let Some(edge) = edge else { break };
        let order = w.apply(Command::MoveTo(edge.cell.center()));
        assert_eq!(order, Ok(()), "{:?}", edge.cell);
        let before = w.land_since(0).len();
        for _ in 0..TICKS_PER_SECOND * 60 {
            let revision = w.observe().land_revision;
            w.advance(TICK_MICROS);
            if w.observe().land_revision != revision {
                let now = check_memory(&w);
                keeps(&seen, &now);
                seen = now;
            }
            if w.observe().player.destination.is_none() || w.land_since(0).len() > before {
                break;
            }
        }
    }
    assert!(unknown(&seen) < unknown(&first));
    assert!(w.land_since(0).iter().any(|l| !l.visible));

    let w = w.save_state().rebuild().expect("underground");
    assert_eq!(check_memory(&w), seen);
    let mut w = w;
    w.apply(Command::MoveTo(w.return_stair().unwrap())).unwrap();
    advance_ticks(&mut w, TICKS_PER_SECOND * 60);
    seen = check_memory(&w);
    w.apply(Command::UseStairs).unwrap();
    assert_eq!(w.terrain(Cell::new(0, 0), w.area_size()).unwrap(), above);
    w.apply(Command::UseStairs).unwrap();
    assert_eq!(check_memory(&w), seen);
}

#[test]
fn worlds_that_differ_only_in_unseen_land_give_the_same_remembered_terrain() {
    let mut rng = Lcg(11);
    let (mut hidden, mut heights) = (0, 0);
    for _ in 0..20 {
        let rows = random_rows(&mut rng, 40, 34);
        let one = build_owned(&rows);
        let size = Cell::new(one.width(), one.height());
        let look = |area: &Area| {
            let mut knowledge = Knowledge::new(area, SurfaceTuning::STANDARD);
            knowledge.perceive(area, area.start(), 0);
            knowledge
        };
        let memory = look(&one);
        let seen = |x, y| memory.known(&one, Cell::new(x, y));
        // Rock where there was none, open ground where there was rock, and
        // other heights wherever nothing seen has that corner.
        let tiles = all_cells(&one)
            .map(|c| match one.tile(c).unwrap() {
                tile if seen(c.x, c.y) => tile,
                tile if tile.ground == Ground::Rock => Tile {
                    ground: Ground::Stone,
                    feature: Some(Feature::Tree),
                },
                _ => Tile {
                    ground: Ground::Rock,
                    feature: None,
                },
            })
            .collect();
        let all = Cell::new(0, 0);
        let truth = one.terrain(all, size).unwrap();
        let corners = (0..=size.y).flat_map(|y| (0..=size.x).map(move |x| (x, y)));
        let moved = corners
            .zip(&truth.heights)
            .map(|((x, y), &h)| {
                let touches = [(x, y), (x - 1, y), (x, y - 1), (x - 1, y - 1)];
                let fixed = touches.into_iter().any(|(x, y)| seen(x, y));
                heights += usize::from(!fixed && h != 0);
                if fixed { h } else { MAX_HEIGHT_STEPS - h }
            })
            .collect();
        let other = Area::new(size.x, size.y, tiles, moved, vec![], one.start()).unwrap();
        let again = look(&other);
        assert_eq!(memory.land_since(0), again.land_since(0));
        assert_ne!(truth, other.terrain(all, size).unwrap());
        hidden += all_cells(&one).filter(|c| !seen(c.x, c.y)).count();
        for (origin, size) in [(all, size), (Cell::new(3, 2), Cell::new(7, 9))] {
            let a = one.terrain(origin, size).unwrap();
            let b = other.terrain(origin, size).unwrap();
            assert_eq!(
                a.remembered(|c| memory.known(&one, c)),
                b.remembered(|c| again.known(&other, c))
            );
        }
    }
    assert!(hidden > 0 && heights > 0);
    println!("unseen tiles {hidden}, corners with an unseen height {heights}");
}
