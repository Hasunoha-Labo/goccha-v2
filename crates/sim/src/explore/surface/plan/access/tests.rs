//! What the planner says of the ways between destinations, against people who really walk them.
use super::*;
use crate::explore::surface::relations::walk_ticks;

/// A small land drawn from `seed`: banks with and without a gap, rocks and trees, a few
/// destinations, a walker of some speed and a budget that ends somewhere on it.
fn drawn(seed: u64) -> Plan {
    let mut state = seed;
    let mut draw = |low: i32, high: i32| {
        state = mix(state);
        low + (state % (high - low + 1) as u64) as i32
    };
    let mut t = T::STANDARD;
    t.sight_radius = draw(2, 8);
    t.far_sight_radius = t.sight_radius + draw(1, 40);
    t.walk_mm_per_second = i64::from(draw(1, 8)) * 500;
    let reach = draw(6, 20);
    t.max_spacing_seconds =
        (i64::from(reach * MILLIMETRES_PER_TILE) / t.walk_mm_per_second) as u32 + 1;
    t.min_spacing_seconds = 1;
    t.ramp_milliseconds = [0, 400, 1000][draw(0, 2) as usize];
    let side = draw(12, 36);
    let grass = Tile {
        ground: Ground::Grass,
        feature: None,
    };
    let mut plan = Plan {
        side,
        t,
        seed,
        tiles: vec![grass; (side * side) as usize],
        heights: vec![0; (side as usize + 1).pow(2)],
        sites: BTreeMap::new(),
        destinations: Vec::new(),
        roads: Vec::new(),
        town: Cell::new(0, 0),
        start: Cell::new(0, 0),
        axis: AXES[0],
        channel: None,
        growth: Growth::new(seed, side),
        uses: vec![Use::Open; (side * side) as usize],
        plots: Vec::new(),
        buildings: Vec::new(),
    };
    for _ in 0..draw(0, 3) {
        let (at, gap, down) = (draw(0, side - 1), draw(-side, side - 1), draw(0, 1) == 0);
        for along in (0..side).filter(|&along| along != gap) {
            let c = if down {
                Cell::new(at, along)
            } else {
                Cell::new(along, at)
            };
            plan.paint(c, Ground::Water, None);
        }
    }
    for _ in 0..draw(0, side) {
        let c = Cell::new(draw(0, side - 1), draw(0, side - 1));
        match draw(0, 2) {
            0 => plan.paint(c, Ground::Rock, None),
            1 => plan.paint(c, Ground::Grass, Some(Feature::Tree)),
            _ => plan.paint(c, Ground::Water, Some(Feature::Stones)),
        }
    }
    // Often one is as far from the first as the budget just allows, or just does not.
    let first = Cell::new(draw(0, side - 1), draw(0, side - 1));
    let range = t.walking_tiles(t.max_spacing_seconds);
    let far = offset(first, AXES[draw(0, 3) as usize], range - draw(0, 1), 0);
    let mut goals = vec![first, far];
    for _ in 0..draw(1, 2) {
        goals.push(Cell::new(draw(0, side - 1), draw(0, side - 1)));
    }
    for c in goals {
        if plan.inside(c, 0) && plan.open(plan.index(c)) && !plan.sites.contains_key(&c) {
            plan.site(c, SiteRole::Camp, plan.tile(c).feature);
            plan.destinations.push(c);
            plan.start = c;
        }
    }
    plan
}

/// The seconds that setting out, turning right round and stopping take, beyond those of the tile
/// that the planner keeps in reserve for them. Nothing for a slow walker. A fast one comes so much
/// too late at worst.
fn beyond_the_reserve(t: T) -> f64 {
    if t.ramp_milliseconds == 0 {
        return 0.0;
    }
    let (rate, change) = (
        f64::from(t.turn_degrees_per_second),
        f64::from(t.turn_degrees_per_second_squared),
    );
    let turn = 180.0 / rate + rate / change;
    let tile = f64::from(MILLIMETRES_PER_TILE) / t.walk_mm_per_second as f64;
    (t.ramp_milliseconds as f64 / 1000.0 + turn - tile).max(0.0)
}

/// Whether a walk of this many seconds is done within the budget, and whether it is at least
/// within what a way that nobody tried may take.
fn in_time(t: T, seconds: f64) -> (bool, bool) {
    let limit = f64::from(t.max_spacing_seconds);
    (seconds <= limit, seconds <= limit + beyond_the_reserve(t))
}

#[test]
fn what_the_planner_says_of_a_way_agrees_with_walking_it() {
    let (mut plain, mut last_tile, mut blocked) = (0, 0, 0);
    let (mut lands, mut filled) = ([0; 2], [0; 2]);
    for seed in 0..200 {
        let mut plan = drawn(seed);
        let t = plan.t;
        if plan.destinations.len() < 2 {
            continue;
        }
        let area = Area::new(
            plan.side,
            plan.side,
            plan.tiles.clone(),
            plan.heights.clone(),
            Vec::new(),
            plan.start,
        )
        .unwrap();
        // Someone who goes on after the deadline shows by how much a way is too long.
        let patient = T {
            max_spacing_seconds: t.max_spacing_seconds + 5,
            ..t
        };
        let walk = |from, to| {
            walk_ticks(&area, patient, from, to)
                .map_or(f64::MAX, |ticks| ticks as f64 / TICKS_PER_SECOND as f64)
        };

        // Every way taken for plain is one, not only the one that settles a destination.
        let range = t.walking_tiles(t.max_spacing_seconds);
        let (mut strictly, mut nearly) = (true, true);
        for &from in &plan.destinations {
            let mut quickest = f64::MAX;
            for &to in plan.destinations.iter().filter(|&&to| to != from) {
                let seconds = walk(from, to);
                quickest = quickest.min(seconds);
                let d = from.distance_squared(to);
                if plan.plainly_in_time(from, to) {
                    assert!(
                        in_time(t, seconds).1,
                        "seed={seed} {from:?} to {to:?} takes {seconds} s: {t:?}"
                    );
                    plain += 1;
                    last_tile += usize::from(d > i64::from(range - 2).pow(2));
                } else if d <= i64::from(range - 1).pow(2) && !in_time(t, seconds).1 {
                    blocked += 1;
                }
            }
            strictly &= in_time(t, quickest).0;
            nearly &= in_time(t, quickest).1;
        }
        let accepted = plan.check_spacing().is_ok();
        assert!(
            if accepted { nearly } else { !strictly },
            "seed={seed} accepted={accepted}"
        );
        lands[usize::from(accepted)] += 1;

        // The same for a land that the planner has filled with destinations of its own.
        let accepted = plan.scatter(plan.town, plan.town, 0).is_ok();
        if accepted {
            for &from in &plan.destinations {
                let mut others: Vec<_> = plan.destinations.clone();
                others.retain(|&to| to != from);
                others.sort_unstable_by_key(|to| to.distance_squared(from));
                assert!(
                    others.iter().any(|&to| in_time(t, walk(from, to)).1),
                    "seed={seed} nothing to go on to from {from:?}"
                );
            }
        }
        filled[usize::from(accepted)] += 1;
    }
    println!(
        "plain {plain}, in the last tile {last_tile}, blocked {blocked}; \
         refused and accepted {lands:?}, filled {filled:?}"
    );
    let all = [plain, last_tile, blocked]
        .into_iter()
        .chain(lands)
        .chain(filled);
    assert!(all.into_iter().all(|cases| cases > 0));
}
