//! Alone in its process, as it counts every byte that is allocated.
use goccha_lab::fight::Fight;
use goccha_lab::play::{Frame, Run};
use goccha_lab::sweep::{self, Scene, Setup};
use goccha_lab::tables::{Change, Tables};
use goccha_lab::{bot::Style, cli, fight::Hands, stage};
use std::alloc::{GlobalAlloc, Layout, System};
use std::sync::atomic::{AtomicIsize, AtomicU64, Ordering::Relaxed};

struct Counting;

static LIVE: AtomicIsize = AtomicIsize::new(0);

// SAFETY: every call goes to the system's allocator as it came.
unsafe impl GlobalAlloc for Counting {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        LIVE.fetch_add(layout.size() as isize, Relaxed);
        unsafe { System.alloc(layout) }
    }

    unsafe fn dealloc(&self, at: *mut u8, layout: Layout) {
        LIVE.fetch_sub(layout.size() as isize, Relaxed);
        unsafe { System.dealloc(at, layout) }
    }
}

#[global_allocator]
static COUNTING: Counting = Counting;

/// However many fights a run has, each is fought once, one is alive at a time
/// and leaves no more than its outcome.
#[test]
fn more_seeds_add_outcomes_and_no_history() {
    let tables = Tables::shipped().unwrap();
    // One pair of weapon and material is one job, so one worker does it all.
    let args = ["--weapons=sword", "--materials=iron"].map(String::from);
    let (setup, _) = cli::parse(&args, |_| unreachable!()).unwrap();
    let scene = |hp| Scene {
        name: "tables as given".into(),
        change: Change {
            hp,
            ..Change::default()
        },
    };
    // The bytes alive as each fight begins, from the first to the most.
    let grown = |seeds| {
        let setup = Setup {
            scenes: vec![scene(None), scene(Some(20))],
            seeds,
            ..setup.clone()
        };
        let (first, most) = (AtomicIsize::new(0), AtomicIsize::new(0));
        let begun = AtomicU64::new(0);
        let results = sweep::run(&tables, &setup, |style, hands| {
            begun.fetch_add(1, Relaxed);
            let live = LIVE.load(Relaxed);
            let _ = first.compare_exchange(0, live, Relaxed, Relaxed);
            most.fetch_max(live, Relaxed);
            Fight::new(style, hands)
        });
        let results = results.unwrap();
        assert_eq!(results.audited.fights, 4 * seeds);
        assert_eq!(begun.into_inner(), 4 * seeds, "fights begun");
        let outcomes: usize = results.cells.iter().map(|c| c.fights.len()).sum();
        assert_eq!(outcomes as u64, 4 * seeds);
        most.into_inner() - first.into_inner()
    };
    let (few, many) = (grown(2), grown(12));

    // What it would cost to keep the frames of a single fight.
    let tables = tables.issue("sword", "iron");
    let mut world = stage::expedition(&tables, setup.region).unwrap();
    let sword = tables.catalog().unwrap().equipment("sword", "iron");
    stage::put_on(&mut world, &sword.unwrap()).unwrap();
    let hands = Hands::drawn(1, setup.reaction, setup.hesitation);
    let mut run = Run::new(world, Fight::new(Style::Stand, hands)).unwrap();
    let before = LIVE.load(Relaxed);
    let mut frames: Vec<Frame> = Vec::new();
    while frames.last().is_none_or(|frame| frame.sent.is_some()) {
        frames.push(run.step().unwrap());
    }
    let history = LIVE.load(Relaxed) - before;
    println!("grown by {few} bytes over 16 fights, {many} over 96; one history is {history}");
    assert!(many - few < history / 10, "{few}, {many}, {history}");
    assert!(many < history / 2, "{few}, {many}, {history}");
}
