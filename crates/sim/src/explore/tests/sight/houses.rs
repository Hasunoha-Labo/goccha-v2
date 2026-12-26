//! What one learns of a building by looking at it from outside (#240). One wall in sight tells how
//! far it reaches; only its front tells what it is for.
use super::super::super::*;
use super::super::support::*;
use crate::explore::area::{covered, level_town};
use crate::explore::house::outside;
use crate::explore::knowledge::Knowledge;
use crate::explore::surface::{BuildingRole, Livelihood};
use goccha_map::{Building, Facing};
use std::collections::BTreeSet;

const AT: Cell = Cell::new(15, 15);
/// Out of sight of everything built at [`AT`].
const FAR: Cell = Cell::new(1, 1);

/// Tries `check` around every kind of building from every side; it answers whether the building was
/// seen. Both have to happen.
fn from_everywhere(check: impl Fn(&Area, (EntityId, &Building), Cell) -> bool) {
    let mut seen = [0, 0];
    use BuildingRole::*;
    for of in [
        GeneralStore,
        TavernInn,
        TownHall,
        Chapel,
        Workshop(Livelihood::Farming),
        House,
    ] {
        for front in [Facing::South, Facing::East, Facing::North, Facing::West] {
            for draw in 0..3 {
                let (mut area, built) = level_town((44, 44), &[(of, AT, front, draw)]);
                area.raise(built.clone()).unwrap();
                let (id, building) = &built[0];
                for eye in all_cells(&area).filter(|&c| area.walkable(c)).step_by(5) {
                    seen[usize::from(check(&area, (*id, building), eye))] += 1;
                }
            }
        }
    }
    assert!(seen.iter().all(|&n| n > 1000), "{seen:?}");
}

fn looked(area: &Area, eye: Cell) -> Knowledge {
    let mut k = Knowledge::new(area, SurfaceTuning::STANDARD);
    k.perceive(area, eye, 0);
    k
}

#[test]
fn one_wall_shows_how_far_a_house_reaches_and_only_its_front_what_it_is_for() {
    from_everywhere(|area, (id, building), eye| {
        let k = looked(area, eye);
        let sees = seen_in_detail(area, eye);
        let walls: Vec<Cell> = covered(building).collect();
        let seen = walls.iter().any(|c| sees.contains(c));

        let told = k.entities();
        assert_eq!(told.iter().any(|e| e.id == id), seen, "from {eye:?}");
        assert_eq!(k.buildings_since(area, 0).len(), usize::from(seen));
        // The planner goes around all of it at once, or knows of nothing in the way.
        for &c in &walls {
            assert_eq!(k.walkable(area, c), !seen, "{c:?} from {eye:?}");
        }
        // But a wall it has not seen is not told as seen.
        let known: BTreeSet<Cell> = k.land_since(0).iter().map(|l| l.cell).collect();
        assert_eq!(known, sees, "from {eye:?}");

        let standing = area.building(id).unwrap().0;
        let front = standing.front();
        let role = told.iter().find_map(|e| e.detail);
        assert_eq!(
            role,
            (sees.contains(&standing.door) && sees.contains(&front))
                .then(|| area.role(id).unwrap()),
            "from {eye:?}"
        );
        seen
    });
}

#[test]
fn a_house_is_told_as_it_shows_from_outside_and_again_when_it_goes_out_of_sight() {
    from_everywhere(|area, (id, building), eye| {
        let mut k = looked(area, eye);
        let told = k.buildings_since(area, 0);
        let Some(view) = told.first() else {
            return false;
        };
        assert_eq!(view.at, building.at);
        assert!(view.visible);
        let storeys: Vec<_> = building.storeys.iter().map(|s| outside(&s.plan)).collect();
        assert_eq!(view.storeys, storeys);

        let (before, role) = (k.revision(), k.entities()[0].detail);
        assert!(k.buildings_since(area, before).is_empty());
        k.perceive(area, FAR, 1);
        let gone = k.buildings_since(area, before);
        assert_eq!(gone.len(), 1, "from {eye:?}");
        assert!(!gone[0].visible);
        // What was learned of it stays.
        let kept = k.entities();
        assert_eq!((kept[0].id, kept[0].detail), (id, role));
        assert!(covered(building).all(|c| !k.walkable(area, c)));
        true
    });
}

#[test]
fn a_house_is_noticed_by_its_real_size_from_any_wall_and_hides_its_use_and_land_until_near() {
    use BuildingRole::*;
    let place = Cell::new(190, 18);
    for (role, front, draw) in [
        (House, Facing::West, 0),
        (GeneralStore, Facing::West, 1),
        (TavernInn, Facing::West, 0),
        (Chapel, Facing::South, 0),
    ] {
        let (mut area, built) = level_town((220, 44), &[(role, place, front, draw)]);
        area.raise(built.clone()).unwrap();
        let (id, building) = &built[0];
        let standing = *area.building(*id).unwrap().0;
        let fallback = noticing::feature(Feature::House).unwrap();
        assert!(
            standing.longest > fallback,
            "{role:?} longest {} must exceed 1-cell fallback {fallback}",
            standing.longest
        );
        for cell in covered(building) {
            let idx = area.index(cell).unwrap();
            let found = area.standing_near(cell, 0).find(|s| s.index == idx);
            assert_eq!(found.map(|s| s.longest), Some(standing.longest));
        }

        // Farther than far_sight_radius (160 m): unseen.
        let mut world = World::new(area.clone(), SEED);
        world.set_down(Cell::new(1, 20).center());
        assert!(world.buildings_since(0).is_empty());
        assert!(world.observe().entities.is_empty());
        assert!(world.land_afar().is_empty());

        // Within far_sight_radius (160 m) but well beyond detail sight (8 m): noticed from afar.
        let mid = Cell::new(50, 20);
        let rev_before = world.observe().land_revision;
        world.set_down(mid.center());
        let seen_walls: Vec<Cell> = covered(building)
            .filter(|&c| world.land_at(c).is_some())
            .collect();
        assert!(!seen_walls.is_empty(), "{role:?} not noticed from {mid:?}");
        assert!(
            seen_walls.len() < covered(building).count(),
            "{role:?} back walls must stay hidden from afar"
        );
        let afar = world.land_afar();
        for &c in &seen_walls {
            assert!(afar.contains(&c), "{c:?} must be marked afar");
            assert!(!world.land_is_near(c), "{c:?} must not be near");
        }
        // Surrounding land around the distant house must NOT open when noticing the house.
        for view in world
            .land_since(rev_before)
            .into_iter()
            .filter(|v| v.visible)
        {
            let d2 = mid.distance_squared(view.cell);
            if d2 > i64::from(SurfaceTuning::STANDARD.sight_radius).pow(2) {
                assert!(
                    covered(building).any(|w| w == view.cell),
                    "surrounding cell {:?} opened from afar",
                    view.cell
                );
            }
        }
        // Use/role stays hidden, building outside is reported visible, and save/resume matches.
        let entities = world.observe().entities;
        assert_eq!(entities.len(), 1);
        assert_eq!((entities[0].id, entities[0].detail), (*id, None));
        let shown = world.buildings_since(0);
        assert_eq!(shown.len(), 1);
        assert!(shown[0].visible);
        let resumed = world.save_state().rebuild().expect("resume from afar");
        assert!(resumed == world);
        assert_eq!(resumed.land_afar(), afar);
        assert_eq!(resumed.observe().entities, entities);

        // Moving back out of range remembers the house without leaking its role.
        let rev = world.observe().land_revision;
        world.set_down(Cell::new(1, 20).center());
        let gone = world.buildings_since(rev);
        assert_eq!(gone.len(), 1);
        assert!(!gone[0].visible);
        assert_eq!(world.observe().entities[0].detail, None);
        assert_eq!(world.land_afar(), afar);

        // Approaching the front promotes wall cells out of afar and reveals the role.
        world.set_down(standing.front().center());
        assert_eq!(
            world.observe().entities[0].detail,
            Some(SiteRole::Building {
                settlement: Settlement::Town,
                role,
            })
        );
        assert!(world.land_is_near(standing.front()));
        assert!(covered(building).any(|c| world.land_is_near(c)));
        let resumed = world.save_state().rebuild().expect("resume near");
        assert!(resumed == world);
    }

    // With a raised far_sight_radius, reach scales with 73 * building.longest (exceeding 1-cell reach).
    let (mut area, built) = level_town((560, 24), &[(House, Cell::new(540, 8), Facing::West, 0)]);
    area.raise(built.clone()).unwrap();
    let (id, building) = &built[0];
    let longest = area.building(*id).unwrap().0.longest;
    let reach_m = (73 * longest) / UNITS_PER_TILE;
    assert!(reach_m > 300 && reach_m < 530, "unexpected reach {reach_m}");
    let tuning = SurfaceTuning {
        far_sight_radius: 550,
        ..SurfaceTuning::STANDARD
    };
    let mut k = Knowledge::of_traveller(&area, tuning);
    // Old 1-cell reach was 73 * 2592 / 1024 = 184 m; real house reaches ~reach_m.
    k.perceive(&area, Cell::new(540 - reach_m + 5, 10), 0);
    assert!(
        covered(building).any(|c| k.land_at(c).is_some()),
        "real-size house (longest={longest}, reach={reach_m}) must be noticed inside 73 * longest"
    );
    assert_eq!(k.entities()[0].detail, None);
    let mut k_too_far = Knowledge::of_traveller(&area, tuning);
    k_too_far.perceive(&area, Cell::new(540 - reach_m - 10, 10), 0);
    assert!(
        covered(building).all(|c| k_too_far.land_at(c).is_none()),
        "house (longest={longest}, reach={reach_m}) must not be noticed beyond 73 * longest"
    );
}

#[test]
fn generated_town_houses_are_noticed_from_afar_without_opening_surrounding_land() {
    let tuning = SurfaceTuning::for_radius(128);
    for seed in [1, 7, 19, 42] {
        let region = RegionInput::from_seed(seed, tuning);
        let area = region.surface(seed).unwrap();
        let start = area.start();
        let mut found_afar_house = false;
        // Look from several open cells 22..80 m outside the starting gate.
        'vantage: for radius in [22, 34, 48, 64, 80] {
            for (dx, dy) in [
                (radius, 0),
                (-radius, 0),
                (0, radius),
                (0, -radius),
                (radius, radius),
                (-radius, radius),
                (radius, -radius),
                (-radius, -radius),
            ] {
                let eye = Cell::new(start.x + dx, start.y + dy);
                if !area.contains(eye) || !area.walkable(eye) {
                    continue;
                }
                let mut k = Knowledge::of_traveller(&area, tuning);
                k.perceive(&area, eye, 0);
                let afar = k.land_afar();
                let house_afar: Vec<Cell> = afar
                    .iter()
                    .copied()
                    .filter(|&c| area.building_over(c).is_some())
                    .collect();
                if house_afar.is_empty() {
                    continue;
                }
                // No open non-standing ground cell beyond detail sight may open.
                for view in k.land_since(0) {
                    let d2 = eye.distance_squared(view.cell);
                    if d2 > i64::from(tuning.sight_radius).pow(2) {
                        assert!(
                            view.tile.feature.is_some()
                                || area
                                    .places_at(area.index(view.cell).unwrap())
                                    .next()
                                    .is_some(),
                            "seed {seed}: bare ground {:?} opened from afar at {eye:?}",
                            view.cell
                        );
                    }
                }
                // Every building only noticed from afar hides its role until its front is near.
                for entity in k.entities() {
                    if let Some((standing, _)) = area.building(entity.id)
                        && !k.land_is_near(standing.front())
                    {
                        assert_eq!(
                            entity.detail, None,
                            "seed {seed}: building {:?} leaked role from afar at {eye:?}",
                            entity.id
                        );
                    }
                }
                let mut probe = World::new(area.clone(), seed);
                probe.set_down(eye.center());
                let resumed = probe.save_state().rebuild().expect("resume generated afar");
                assert!(resumed == probe);
                found_afar_house = true;
                break 'vantage;
            }
        }
        assert!(
            found_afar_house,
            "seed {seed}: never spotted a town house from afar"
        );
    }
}
