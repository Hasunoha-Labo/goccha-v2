//! Sight below ground (#118): 18 tiles, and the walls around every floor
//! that is seen. The surface keeps its 8 tiles and shows only what a line
//! reaches.
use super::super::super::*;
use super::super::support::*;
use crate::explore::dungeon::{self, Dungeons, FloorLaws};
use crate::explore::knowledge::Knowledge;
use crate::explore::spatial::Plane;
use std::collections::BTreeSet;

const RADIUS: i32 = 18;
const GATE: EntityId = EntityId(42);

fn touching(cell: Cell) -> impl Iterator<Item = Cell> {
    (-1..=1).flat_map(move |y| (-1..=1).map(move |x| Cell::new(cell.x + x, cell.y + y)))
}

fn rock(area: &Area, cell: Cell) -> bool {
    area.tile(cell).is_some_and(hides)
}

/// What a line reaches within the radius, then the rock touching any of it
/// that is not rock.
fn expected(area: &Area, eye: Cell) -> (BTreeSet<Cell>, BTreeSet<Cell>) {
    let reached = seen_within(area, eye, RADIUS);
    let walls = reached
        .iter()
        .filter(|&&c| !rock(area, c))
        .flat_map(|&c| touching(c))
        .filter(|&c| rock(area, c))
        .collect();
    (reached, walls)
}

fn visible(land: &[LandView]) -> BTreeSet<Cell> {
    land.iter().filter(|l| l.visible).map(|l| l.cell).collect()
}

/// A small meadow whose only gate the traveller starts on.
fn meadow() -> Area {
    let size = Cell::new(12, 8);
    let gate = Cell::new(4, 4);
    let grass = Tile {
        ground: Ground::Grass,
        feature: None,
    };
    let place = Place {
        id: GATE,
        kind: EntityKind::DungeonEntrance,
        position: gate.center(),
    };
    Area::new(
        size.x,
        size.y,
        vec![grass; (size.x * size.y) as usize],
        vec![0; ((size.x + 1) * (size.y + 1)) as usize],
        vec![place],
        gate,
    )
    .unwrap()
    .with_roles([(GATE, SiteRole::Entrance(EntranceKind::Ruins))].into())
}

fn floor(seed: u64) -> Area {
    let mut surface = meadow();
    dungeon::excavate(&mut surface, seed, &FloorLaws::built_in());
    Plane::below(GATE).area(&surface).unwrap().clone()
}

/// The memory of a traveller who has just come down to `area`.
fn descended(area: &Area) -> Knowledge {
    let surface = meadow();
    let mut k = Knowledge::new(&surface, SurfaceTuning::STANDARD);
    k.perceive(&surface, surface.start(), 0);
    let below = Plane::below(GATE);
    k.change_plane(Plane::default(), below, area, SurfaceTuning::STANDARD);
    k
}

fn seen_from(area: &Area, eye: Cell) -> Vec<LandView> {
    let mut k = descended(area);
    k.perceive(area, eye, 1);
    k.land_since(0)
}

/// Floor cells spread over the whole of `area`.
fn lookouts(area: &Area) -> Vec<Cell> {
    all_cells(area)
        .filter(|&c| area.walkable(c))
        .step_by(23)
        .collect()
}

#[test]
fn walls_show_beside_every_seen_floor_and_nothing_else_is_added() {
    let (mut eyes, mut far, mut corners) = (0, 0, 0);
    for seed in 0..4 {
        let area = floor(seed);
        for eye in lookouts(&area) {
            let (reached, walls) = expected(&area, eye);
            let seen = visible(&seen_from(&area, eye));
            assert_eq!(seen, &reached | &walls, "{seed} {eye:?}");
            // Only rock is ever added to what a line reaches.
            assert!(seen.difference(&reached).all(|&c| rock(&area, c)));
            corners += seen.difference(&reached).count();
            far += usize::from(
                reached
                    .iter()
                    .any(|c| !rock(&area, *c) && eye.distance_squared(*c) > 17 * 17),
            );
            eyes += 1;
        }
    }
    println!("lookouts: {eyes}, {far} see floor past 17 tiles; {corners} walls out of line");
    assert!(far > 0 && corners > 0);
}

/// Turn every cell that is not seen and touches no seen floor into its
/// opposite. Neither the view nor the memory may tell the two floors apart.
#[test]
fn what_lies_behind_a_wall_never_changes_what_is_known() {
    let mut changed = 0;
    for seed in 0..4 {
        let area = floor(seed);
        for eye in lookouts(&area) {
            let known = seen_from(&area, eye);
            let seen = visible(&known);
            let mut twin = area.clone();
            for cell in all_cells(&area).filter(|c| !seen.contains(c)) {
                // Missing beside a seen floor already says "not a wall".
                if touching(cell).any(|c| seen.contains(&c) && !rock(&area, c)) {
                    continue;
                }
                let ground = if rock(&area, cell) {
                    Ground::Stone
                } else {
                    Ground::Rock
                };
                let feature = None;
                twin.set_tile(cell, Tile { ground, feature });
                changed += 1;
            }
            assert_eq!(seen_from(&twin, eye), known, "{seed} {eye:?}");
        }
    }
    println!("{changed} hidden cells turned over");
    assert!(changed > 0);
}

#[test]
fn a_wall_two_deep_shows_only_its_face() {
    let area = build(&["#######", "#######", "#S....#", "#######", "#.....#"]);
    let seen = visible(&seen_from(&area, area.start()));
    let face = all_cells(&area)
        .filter(|c| (1..=3).contains(&c.y))
        .collect();
    assert_eq!(seen, face);
}

#[test]
fn a_walk_on_the_surface_shows_exactly_what_it_did() {
    let input = RegionInput::from_seed(SEED, SurfaceTuning::for_radius(64));
    let mut w = World::seeded(SEED, &input, Some(&items::shipped::CONTENT)).unwrap();
    // With the ways down that the world itself opens.
    let area = w.area_mut().clone();
    let mut eyes = Vec::new();
    let mut hidden_walls = 0;
    for (x, y) in [(1, 0), (0, 1), (-1, 0), (0, -1)] {
        w.apply(Command::SetMove(MoveIntent::new(x * FULL, y * FULL)))
            .unwrap();
        for _ in 0..8 * TICKS_PER_SECOND {
            w.advance(TICK_MICROS);
            let eye = w.observe().player.cell;
            if eyes.last() == Some(&eye) {
                continue;
            }
            eyes.push(eye);
            let reached = seen_in_detail(&area, eye);
            let shown = visible(&w.land_since(0));
            assert_eq!(shown, &reached | &noticed_by_size(&area, eye), "{eye:?}");
            hidden_walls += reached
                .iter()
                .filter(|&&c| !rock(&area, c))
                .flat_map(|&c| touching(c))
                .filter(|&c| rock(&area, c) && !shown.contains(&c))
                .count();
        }
    }
    println!(
        "{} cells walked, {hidden_walls} walls left unseen",
        eyes.len()
    );
    // Enough of a walk, past places where the rule below ground would show more.
    assert!(eyes.len() > 30 && hidden_walls > 0);
}

/// How far from the traveller's cell the farthest cell in view is.
fn farthest(w: &World) -> f64 {
    let eye = w.observe().player.cell;
    let far = visible(&w.land_since(0));
    let far = far.iter().map(|c| eye.distance_squared(*c)).max();
    (far.unwrap() as f64).sqrt()
}

fn finish_walk(w: &mut World) {
    while w.observe().player.destination.is_some() {
        w.advance(TICK_MICROS);
    }
}

/// The known floor farthest from the landing.
fn deepest(w: &World) -> Cell {
    let landing = w.return_stair().unwrap().cell();
    let eye = w.observe().player.cell;
    let floor = w.land_since(0).into_iter();
    floor
        .filter(|l| l.tile.walkable(l.corners))
        .map(|l| l.cell)
        .max_by_key(|&c| (landing.distance_squared(c), eye.distance_squared(c), c))
        .unwrap()
}

struct Slot(tempfile::TempDir);

impl Slot {
    fn new() -> Self {
        Self(tempfile::tempdir().unwrap())
    }

    fn path(&self) -> std::path::PathBuf {
        self.0.path().join("journey")
    }
}

fn reopened(w: &World) -> World {
    let slot = Slot::new();
    w.save(slot.path()).unwrap();
    World::resume(slot.path()).unwrap()
}

/// Walk both to `to` and compare all a client can read after each tick.
fn together(a: &mut World, b: &mut World, to: Pos) {
    let compare = |a: &World, b: &World, since| {
        assert_eq!(a.observe(), b.observe());
        assert_eq!(a.objects(), b.objects());
        assert_eq!(a.land_since(since), b.land_since(since));
    };
    compare(a, b, 0);
    for w in [&mut *a, &mut *b] {
        w.apply(Command::MoveTo(to)).unwrap();
    }
    while a.observe().player.destination.is_some() {
        let since = a.observe().land_revision;
        assert_eq!(a.advance(TICK_MICROS), b.advance(TICK_MICROS));
        compare(a, b, since);
    }
    compare(a, b, 0);
}

#[test]
fn a_journey_saved_below_goes_on_as_if_it_never_stopped() {
    let mut longest = 0f64;
    for seed in 0..8 {
        let mut uncut = World::new(meadow(), seed);
        let mut cut = reopened(&uncut);
        for w in [&mut uncut, &mut cut] {
            w.apply(Command::UseStairs).unwrap();
        }
        let landing = uncut.return_stair().unwrap();
        cut = reopened(&cut);
        for _ in 0..4 {
            let to = deepest(&uncut).center();
            together(&mut uncut, &mut cut, to);
            longest = longest.max(farthest(&cut));
            cut = reopened(&cut);
        }
        // Also from above, with the floor only remembered.
        together(&mut uncut, &mut cut, landing);
        for w in [&mut uncut, &mut cut] {
            w.apply(Command::UseStairs).unwrap();
        }
        assert!(farthest(&cut) <= f64::from(SIGHT_RADIUS));
        cut = reopened(&cut);
        for w in [&mut uncut, &mut cut] {
            w.apply(Command::UseStairs).unwrap();
        }
        let to = deepest(&uncut).center();
        together(&mut uncut, &mut cut, to);
    }
    println!("farthest cell seen after reopening: {longest:.2} tiles");
    // The wall at the end of the longest view lies one tile past the radius.
    assert!(longest > 17.0 && longest < f64::from(RADIUS) + 1.5);
}

/// Who wrote the record that is opened.
#[derive(Clone, Copy, Debug, PartialEq)]
enum Writer {
    /// A build before floors had a sight of their own.
    Earlier,
    This,
    /// Someone who was born below ground.
    Creature,
}

/// A memory, and where the eyes are that fill it.
#[derive(Clone)]
struct Eyes<'a> {
    surface: &'a Area,
    tuning: SurfaceTuning,
    origin: Plane,
    at: (Plane, Cell),
    k: Knowledge,
}

impl<'a> Eyes<'a> {
    fn new(surface: &'a Area, tuning: SurfaceTuning, at: (Plane, Cell)) -> Self {
        let area = at.0.area(surface).unwrap();
        let mut k = Knowledge::new(area, tuning);
        k.perceive(area, at.1, 0);
        let origin = at.0;
        Self {
            surface,
            tuning,
            origin,
            at,
            k,
        }
    }

    fn look(&mut self, to: (Plane, Cell), tick: u64, first_by: Option<Writer>) {
        let area = to.0.area(self.surface).unwrap();
        if to.0 != self.at.0 {
            self.k.change_plane(self.at.0, to.0, area, self.tuning);
            if first_by == Some(Writer::Earlier) {
                self.k.see_as_on_the_surface(self.tuning);
            }
        }
        self.k.perceive(area, to.1, tick);
        self.at = to;
    }

    /// All that a file holds of it, and all that a client can read.
    fn told(&self) -> impl PartialEq {
        let k = &self.k;
        let sight = k.sight_units();
        let last = k.land_since(k.revision() - 1);
        (k.memories(), sight, k.land_since(0), last)
    }

    fn reopened(&self, tick: u64) -> Self {
        let (plane, eye) = self.at;
        let record = self.k.memories();
        let k = record.rebuild(self.surface, plane, self.origin, eye, tick);
        Self {
            k: k.expect("the record opens"),
            ..self.clone()
        }
    }
}

/// Four rooms of 45 tiles, so that no wall is in range from the middle of one.
fn wide_rooms() -> FloorLaws {
    let mut text = "layouts\t1\t1".to_owned();
    for name in [
        "crypt",
        "watchtower",
        "abandoned_mine",
        "ruins",
        "rock_cave",
    ] {
        text += &format!("\nstyle\t{name}\t96\t96\t2\t2\t45\t45");
        text += "\t1000\t1\t1\t0\t1\t0\tstone\tstone\t0\tstart";
    }
    FloorLaws::new(Dungeons::laid_by(&text), None).unwrap()
}

/// Open a record, look a number of times, save, open and look once more: the
/// same is seen and known as without the second file. For every number of
/// looks, for records made anywhere on the way, by this build and by the ones
/// before it, for any tuning and on every plane.
#[test]
fn a_file_between_two_looks_never_changes_what_the_next_one_shows() {
    let below = Plane::below(GATE);
    let tunings = [(8, 64), (8, 9), (18, 64), (18, 19)].map(|(near, far)| SurfaceTuning {
        sight_radius: near,
        far_sight_radius: far,
        ..SurfaceTuning::STANDARD
    });
    let (mut files, mut ambiguous) = (0, 0);
    for (seed, laws) in [(1, FloorLaws::built_in()), (7, wide_rooms())] {
        let mut surface = meadow();
        for (x, y) in (0..4).flat_map(|y| (7..10).map(move |x| (x, y))) {
            let (ground, feature) = (Ground::Rock, None);
            surface.set_tile(Cell::new(x, y), Tile { ground, feature });
        }
        dungeon::excavate(&mut surface, seed, &laws);
        let area = below.area(&surface).unwrap();
        let landing = area.start();
        // The rule for floors would show more of the surface too.
        let gate = surface.start();
        let (reached, walls) = expected(&surface, gate);
        assert!(!walls.is_subset(&reached));

        // To many places and back to the landing, up at times and down again.
        let spots: Vec<_> = all_cells(area).filter(|&c| area.walkable(c)).collect();
        let mut way = vec![
            (Plane::default(), gate),
            (Plane::default(), Cell::new(2, 6)),
        ];
        for (i, &spot) in spots.iter().step_by(spots.len() / 5).enumerate() {
            way.extend([(below, spot), (below, landing)]);
            if i % 2 == 1 {
                way.push((Plane::default(), gate));
            }
        }
        for writer in [Writer::Earlier, Writer::This, Writer::Creature] {
            let mut way = way.clone();
            if writer == Writer::Creature {
                way.retain(|at| at.0 == below);
            }
            let down = way.iter().position(|at| at.0 == below).unwrap();
            for tuning in tunings {
                let mut author = Eyes::new(&surface, tuning, way[0]);
                for start in 0..way.len() {
                    if start > 0 {
                        let by = (start == down).then_some(writer);
                        author.look(way[start], start as u64, by);
                    }
                    let mut uncut = author.reopened(start as u64);
                    assert_eq!(uncut.k.land_since(0), author.k.land_since(0));
                    let from_surface = match writer {
                        Writer::Earlier => start >= down,
                        Writer::This => false,
                        Writer::Creature => true,
                    };
                    let mut last = way[..=start].iter().rfind(|at| at.0 == below).copied();
                    for (next, &to) in way.iter().enumerate().skip(start + 1) {
                        let tick = next as u64;
                        let mut cut = uncut.reopened(tick - 1);
                        let case = format!("{seed} {writer:?} {tuning:?} {start} {next} {to:?}");
                        assert!(cut.told() == uncut.told(), "before {case}");
                        uncut.look(to, tick, None);
                        cut.look(to, tick, None);
                        let seen = visible(&uncut.k.land_since(0));
                        assert_eq!(visible(&cut.k.land_since(0)), seen, "{case}");
                        assert!(cut.told() == uncut.told(), "{case}");
                        files += 1;
                        // Only a new place is looked at again.
                        if to.0 != below || last == Some(to) {
                            continue;
                        }
                        last = Some(to);
                        // What the record says decides, whatever was in view.
                        let radius = tuning.sight_radius;
                        let walled =
                            writer != Writer::Creature && (!from_surface || radius == RADIUS);
                        if walled {
                            let (reached, walls) = expected(area, to.1);
                            assert_eq!(seen, &reached | &walls, "{case}");
                            ambiguous += usize::from(from_surface && walls.is_subset(&reached));
                        } else {
                            assert_eq!(seen, seen_within(area, to.1, radius), "{case}");
                        }
                    }
                }
            }
        }
    }
    println!("{files} files; {ambiguous} looks where an earlier record shows the same either way");
    assert!(ambiguous > 0);
}

/// The surface may be tuned to show its landmarks from no farther than the
/// traveller sees below ground.
#[test]
fn a_short_far_sight_on_the_surface_does_not_keep_a_floor_from_being_saved() {
    let tuning = SurfaceTuning {
        far_sight_radius: 9,
        ..SurfaceTuning::STANDARD
    };
    let mut uncut = World::with_tuning(meadow(), SEED, tuning).unwrap();
    uncut.apply(Command::UseStairs).unwrap();
    let mut cut = reopened(&uncut);
    let to = deepest(&uncut).center();
    together(&mut uncut, &mut cut, to);
    let landing = uncut.return_stair().unwrap();
    together(&mut uncut, &mut cut, landing);
    for w in [&mut uncut, &mut cut] {
        w.apply(Command::UseStairs).unwrap();
    }
    assert_eq!(reopened(&cut).land_since(0), uncut.land_since(0));
}

/// The game with one beetle below on a small region, on the floor of rooms below the nearest gate
/// to one.
fn gone_down(seed: u64) -> World {
    let read = |path: &str| std::fs::read_to_string(format!("../../{path}")).unwrap();
    let input = RegionInput::from_seed(seed, SurfaceTuning::for_radius(64));
    let mut w = World::expedition(
        seed,
        &input,
        &items::shipped::beetle_below(&items::shipped::OWN),
        &read("content/knowledge/appraisal.tsv"),
        &read("client/combat.tsv"),
        &read("content/vitals/metabolism.tsv"),
        Dungeons::built_in(),
    )
    .unwrap();
    let area = input.surface(seed).unwrap();
    let rooms = |role| matches!(role, SiteRole::Entrance(kind) if kind != EntranceKind::Crypt);
    let gates = area.places().iter();
    let gate = gates
        .filter(|p| area.role(p.id).is_some_and(rooms))
        .min_by_key(|p| p.position.cell().distance_squared(area.start()))
        .unwrap();
    // Whoever is met on the way there is not what these are about.
    w.set_down(gate.position);
    w.apply(Command::UseStairs).unwrap();
    w
}

fn walk_to(w: &mut World, to: Pos) {
    w.apply(Command::MoveTo(to)).unwrap();
    finish_walk(w);
    assert_eq!(w.observe().player.position, to);
}

fn units(a: Pos, b: Pos) -> f64 {
    f64::from(a.x - b.x).hypot(f64::from(a.y - b.y))
}

/// Walk straight on until `done` and return the distance from `target` one
/// tick before and then.
fn walk_until(
    w: &mut World,
    (x, y): (i64, i64),
    target: Pos,
    done: impl Fn(&World) -> bool,
) -> (f64, f64) {
    assert!(!done(w));
    w.apply(Command::SetMove(MoveIntent::new(x * FULL, y * FULL)))
        .unwrap();
    for _ in 0..20 * TICKS_PER_SECOND {
        let before = units(w.observe().player.position, target);
        w.advance(TICK_MICROS);
        if done(w) {
            w.apply(Command::Stop).unwrap();
            return (before, units(w.observe().player.position, target));
        }
    }
    panic!("walked on without it, from {:?}", w.observe().player.cell);
}

const SEEN: f64 = (RADIUS * UNITS_PER_TILE) as f64;

/// The ring below that gate of seed 1 lies at the west end of a long way.
#[test]
fn an_item_below_ground_comes_into_view_at_eighteen_tiles() {
    let mut w = gone_down(1);
    let ring = Cell::new(6, 26);
    walk_to(&mut w, Cell::new(ring.x + 20, ring.y).center());
    let shown = |w: &World| w.objects().items.iter().any(|i| i.visible);
    let (before, now) = walk_until(&mut w, (-1, 0), ring.center(), shown);
    assert_eq!(w.objects().items[0].position, ring.center());
    println!("ring: unseen at {before} units, seen at {now}");
    assert!(before > SEEN && now <= SEEN);
}

/// The beetle below seed 5's nearest gate stands at one end of a way that leads over the landing and on
/// for 19 tiles.
#[test]
fn a_creature_below_ground_shows_at_eighteen_tiles_and_still_notices_at_four() {
    let mut w = gone_down(5);
    w.met_below();
    let post = Cell::new(16, 16).center();
    let shown = |w: &World| w.objects().combatants.len() == 2;
    assert!(shown(&w));
    let (before, now) = walk_until(&mut w, (1, 0), post, |w| !shown(w));
    println!("beetle: last seen at {before} units, gone at {now}");
    assert!(before <= SEEN && now > SEEN);
    let (before, now) = walk_until(&mut w, (-1, 0), post, shown);
    println!("beetle: unseen at {before} units, seen at {now}");
    assert!(before > SEEN && now <= SEEN);

    let beetle = |w: &World| w.objects().combatants[1].clone();
    let asleep = beetle(&w);
    assert_eq!(asleep.position, post);
    let stirred = |w: &World| {
        let now = beetle(w);
        (now.position, now.phase) != (asleep.position, asleep.phase)
    };
    let (before, now) = walk_until(&mut w, (-1, 0), post, stirred);
    println!("beetle: still at {before} units, stirs at {now}");
    // It acts on what it saw at the end of the tick before.
    let notices = f64::from(4 * UNITS_PER_TILE);
    let step = before - now;
    assert!(before <= notices && before + step > notices);
}
