//! This module is a client. It never receives a map, a seed or a target.
use std::collections::{BTreeMap, BTreeSet, VecDeque};

use goccha_sim::explore::{
    Cell, Command, EntityId, EntityKind, Event, Feature, Ground, LandView, Observation, Rejected,
    SiteRole, SurfaceTuning, TICK_MICROS, TICKS_PER_SECOND, World,
};

type Land = BTreeMap<Cell, LandView>;

#[derive(Debug, PartialEq, Eq)]
pub struct Walk {
    pub left_town: bool,
    pub distant_landmark: bool,
    pub saw_nearby_landmark: bool,
    pub discovered: bool,
    pub arrived: bool,
    pub land: Land,
}

impl Walk {
    pub fn reached(&self) -> bool {
        self.left_town && self.distant_landmark && self.discovered && self.arrived
    }
}

fn neighbours(c: Cell) -> [Cell; 4] {
    [
        Cell::new(c.x - 1, c.y),
        Cell::new(c.x + 1, c.y),
        Cell::new(c.x, c.y - 1),
        Cell::new(c.x, c.y + 1),
    ]
}

// Prefer an entrance, then unexplored stretches of road, then open terrain
// towards a landmark. Flood only observed walkable ground, including memory.
fn destination(o: &Observation, land: &Land, tried: &BTreeSet<Cell>) -> Option<Cell> {
    let here = o.player.cell;
    let mut queue = VecDeque::from([here]);
    let mut seen = BTreeSet::from([here]);
    let mut best = None;
    while let Some(c) = queue.pop_front() {
        let tile = land[&c].tile;
        if c != here && !tried.contains(&c) {
            if o.entities
                .iter()
                .any(|e| e.kind == EntityKind::DungeonEntrance && e.cell == c)
            {
                return Some(c);
            }
            let road = tile.ground.is_road() || tile.ground == Ground::Dirt;
            let edge = neighbours(c).iter().any(|n| !land.contains_key(n));
            let distance = o
                .entities
                .iter()
                .filter(|e| e.kind == EntityKind::Landmark)
                .map(|e| c.distance_squared(e.cell))
                .min()
                .unwrap_or_default();
            let rank = (!road, !edge, distance, here.distance_squared(c), c);
            best = Some(best.map_or(rank, |old| rank.min(old)));
        }
        for n in neighbours(c) {
            if land.get(&n).is_some_and(|l| l.tile.walkable(l.corners)) && seen.insert(n) {
                queue.push_back(n);
            }
        }
    }
    best.map(|(_, _, _, _, cell)| cell)
}

// Independent line check using the projections of cell squares onto the
// normal to the sight line. At an exact corner either side can be clear.
fn in_detail(land: &Land, eye: Cell, target: Cell, detail2: i64) -> bool {
    if eye.distance_squared(target) > detail2 {
        return false;
    }
    let clear = |c| {
        land.get(&c).is_some_and(|l| {
            l.visible && !l.tile.ground.opaque() && !l.tile.feature.is_some_and(Feature::opaque)
        })
    };
    let (dx, dy) = (target.x - eye.x, target.y - eye.y);
    let span = dx.abs() + dy.abs();
    for x in eye.x.min(target.x)..=eye.x.max(target.x) {
        for y in eye.y.min(target.y)..=eye.y.max(target.y) {
            let c = Cell::new(x, y);
            if c == eye || c == target || clear(c) {
                continue;
            }
            let cross = (x - eye.x) * dy - (y - eye.y) * dx;
            let offset = 2 * cross.abs();
            let opposite = Cell::new(x - (cross * dy).signum(), y + (cross * dx).signum());
            if offset < span || offset == span && !clear(opposite) {
                return false;
            }
        }
    }
    true
}

fn merge(
    land: &mut Land,
    seen_landmarks: &mut BTreeSet<EntityId>,
    roles: &mut BTreeMap<EntityId, SiteRole>,
    delta: Vec<LandView>,
    o: &Observation,
    detail2: i64,
    far2: i64,
) {
    for l in delta {
        let place = match l.tile.feature {
            Some(Feature::Landmark) => Some((EntityKind::Landmark, "landmark")),
            Some(Feature::Entrance) => Some((EntityKind::DungeonEntrance, "entrance")),
            _ => None,
        };
        if let Some((kind, name)) = place {
            if !l.visible {
                assert_eq!(
                    land.get(&l.cell).map(|old| old.tile),
                    Some(l.tile),
                    "unseen {name} in memory"
                );
            }
            assert!(
                o.entities
                    .iter()
                    .any(|e| e.kind == kind && e.visible == l.visible && e.cell == l.cell),
                "{name} tile without matching entity at {:?}",
                l.cell
            );
        }
        land.insert(l.cell, l);
    }
    // Tall landmarks remain visible over obstacles even at close range.
    // Check their distance even on ticks without a delta for the landmark.
    let eye = o.player.cell;
    let check_landmark = |cell| {
        let d2 = eye.distance_squared(cell);
        assert!(
            d2 <= far2,
            "landmark beyond far sight: {cell:?} from {eye:?}"
        );
    };
    for l in land.values() {
        if l.visible && l.tile.feature == Some(Feature::Landmark) {
            check_landmark(l.cell);
        }
    }
    for e in &o.entities {
        assert_eq!(e.cell, e.position.cell());
        // A role is told by a close look, or by what stands there and is like nothing else, and
        // stays as told whatever comes after. The front of a building is a cell beside its door.
        let looks = matches!(e.detail, Some(SiteRole::Camp | SiteRole::Cairn));
        let door = matches!(e.detail, Some(SiteRole::Building { .. }));
        let near = [e.cell].into_iter().chain(neighbours(e.cell));
        let mut near = near.take(if door { 5 } else { 1 });
        if e.visible && (looks || near.any(|c| in_detail(land, eye, c, detail2))) {
            roles.extend(e.detail.map(|role| (e.id, role)));
        }
        assert_eq!(e.detail, roles.get(&e.id).copied(), "leaked or lost {e:?}");
        match e.kind {
            EntityKind::Site => {
                // One wall tells that a building stands there, and not what for. Its rows are 16 at most.
                match e.detail {
                    Some(SiteRole::Building { .. }) | None => {
                        let own = land.get(&e.cell).is_some_and(|l| l.visible == e.visible);
                        assert!(
                            own || land.values().any(|l| {
                                let wall = l.tile.feature == Some(Feature::House);
                                let near = e.cell.distance_squared(l.cell) <= 2 * 16_i64.pow(2);
                                wall && near && (l.visible || !e.visible)
                            }),
                            "site without visible cell or wall {e:?}"
                        );
                    }
                    Some(_) => assert_eq!(e.visible, land[&e.cell].visible),
                }
            }
            EntityKind::Landmark => {
                let l = land.get(&e.cell).expect("landmark on unperceived land");
                assert_eq!(l.tile.feature, Some(Feature::Landmark));
                assert_eq!(e.visible, l.visible);
                if e.visible {
                    seen_landmarks.insert(e.id);
                    check_landmark(e.cell);
                    assert_eq!(e.last_seen_tick, o.tick);
                } else {
                    assert!(
                        seen_landmarks.contains(&e.id),
                        "landmark first disclosed as memory"
                    );
                    assert!(e.last_seen_tick < o.tick);
                }
            }
            EntityKind::Stair => panic!("a stair on the surface {e:?}"),
            EntityKind::DungeonEntrance => {
                let l = land.get(&e.cell).expect("entrance on unperceived land");
                // A shaft is the back way into one.
                let ways = [Some(Feature::Entrance), Some(Feature::Shaft)];
                assert!(ways.contains(&l.tile.feature), "{e:?} on {:?}", l.tile);
                assert_eq!(e.visible, l.visible);
                if e.visible {
                    // From further off the land between is not known here, so only the distance
                    // can be checked.
                    let d2 = eye.distance_squared(e.cell);
                    assert!(
                        d2 <= far2 && (d2 > detail2 || in_detail(land, eye, e.cell, detail2)),
                        "entrance beyond sight {e:?}"
                    );
                    assert_eq!(e.last_seen_tick, o.tick);
                }
            }
        }
    }
}

fn check_full_land(land: &Land, world: &World, replay: &World) {
    let full = world.land_since(0);
    assert_eq!(full, replay.land_since(0));
    assert_eq!(full.len(), land.len());
    assert_eq!(
        land,
        &full.into_iter().map(|l| (l.cell, l)).collect::<Land>()
    );
}

// Replay every command and tick in an independently constructed world.
// One tick at a time so no intermediate leak or arrival can be skipped.
pub fn play(make: impl Fn() -> World, tuning: SurfaceTuning) -> Walk {
    let (mut world, mut replay) = (make(), make());
    let detail2 = i64::from(tuning.sight_radius).pow(2);
    let far2 = i64::from(tuning.far_sight_radius).pow(2);
    let mut o = world.observe();
    let start = o.player.cell;
    let mut result = Walk {
        left_town: false,
        distant_landmark: o.entities.iter().any(|e| {
            let d2 = start.distance_squared(e.cell);
            e.visible && e.kind == EntityKind::Landmark && detail2 < d2 && d2 <= far2
        }),
        saw_nearby_landmark: false,
        discovered: false,
        arrived: false,
        land: Land::new(),
    };
    let mut tried = BTreeSet::from([start]);
    let mut revision = 0;
    let mut events = Vec::new();
    let mut previous = start;
    let mut town_start = false;
    let mut noticed = BTreeSet::new();
    let mut seen_landmarks = BTreeSet::new();
    let mut roles = BTreeMap::new();
    let mut discovered = BTreeSet::new();
    let mut approached = BTreeSet::new();
    let mut walked = false;
    // A bounded search, allowing for detours. This is not a shortest-path test.
    let limit = TICKS_PER_SECOND * u64::from(tuning.max_spacing_seconds);
    for tick in 0..=limit {
        assert_eq!(o.tick, tick);
        assert_eq!(o, replay.observe());
        let delta = world.land_since(revision);
        assert_eq!(delta, replay.land_since(revision));
        merge(
            &mut result.land,
            &mut seen_landmarks,
            &mut roles,
            delta,
            &o,
            detail2,
            far2,
        );
        revision = o.land_revision;
        let here = o.player.cell;
        result.saw_nearby_landmark |= o.entities.iter().any(|e| {
            e.visible && e.kind == EntityKind::Landmark && here.distance_squared(e.cell) <= detail2
        });
        walked |= here != start;
        if tick == 0 {
            // Until towns have boundaries, use a road by a house as the
            // outskirts and walking beyond the initial detail radius as departure.
            town_start = result.land[&start].tile.ground.is_road()
                && result
                    .land
                    .values()
                    .any(|l| l.visible && l.tile.feature == Some(Feature::House));
        }
        result.left_town |= town_start && here.distance_squared(start) > detail2;
        for event in &events {
            if let Event::Arrived { entity, tick: at } = *event {
                let e = o
                    .entities
                    .iter()
                    .find(|e| e.id == entity)
                    .expect("arrival at unknown entity");
                assert!(e.visible && e.cell == here && previous != here && tick == at);
                if e.kind == EntityKind::DungeonEntrance {
                    assert!(!result.arrived);
                    result.arrived = true;
                    result.discovered = discovered.contains(&entity);
                }
            }
        }
        if result.arrived {
            break;
        }
        if previous != here {
            assert!(
                !o.entities
                    .iter()
                    .any(|e| e.kind == EntityKind::DungeonEntrance && e.cell == here),
                "entered without Arrived"
            );
        }
        if tick == limit {
            break;
        }
        let mut new_goal = false;
        for e in o
            .entities
            .iter()
            .filter(|e| e.kind == EntityKind::DungeonEntrance)
        {
            if noticed.insert(e.id) {
                assert!(e.visible, "first disclosed as memory");
                discovered.insert(e.id);
                result.discovered = true;
            }
            // Only from here is the land around it known.
            let close = here.distance_squared(e.cell) <= detail2;
            new_goal |= close && approached.insert(e.id);
        }
        if o.player.destination.is_none() || new_goal {
            // A missing departure cue must fail even if an entrance is nearby.
            if walked && !result.distant_landmark {
                break;
            }
            let Some(target) = destination(&o, &result.land, &tried) else {
                break;
            };
            tried.insert(target);
            let command = Command::MoveTo(target.center());
            let answer = world.apply(command);
            assert_eq!(answer, replay.apply(command));
            assert_eq!(answer, Ok(()), "known walkable route");
            // No tick has elapsed. These orders always target known, walkable
            // centres and never replace a held direction.
            let after = world.observe();
            assert_eq!(after, replay.observe());
            let delta = world.land_since(revision);
            assert_eq!(delta, replay.land_since(revision));
            assert!(delta.is_empty(), "MoveTo changed perceived land");
            merge(
                &mut result.land,
                &mut seen_landmarks,
                &mut roles,
                delta,
                &after,
                detail2,
                far2,
            );
            check_full_land(&result.land, &world, &replay);
            let mut expected = o;
            expected.player.requested_destination = Some(target.center());
            expected.player.destination = Some(target.center());
            assert_eq!(after, expected, "MoveTo changed more than the destination");
        }
        previous = here;
        events = world.advance(TICK_MICROS);
        assert_eq!(events, replay.advance(TICK_MICROS));
        o = world.observe();
    }
    assert!(walked, "no walk");
    check_full_land(&result.land, &world, &replay);
    let before = world.observe();
    assert_eq!(
        world.apply(Command::SetTimeScale { num: 1, den: 0 }),
        Err(Rejected::TimeScaleOutOfRange)
    );
    assert_eq!(world.observe(), before);
    assert_eq!(world.land_since(0), replay.land_since(0));
    result
}
