//! Compare the regional optimizations with the full scans from d841dc7.
//! Generate small enough fields to run the slow references in debug builds.
use super::super::*;
use super::support::*;
use std::collections::VecDeque;

mod perception;

const SHAPES: [(usize, usize); 8] = [
    (1, 27),
    (29, 1),
    (2, 23),
    (31, 2),
    (11, 13),
    (27, 21),
    (43, 36),
    (81, 49),
];
const SEEDS: [u64; 3] = [7, 0x5eed, 0xbadcafe];

/// Keep the north and west edges open for repeatable out-and-back walks.
fn field(seed: u64, width: usize, height: usize) -> Area {
    let mut rng = Lcg(seed);
    let mut rows = random_rows(&mut rng, width, height);
    for (y, row) in rows.iter_mut().enumerate() {
        if y == 0 {
            *row = format!("S{}", ".".repeat(width - 1));
        } else {
            row.replace_range(..1, ".");
        }
    }
    if width >= 6 && height >= 6 {
        // A visible but isolated exact destination tests rejection.
        for (row, patch) in rows[1..6]
            .iter_mut()
            .zip([".....", "..F..", ".F.F.", "..F..", "....."])
        {
            row.replace_range(1..6, patch);
        }
        rows[height - 1].replace_range(width - 1.., "L");
    }
    let area = build_owned(&rows);
    let places = (0..12)
        .map(|id| Place {
            id: EntityId(id),
            kind: EntityKind::DungeonEntrance,
            position: Cell::new(
                rng.below(width as u64) as i32,
                rng.below(height as u64) as i32,
            )
            .center(),
        })
        .collect();
    rebuild(&area, area.start(), places)
}

/// Old bounding-box sweep. Share only the unchanged exact overlap predicate.
fn unclipped(clear: impl Fn(Cell) -> bool, r: i32, a: Pos, b: Pos) -> bool {
    let low = Pos {
        x: a.x.min(b.x) - r,
        y: a.y.min(b.y) - r,
    }
    .cell();
    let high = Pos {
        x: a.x.max(b.x) + r,
        y: a.y.max(b.y) + r,
    }
    .cell();
    (low.y..=high.y).all(|y| {
        (low.x..=high.x).all(|x| {
            let c = Cell::new(x, y);
            clear(c) || !travel::sweep_touches(r, a, b, c)
        })
    })
}

/// Only the client memory and area dimensions enter the old full-field BFS.
/// No projection, sparse rows, pre-ranked stops or knowledge of hidden land.
fn full_plan(area: &Area, memory: &Known, here: Pos, click: Pos) -> Option<(Pos, Vec<Cell>)> {
    let open = |c| memory.walkable(area, c);
    let known = |c| memory.land.contains_key(&c);
    let exact = area.contains(click.cell())
        && (!known(click.cell()) || disc_fits(open, BODY_RADIUS_UNITS + 4, click));
    let rank = |cell: Cell| {
        let p = cell.center();
        let dx = i128::from(click.x) - i128::from(p.x);
        let dy = i128::from(click.y) - i128::from(p.y);
        (dx * dx + dy * dy, cell.y, cell.x)
    };
    let from = here.cell();
    let index = |c: Cell| (c.y * area.width() + c.x) as usize;
    let mut previous = vec![None; (area.width() * area.height()) as usize];
    previous[index(from)] = Some(from);
    let mut queue = VecDeque::from([from]);
    let mut best = None;
    while let Some(c) = queue.pop_front() {
        if exact && c == click.cell() {
            best = Some(c);
            break;
        }
        if !exact && known(c) && best.is_none_or(|old| rank(c) < rank(old)) {
            best = Some(c);
        }
        for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
            let next = Cell::new(c.x + dx, c.y + dy);
            if area.contains(next) && previous[index(next)].is_none() && open(next) {
                previous[index(next)] = Some(c);
                queue.push_back(next);
            }
        }
    }
    let mut c = best?;
    let goal = if exact { click } else { c.center() };
    if unclipped(open, BODY_RADIUS_UNITS + 4, here, goal) {
        return Some((goal, Vec::new()));
    }
    let mut cells = vec![c];
    while c != from {
        c = previous[index(c)].unwrap();
        cells.push(c);
    }
    cells.reverse();
    Some((goal, cells))
}

fn compare_order(w: &mut World, area: &Area, click: Pos) {
    let mut memory = Known::default();
    memory.merge(&w.land_since(0));
    let before = w.observe();
    let expected = full_plan(area, &memory, before.player.position, click);
    let label = format!(
        "seed={} {}x{} from {:?} to {click:?}",
        w.seed(),
        area.width(),
        area.height(),
        before.player.position
    );
    let answer = w.apply(Command::MoveTo(click));
    if let Some((goal, cells)) = expected {
        assert_eq!(answer, Ok(()), "{label}");
        assert_eq!(w.observe().player.destination, Some(goal), "{label}");
        assert_eq!(w.planned_cells(), cells, "{label}");
    } else {
        assert_eq!(answer, Err(Rejected::Unreachable), "{label}");
        assert_eq!(w.observe(), before, "{label}");
    }
}

#[test]
fn orders_match_full_bfs_before_and_after_walking() {
    let mut counts = [0; 3];
    for seed in SEEDS {
        for (width, height) in SHAPES {
            let area = field(seed, width, height);
            let mut w = World::new(area.clone(), seed);
            let mut rng = Lcg(seed);
            let (x, y) = (area.width() - 1, area.height() - 1);
            let start = area.start();
            for point in [start, Cell::new(x.min(20), 0), Cell::new(0, y.min(17))] {
                walk(&mut w, &[start, point], 1800);
                let land = w.land_since(0);
                let edge = land.iter().map(|l| l.cell.x).max().unwrap();
                for i in 0..12 {
                    let click = match i {
                        0 => point.center(),
                        1 => Cell::new(edge + 1, point.y).center(),
                        2 => Cell::new(x, y).center(),
                        3 => Pos {
                            x: i32::MIN,
                            y: i32::MAX,
                        },
                        4 => Pos { x: 0, y: 0 },
                        5 => Cell::new(3, 3).center(),
                        _ => Pos {
                            x: rng.below(width as u64 * UNITS_PER_TILE as u64) as i32,
                            y: rng.below(height as u64 * UNITS_PER_TILE as u64) as i32,
                        },
                    };
                    w.apply(Command::Stop).unwrap();
                    compare_order(&mut w, &area, click);
                    match w.observe().player.destination {
                        None => counts[0] += 1,
                        Some(p) if p == click => counts[1] += 1,
                        Some(_) => counts[2] += 1,
                    }
                }
                w.apply(Command::Stop).unwrap();
            }
        }
    }
    println!("full BFS: rejected/exact/replaced {counts:?}");
    assert!(counts.iter().all(|&n| n > 0));
}

#[test]
fn beyond_the_ring_horizontal_steps_still_win_ties() {
    for flip in [false, true] {
        let mut rows = vec![".".repeat(41); 29];
        let x = if flip { 28 } else { 12 };
        rows[12].replace_range(x..x + 1, "S");
        let wall = if flip { 27 } else { 13 };
        rows[12].replace_range(wall..wall + 1, "F");
        let area = build_owned(&rows);
        let mut w = World::new(area.clone(), SEED);
        for y in [6, 18, 27] {
            compare_order(
                &mut w,
                &area,
                Cell::new(if flip { 0 } else { 40 }, y).center(),
            );
            assert!(!w.planned_cells().is_empty());
        }
    }
}

#[test]
fn detours_can_use_the_unknown_north_or_west_ring() {
    // The rock hides the only tile eight steps north. Together with the
    // fence it closes the remembered box right up to the southern edge.
    let mut rows = vec![".......".to_owned(); 14];
    rows[6] = "..RF...".into();
    rows[7..13].fill("...F...".into());
    rows[13] = "..SF...".into();
    for transpose in [false, true] {
        let c = |x, y| {
            if transpose {
                Cell::new(y, x)
            } else {
                Cell::new(x, y)
            }
        };
        let area = if transpose {
            build_owned(
                &(0..7)
                    .map(|i| rows.iter().map(|s| s.as_bytes()[i] as char).collect())
                    .collect::<Vec<_>>(),
            )
        } else {
            build_owned(&rows)
        };
        let mut w = World::new(area.clone(), SEED);
        assert!(!w.land_since(0).iter().any(|l| l.cell == c(3, 5)));
        for target in [c(4, 13), c(5, 13)] {
            compare_order(&mut w, &area, target.center());
            assert!(w.planned_cells().contains(&c(3, 5)));
        }
    }
}

#[test]
fn sparse_search_skips_the_unreachable_best_stop() {
    let area = build(&[
        "..F...................................",
        "S.F.F................................L",
        "..F...................................",
    ]);
    let mut w = World::new(area.clone(), SEED);
    // A distant silhouette makes the memory sparse. All the nearest
    // centres lie beyond a continuous transparent fence.
    compare_order(&mut w, &area, Cell::new(4, 1).center());
    assert_eq!(
        w.observe().player.destination,
        Some(Cell::new(1, 1).center())
    );
}

#[test]
fn row_clipping_matches_unclipped_sweeps() {
    let mut outcomes = [0; 2];
    for seed in SEEDS {
        let mut rng = Lcg(seed);
        for _ in 0..256 {
            let mut point = || Pos {
                x: rng.below(64 * UNITS_PER_TILE as u64) as i32,
                y: rng.below(48 * UNITS_PER_TILE as u64) as i32,
            };
            let (a, b) = (point(), point());
            let obstacle = Cell::new(
                (a.x + b.x) / (2 * UNITS_PER_TILE),
                (a.y + b.y) / (2 * UNITS_PER_TILE),
            );
            for dx in [-1, 0, 1] {
                let open = |c: Cell| c != Cell::new(obstacle.x + dx, obstacle.y);
                for r in [BODY_RADIUS_UNITS, BODY_RADIUS_UNITS + 4] {
                    let expected = unclipped(open, r, a, b);
                    assert_eq!(
                        travel::sweep_clear(open, r, a, b),
                        expected,
                        "seed={seed} {a:?} {b:?} {dx} {r}"
                    );
                    outcomes[usize::from(expected)] += 1;
                }
            }
        }
    }
    println!("unclipped sweeps: blocked/clear {outcomes:?}");
    assert!(outcomes.iter().all(|&n| n > 0));
}

#[test]
fn sparse_replan_matches_full_bfs_with_or_without_a_clear_horizontal_leg() {
    for obstructed in [false, true] {
        let mut rows = vec![".".repeat(80); 80];
        rows[79].replace_range(79..80, "S");
        rows[9].replace_range(9..10, "~");
        if obstructed {
            rows[4].replace_range(11..12, "~");
        }
        let area = build_owned(&rows);
        let mut w = World::new(area.clone(), SEED).at_once();
        for y in [79, 0] {
            let goal = Cell::new(0, y).center();
            w.apply(Command::MoveTo(goal)).unwrap();
            for _ in 0..150 {
                w.advance(16 * TICK_MICROS);
                if w.observe().player.destination.is_none() {
                    break;
                }
            }
            assert_eq!(w.observe().player.position, goal);
        }
        let click = Cell::new(90, 90).center();
        w.apply(Command::MoveTo(click)).unwrap();
        assert!(w.planned_cells().is_empty());
        let plans = w.plans;
        for _ in 0..132 {
            w.advance(TICK_MICROS);
        }
        assert_eq!(w.plans, plans + 1);
        let mut memory = Known::default();
        memory.merge(&w.land_since(0));
        let player = w.observe().player;
        assert_eq!(player.cell, Cell::new(4, 4));
        let (goal, cells) = full_plan(&area, &memory, player.position, click).unwrap();
        assert_eq!(player.destination, Some(goal));
        assert_eq!(w.planned_cells(), cells);
        assert_eq!(cells.contains(&Cell::new(11, 4)), !obstructed);
    }
}

#[test]
fn a_long_detour_to_a_near_goal_keeps_the_full_bfs_tie_break() {
    // The fence ends are equally far away. Reach the goal after the
    // layout switch and trace back across it, with a nonzero box origin.
    let mut rows = vec![".".repeat(96); 96];
    rows[40].replace_range(38..39, "S");
    for row in &mut rows[20..=60] {
        row.replace_range(40..41, "F");
    }
    let area = build_owned(&rows);
    let mut w = World::new(area.clone(), SEED).at_once();
    walk(
        &mut w,
        &[Cell::new(38, 20), Cell::new(38, 60), area.start()],
        2500,
    );
    compare_order(&mut w, &area, Cell::new(42, 40).center());
    assert!(w.planned_cells().contains(&Cell::new(40, 61)));
}
