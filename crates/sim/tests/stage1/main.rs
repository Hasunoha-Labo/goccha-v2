mod contact;
mod controls;
mod driver;
#[path = "../shipped/mod.rs"]
mod shipped;

use driver::play;
use goccha_sim::explore::*;
use shipped::CONTENT;
use std::collections::BTreeSet;

// alder, flint, mist from v1's seamless trials (#7), plus both seed extremes.
const SEEDS: &[u64] = &[1729, 8147, 521, 0, u64::MAX];

fn compact() -> RegionInput {
    let base = SurfaceTuning::default();
    let tuning = SurfaceTuning {
        radius_m: base.planned_sight_radius,
        walk_mm_per_second: base.walk_mm_per_second / 2,
        sight_radius: base.sight_radius - 1,
        far_sight_radius: base.far_sight_radius - 1,
        planned_sight_radius: base.planned_sight_radius - 1,
        min_spacing_seconds: base.min_spacing_seconds + 1,
        ..base
    };
    RegionInput {
        tuning,
        climate: Climate::Cool,
        elevation_slope: (1, -1),
        rivers: vec![
            Crossing::North(tuning.radius_m),
            Crossing::South(tuning.radius_m),
        ],
        roads: vec![Crossing::East(tuning.radius_m)],
        resources: BTreeSet::from([Resource::Ore, Resource::Timber]),
    }
}

#[test]
fn seeded_surface_to_dungeon() {
    let seeds: BTreeSet<_> = SEEDS.iter().copied().collect();
    assert!(seeds.len() >= 2, "{} distinct seeds", seeds.len());
    let mut reached = seeds.clone();
    let mut diverse = true;
    let mut cases = 0;
    for region in [RegionInput::default(), compact()] {
        let mut views = Vec::new();
        println!("region={region:?}");
        for &seed in &seeds {
            println!("case={} seed={seed}", cases + 1);
            let walk = play(
                || World::seeded(seed, &region, Some(&CONTENT)).unwrap(),
                region.tuning,
            );
            cases += 1;
            if !walk.reached() {
                reached.remove(&seed);
            }
            println!(
                "seed={seed} left_town={} landmark={} discovered={} arrived={}",
                walk.left_town, walk.distant_landmark, walk.discovered, walk.arrived
            );
            if !views.contains(&walk.land) {
                views.push(walk.land);
            }
        }
        println!(
            "---> M1 Stage 1 radius={}m: {}/{} distinct perceived surfaces",
            region.tuning.radius_m,
            views.len(),
            seeds.len()
        );
        diverse &= views.len() == seeds.len();
    }
    assert!(cases > 0, "0 cases");
    let reached = reached.len();
    let status = if diverse && reached == seeds.len() {
        "REACHED"
    } else {
        "NOT YET REACHED"
    };
    println!(
        "---> M1 Stage 1 seeded surface: {status} ({reached}/{} seeds), {cases} cases",
        seeds.len()
    );
    assert_eq!(status, "REACHED");
}

#[test]
fn rejects_invalid_regions_before_allocation() {
    let seed = u64::MAX;
    let mut cases = 0;
    let mut reject = |r: &RegionInput, expected| {
        println!("seed={seed} invalid={r:?}");
        assert_eq!(World::seeded(seed, r, Some(&CONTENT)).err(), Some(expected));
        cases += 1;
    };
    for radius in [
        i32::MIN,
        0,
        SurfaceTuning::MIN_RADIUS_M - 1,
        SurfaceTuning::MAX_RADIUS_M + 1,
        i32::MAX,
    ] {
        let mut r = RegionInput::default();
        r.tuning.radius_m = radius;
        reject(&r, RegionError::Radius);
    }
    let mut r = compact();
    r.rivers.push(Crossing::West(-1));
    reject(&r, RegionError::CrossingOutside);
    let mut r = compact();
    r.roads.push(Crossing::North(r.tuning.radius_m * 2));
    reject(&r, RegionError::CrossingOutside);
    let t = SurfaceTuning::default();
    let mut tiny = RegionInput::default();
    tiny.tuning.radius_m = 15;
    tiny.rivers.push(Crossing::North(15));
    reject(&tiny, RegionError::Radius);
    for tuning in [
        SurfaceTuning { radius_m: 64, ..t },
        SurfaceTuning {
            first_crypt_seconds: 1,
            ..t
        },
        SurfaceTuning {
            destination_visible_seconds: 1,
            ..t
        },
        SurfaceTuning {
            max_spacing_seconds: t.min_spacing_seconds,
            ..t
        },
        SurfaceTuning {
            min_spacing_seconds: u32::MAX,
            max_spacing_seconds: u32::MAX,
            ..t
        },
        SurfaceTuning {
            sight_radius: 1,
            ..t
        },
        SurfaceTuning {
            walk_mm_per_second: SurfaceTuning::MAX_WALK_MM_PER_SECOND + 1,
            ..t
        },
        SurfaceTuning {
            sight_radius: i32::MAX,
            ..t
        },
        SurfaceTuning {
            far_sight_radius: t.sight_radius,
            ..t
        },
        SurfaceTuning {
            planned_sight_radius: t.sight_radius,
            ..t
        },
        SurfaceTuning {
            walk_mm_per_second: i64::MAX,
            ..t
        },
        SurfaceTuning {
            walk_mm_per_second: 0,
            ..t
        },
        SurfaceTuning {
            max_spacing_seconds: t.min_spacing_seconds - 1,
            ..t
        },
    ] {
        reject(
            &RegionInput {
                tuning,
                ..RegionInput::default()
            },
            RegionError::Tuning,
        );
    }
    assert!(cases > 0);
    println!("invalid regions: {cases} cases");
}
