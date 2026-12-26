//! Animals where caves open that people walk into: none is placed there, none sets foot on the
//! steps, and no flight ends before them.
use super::*;
use crate::explore::surface::SiteRole;
use crate::explore::surface::mouths::{self, OUTCROP};

fn mouths_of(area: &Area) -> Vec<Cell> {
    let steps = |p: &&crate::explore::Place| area.walk_steps(p.id).is_some();
    let cells = area.places().iter().filter(steps);
    cells.map(|p| p.position.cell()).collect()
}

/// The shipped species, and others of any body that a species may have.
fn species(draw: &mut Draw) -> (Content, Vec<String>) {
    let mut ids = vec![CONTENT.animals()[0].id.as_str().to_owned()];
    let mut changes = Vec::new();
    for radius in [draw.range(1, 120), draw.range(121, 327), 328] {
        let id = format!("body_{radius}");
        let mut made = made_up_species(SpeciesSpec {
            id: &id,
            hp: 4,
            nerve: 50,
            sight: 12_288,
            run_mm_s: draw.range(2_000, 9_000) as u32,
            breath_s: 10,
            grip_mm_s2: draw.range(8_000, 30_000) as u32,
            diet: "grass",
            layer_of: "flesh",
            layer_depth: 120,
        });
        made["body"]["walk_radius_units"] = json!(radius);
        made["body"]["struck_radius_units"] = json!(radius.max(240));
        ids.push(id.clone());
        changes.push((id, made));
    }
    let changes: Vec<_> = changes
        .iter()
        .map(|(id, made)| Change::new(Kind::Animal, Some(id), "", made.clone()))
        .collect();
    (CONTENT.with(&changes).unwrap(), ids)
}

/// Someone stands before a mouth or follows, and the animal between them runs.
#[test]
fn a_flight_neither_enters_a_mouth_nor_ends_before_it() {
    std::thread::scope(|all| {
        for seed in 1..=4 {
            all.spawn(move || flights(seed));
        }
    });
}

fn flights(seed: u64) {
    let mut draw = Draw(seed);
    let region = RegionInput::from_seed(seed, SurfaceTuning::STANDARD);
    let mut area = region.surface(seed).unwrap();
    area.trace();
    mouths::open(&mut area, seed, 40);
    let caves = mouths_of(&area);
    let (content, ids) = species(&mut draw);
    for kind in &ids {
        let began = [(kind.as_str(), caves[0].center())];
        let (mut w, animals) = staged(area.clone(), seed, &content, &began);
        let (id, hero) = (animals[0], w.control.0);
        let radius = w.individuals.fighter(id).unwrap().walk_radius();
        let fresh = w.individuals.animal(id).unwrap();
        let mut before_a_mouth = 0;
        for &cave in caves.iter().take(60) {
            let c = cave.center();
            let mut near = |x: i32, from: i32, to: i32| Pos {
                x: c.x + draw.range(-x, x),
                y: c.y + draw.range(from, to),
            };
            let (at, from) = (near(1500, 900, 3000), near(3000, 2000, 6000));
            let clear = |w: &World, r, a, b| {
                motion::sweep_clear(|c| c != cave && w.area.walkable(c), r, a, b)
            };
            if !clear(&w, radius, at, at) || !clear(&w, 400, from, from) || within(at, from, 900) {
                continue;
            }
            let follows = draw.range(0, 1) == 1;
            let (area, tuning, tick) = (&w.area, w.tuning, w.tick);
            w.individuals
                .change_plane(hero, Plane::default(), from, |plane, knowledge| {
                    knowledge.change_plane(plane, Plane::default(), area, tuning);
                    knowledge.perceive(area, from.cell(), tick);
                });
            w.individuals.move_body(id, |pos, motion| {
                *pos = at;
                *motion = Motion::new(MoveIntent::new(0, -1));
            });
            let animal = Animal {
                act: AnimalAct::Looking,
                act_end_tick: tick + 5000,
                next_think_tick: tick + 1,
                last_seen_tick: tick,
                ..fresh.clone()
            };
            w.individuals.set_animal(id, animal);
            let (mut held, mut came) = (0, false);
            for _ in 0..512 {
                let old = w.position(id);
                if follows {
                    let h = w.position(hero);
                    let to = (i64::from(old.x - h.x), i64::from(old.y - h.y));
                    let near = within(h, old, 1330);
                    let go = if near {
                        MoveIntent::STOP
                    } else {
                        MoveIntent::new(to.0, to.1)
                    };
                    w.apply(Command::SetMove(go)).unwrap();
                }
                w.advance(TICK_MICROS);
                let new = w.position(id);
                assert!(
                    clear(&w, radius, old, new),
                    "{seed} {kind}: from {old:?} to {new:?} into {cave:?}"
                );
                assert_eq!(w.individuals.plane(id), Plane::default());
                let fleeing = w.individuals.animal(id).unwrap().fleeing;
                came |= fleeing && new.cell() == Cell::new(cave.x, cave.y + 1);
                let here = fleeing && within(new, c, 2 * UNITS_PER_TILE);
                held = if here { held + 1 } else { 0 };
                assert!(
                    held < 4 * TICKS_PER_SECOND,
                    "{seed} {kind}: held at {new:?} before {cave:?} by {:?}",
                    w.position(hero)
                );
                if w.individuals.plane(hero) != Plane::default() {
                    break;
                }
            }
            before_a_mouth += u32::from(came);
        }
        assert!(before_a_mouth > 5, "{seed} {kind}: {before_a_mouth}");
    }
}

/// The start of a journey lies far from every cave. Here it lies among many.
#[test]
fn no_animal_is_placed_at_a_mouth() {
    let encounter = Encounter::new(COMBAT, &CONTENT).unwrap();
    let mut placed = 0;
    for seed in 0..24 {
        let mut draw = Draw(seed);
        let region = RegionInput::from_seed(seed, SurfaceTuning::for_radius(64));
        let mut area = region.surface(seed).unwrap();
        let start = area.start();
        let mut cells = Vec::new();
        for y in (-36..=36).step_by(9) {
            for x in (-36..=36).step_by(9) {
                let c = Cell::new(
                    start.x + x + draw.range(-2, 2),
                    start.y + y + draw.range(-2, 2),
                );
                let free = |c| {
                    let tile = area.tile(c);
                    tile.is_some_and(|t| t.feature.is_none() && t.ground == Ground::Grass)
                };
                let whole = OUTCROP
                    .iter()
                    .all(|(x, y)| free(Cell::new(c.x + x, c.y + y)));
                if free(c) && whole && c.distance_squared(start) > 25 {
                    cells.push(c);
                }
            }
        }
        area.open_entrances(cells, SiteRole::Entrance(mouths::KIND), &OUTCROP);
        let caves = mouths_of(&area);
        let mut w = World::from_surface(area, seed, SurfaceTuning::STANDARD);
        w.place_animals(&encounter);
        for id in w.individuals.animals() {
            placed += 1;
            let at = w.position(id).cell();
            for cave in &caves {
                let (x, y) = (at.x - cave.x, at.y - cave.y);
                assert!(
                    x.abs() > 1 || !(-2..=1).contains(&y),
                    "{seed}: {at:?} at {cave:?}"
                );
            }
        }
        assert!(caves.len() > 20, "{seed}: {}", caves.len());
    }
    assert!(placed > 60, "{placed}");
}
