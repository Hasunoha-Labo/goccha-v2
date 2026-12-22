//! cargo run --release --locked -p goccha-sim --example region_bench -- 7
//! Copy just this file into crates/sim/examples on the comparison revision.
//! Optionally append small, crossed, medium, sparse, half, full, maze or wide.
//! Timings exclude setup (including untimed clones), validation and destruction of returned values.
//! same13 and travel80 are batch totals. Individual samples near the
//! clock resolution include timing overhead and should be read as estimates.
use goccha_sim::explore::*;
use std::{collections::BTreeMap, hint::black_box, time::Instant};

#[cfg(target_os = "macos")]
fn cpu_ns() -> u64 {
    unsafe extern "C" {
        fn clock_gettime_nsec_np(id: u32) -> u64;
    }
    // SAFETY: CLOCK_THREAD_CPUTIME_ID on Darwin. No pointers are passed.
    unsafe { clock_gettime_nsec_np(16) }
}

#[cfg(all(target_os = "linux", target_pointer_width = "64"))]
fn cpu_ns() -> u64 {
    #[repr(C)]
    struct Timespec {
        seconds: i64,
        nanos: i64,
    }
    unsafe extern "C" {
        fn clock_gettime(id: i32, out: *mut Timespec) -> i32;
    }
    let mut t = Timespec {
        seconds: 0,
        nanos: 0,
    };
    // SAFETY: Linux CLOCK_THREAD_CPUTIME_ID and writable LP64 timespec.
    assert_eq!(unsafe { clock_gettime(3, &mut t) }, 0);
    (t.seconds * 1_000_000_000 + t.nanos) as u64
}

#[cfg(not(any(
    target_os = "macos",
    all(target_os = "linux", target_pointer_width = "64")
)))]
fn cpu_ns() -> u64 {
    panic!("Thread timing requires macOS or 64-bit Linux")
}

#[derive(Default)]
struct Samples(BTreeMap<&'static str, (Vec<u64>, Vec<u64>)>);
impl Samples {
    fn time<T>(&mut self, label: &'static str, op: impl FnOnce() -> T) -> T {
        let c = cpu_ns();
        let start = Instant::now();
        let result = black_box(op());
        let wall = start.elapsed().as_nanos() as u64;
        let cpu = cpu_ns() - c;
        let samples = self.0.entry(label).or_default();
        samples.0.push(cpu);
        samples.1.push(wall);
        result
    }
    fn report(self, field: &str) {
        for (name, (mut cpu, mut wall)) in self.0 {
            cpu.sort_unstable();
            wall.sort_unstable();
            println!(
                "{field} {name} {} {}",
                cpu[cpu.len() / 2],
                wall[wall.len() / 2]
            );
        }
    }
}

// Mirror the region fixtures here so this executable also builds on d841dc7.
pub const SIDE: i32 = 1536;
pub const SEED: u64 = 0x5eed;
pub const START: Cell = Cell::new(32, 48);
pub const TARGET: Cell = Cell::new(42, 48);
pub const FAR: Cell = Cell::new(1500, 768);
pub const OUTSIDE: Cell = Cell::new(1600, 48);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Field {
    Open,
    Maze,
    Scatter,
    River,
}

pub const FIELDS: [Field; 4] = [Field::Open, Field::Maze, Field::Scatter, Field::River];

pub fn region(field: Field, twin: bool) -> Area {
    let grass = Tile {
        ground: Ground::Grass,
        feature: None,
    };
    let water = Tile {
        ground: Ground::Water,
        feature: None,
    };
    let mut tiles = vec![grass; (SIDE * SIDE) as usize];
    let index = |c: Cell| (c.y * SIDE + c.x) as usize;
    match field {
        Field::Open => (),
        Field::Maze => {
            for (wall, x) in (TARGET.x..SIDE).step_by(24).enumerate() {
                let gap = if wall % 2 == 0 { SIDE - 8 } else { 7 };
                for y in 0..SIDE {
                    if y != gap {
                        tiles[index(Cell::new(x, y))].feature = Some(Feature::Fence);
                    }
                }
            }
        }
        Field::Scatter => {
            let mut seed = SEED;
            for _ in 0..tiles.len() / 8 {
                seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1);
                let i = (seed >> 32) as usize % tiles.len();
                if i as i32 % SIDE >= TARGET.x {
                    tiles[i].ground = Ground::Rock;
                }
            }
            tiles[index(TARGET)].ground = Ground::Rock;
        }
        Field::River => {
            for y in 0..SIDE {
                let i = index(Cell::new(TARGET.x, y));
                tiles[i..i + 64].fill(Tile {
                    feature: (y == SIDE - 17).then_some(Feature::Stones),
                    ..water
                });
            }
        }
    }
    if twin {
        tiles[index(TARGET)] = if field == Field::Open { water } else { grass };
    }
    let place = Place {
        id: EntityId(1),
        kind: EntityKind::DungeonEntrance,
        position: Cell::new(33, 48).center(),
    };
    Area::new(
        SIDE,
        SIDE,
        tiles,
        vec![0; ((SIDE + 1) * (SIDE + 1)) as usize],
        vec![place],
        START,
    )
    .unwrap()
}

fn small(field: Field, n: usize) {
    let area = region(field, false);
    let mut s = Samples::default();
    for _ in 0..n {
        let input = area.clone();
        let mut w = s.time("new", || World::new(input, SEED));
        let rev = w.observe().land_revision;
        w.apply(Command::SetMove(MoveIntent::new(1000, 0))).unwrap();
        s.time("same13", || {
            for _ in 0..13 {
                black_box(w.advance(TICK_MICROS));
            }
        });
        assert_eq!(s.time("tick", || w.advance(TICK_MICROS)).len(), 1);
        assert_eq!(s.time("delta", || w.land_since(rev)).len(), 34);
        w.apply(Command::Stop).unwrap();
        for (label, cell) in [("outside", OUTSIDE), ("near", TARGET)] {
            s.time(label, || w.apply(Command::MoveTo(cell.center())))
                .unwrap();
        }
        for _ in 0..25 {
            w.advance(TICK_MICROS);
        }
        s.time("reveal", || w.advance(TICK_MICROS));
        for (label, cell) in [("far", FAR), ("east", Cell::new(FAR.x, START.y))] {
            s.time(label, || w.apply(Command::MoveTo(cell.center())))
                .unwrap();
        }
        s.time("travel80", || {
            for _ in 0..80 {
                black_box(w.advance(TICK_MICROS));
            }
        });
    }
    s.report(&format!("{field:?}"));
}
fn p(x: i32, y: i32) -> Pos {
    Cell::new(x, y).center()
}
fn walk(w: &mut World, x: i32, y: i32) {
    let target = p(x, y);
    w.apply(Command::MoveTo(target)).unwrap();
    for _ in 0..3600 {
        if w.advance(16 * TICK_MICROS)
            .iter()
            .any(|e| matches!(e, Event::Reached { .. }))
        {
            assert_eq!(w.observe().player.position, target);
            return;
        }
    }
    panic!("{:?}", w.observe())
}
fn setup(kind: &str, end: i32) -> World {
    let mut t = vec![
        Tile {
            ground: Ground::Grass,
            feature: None
        };
        (SIDE * SIDE) as usize
    ];
    t[if kind == "maze" {
        9
    } else {
        9 * SIDE as usize + 9
    }]
    .feature = Some(Feature::Fence);
    if kind == "maze" {
        for (i, y) in (42..1528).step_by(15).rev().enumerate() {
            let gap = if i % 2 == 0 { 0 } else { end };
            for x in 0..SIDE {
                if x != gap {
                    t[(y * SIDE + x) as usize].feature = Some(Feature::Fence)
                }
            }
        }
    }
    if matches!(kind, "blocked" | "detour") {
        // Block the horizontal leg both at the start and at discovery.
        for (x, y) in [(6, 0), (11, 4)] {
            t[(y * SIDE + x) as usize].feature = Some(Feature::Fence);
        }
    }
    if kind == "detour" {
        // At (10, 4) both steps towards the goal now fail.
        t[(5 * SIDE + 10) as usize].feature = Some(Feature::Fence);
    }
    let area = Area::new(
        SIDE,
        SIDE,
        t,
        vec![0; ((SIDE + 1) * (SIDE + 1)) as usize],
        vec![],
        Cell::new(end, end),
    )
    .unwrap();
    let mut w = World::new(area, 1);
    let mut x = end;
    if matches!(kind, "sparse" | "blocked" | "detour") {
        walk(&mut w, 0, end)
    } else {
        let first = if kind == "half" { 815 } else { 35 };
        for y in (first..end + 1).step_by(15).rev() {
            if y != end {
                walk(&mut w, x, y)
            }
            x = end - x;
            walk(&mut w, x, y)
        }
        assert_eq!(x, 0);
    }
    walk(&mut w, 0, 0);
    assert!(!w.land_since(0).iter().any(|l| l.cell == Cell::new(9, 9)));
    w
}
fn large(kind: &str, n: usize) {
    let end = if kind == "medium" { 545 } else { SIDE - 1 };
    let maze = kind == "maze";
    let mut w = setup(kind, end);
    let mut s = Samples::default();
    let rev = w.observe().land_revision;
    println!("# {kind} {} cells", w.land_since(0).len());
    if kind == "half" {
        for _ in 0..n {
            s.time("clone", || w.clone());
        }
        s.report(kind);
        return;
    }
    for _ in 0..n {
        s.time("all", || w.land_since(0));
        s.time("since1", || w.land_since(1));
        s.time("latest", || w.land_since(rev - 1));
        let click = if kind == "medium" { end } else { 1600 };
        s.time("order", || w.apply(Command::MoveTo(p(click, click))))
            .unwrap();
    }
    assert_eq!(w.observe().player.destination, Some(p(end, end)));
    for _ in 0..if maze { 13 } else { 131 } {
        w.advance(TICK_MICROS);
    }
    let fence = Cell::new(9, if maze { 0 } else { 9 });
    assert!(!w.land_since(0).iter().any(|l| l.cell == fence));
    let before = w.observe().land_revision;
    for _ in 0..n {
        let mut trial = if matches!(kind, "sparse" | "full") {
            s.time("clone", || w.clone())
        } else {
            w.clone()
        };
        s.time("replan", || trial.advance(TICK_MICROS));
        assert_eq!(
            trial.observe().player.cell,
            if maze {
                Cell::new(1, 0)
            } else {
                Cell::new(4, 4)
            }
        );
        assert!(trial.land_since(before).iter().any(|l| l.cell == fence));
        assert_eq!(trial.observe().player.destination, Some(p(end, end)));
    }
    s.report(kind);
}

fn wide(n: usize) {
    let end = SIDE - 1;
    for (label, kind, click) in [
        ("exact860", "sparse", 860),
        ("exact990", "sparse", 990),
        ("exact1535", "sparse", end),
        ("blocked", "blocked", 1600),
        ("detour", "detour", 1600),
    ] {
        let command = Command::MoveTo(p(click, click));
        let goal = p(click.min(end), click.min(end));
        let approach = |w: &mut World| {
            for _ in 0..131 {
                w.advance(TICK_MICROS);
            }
            assert_eq!(w.observe().player.cell, Cell::new(3, 3));
        };
        let mut base = setup(kind, end);
        let mut s = Samples::default();
        for _ in 0..n {
            s.time("order", || base.apply(command)).unwrap();
            assert_eq!(base.observe().player.destination, Some(goal));
        }
        approach(&mut base);
        for _ in 0..n {
            let mut w = base.clone();
            let before = w.observe().land_revision;
            s.time("replan", || w.advance(TICK_MICROS));
            let check = |w: &World| {
                assert_eq!(w.observe().player.cell, Cell::new(4, 4));
                assert_eq!(w.observe().player.destination, Some(goal));
                assert!(
                    w.land_since(before)
                        .iter()
                        .any(|v| v.cell == Cell::new(9, 9))
                );
            };
            check(&w);
            s.time("reorder", || w.apply(command)).unwrap();
            assert_eq!(w.observe().player.destination, Some(goal));
            if label == "exact990" {
                let mut fresh = setup(kind, end);
                fresh.apply(command).unwrap();
                approach(&mut fresh);
                s.time("uncloned", || fresh.advance(TICK_MICROS));
                check(&fresh);
            }
        }
        s.report(label);
    }
}

fn crossed(n: usize) {
    let mut w = World::new(region(Field::Open, false), SEED);
    walk(&mut w, 1500, 1500);
    let rev = w.observe().land_revision;
    assert_eq!(w.land_since(0).len(), 35_219);
    let mut s = Samples::default();
    for _ in 0..n {
        s.time("latest", || w.land_since(rev - 1));
        s.time("all", || w.land_since(0));
        s.time("local", || w.apply(Command::MoveTo(p(1600, 1600))))
            .unwrap();
        s.time("distant", || w.apply(Command::MoveTo(p(-1, -1))))
            .unwrap();
    }
    s.report("crossed");
}

fn main() {
    let mut args = std::env::args().skip(1);
    let n = args.next().map_or(7, |s| s.parse().unwrap());
    assert!(n > 0 && n % 2 == 1, "Use an odd number of samples");
    println!("# field operation cpu_ns wall_ns (median of {n})");
    let filter = args.next();
    for field in FIELDS {
        if filter.as_deref().is_none_or(|s| s == "small") {
            small(field, n);
        }
    }
    if filter.as_deref().is_none_or(|s| s == "crossed") {
        crossed(n);
    }
    for kind in ["medium", "sparse", "half", "full", "maze"] {
        if filter.as_deref().is_none_or(|s| s == kind) {
            large(kind, n);
        }
    }
    if filter.as_deref().is_none_or(|s| s == "wide") {
        wide(n);
    }
}
