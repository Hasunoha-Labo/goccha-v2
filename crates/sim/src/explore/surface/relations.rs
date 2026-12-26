//! Inspect only finished land, or the knowledge of a walking character.
use super::*;
use crate::explore::area::covered;
use crate::explore::items::shipped::CONTENT;
use crate::explore::{
    Command, Corners, Definitions, EntityKind, Feature, TICK_MICROS, TICKS_PER_SECOND,
};
use std::collections::{BTreeMap, VecDeque};

fn rich(radius: i32) -> RegionInput {
    RegionInput {
        tuning: SurfaceTuning::for_radius(radius),
        elevation_slope: (4, -2),
        rivers: vec![Crossing::North(radius), Crossing::South(radius)],
        roads: vec![Crossing::West(radius), Crossing::East(radius)],
        resources: BTreeSet::from([Resource::Ore, Resource::Farmland, Resource::Timber]),
        ..Default::default()
    }
}
fn sites(a: &Area) -> impl Iterator<Item = (Cell, SiteRole)> + '_ {
    a.places()
        .iter()
        .map(|p| (p.position.cell(), a.role(p.id).unwrap()))
}
fn at(a: &Area, role: SiteRole) -> Cell {
    sites(a)
        .find(|&(_, r)| r == role)
        .unwrap_or_else(|| panic!("missing {role:?}"))
        .0
}
fn adjacent(c: Cell) -> [Cell; 4] {
    [
        Cell::new(c.x - 1, c.y),
        Cell::new(c.x + 1, c.y),
        Cell::new(c.x, c.y - 1),
        Cell::new(c.x, c.y + 1),
    ]
}
fn idx(a: &Area, c: Cell) -> usize {
    (c.y * a.width() + c.x) as usize
}
fn distances(a: &Area, from: &[Cell], road_only: bool) -> Vec<i32> {
    let mut d = vec![i32::MAX; (a.width() * a.height()) as usize];
    let mut queue = VecDeque::from(from.to_vec());
    for &c in from {
        d[idx(a, c)] = 0;
    }
    while let Some(c) = queue.pop_front() {
        for n in adjacent(c) {
            if !a.contains(n) || d[idx(a, n)] != i32::MAX || !a.walkable(n) {
                continue;
            }
            let tile = a.tile(n).unwrap();
            if road_only && !tile.ground.is_road() && tile.feature != Some(Feature::Stones) {
                continue;
            }
            d[idx(a, n)] = d[idx(a, c)] + 1;
            queue.push_back(n);
        }
    }
    d
}
fn is_road(a: &Area, c: Cell) -> bool {
    a.tile(c)
        .is_some_and(|t| t.ground.is_road() || t.feature == Some(Feature::Stones))
}

/// How many ways leave a cell of a road. On a carriageway only its middle is one, and the others
/// only make it wider.
fn arms(a: &Area, c: Cell) -> usize {
    let cartway = |c| a.tile(c).is_some_and(|t| t.ground == Ground::Cartway);
    let around =
        |c: Cell| (-1..=1).flat_map(move |x| (-1..=1).map(move |y| Cell::new(c.x + x, c.y + y)));
    let middle = |c| around(c).all(cartway);
    let way = |n: Cell| is_road(a, n) && (!cartway(n) || middle(n));
    if way(c) {
        adjacent(c).into_iter().filter(|&n| way(n)).count()
    } else {
        0
    }
}

/// What holds for the houses and the ways of any town.
fn check_town(a: &Area) {
    let mut over = BTreeMap::new();
    for (id, building) in a.built() {
        over.extend(covered(building).map(|c| (c, id)));
    }
    // One can walk around every house.
    for (c, id) in &over {
        for (x, y) in (-1..=1).flat_map(|x| (-1..=1).map(move |y| (x, y))) {
            let next = Cell::new(c.x + x, c.y + y);
            assert!(
                over.get(&next).is_none_or(|other| other == id),
                "wall to wall at {c:?}"
            );
        }
    }
    // No way between houses is longer than one can see: the paved street, and from its middle
    // each lane as far as its last door.
    let laid = |c| {
        a.tile(c)
            .is_some_and(|t| matches!(t.ground, Ground::Cartway | Ground::Footway))
    };
    let mut paved = BTreeSet::from([at(a, SiteRole::PlazaWell)]);
    let mut queue: Vec<_> = paved.iter().copied().collect();
    while let Some(c) = queue.pop() {
        queue.extend(
            adjacent(c)
                .into_iter()
                .filter(|&n| laid(n) && paved.insert(n)),
        );
    }
    paved.retain(|&c| a.tile(c).unwrap().ground == Ground::Footway);
    let start = a.start();
    let along_x = paved.iter().filter(|c| c.y == start.y + 2).count() > 7;
    let street = paved.iter().map(|c| {
        if along_x {
            c.x - start.x
        } else {
            c.y - start.y
        }
    });
    let long = street.clone().max().unwrap() - street.min().unwrap();
    assert!(long < SurfaceTuning::WAY_CELLS, "a street of {long}");
    for b in a.buildings().filter(|b| b.settlement == Settlement::Town) {
        let front = b.front();
        match a.tile(front).unwrap().ground {
            Ground::Footway => {}
            Ground::Cartway => {
                let along = (front.x - start.x) * b.out.1 + (front.y - start.y) * b.out.0;
                assert!(
                    along.abs() < SurfaceTuning::WAY_CELLS,
                    "{b:?} is {along} down its lane"
                );
            }
            ground => panic!("{b:?} looks on {ground:?}"),
        }
    }
}

fn population(a: &Area, input: &RegionInput) -> usize {
    let mut groups = BTreeMap::<u8, Vec<BuildingRole>>::new();
    let mut town = Vec::new();
    for building in a.buildings() {
        let role = building.role;
        assert_eq!(a.tile(building.door).unwrap().feature, Some(Feature::House));
        assert!(a.walkable(building.front()), "blocked front {building:?}");
        if let BuildingRole::Workshop(job) = role {
            match job {
                Livelihood::Mining => assert!(input.resources.contains(&Resource::Ore)),
                Livelihood::Fishing => assert!(!input.rivers.is_empty()),
                Livelihood::Farming => assert!(input.resources.contains(&Resource::Farmland)),
                Livelihood::Forestry => assert!(input.resources.contains(&Resource::Timber)),
                Livelihood::Trade => {}
            }
        }
        match building.settlement {
            Settlement::Town => town.push(role),
            Settlement::Hamlet(id) => groups.entry(id).or_default().push(role),
        }
    }
    let (min, max) = SurfaceTuning::HAMLETS;
    assert!((min..=max).contains(&groups.len()));
    for roles in groups.values() {
        let (min, max) = SurfaceTuning::HAMLET_HOUSES;
        assert!(
            (min..=max).contains(&roles.iter().filter(|&&r| r == BuildingRole::House).count()),
            "{roles:?}"
        );
        assert_eq!(
            roles
                .iter()
                .filter(|r| matches!(r, BuildingRole::Workshop(_)))
                .count(),
            1
        );
    }
    let (min, max) = SurfaceTuning::TOWN_BUILDINGS;
    assert!((min..=max).contains(&town.len()));
    use BuildingRole::*;
    for role in [GeneralStore, TavernInn, TownHall, Chapel, House] {
        assert!(town.contains(&role));
    }
    assert!(town.iter().any(|r| matches!(r, Workshop(_))));
    assert!(a.walkable(at(a, SiteRole::PlazaWell)));
    town.len()
}

#[test]
fn richness_changes_the_standard_town() {
    let poor = RegionInput::default();
    let full = rich(poor.tuning.radius_m);
    for seed in [0, u64::MAX] {
        println!("seed={seed}");
        let small = population(&poor.surface(seed).unwrap(), &poor);
        let large = population(&full.surface(seed).unwrap(), &full);
        assert!(small < large);
    }
}

/// What holds for any land. It gives the land and its destinations back, for what has to be walked on them.
fn check(input: &RegionInput, seed: u64) -> (Area, Vec<Cell>) {
    use EntranceKind::*;
    use SiteRole::*;
    let a = input.surface(seed).unwrap();
    population(&a, input);
    let t = input.tuning;
    let sight = i64::from(t.sight_radius).pow(2);
    let far = i64::from(t.planned_sight_radius).pow(2);
    assert!(a.places().iter().any(|p| p.kind == EntityKind::Landmark
        && (sight + 1..=far).contains(&a.start().distance_squared(p.position.cell()))));
    // However short the sight, one starts beside a house.
    let beside = i64::from(SurfaceTuning::STANDARD.sight_radius).pow(2);
    assert!(sites(&a).any(|(c, r)| matches!(
        r,
        Building {
            settlement: Settlement::Town,
            ..
        }
    ) && c.distance_squared(a.start()) <= sight.max(beside)));
    let walk = distances(&a, &[a.start()], false);
    let road = distances(&a, &[a.start()], true);
    for crossing in input.rivers.iter().chain(&input.roads) {
        let last = a.width() - 1;
        let c = match *crossing {
            Crossing::North(x) => Cell::new(x, 0),
            Crossing::South(x) => Cell::new(x, last),
            Crossing::West(y) => Cell::new(0, y),
            Crossing::East(y) => Cell::new(last, y),
        };
        if input.rivers.contains(crossing) {
            assert_eq!(a.tile(c).unwrap().ground, Ground::Water);
        }
        if input.roads.contains(crossing) {
            assert!(road[idx(&a, c)] < i32::MAX);
        }
    }
    check_town(&a);
    let mut occupied = BTreeSet::new();
    let mut destinations = Vec::new();
    assert!(
        a.buildings()
            .filter(|b| b.settlement != Settlement::Town)
            .all(|b| road[idx(&a, b.front())] < i32::MAX)
    );
    for (c, role) in sites(&a) {
        assert!(occupied.insert(c));
        let reached = |n| a.contains(n) && walk[idx(&a, n)] < i32::MAX;
        if a.walkable(c) {
            assert!(reached(c), "{c:?} {role:?}");
        } else {
            assert!(adjacent(c).into_iter().any(reached), "{c:?} {role:?}");
        }
        match role {
            Ford => assert_eq!(
                a.tile(c).unwrap(),
                Tile {
                    ground: Ground::Water,
                    feature: Some(Feature::Stones)
                }
            ),
            Gathering | Entrance(Crypt) => {
                assert!(walk[idx(&a, c)] <= t.walking_tiles(t.first_crypt_seconds))
            }
            Rockfall => assert!(
                adjacent(c)
                    .iter()
                    .any(|&n| walk[idx(&a, n)] < t.walking_tiles(t.first_crypt_seconds))
            ),
            _ => {}
        }
        if matches!(role, Entrance(_) | LoggingSite | Camp | Grove | Cairn) {
            for &other in &destinations {
                let mm = t.walk_mm_per_second * i64::from(t.min_spacing_seconds);
                assert!(
                    c.distance_squared(other) * i64::from(MILLIMETRES_PER_TILE).pow(2) >= mm * mm,
                    "too close {c:?} {other:?}"
                );
            }
            destinations.push(c);
        }
    }
    let well = at(&a, PlazaWell);
    let crypt = at(&a, Entrance(Crypt));
    let burial = at(&a, Cemetery);
    assert!(well.distance_squared(burial) < well.distance_squared(crypt));
    assert!(road[idx(&a, burial)] < i32::MAX);
    assert!(!a.tile(crypt).unwrap().ground.is_road());

    let near = |c: Cell| {
        (-t.sight_radius..=t.sight_radius)
            .flat_map(move |x| {
                (-t.sight_radius..=t.sight_radius).map(move |y| Cell::new(c.x + x, c.y + y))
            })
            .filter(move |&n| c.distance_squared(n) <= i64::from(t.sight_radius).pow(2))
    };
    let water = !input.rivers.is_empty();
    for role in [
        FormerSettlement,
        Entrance(Ruins),
        Lookout,
        Entrance(Watchtower),
    ] {
        assert_eq!(sites(&a).any(|(_, r)| r == role), water, "{role:?}");
    }
    if water {
        let old = at(&a, FormerSettlement);
        let ruins = at(&a, Entrance(Ruins));
        assert!(adjacent(old).contains(&ruins));
        for c in [old, ruins] {
            let h = a.corners(c).unwrap();
            assert_eq!([h.ne, h.se, h.sw], [h.nw; 3], "not flat {c:?}");
            assert!(near(c).any(|n| a.tile(n).is_some_and(|t| t.ground == Ground::Water)));
        }
        let tower = at(&a, Entrance(Watchtower));
        let lookout = at(&a, Lookout);
        assert!(adjacent(tower).contains(&lookout));
        assert!(
            near(tower).any(|c| a.contains(c)
                && a.tile(c).unwrap().feature == Some(Feature::Stones)
                && road[idx(&a, c)] < i32::MAX
                && a.elevation(c.center()) < a.elevation(tower.center())
                && a.elevation(c.center()) < a.elevation(lookout.center())
                && (c.x == tower.x || c.y == tower.y)
                && (1..(c.x - tower.x).abs() + (c.y - tower.y).abs()).all(|i| !a.opaque(
                    Cell::new(
                        c.x + (tower.x - c.x).signum() * i,
                        c.y + (tower.y - c.y).signum() * i
                    )
                ))),
            "tower without a visible ford {tower:?}"
        );
    }
    let ore = input.resources.contains(&Resource::Ore);
    let forest = input.resources.contains(&Resource::Timber);
    assert_eq!(sites(&a).any(|(_, r)| r == Entrance(AbandonedMine)), ore);
    assert_eq!(sites(&a).any(|(_, r)| r == MineMouth), ore);
    assert_eq!(sites(&a).any(|(_, r)| r == LoggingSite), forest);
    assert_eq!(sites(&a).any(|(_, r)| r == Ford), !input.rivers.is_empty());
    if ore {
        let mine = at(&a, Entrance(AbandonedMine));
        assert_eq!(a.tile(mine).unwrap().ground, Ground::Footway);
        assert!(
            near(mine).any(|c| a.elevation(c.center()) > a.elevation(mine.center())),
            "mine at summit {mine:?}"
        );
        assert!(road[idx(&a, at(&a, MineMouth))] < i32::MAX);
        for c in [mine, at(&a, MineMouth)] {
            let h = a.corners(c).unwrap();
            assert_ne!([h.ne, h.se, h.sw], [h.nw; 3], "flat {c:?}");
            assert!(
                adjacent(c)
                    .into_iter()
                    .any(|n| a.elevation(n.center()) > a.elevation(c.center())),
                "no hillside at {c:?}"
            );
        }
    }
    if forest {
        let logging = at(&a, LoggingSite);
        assert!(road[idx(&a, logging)] < i32::MAX);
        assert!(
            adjacent(logging)
                .iter()
                .any(|&c| a.tile(c).unwrap().feature == Some(Feature::Tree))
        );
    }
    let landmarks: Vec<_> = a
        .places()
        .iter()
        .filter(|p| p.kind == EntityKind::Landmark)
        .map(|p| p.position.cell())
        .collect();
    let mut forks = 0;
    check_ways_on(&a, t, &destinations);
    let coverage = distances(&a, &destinations, false);
    for y in 0..a.height() {
        for x in 0..a.width() {
            let c = Cell::new(x, y);
            if !water {
                assert_ne!(a.tile(c).unwrap().ground, Ground::Water);
                if road[idx(&a, c)] < i32::MAX {
                    let rock = |n| {
                        a.tile(n).is_some_and(|t| t.ground == Ground::Rock)
                            || a.corners(n).is_some_and(|h| h.cliff())
                    };
                    let [w, e, n, s] = adjacent(c);
                    assert!(!(rock(w) && rock(e) || rock(n) && rock(s)), "pass at {c:?}");
                }
            }
            if road[idx(&a, c)] < i32::MAX && arms(&a, c) >= 3 {
                forks += 1;
                assert!(
                    landmarks
                        .iter()
                        .any(|&p| p.distance_squared(a.start()) > sight
                            && (sight + 1..=far).contains(&c.distance_squared(p))),
                    "unmarked fork {c:?}"
                );
            }
            if a.walkable(c) {
                assert_ne!(walk[idx(&a, c)], i32::MAX, "disconnected {c:?}");
                assert!(
                    i64::from(coverage[idx(&a, c)]) * i64::from(MILLIMETRES_PER_TILE)
                        <= t.walk_mm_per_second * i64::from(t.max_spacing_seconds),
                    "empty at {c:?} d={} tile={:?} around={:?}",
                    coverage[idx(&a, c)],
                    a.tile(c),
                    adjacent(c).map(|n| a.tile(n))
                );
            } else {
                // The planner looks at no slope when it says where one can walk.
                let flat = Corners {
                    nw: 0,
                    ne: 0,
                    se: 0,
                    sw: 0,
                };
                assert!(!a.tile(c).unwrap().walkable(flat), "too steep at {c:?}");
            }
        }
    }
    assert!(forks > 0);
    (a, destinations)
}

#[test]
fn land_supports_the_chains_and_every_approach() {
    let r = SurfaceTuning::STANDARD.planned_sight_radius;
    for seed in 0..64 {
        for radius in [r, r * 3 / 2, r * 2] {
            println!("seed={seed} radius={radius}");
            let mut input = rich(radius);
            input.tuning.walk_mm_per_second /= 2;
            if radius == r {
                input.tuning.min_spacing_seconds = SurfaceTuning::STANDARD.min_spacing_seconds + 1;
            }
            check(&input, seed);
            input.resources.clear();
            input.rivers.clear();
            check(&input, seed);
        }
    }
}

#[test]
fn a_silhouette_gains_a_role_on_approach_and_keeps_it() {
    for seed in [0, u64::MAX] {
        println!("seed={seed}");
        let input = rich(SurfaceTuning::STANDARD.planned_sight_radius);
        let a = input.surface(seed).unwrap();
        let marker = at(&a, SiteRole::Memorial);
        let target = at(&a, SiteRole::Entrance(EntranceKind::Crypt));
        let mut world = World::seeded(seed, &input, Some(&CONTENT)).unwrap();
        let before = world.observe();
        let facing = before.player.facing;
        let origin = before.player.cell;
        let front = Cell::new(
            origin.x + facing.x().signum(),
            origin.y + facing.y().signum(),
        );
        assert!(front.distance_squared(target) < origin.distance_squared(target));
        let e = before.entities.iter().find(|e| e.cell == marker).unwrap();
        assert_eq!(e.kind, EntityKind::Landmark);
        assert_eq!(e.detail, None);
        // So far off nothing tells whose an entrance is.
        let entrances = before.entities.iter();
        assert!(
            entrances
                .filter(|e| e.kind == EntityKind::DungeonEntrance)
                .all(|e| e.detail.is_none())
        );
        world.apply(Command::MoveTo(target.center())).unwrap();
        for _ in 0..TICKS_PER_SECOND * u64::from(input.tuning.first_crypt_seconds) {
            world.advance(TICK_MICROS);
            if world.observe().player.cell == target {
                break;
            }
        }
        let after = world.observe();
        assert_eq!(after.player.cell, target);
        assert!(
            after
                .entities
                .iter()
                .any(|e| e.detail.and_then(SiteRole::chain) == Some(Chain::Mourning))
        );
        assert!(
            after
                .entities
                .iter()
                .any(|e| e.cell == marker && e.detail == Some(SiteRole::Memorial))
        );
        assert!(
            after
                .entities
                .iter()
                .any(|e| e.cell == target
                    && e.detail == Some(SiteRole::Entrance(EntranceKind::Crypt)))
        );
        world.apply(Command::MoveTo(origin.center())).unwrap();
        for _ in 0..TICKS_PER_SECOND * u64::from(input.tuning.first_crypt_seconds) {
            world.advance(TICK_MICROS);
            if world.observe().player.cell == origin {
                break;
            }
        }
        let back = world.observe();
        assert_eq!(back.player.cell, origin);
        assert!(
            back.entities
                .iter()
                .any(|e| e.cell == marker && e.visible && e.detail == Some(SiteRole::Memorial))
        );
        assert!(
            back.entities
                .iter()
                .any(|e| e.cell == target
                    && e.detail == Some(SiteRole::Entrance(EntranceKind::Crypt)))
        );
        // Saved with the landmark known and in sight from afar, it goes on as if never closed.
        let definitions = Definitions {
            content: Some(&CONTENT),
            ..Definitions::default()
        };
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("journey");
        world.save_with(&path, definitions).unwrap();
        let mut resumed = World::resume_with(&path, definitions).unwrap();
        assert_eq!(resumed.observe(), back);
        for w in [&mut world, &mut resumed] {
            w.apply(Command::MoveTo(target.center())).unwrap();
        }
        for _ in 0..30 * TICKS_PER_SECOND {
            assert_eq!(world.advance(TICK_MICROS), resumed.advance(TICK_MICROS));
            assert_eq!(world.observe(), resumed.observe());
        }
        assert_ne!(world.observe().player.cell, origin);
    }
}

#[test]
fn standard_coverage() {
    check(&RegionInput::default(), 0);
    check(&rich(SurfaceTuning::STANDARD.radius_m), 1729);
}

#[test]
fn mixed_inputs_keep_roads_open() {
    for seed in (0..128_u64).chain([928, 3612]) {
        let radius = SurfaceTuning::MIN_RADIUS_M + (seed % 84) as i32;
        let mut input = rich(radius);
        input.elevation_slope = (seed as i8, (seed / 4) as i8);
        if seed % 2 == 0 {
            input.resources.remove(&Resource::Timber);
        }
        if seed % 5 == 0 {
            input.rivers.clear();
        }
        if seed % 3 == 0 {
            input.resources.remove(&Resource::Ore);
        }
        if seed % 7 == 0 {
            input.roads.clear();
        }
        println!("seed={seed} radius={radius}");
        check(&input, seed);
    }
}

#[test]
fn river_pockets_are_connected() {
    for (seed, radius, rivers) in [
        (
            1,
            64,
            vec![Crossing::North(0), Crossing::East(127), Crossing::South(0)],
        ),
        (19, 64, vec![Crossing::North(0), Crossing::North(127)]),
    ] {
        let mut input = rich(radius);
        input.resources.clear();
        input.roads.clear();
        input.rivers = rivers;
        check(&input, seed);
    }
}

#[test]
fn mines_on_extreme_slopes() {
    for slope in [(0, 127), (-128, 127), (127, -128)] {
        let mut input = rich(65);
        input.elevation_slope = slope;
        input.rivers = vec![Crossing::North(0)];
        input.roads = vec![Crossing::South(0)];
        input.resources = BTreeSet::from([Resource::Ore]);
        check(&input, 4241);
    }
}

/// The shortest far sight tried: a sign at a fork has to show past the front of a house.
const NARROW: i32 = 8;

#[test]
fn narrow_fork_and_dry_plains() {
    let mut input = rich(64);
    input.resources.clear();
    input.roads.clear();
    input.rivers.clear();
    input.elevation_slope = (0, 0);
    for seed in [0, 12] {
        check(&input, seed);
    }
    input.tuning.sight_radius = 2;
    input.tuning.planned_sight_radius = NARROW;
    for seed in 0..32 {
        println!("seed={seed}");
        check(&input, seed);
    }
}

#[test]
fn slow_walking_still_covers_the_whole_region() {
    let mut input = RegionInput::default();
    input.tuning.walk_mm_per_second = 500;
    input.tuning.max_spacing_seconds = 60;
    check(&input, 0);
}
#[test]
fn crowded_districts_keep_their_approaches_and_slopes() {
    // Boundary cases found by the mixed width, slope and sight sweep.
    let seeds = [
        135, 539, 829, 870, 1054, 1860, 3579, 5057, 5705, 12930, 16954, 17478, 19048,
    ];
    for seed in seeds {
        let r = [64, 65, 71, 80, 96, 127, 128][seed as usize % 7];
        let mut input = rich(r);
        input.elevation_slope =
            [(0, 127), (-128, 127), (1, -1), (0, 0), (127, -128)][seed as usize % 5];
        if seed % 8 < 4 {
            input.tuning.sight_radius = 2;
            input.tuning.planned_sight_radius = NARROW;
        }
        if seed % 11 < 5 {
            input.rivers = vec![
                Crossing::North(0),
                Crossing::East(2 * r - 1),
                Crossing::South(0),
            ];
        }
        if seed % 17 < 5 {
            input.rivers.clear();
        }
        if seed % 13 < 5 {
            input.roads.clear();
        }
        if seed % 23 < 5 {
            input.resources.clear();
        }
        if seed % 19 < 5 {
            input.tuning.sight_radius = 3;
            input.tuning.planned_sight_radius = NARROW + 1;
        }
        if seed % 29 < 5 {
            input.tuning.min_spacing_seconds = r as u32 / 4;
        }
        if seed % 31 < 5 {
            input.rivers = vec![Crossing::North(0)];
        }
        if seed % 37 < 4 {
            input.tuning.max_spacing_seconds = input.tuning.min_spacing_seconds * 2 + 1;
        }
        println!("seed={seed} input={input:?}");
        check(&input, seed);
    }
}

// Start each order with the normal perception of someone standing at
// that destination. Copy the finished terrain, including collision and
// occlusion, without relying on the planner's distance field.
pub(super) fn walk_ticks(a: &Area, t: SurfaceTuning, from: Cell, to: Cell) -> Option<u64> {
    use crate::explore::{Event, MAX_TICKS_PER_ADVANCE};
    // Retain all land the player can perceive before the deadline, plus
    // the one unknown ring used for planning. A slow full-size region has
    // thousands of departures, so avoid copying the entire map for each.
    let reach = t.walking_tiles(t.max_spacing_seconds) + t.far_sight_radius + 1;
    let left = (from.x - reach).max(0);
    let top = (from.y - reach).max(0);
    let right = (from.x + reach + 1).min(a.width());
    let bottom = (from.y + reach + 1).min(a.height());
    let local = |c: Cell| Cell::new(c.x - left, c.y - top);
    let mut tiles = Vec::new();
    let mut heights = Vec::new();
    for y in top..bottom {
        for x in left..right {
            let c = Cell::new(x, y);
            tiles.push(a.tile(c).unwrap());
            let h = a.corners(c).unwrap();
            heights.push(h.nw);
            if x + 1 == right {
                heights.push(h.ne);
            }
        }
    }
    for x in left..right {
        let h = a.corners(Cell::new(x, bottom - 1)).unwrap();
        heights.push(h.sw);
        if x + 1 == right {
            heights.push(h.se);
        }
    }
    let area = Area::new(
        right - left,
        bottom - top,
        tiles,
        heights,
        vec![],
        local(from),
    )
    .unwrap();
    let mut world = World::with_tuning(area, 0, t).unwrap();
    let target = local(to).center();
    world.apply(Command::MoveTo(target)).ok()?;
    let limit = u64::from(t.max_spacing_seconds) * TICKS_PER_SECOND;
    for _ in 0..limit.div_ceil(MAX_TICKS_PER_ADVANCE) {
        for event in world.advance(TICK_MICROS * MAX_TICKS_PER_ADVANCE) {
            if let Event::Reached { position, tick } = event {
                return (position == target).then_some(tick);
            }
        }
    }
    None
}

/// Without walking: every destination has another one that is near enough as the crow flies, and
/// a way to one that is not hopelessly long. Whether a walk on it really ends in time, the planner
/// has decided, and the tests beside it hold that against real walks.
fn check_ways_on(a: &Area, t: SurfaceTuning, destinations: &[Cell]) {
    assert!(destinations.len() >= 2);
    // Spread from all destinations at once. Each cell keeps the first two that reach it, so that
    // the second one of a destination is its nearest neighbour.
    let mut reached = vec![[None; 2]; (a.width() * a.height()) as usize];
    let mut queue = VecDeque::new();
    let mut arrive = |queue: &mut VecDeque<_>, c: Cell, from: usize, steps: i64| {
        let known: &mut [Option<(usize, i64)>; 2] = &mut reached[idx(a, c)];
        if known.iter().flatten().all(|&(other, _)| other != from)
            && let Some(free) = known.iter_mut().find(|known| known.is_none())
        {
            *free = Some((from, steps));
            queue.push_back((c, from, steps));
        }
    };
    for (from, &c) in destinations.iter().enumerate() {
        arrive(&mut queue, c, from, 0);
    }
    while let Some((c, from, steps)) = queue.pop_front() {
        for n in adjacent(c).into_iter().filter(|&n| a.walkable(n)) {
            arrive(&mut queue, n, from, steps + 1);
        }
    }
    let mm = i128::from(t.walk_mm_per_second) * i128::from(t.max_spacing_seconds);
    let budget = |squared: i64| i128::from(squared) * i128::from(MILLIMETRES_PER_TILE).pow(2);
    for &c in destinations {
        let near = |&other: &Cell| other != c && budget(c.distance_squared(other)) <= mm.pow(2);
        assert!(destinations.iter().any(near), "alone {c:?}");
        // One who cuts every corner saves at most what a diagonal saves over its two sides.
        let way = reached[idx(a, c)][1].map(|(_, steps)| steps);
        assert!(
            way.is_some_and(|steps| budget(steps.pow(2)) <= 2 * mm.pow(2)),
            "the way on from {c:?} takes {way:?} steps"
        );
    }
}

/// The same with real walks, on finished land: from every destination someone gets to another one
/// in time.
fn check_onward_walks(input: &RegionInput, seed: u64) {
    let (a, destinations) = check(input, seed);
    let t = input.tuning;
    let limit = u64::from(t.max_spacing_seconds) * TICKS_PER_SECOND;
    let mm = t.walk_mm_per_second * i64::from(t.max_spacing_seconds);
    for &from in &destinations {
        // A geometric lower bound only eliminates impossible walks.
        // Try other destinations too if the closest one needs a detour.
        let mut others: Vec<_> = destinations
            .iter()
            .copied()
            .filter(|&c| {
                c != from
                    && i128::from(c.distance_squared(from))
                        * i128::from(MILLIMETRES_PER_TILE).pow(2)
                        <= i128::from(mm).pow(2)
            })
            .collect();
        others.sort_unstable_by_key(|c| c.distance_squared(from));
        assert!(
            others
                .iter()
                .any(|&to| walk_ticks(&a, t, from, to).is_some_and(|ticks| ticks <= limit)),
            "no other destination from {from:?} within {limit} ticks, candidates={others:?}"
        );
    }
}

#[test]
fn every_camp_has_an_onward_walk_within_a_short_budget() {
    // Nobody camps in the town, so the budget leads at least from the middle of its street out.
    let mut r = rich(64);
    r.tuning.min_spacing_seconds = 5;
    r.tuning.max_spacing_seconds = 20;
    for seed in 0..12 {
        check_onward_walks(&r, seed);
    }
}

#[test]
fn slow_walker_needs_another_destination_within_38_seconds() {
    let mut r = rich(64);
    r.tuning.walk_mm_per_second = 500;
    r.tuning.min_spacing_seconds = 18;
    r.tuning.max_spacing_seconds = 38;
    // The first layout of the second one leaves a destination without a way on, so that the
    // planner has to lay it out again.
    for seed in [580, 160] {
        check_onward_walks(&r, seed);
    }
}

#[test]
fn neighbouring_seeds_do_not_reuse_the_same_hills() {
    // With flat input all raised cells belong to hills or the ore ridge.
    // An index shifted by one reuses almost the entire footprint.
    let input = RegionInput {
        tuning: SurfaceTuning::for_radius(256),
        ..Default::default()
    };
    let mut previous = BTreeSet::new();
    for seed in 0..8 {
        let a = input.surface(seed).unwrap();
        let raised: BTreeSet<_> = (0..a.height())
            .flat_map(|y| (0..a.width()).map(move |x| Cell::new(x, y)))
            .filter(|&c| i32::from(a.corners(c).unwrap().nw) > SurfaceTuning::BASE_STEPS)
            .collect();
        assert!(!raised.is_empty());
        assert!(
            raised.intersection(&previous).count() * 2 < raised.len(),
            "seed {seed} repeats the preceding landscape"
        );
        previous = raised;
    }
}

#[test]
fn every_drawn_trail_joins_a_site_to_a_road() {
    // No fields, old roads or river approaches: all dirt here is trail.
    let input = RegionInput {
        tuning: SurfaceTuning::for_radius(256),
        ..Default::default()
    };
    for seed in 0..8 {
        let a = input.surface(seed).unwrap();
        let mut dirt = BTreeSet::new();
        for y in 0..a.height() {
            for x in 0..a.width() {
                let c = Cell::new(x, y);
                if a.tile(c).unwrap().ground == Ground::Dirt {
                    dirt.insert(c);
                }
            }
        }
        let starts: BTreeSet<_> = sites(&a)
            .filter_map(|(c, r)| {
                matches!(r, SiteRole::Camp | SiteRole::Cairn | SiteRole::Grove).then_some(c)
            })
            .collect();
        assert!(!dirt.is_disjoint(&starts));
        while let Some(first) = dirt.pop_first() {
            let mut queue = vec![first];
            let (mut site, mut road) = (false, false);
            while let Some(c) = queue.pop() {
                assert!(a.walkable(c));
                site |= starts.contains(&c);
                let mut degree = 0;
                for n in adjacent(c) {
                    match a.tile(n).map(|t| t.ground) {
                        Some(ground) if ground.is_road() => road = true,
                        Some(Ground::Dirt) => {
                            if dirt.remove(&n) {
                                queue.push(n);
                            }
                        }
                        _ => continue,
                    }
                    degree += 1;
                }
                assert!(
                    degree >= 2 || starts.contains(&c),
                    "stub at {c:?}, seed {seed}"
                );
            }
            assert!(site && road, "unconnected trail at {first:?}, seed {seed}");
        }
    }
}

#[test]
fn regional_inputs_vary_and_support_their_chains() {
    let mut inputs = Vec::new();
    for seed in (0..24).chain([u64::MAX]) {
        let t = SurfaceTuning::for_radius(64);
        let input = RegionInput::from_seed(seed, t);
        assert_eq!(input, RegionInput::from_seed(seed, t));
        assert_eq!(input.tuning, t);
        check(&input, seed);
        let first = input.surface(seed).unwrap();
        laid::forget(&input, seed);
        assert_eq!(first, input.surface(seed).unwrap());
        inputs.push(input);
    }
    for climate in [Climate::Cool, Climate::Temperate, Climate::Arid] {
        assert!(inputs.iter().any(|i| i.climate == climate));
    }
    for resource in [Resource::Ore, Resource::Timber, Resource::Farmland] {
        assert!(inputs.iter().any(|i| i.resources.contains(&resource)));
        assert!(inputs.iter().any(|i| !i.resources.contains(&resource)));
    }
    assert!(inputs.iter().any(|i| i.rivers.is_empty()));
    assert!(inputs.iter().any(|i| !i.rivers.is_empty()));
    assert!(
        inputs.windows(2).any(|p| p[0].rivers != p[1].rivers
            && !p[0].rivers.is_empty()
            && !p[1].rivers.is_empty())
    );
    assert!(inputs.windows(2).any(|p| p[0].roads != p[1].roads));
    assert!(
        inputs
            .windows(2)
            .any(|p| p[0].elevation_slope != p[1].elevation_slope)
    );
}

fn starting_features(a: &Area, t: SurfaceTuning) -> ([bool; 3], Option<i64>) {
    use crate::explore::ELEVATION_UNITS_PER_STEP;
    let start = a.start();
    let h = a.elevation(start.center()).unwrap();
    let r = t.walking_tiles(SurfaceTuning::START_LANDSCAPE.0);
    let mut kinds = [false; 3];
    let mut nearest = None;
    for y in start.y - r..=start.y + r {
        for x in start.x - r..=start.x + r {
            let c = Cell::new(x, y);
            let d = start.distance_squared(c);
            if d <= i64::from(r).pow(2)
                && let Some(tile) = a.tile(c)
            {
                if tile.feature == Some(Feature::Tree) {
                    kinds[0] = true;
                    nearest = Some(nearest.unwrap_or(d).min(d));
                }
                kinds[1] |= tile.ground == Ground::Water;
                kinds[2] |=
                    (a.elevation(c.center()).unwrap() - h).abs() >= ELEVATION_UNITS_PER_STEP;
            }
        }
    }
    (kinds, nearest)
}

#[test]
fn played_land_has_character_within_the_starting_walk() {
    for radius in [64, 127, 128, SurfaceTuning::MAX_RADIUS_M] {
        for seed in [0, 1, 2, u64::MAX] {
            let t = SurfaceTuning::for_radius(radius);
            let input = RegionInput::from_seed(seed, t);
            let mut world = World::seeded(seed, &input, Some(&CONTENT)).unwrap();
            let (kinds, _) = starting_features(world.area_mut(), t);
            assert!(
                kinds.into_iter().filter(|v| *v).count() >= SurfaceTuning::START_LANDSCAPE.1,
                "seed={seed}, radius={radius}, {kinds:?}"
            );
        }
    }
}

fn check_river(a: &Area, (east, south): (i8, i8), seed: u64) {
    use crate::explore::ELEVATION_UNITS_PER_STEP;
    let horizontal = east.abs() > south.abs();
    let reverse = if horizontal { east } else { south } > 0;
    let mut levels = Vec::new();
    let mut centres = Vec::new();
    let mut last = None;
    for k in 0..a.width() {
        let along = if reverse { a.width() - 1 - k } else { k };
        let mut water = Vec::new();
        for across in 0..a.width() {
            let c = if horizontal {
                Cell::new(along, across)
            } else {
                Cell::new(across, along)
            };
            if a.tile(c).unwrap().ground == Ground::Water {
                water.push(across);
                let level = a.elevation(c.center()).unwrap();
                if water.len() == 1 {
                    levels.push(level);
                }
                assert_eq!(
                    levels.last(),
                    Some(&level),
                    "sloping cross-section {seed} {c:?}"
                );
            }
        }
        let (&lo, &hi) = water
            .first()
            .zip(water.last())
            .unwrap_or_else(|| panic!("gap {seed} {k}"));
        assert_eq!(hi - lo + 1, water.len() as i32);
        if let Some((a, b)) = last {
            assert!(lo <= b && hi >= a, "disconnected river {seed} {k}");
        }
        last = Some((lo, hi));
        if k % 32 == 0 {
            centres.push(lo + hi);
        } // twice the centre
    }
    assert!(levels.windows(2).all(|w| w[0] >= w[1]), "uphill {seed}");
    assert!(levels[0] - levels.last().unwrap() >= ELEVATION_UNITS_PER_STEP);
    let directions: Vec<_> = centres
        .windows(2)
        .map(|w| w[1] - w[0])
        .filter(|v| v.abs() >= 4)
        .map(i32::signum)
        .collect();
    assert!(
        directions.windows(2).filter(|w| w[0] != w[1]).count() >= 6,
        "straight river {seed}"
    );
}

#[test]
fn regional_starts_vary_and_rivers_meander_downhill() {
    let mut shapes = LandShapes::default();
    let mut missing = [0; 3];
    let mut trees = Vec::new();
    for seed in 1..=20 {
        let input = RegionInput::from_seed(seed, SurfaceTuning::STANDARD);
        let area = input.surface(seed).unwrap();
        shapes.sample(&area);
        let (kinds, nearest) = starting_features(&area, input.tuning);
        assert!(
            kinds.into_iter().filter(|v| *v).count() >= SurfaceTuning::START_LANDSCAPE.1,
            "seed {seed}"
        );
        for (count, present) in missing.iter_mut().zip(kinds) {
            *count += usize::from(!present);
        }
        trees.extend(nearest);
        if !input.rivers.is_empty() {
            check_river(&area, input.elevation_slope, seed);
        }
    }
    shapes.check();
    assert!(missing.into_iter().all(|count| count > 0), "{missing:?}");
    assert!(20 - missing[1] >= 4);
    let near = *trees.iter().min().unwrap();
    let far = *trees.iter().max().unwrap();
    // sqrt(far) >= sqrt(near) + 25, squared twice.
    let delta = far - near - 25 * 25;
    assert!(delta >= 0 && delta * delta >= 50 * 50 * near, "{trees:?}");
}

// Independent probes on the finished terrain. Count a square shoulder
// when all four diagonals are as high as a square pyramid's at 3 m.
#[derive(Default)]
struct LandShapes {
    peaks: usize,
    squares: usize,
    roads: usize,
    elbows: usize,
    forks: usize,
}

impl LandShapes {
    fn sample(&mut self, a: &Area) {
        let road = |c| is_road(a, c);
        let height = |c| i32::from(a.corners(c).unwrap().nw);
        for y in 0..a.height() {
            for x in 0..a.width() {
                let c = Cell::new(x, y);
                if road(c) {
                    self.roads += 1;
                    let branches = || adjacent(c).into_iter().filter(|&n| road(n));
                    let mut arms = branches();
                    if let (Some(u), Some(v)) = (arms.next(), arms.next()) {
                        if arms.next().is_some() {
                            // Ignore tightly packed frontage and crossings.
                            let long = branches().filter(|&first| {
                                let (mut prev, mut at) = (c, first);
                                for _ in 1..6 {
                                    let mut onward =
                                        adjacent(at).into_iter().filter(|&n| n != prev && road(n));
                                    let (Some(next), None) = (onward.next(), onward.next()) else {
                                        return false;
                                    };
                                    (prev, at) = (at, next);
                                }
                                true
                            });
                            self.forks += usize::from(long.count() >= 3);
                        } else if u.x != v.x
                            && u.y != v.y
                            && [u, v].into_iter().all(|p| {
                                (2..=12)
                                    .all(|i| road(Cell::new(x + i * (p.x - x), y + i * (p.y - y))))
                            })
                        {
                            self.elbows += 1;
                        }
                    }
                }
                if x < 5 || y < 5 || x + 5 >= a.width() || y + 5 >= a.height() {
                    continue;
                }
                let peak = height(c);
                if peak >= 4
                    && adjacent(c).into_iter().all(|n| {
                        height(n) < peak
                            && height(Cell::new(x + 5 * (n.x - x), y + 5 * (n.y - y))) <= peak - 2
                    })
                {
                    self.peaks += 1;
                    if [-3, 3].into_iter().all(|i| {
                        [-3, 3]
                            .into_iter()
                            .all(|j| height(Cell::new(x + i, y + j)) >= peak - 3)
                    }) {
                        self.squares += 1;
                    }
                }
            }
        }
    }

    fn check(&self) {
        // At least 60% of the 61 long forks on 4d7ef6d (seeds 1..20).
        assert!(self.forks >= 37, "only {} long forks", self.forks);
        assert!(
            self.peaks > 0 && self.squares * 10 <= self.peaks,
            "{} square shoulders in {} peaks",
            self.squares,
            self.peaks
        );
        assert!(
            self.roads > 0 && self.elbows * 10000 <= self.roads * 6,
            "{} long elbows in {} road tiles",
            self.elbows,
            self.roads
        );
    }
}

#[test]
fn branch_leaves_room_for_the_cemetery_without_a_square_hook() {
    let input = RegionInput::from_seed(7, SurfaceTuning::STANDARD);
    let mut world = World::seeded(7, &input, Some(&CONTENT)).unwrap();
    let a = world.area_mut();
    let road = |x, y| a.tile(Cell::new(x, y)).unwrap().ground.is_road();
    // The through road forks west six metres south of the cemetery.
    let c = at(a, SiteRole::Cemetery);
    let y = c.y + 6;
    assert!((c.y..=y + 1).all(|row| road(c.x, row)));
    assert!(road(c.x - 1, y) && road(c.x - 2, y));
    assert!(!road(c.x - 1, y - 1));
    assert!(!(0..=4).all(|i| road(c.x - 3, y - i)));
    let reached = distances(a, &[c], true);
    assert!((3..=5).any(|n| reached[idx(a, Cell::new(c.x - n, y - 4))] < i32::MAX));
}

// Inspect finished trees, independently of the planner's vegetation field.
// The tree reserved beside the yard cannot by itself establish a forest.
fn stand_size(a: &Area, yard: Cell, r: i32) -> usize {
    (yard.y - r..=yard.y + r)
        .flat_map(|y| (yard.x - r..=yard.x + r).map(move |x| Cell::new(x, y)))
        .filter(|&c| {
            (2..=i64::from(r).pow(2)).contains(&yard.distance_squared(c))
                && a.tile(c)
                    .is_some_and(|tile| tile.feature == Some(Feature::Tree))
        })
        .count()
}

#[test]
fn logging_sites_have_a_stand_beyond_the_adjacent_tree() {
    let mut sparse = Vec::new();
    for seed in [857486107, 95388797, 177840769, 10] {
        for radius in [64, 128, 768] {
            let t = SurfaceTuning::for_radius(radius);
            let input = RegionInput::from_seed(seed, t);
            let a = input.surface(seed).unwrap();
            let yard = at(&a, SiteRole::LoggingSite);
            let trees = stand_size(&a, yard, t.sight_radius);
            println!("seed={seed} radius={radius} yard={yard:?} other trees={trees}");
            if trees < 3 {
                sparse.push((seed, radius, yard, trees));
            }
        }
    }
    assert!(sparse.is_empty(), "isolated yards: {sparse:?}");
}

#[test]
fn dry_logging_approaches_leave_a_reachable_stand() {
    let t = SurfaceTuning::for_radius(64);
    for seed in [16614, 25607] {
        let input = RegionInput::from_seed(seed, t);
        let mut world = World::seeded(seed, &input, Some(&CONTENT)).unwrap();
        let a = world.area_mut();
        laid::forget(&input, seed);
        assert_eq!(
            a,
            World::seeded(seed, &input, Some(&CONTENT))
                .unwrap()
                .area_mut()
        );
        let yard = at(a, SiteRole::LoggingSite);
        assert!(distances(a, &[a.start()], true)[idx(a, yard)] < i32::MAX);
        assert!(
            adjacent(yard)
                .iter()
                .any(|&c| a.tile(c).unwrap().feature == Some(Feature::Tree))
        );
        assert!(stand_size(a, yard, t.sight_radius) >= 3);
    }
}
