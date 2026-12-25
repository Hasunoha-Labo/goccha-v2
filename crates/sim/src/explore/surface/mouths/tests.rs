//! The rule again, asked of every cell in turn, against the answer the game works out.
use super::*;
use crate::explore::RegionInput;
use crate::explore::surface::SurfaceTuning;

fn land(seed: u64) -> Area {
    let region = RegionInput::from_seed(seed, SurfaceTuning::STANDARD);
    let mut area = region.surface(seed).unwrap();
    area.trace();
    area
}

/// The least of all within `apart`, with nothing left out.
fn asked_of_all(area: &Area, seed: u64, apart: i32) -> Vec<Cell> {
    let ground = Lay::of(area, apart);
    let first = mix(seed ^ SALT);
    let keys: Vec<Key> = (0..(area.width() * area.height()) as usize)
        .filter_map(|i| {
            let luck = ground.luck(area.cell_at(i), false);
            Some(((mix(first ^ i as u64) >> 8).checked_div(luck)?, i))
        })
        .collect();
    let near = Near::new(area, &keys, apart);
    let best = keys
        .iter()
        .filter(|&&own| !near.better(own, area.cell_at(own.1), apart));
    best.map(|own| area.cell_at(own.1)).collect()
}

#[test]
fn a_mouth_is_the_best_draw_for_as_far_as_they_are_apart() {
    for (seed, apart) in [(1, 40), (4, 78), (18, 150), (7, 301)] {
        let area = land(seed);
        let mouths = mouths(&area, seed, apart);
        assert_eq!(mouths, asked_of_all(&area, seed, apart), "{seed} {apart}");
        assert!(!mouths.is_empty());
    }
}

/// As far apart as the caves of the game are to be, on ninety lands of its size.
#[test]
fn a_mouth_lies_where_the_rule_says_and_changes_nothing_else() {
    const LANDS: u64 = 90;
    const SIDE_BY_SIDE: u64 = 6;
    std::thread::scope(|all| {
        for first in 1..=SIDE_BY_SIDE {
            all.spawn(move || {
                let seeds = (first..=LANDS).step_by(SIDE_BY_SIDE as usize);
                seeds.for_each(lies_where_the_rule_says);
            });
        }
    });
}

fn lies_where_the_rule_says(seed: u64) {
    let before = land(seed);
    let mut after = before.clone();
    open(&mut after, seed, 78);
    after.trace();
    assert!(after.old() == before.old(), "the old roads of {seed} moved");
    let caves: Vec<_> = after
        .places()
        .iter()
        .filter(|p| after.role(p.id) == Some(SiteRole::Entrance(KIND)))
        .map(|p| p.position.cell())
        .collect();
    assert!(caves.len() > 60, "{} on {seed}", caves.len());
    assert_eq!(after.places().len(), before.places().len() + caves.len());
    let far = |from: Cell, to: Cell, m: i32| from.distance_squared(to) >= i64::from(m).pow(2);
    let off = |from: Cell, m: i32| {
        let away = |&cave: &Cell| cave.distance_squared(from) > i64::from(m).pow(2);
        caves.iter().all(away)
    };
    for (n, &cave) in caves.iter().enumerate() {
        assert!(caves[..n].iter().all(|&other| far(cave, other, 78)));
        assert!(far(cave, before.start(), FROM_START));
        for place in before.places() {
            if matches!(before.role(place.id), Some(SiteRole::Entrance(_))) {
                assert!(far(cave, place.position.cell(), FROM_ENTRANCE));
            }
        }
    }
    for i in 0..(before.width() * before.height()) as usize {
        let cell = before.cell_at(i);
        let (was, is) = (before.tile(cell).unwrap(), after.tile(cell).unwrap());
        assert_eq!(was.ground, is.ground);
        assert_eq!(before.corners(cell), after.corners(cell));
        if caves.contains(&cell) {
            assert_eq!((was.feature, is.feature), (None, Some(Feature::CaveMouth)));
            assert!(after.walkable(cell));
            continue;
        }
        assert_eq!(was.feature, is.feature);
        assert!(was.ground != Ground::Water || off(cell, FROM_WATER));
        assert!(was.feature != Some(Feature::House) || off(cell, FROM_HOUSE));
        let way = was.ground.is_road() || matches!(was.ground, Ground::Dirt | Ground::Footway);
        assert!(!way || off(cell, FROM_WAY));
    }
    for bank in before.old().cells() {
        assert!(off(bank, FROM_WAY));
    }
}
