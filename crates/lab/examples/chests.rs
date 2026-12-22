//! What chests give a world at different scarcities, over the first journeys of many seeds. Each
//! journey is a new game with one number of `content/dungeons/chests.json` changed.
//!
//! cargo run --release -p goccha-lab --example chests -- [seeds, default 200] [permille ...]
use goccha_items::Item;
use goccha_lab::{stage, tables::Rows, tables::Tables};
use goccha_sim::explore::definitions::json;
use goccha_sim::explore::{Change, Kind};
use std::sync::atomic::{AtomicU64, Ordering::Relaxed};

const TIERS: usize = 6;

/// The gear in the chests of one world, by the tier of its material.
fn tiers(tables: &Tables, seed: u64) -> Result<([u32; TIERS], usize), String> {
    let catalog = tables.catalog()?;
    let chests = stage::expedition(tables, seed)?.chest_contents();
    let mut found = [0; TIERS];
    for made in chests.iter().flatten().filter_map(Item::source) {
        if let Some(material) = catalog.material(&made.material) {
            found[usize::from(material.tier)] += 1;
        }
    }
    Ok((found, chests.len()))
}

fn main() -> Result<(), String> {
    let numbers: Result<Vec<u32>, _> = std::env::args().skip(1).map(|a| a.parse()).collect();
    let numbers = numbers.map_err(|e| format!("not a number: {e}"))?;
    let (seeds, kept) = numbers.split_first().unwrap_or((&200, &[]));
    let kept = if kept.is_empty() {
        &[0, 100, 1000]
    } else {
        kept
    };
    for &permille in kept {
        let field = "/contents/gear/scarce/kept_permille";
        let rows = Rows {
            items: vec![Change::new(Kind::Chests, None, field, json!(permille))],
            ..Rows::default()
        };
        let tables = Tables::shipped()?.with_rows(&rows)?;
        let next = AtomicU64::new(0);
        let work = || {
            let mut mine = Vec::new();
            while let Some(seed) = Some(next.fetch_add(1, Relaxed)).filter(|&s| s < (*seeds).into())
            {
                mine.push(tiers(&tables, seed)?);
            }
            Ok::<_, String>(mine)
        };
        let worlds: Vec<_> = std::thread::scope(|scope| {
            let workers: Vec<_> = (0..4).map(|_| scope.spawn(work)).collect();
            let done = workers.into_iter().map(|w| w.join().expect("a worker"));
            done.collect::<Result<Vec<_>, _>>()
        })?
        .concat();
        let sum = |tier: usize| worlds.iter().map(|(found, _)| found[tier]).sum::<u32>();
        let rare = worlds
            .iter()
            .filter(|(found, _)| found[3..].iter().any(|&n| n > 0));
        let chests: usize = worlds.iter().map(|(_, chests)| chests).sum();
        println!(
            "kept {permille} permille: {} of {} worlds have tier 3 or above in a chest; {chests} \
             chests; gear by tier {:?}",
            rare.count(),
            worlds.len(),
            [0, 1, 2, 3, 4, 5].map(sum),
        );
    }
    Ok(())
}
