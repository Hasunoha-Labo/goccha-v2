use super::catalog::CatalogError;
use super::*;
use crate::explore::knowledge::Knowledge;
use crate::explore::{Cell, EntranceKind, Ground, RegionInput, SurfaceTuning, Tile};
use std::collections::{BTreeMap, BTreeSet, VecDeque};

const KINDS: [EntranceKind; 4] = [
    EntranceKind::Crypt,
    EntranceKind::Watchtower,
    EntranceKind::AbandonedMine,
    EntranceKind::Ruins,
];

/// A flat surface with one entrance of each kind at fixed cells.
fn surface() -> Area {
    let places: Vec<Place> = (0..4)
        .map(|i| Place {
            id: EntityId(100 + i),
            kind: EntityKind::DungeonEntrance,
            position: Cell::new(2 + 3 * i as i32, 2).center(),
        })
        .collect();
    let roles = places
        .iter()
        .zip(KINDS)
        .map(|(p, k)| (p.id, SiteRole::Entrance(k)))
        .collect();
    Area::new(
        16,
        6,
        vec![
            Tile {
                ground: Ground::Grass,
                feature: None
            };
            96
        ],
        vec![0; 17 * 7],
        places,
        Cell::new(1, 1),
    )
    .unwrap()
    .with_roles(roles)
}

/// The built-in layouts with room for the creature of the encounter table.
fn laws() -> FloorLaws {
    FloorLaws::new(Dungeons::built_in(), Guard::new(4096, 6)).unwrap()
}

/// Other rooms for the kinds that have one floor of them, and another guard.
fn laid_by(text: &str, guard: Option<Guard>) -> FloorLaws {
    FloorLaws {
        styles: Styles::parse(text).unwrap(),
        guard,
        ..FloorLaws::built_in()
    }
}

fn excavated(seed: u64, laws: &FloorLaws) -> Area {
    let mut surface = surface();
    dig(&mut surface, seed, laws, ATTEMPTS);
    surface
}

/// The floors of rooms. The crypt has others, which `place` tests.
fn floors(surface: &Area) -> Vec<(EntranceKind, &Area, &Layout)> {
    surface
        .places()
        .iter()
        .filter_map(|p| {
            let SiteRole::Entrance(kind) = surface.role(p.id)? else {
                return None;
            };
            let plane = Plane::below(p.id);
            Some((kind, plane.area(surface)?, plane.layout(surface)?))
        })
        .collect()
}

/// Walkable tiles reached from `from` without entering `blocked`.
fn reach(area: &Area, from: Cell, blocked: &BTreeSet<Cell>) -> BTreeSet<Cell> {
    let mut seen = BTreeSet::from([from]);
    let mut queue = VecDeque::from([from]);
    while let Some(at) = queue.pop_front() {
        for (dx, dy) in [(1, 0), (0, 1), (-1, 0), (0, -1)] {
            let next = Cell::new(at.x + dx, at.y + dy);
            if area.walkable(next) && !blocked.contains(&next) && seen.insert(next) {
                queue.push_back(next);
            }
        }
    }
    seen
}

fn walkable_cells(area: &Area) -> BTreeSet<Cell> {
    (0..area.height())
        .flat_map(|y| (0..area.width()).map(move |x| Cell::new(x, y)))
        .filter(|&c| area.walkable(c))
        .collect()
}

/// Room joins that are not bridges of the room graph.
fn loop_links(layout: &Layout) -> Vec<usize> {
    (0..layout.links.len())
        .filter(|&skip| {
            let mut seen = BTreeSet::from([layout.landing]);
            let mut stack = vec![layout.landing];
            while let Some(at) = stack.pop() {
                for (i, link) in layout.links.iter().enumerate() {
                    let (a, b) = link.rooms;
                    let other = if a == at {
                        b
                    } else if b == at {
                        a
                    } else {
                        continue;
                    };
                    if i != skip && seen.insert(other) {
                        stack.push(other);
                    }
                }
            }
            seen.len() == layout.rooms.len()
        })
        .collect()
}

/// Whether `from` still reaches `target` after losing any single join.
fn two_ways(layout: &Layout, from: usize, target: usize) -> bool {
    (0..layout.links.len()).all(|skip| {
        let mut seen = BTreeSet::from([from]);
        let mut stack = vec![from];
        while let Some(at) = stack.pop() {
            for (i, link) in layout.links.iter().enumerate() {
                let (a, b) = link.rooms;
                let other = if a == at {
                    b
                } else if b == at {
                    a
                } else {
                    continue;
                };
                if i != skip && seen.insert(other) {
                    stack.push(other);
                }
            }
        }
        seen.contains(&target)
    })
}

/// The room a dead end hangs off, else the room itself.
fn attach(layout: &Layout, room: usize) -> usize {
    let joins: Vec<_> = layout
        .links
        .iter()
        .filter_map(|l| match l.rooms {
            (a, b) if a == room => Some(b),
            (a, b) if b == room => Some(a),
            _ => None,
        })
        .collect();
    if joins.len() == 1 { joins[0] } else { room }
}

/// The built-in table without its comments.
fn rows() -> Vec<&'static str> {
    Dungeons::built_in()
        .layouts
        .lines()
        .filter(|l| !l.starts_with('#'))
        .collect()
}

#[test]
fn built_in_styles_parse_and_every_kind_has_a_style() {
    let styles = Styles::parse(Dungeons::built_in().layouts).unwrap();
    assert_eq!(styles.revision().get(), 1);
    let distinct: BTreeSet<_> = KINDS
        .iter()
        .map(|&k| format!("{:?}", styles.style(k)))
        .collect();
    assert_eq!(distinct.len(), KINDS.len());
    println!(
        "built-in dungeon styles: revision {}, {} kinds",
        styles.revision(),
        distinct.len()
    );
}

#[test]
fn malformed_styles_are_rejected_before_any_world_uses_them() {
    let rows = rows();
    let with = |replace: usize, line: &str| {
        let mut r = rows.clone();
        r[replace] = line;
        r.join("\n")
    };
    let crypt = rows[1];
    let field = |i: usize, value: &str| {
        let mut f: Vec<&str> = crypt.split('\t').collect();
        f[i] = value;
        f.join("\t")
    };
    let cases = [
        (with(0, "layouts\t2\t1"), CatalogError::Header),
        (with(0, "layouts\t1\t0"), CatalogError::Header),
        (with(1, &field(2, "15")), CatalogError::InvalidRow(2)),
        (with(1, &field(4, "1")), CatalogError::InvalidRow(2)),
        (with(1, &field(6, "8")), CatalogError::InvalidRow(2)),
        (with(1, &field(8, "1001")), CatalogError::InvalidRow(2)),
        (with(1, &field(10, "3")), CatalogError::InvalidRow(2)),
        (with(1, &field(11, "yes")), CatalogError::InvalidRow(2)),
        (with(1, &field(14, "lava")), CatalogError::InvalidRow(2)),
        (with(1, &field(1, "tower")), CatalogError::InvalidRow(2)),
        (with(1, &field(17, "later")), CatalogError::InvalidRow(2)),
        (with(1, &format!("{crypt}\t1")), CatalogError::InvalidRow(2)),
        (with(1, rows[2]), CatalogError::Duplicate(3)),
        (
            rows[..4].join("\n"),
            CatalogError::Missing(EntranceKind::Watchtower),
        ),
    ];
    // Comments shift the numbers an editor shows, and are not rows.
    let noted = with(1, &format!("# the old burial halls\n{}", field(2, "15")));
    assert_eq!(Styles::parse(&noted), Err(CatalogError::InvalidRow(3)));
    assert!(Styles::parse(&with(1, &format!("# the old burial halls\n{crypt}"))).is_ok());
    for (text, error) in &cases {
        assert_eq!(Styles::parse(text), Err(*error), "{text}");
    }
    println!("malformed dungeon styles: {} rejected", cases.len());
}

#[test]
fn numeric_boundaries_are_judged_without_overflow_or_division_by_zero() {
    let rows = rows();
    // Crypt: 44 x 34 on a 5 x 3 grid, so cells span 8 x 10 tiles and the
    // smallest room may be at most 6 x 8.
    let parse = |i: usize, value: &str| {
        let mut f: Vec<&str> = rows[1].split('\t').collect();
        f[i] = value;
        let mut r = rows.clone();
        let line = f.join("\t");
        r[1] = &line;
        Styles::parse(&r.join("\n"))
    };
    let extremes = ["-2147483648", "2147483647", "2147483648", "-1", "0", ""];
    let mut judged = 0;
    for i in 2..=13 {
        for value in extremes {
            let accepted = matches!((i, value), (8 | 9 | 12 | 13, "0") | (11, "0"));
            let result = parse(i, value);
            assert_eq!(result.is_ok(), accepted, "field {i} = {value:?}");
            if !accepted {
                assert_eq!(result, Err(CatalogError::InvalidRow(2)), "field {i}");
            }
            judged += 1;
        }
    }
    let edges = [
        (2, "15", false),
        (2, "16", false), // 14 / 5 leaves cells too small for any room
        (2, "96", true),
        (2, "97", false),
        (4, "1", false),
        (4, "2", true),
        (4, "8", false), // 42 / 8 leaves cells too small for 4-wide rooms
        (4, "9", false),
        (6, "2", false),
        (6, "3", true),
        (6, "6", true),
        (6, "7", false),
        (7, "8", true),
        (7, "9", false),
        (8, "1000", true),
        (8, "1001", false),
        (9, "32", true),
        (9, "33", false),
        (10, "1", true),
        (10, "2", true),
        (10, "3", false),
        (12, "8", true),
        (12, "9", false),
        (13, "64", true),
        (13, "65", false),
        (16, "1000", true),
        (16, "1001", false),
        (16, "-1", false),
    ];
    for (i, value, accepted) in edges {
        assert_eq!(parse(i, value).is_ok(), accepted, "field {i} = {value}");
        judged += 1;
    }
    println!("dungeon style boundaries: {judged} judged");
}

#[test]
fn every_floor_is_connected_readable_looped_and_hides_its_relic() {
    let laws = laws();
    let mut cases = 0;
    let mut loops = 0;
    let mut in_vaults = 0;
    for seed in 0..40u64 {
        let surface = excavated(seed.wrapping_mul(0x9e37_79b9), &laws);
        let floors = floors(&surface);
        assert_eq!(floors.len(), KINDS.len() - 1);
        for (kind, area, layout) in floors {
            let style = laws.styles.style(kind);
            let landing = area.start();
            assert_eq!(landing, layout.rooms[layout.landing].centre);
            let open = walkable_cells(area);
            assert_eq!(
                reach(area, landing, &BTreeSet::new()),
                open,
                "{kind:?} {seed}"
            );
            assert!(open.contains(&layout.relic));
            assert!(!layout.rooms[layout.landing].contains(layout.relic));
            for room in &layout.rooms {
                assert!(room.size.x >= style.room_min.0 && room.size.y >= style.room_min.1);
                assert!(area.walkable(room.centre));
            }
            assert!(
                layout.rooms.len() >= 4,
                "{kind:?} {seed}: {}",
                layout.rooms.len()
            );
            // Each loop is a real second way round: closing its corridor
            // still leaves its two rooms joined.
            let cycle = loop_links(layout);
            assert!(!cycle.is_empty(), "{kind:?} {seed}: no loop");
            for &i in &cycle {
                let link = &layout.links[i];
                let blocked: BTreeSet<Cell> = link.cells.iter().copied().collect();
                let (a, b) = link.rooms;
                let around = reach(area, layout.rooms[a].centre, &blocked);
                assert!(
                    around.contains(&layout.rooms[b].centre),
                    "{kind:?} {seed} link {i}"
                );
            }
            // Losing any one passage from the landing on leaves another way.
            let treasure = layout.treasure;
            assert!(layout.rooms[treasure].contains(layout.relic));
            assert_ne!(treasure, layout.landing);
            assert!(
                two_ways(layout, layout.landing, attach(layout, treasure)),
                "{kind:?} {seed}: one way to the relic"
            );
            in_vaults += usize::from(layout.vaults.contains(&treasure));
            loops += cycle.len();
            cases += 1;
        }
    }
    assert!(cases > 0);
    println!(
        "dungeon floors: {cases} connected and looped ({loops} loop joins), \
         treasure among the listed vaults in {in_vaults}"
    );
}

#[test]
fn perception_from_anywhere_in_the_landing_room_never_sees_the_relic() {
    let laws = laws();
    let tuning = SurfaceTuning {
        sight_radius: SurfaceTuning::MAX_DETAIL_RADIUS,
        ..SurfaceTuning::STANDARD
    };
    let mut eyes = 0;
    for seed in 0..10u64 {
        let surface = excavated(seed, &laws);
        for (kind, area, layout) in floors(&surface) {
            let room = &layout.rooms[layout.landing];
            let mut knowledge = Knowledge::new(area, tuning);
            for (tick, eye) in walkable_cells(area)
                .into_iter()
                .filter(|&c| room.contains(c))
                .enumerate()
            {
                knowledge.perceive(area, eye, tick as u64 + 1);
                let seen = knowledge
                    .land_since(0)
                    .into_iter()
                    .any(|v| v.visible && v.cell == layout.relic);
                assert!(!seen, "{kind:?} seed {seed}: relic seen from {eye:?}");
                eyes += 1;
            }
        }
    }
    println!("landing lookouts: {eyes}, relic never seen");
}

#[test]
fn floors_differ_by_world_entrance_and_kind_but_repeat_for_the_same_key() {
    let laws = laws();
    let mut layouts = BTreeMap::new();
    let mut landings = BTreeSet::new();
    let mut relics = BTreeSet::new();
    for seed in 0..12u64 {
        let surface = excavated(seed, &laws);
        let mut again = surface.clone();
        dig(&mut again, seed, &laws, ATTEMPTS);
        assert_eq!(surface, again);
        for (kind, area, layout) in floors(&surface) {
            assert!(layouts.insert(format!("{area:?}"), (seed, kind)).is_none());
            landings.insert(layout.rooms[layout.landing].centre);
            relics.insert(layout.relic);
        }
    }
    // Same entrance kind and seed under a different place ID.
    let a = rooms_below(7, EntityId(1), &laws, EntranceKind::Crypt, ATTEMPTS);
    let b = rooms_below(7, EntityId(2), &laws, EntranceKind::Crypt, ATTEMPTS);
    assert_ne!(a.0, b.0);
    assert_eq!(
        a,
        rooms_below(7, EntityId(1), &laws, EntranceKind::Crypt, ATTEMPTS)
    );
    assert!(landings.len() >= 12 && relics.len() >= 12);
    println!(
        "distinct floors: {} layouts, {} landings, {} relic spots",
        layouts.len(),
        landings.len(),
        relics.len()
    );
}

#[test]
#[ignore = "balance: a mine and a tower have 4 rooms a floor or more, and a mine over 4 times the wide corridors of a ruin"]
fn kinds_keep_their_character_across_seeds() {
    let laws = laws();
    let mut rooms = BTreeMap::<String, (usize, usize)>::new();
    let mut wide = BTreeMap::<String, usize>::new();
    for seed in 0..12u64 {
        let surface = excavated(seed, &laws);
        for (kind, area, layout) in floors(&surface) {
            let e = rooms.entry(format!("{kind:?}")).or_default();
            e.0 += layout.rooms.len();
            e.1 += 1;
            // Two-wide corridors: a corridor tile with an open side neighbour.
            *wide.entry(format!("{kind:?}")).or_default() += layout
                .links
                .iter()
                .flat_map(|l| &l.cells)
                .filter(|c| {
                    area.walkable(Cell::new(c.x + 1, c.y)) && area.walkable(Cell::new(c.x, c.y + 1))
                })
                .count();
        }
    }
    let mean = |k: &str| rooms[k].0 as f64 / rooms[k].1 as f64;
    println!("rooms per floor: {rooms:?}, wide corridor tiles: {wide:?}");
    assert!(mean("AbandonedMine") >= 4.0 && mean("Watchtower") >= 4.0);
    assert!(wide["AbandonedMine"] > 4 * wide["Ruins"].max(1));
}

/// The widest round body that gets into every room: as wide as the passages of its kind of place are said
/// to be, but where a passage steps aside, for there only its corners' distance is left. It is what
/// `dweller_fit_test.gd` holds those who live there to.
#[test]
fn a_body_as_wide_as_a_passage_leaves_gets_into_every_room() {
    // In quarters of a tile, the middle of the body and how far it stays from what is shut.
    const Q: i32 = 4;
    let laws = laws();
    let mut checked = BTreeMap::new();
    for seed in 0..30 {
        for (kind, area, layout) in floors(&excavated(seed, &laws)) {
            let tiles = laws.styles.style(kind).corridor;
            // Half the distance between two corners a tile apart one way and `tiles - 1` the other.
            let clear = (1 + (tiles - 1).pow(2)) * (Q / 2).pow(2);
            let fits = |x: i32, y: i32| {
                let near = (-1..=1).flat_map(|dy| (-1..=1).map(move |dx| (dx, dy)));
                near.map(|(dx, dy)| Cell::new(x.div_euclid(Q) + dx, y.div_euclid(Q) + dy))
                    .filter(|&c| !area.walkable(c))
                    .all(|c| {
                        let off =
                            |at: i32, cell: i32| (cell * Q - at).max(at - cell * Q - Q).max(0);
                        off(x, c.x).pow(2) + off(y, c.y).pow(2) >= clear
                    })
            };
            let into = |room: &layout::Room| {
                let (from, size) = (room.origin, room.size);
                (from.y * Q..(from.y + size.y) * Q)
                    .flat_map(move |y| (from.x * Q..(from.x + size.x) * Q).map(move |x| (x, y)))
            };
            let start = into(&layout.rooms[layout.landing]).find(|&(x, y)| fits(x, y));
            let start = start.unwrap_or_else(|| panic!("{seed} {kind:?}: no room to stand"));
            let mut seen = BTreeSet::from([start]);
            let mut queue = vec![start];
            while let Some((x, y)) = queue.pop() {
                for (dx, dy) in (-1..=1).flat_map(|dy| (-1..=1).map(move |dx| (dx, dy))) {
                    let next = (x + dx, y + dy);
                    if !seen.contains(&next) && fits(next.0, next.1) {
                        seen.insert(next);
                        queue.push(next);
                    }
                }
            }
            for (i, room) in layout.rooms.iter().enumerate() {
                let entered = into(room).any(|at| seen.contains(&at));
                assert!(entered, "{seed} {kind:?}: room {i} is shut to it");
            }
            *checked.entry((format!("{kind:?}"), tiles)).or_insert(0) += 1;
        }
    }
    assert!(checked.keys().any(|&(_, tiles)| tiles > 1), "{checked:?}");
    println!("floors by kind and tiles: {checked:?}");
}

#[test]
fn one_changed_definition_changes_the_floor_for_the_same_seed() {
    let base = laws();
    let mut changed = base.clone();
    changed.styles.style_mut(EntranceKind::Ruins).room_min = (7, 7);
    let mut differ = 0;
    for seed in 0..6u64 {
        let before = rooms_below(seed, EntityId(5), &base, EntranceKind::Ruins, ATTEMPTS);
        let after = rooms_below(seed, EntityId(5), &changed, EntranceKind::Ruins, ATTEMPTS);
        differ += usize::from(before.0 != after.0);
        assert!(before.1.rooms.iter().any(|r| r.size.x < 7 || r.size.y < 7));
        assert!(after.1.rooms.iter().all(|r| r.size.x >= 7 && r.size.y >= 7));
    }
    assert_eq!(differ, 6);
    println!("changed smallest room: {differ}/6 floors differ");
}

#[test]
fn the_default_regions_dig_their_own_floor_below_every_entrance() {
    let dig = |seed| {
        let region = RegionInput::from_seed(seed, SurfaceTuning::STANDARD);
        let mut surface = region.surface(seed).unwrap();
        excavate(&mut surface, seed, &laws());
        surface
    };
    let (a, b) = (dig(7), dig(8));
    for surface in [&a, &b] {
        let entrances = surface
            .places()
            .iter()
            .filter(|p| entrance(surface, p))
            .count();
        assert!(entrances > 0);
        assert_eq!(floors(surface).len(), entrances - 1);
        assert!((entrances + 1..=entrances + 2).contains(&super::floors(surface).count()));
    }
    for (kind, area, layout) in floors(&a) {
        println!(
            "seed 7 {kind:?}: {} rooms, {} joins, vaults {:?}",
            layout.rooms.len(),
            layout.links.len(),
            layout.vaults
        );
        for y in 0..area.height() {
            let row: String = (0..area.width())
                .map(|x| {
                    let c = Cell::new(x, y);
                    match area.tile(c).unwrap().ground {
                        _ if c == area.start() => 'L',
                        _ if c == layout.relic => 'R',
                        Ground::Rock => '#',
                        Ground::Dirt => ',',
                        _ => '.',
                    }
                })
                .collect();
            println!("  {row}");
        }
    }
    let mine: BTreeSet<_> = floors(&a).iter().map(|f| format!("{:?}", f.1)).collect();
    assert!(
        floors(&b)
            .iter()
            .all(|f| !mine.contains(&format!("{:?}", f.1)))
    );
    println!(
        "default regions: {} and {} floors, none shared",
        mine.len(),
        floors(&b).len()
    );
}

/// The ring used when every draw is rejected. Sampled: every seventh pairing
/// of the tight and wide room and gap sizes the catalog accepts, with both
/// passage widths, with no guard, the encounter's and the widest six tiles allow.
#[test]
fn exhausted_draws_still_give_every_accepted_style_a_whole_floor() {
    let rows = rows();
    let mut spans = BTreeMap::new();
    for side in 16..=Styles::MAX_SIDE {
        for cells in 2..=8 {
            let span = (side - 2) / cells;
            let lasts = [3, 4, 5, 6, 7, 8, span - 3, span - 2];
            for room in lasts.into_iter().filter(|&r| (3..=span - 2).contains(&r)) {
                // Only the room and the gap to the far cell shape the ring.
                let gap = (cells - 1) * span - room;
                if gap <= 8 || gap >= 40 {
                    spans.entry((room, gap)).or_insert((side, cells));
                }
            }
        }
    }
    let axes: Vec<_> = spans
        .into_iter()
        .map(|((room, _), at)| (room, at))
        .collect();
    let mut rings = 0;
    for (i, &(x, (width, grid_x))) in axes.iter().enumerate() {
        for &(y, (height, grid_y)) in axes.iter().skip(i % 7).step_by(7) {
            for corridor in [1, 1, 2, 2] {
                let line = format!(
                    "style\tcrypt\t{width}\t{height}\t{grid_x}\t{grid_y}\t{x}\t{y}\
                     \t1000\t0\t{corridor}\t0\t2\t7\tdirt\tstone\t0\tstart"
                );
                let mut text = rows.clone();
                text[1] = &line;
                let guard = [None, Guard::new(4096, 6), Guard::new(5631, 96)][rings % 3];
                assert_eq!(guard.is_none(), rings % 3 == 0);
                let laws = laid_by(&text.join("\n"), guard);
                let (area, layout) = rooms_below(7, EntityId(1), &laws, EntranceKind::Crypt, 0);
                let open = walkable_cells(&area);
                assert_eq!(reach(&area, area.start(), &BTreeSet::new()), open, "{line}");
                assert!(two_ways(&layout, layout.landing, layout.treasure));
                assert!(layout.rooms[layout.treasure].contains(layout.relic));
                assert!(open.contains(&layout.relic) && open.contains(&layout.post));
                rings += 1;
            }
        }
    }
    println!(
        "ring floors: {rings} across {} room and gap pairs",
        axes.len()
    );
    // Exhaustion differs from a drawn floor and repeats, like any other key.
    let laws = laws();
    let mut closed = surface();
    dig(&mut closed, 7, &laws, 0);
    assert_eq!(floors(&closed).len(), KINDS.len() - 1);
    assert_ne!(closed, excavated(7, &laws));
    let mut again = surface();
    dig(&mut again, 7, &laws, 0);
    assert_eq!(closed, again);
}

#[test]
fn every_floor_is_drawn_within_the_attempts() {
    let laws = laws();
    for kind in KINDS {
        let style = laws.styles.style(kind);
        let mut most = 0;
        let mut redraws = 0;
        for seed in 0..400u64 {
            let key = mix(seed);
            let first = (0..ATTEMPTS)
                .position(|a| {
                    let mut draw = layout::Draw::new(mix(key ^ a));
                    layout::generate(&mut draw, style, laws.guard.as_ref(), false).is_some()
                })
                .unwrap_or_else(|| panic!("{kind:?} {seed}: every draw rejected"));
            most = most.max(first);
            redraws += first;
        }
        println!("{kind:?}: {redraws} redraws for 400 floors, at most {most}");
    }
}

/// If this changes, bump the revision in layouts.tsv for a data change,
/// `GENERATOR_VERSION` for a code change, then pin the new floors.
#[test]
fn the_same_versions_keep_the_same_floors() {
    // The same land record a saved game compares, and where its ring starts.
    struct Land<'a>(&'a Area);
    impl serde::Serialize for Land<'_> {
        fn serialize<S: serde::Serializer>(&self, s: S) -> Result<S::Ok, S::Error> {
            crate::explore::area::record::serialize(self.0, s)
        }
    }
    let mut bytes = Vec::new();
    for seed in 0..8 {
        let mut surface = surface();
        excavate(&mut surface, seed, &laws());
        for (_, area, layout) in floors(&surface) {
            bytes = postcard::to_extend(&(Land(area), layout.relic), bytes).unwrap();
        }
    }
    let print = crc32fast::hash(&bytes);
    let versions = (GENERATOR_VERSION, laws().styles.revision().get());
    assert_eq!((versions, print), ((2, 1), 0x13b86283), "{print:#x}");
}

#[test]
fn the_guard_follows_the_encounter_and_never_fails_for_some_worlds_only() {
    let guard = |near, far, watch| Some(Guard { near, far, watch });
    for (sight, distance, expected) in [
        // The shipped territory: five tiles clear it, six are preferred.
        (4096, 6, guard(5, 6, 4608)),
        (4096, 5, guard(5, 5, 4608)),
        (3000, 8, guard(4, 8, 3512)),
        (1, 1, guard(1, 1, 513)),
        // The arrival itself would lie in the territory or on its edge.
        (4096, 4, None),
        (4608, 5, None),
        (0, 6, None),
        (-1, 6, None),
        (i32::MAX, i32::MAX, None),
    ] {
        assert_eq!(Guard::new(sight, distance), expected, "{sight} {distance}");
    }
    // Laws are judged on the one plain floor each style has, not on a seed.
    let mut tight = rows();
    let line = "style\tcrypt\t16\t16\t2\t2\t3\t3\t1000\t0\t1\t0\t2\t7\tdirt\tstone\t0\tstart";
    tight[1] = line;
    let tight = tight.join("\n");
    assert!(FloorLaws::new(Dungeons::laid_by(&tight), Guard::new(4096, 6)).is_ok());
    assert!(
        FloorLaws::new(
            Dungeons::laid_by(&tight),
            Guard::new(20 * UNITS_PER_TILE, 24)
        )
        .is_err()
    );
}

#[test]
fn a_cavern_on_entry_sets_its_landing_in_a_south_rock_alcove() {
    let laws = laws();
    let style = laws.styles.style(EntranceKind::RockCave);
    assert!(style.blob);
    let series = (laws.styles.revision(), style);

    let check_alcove = |area: &Area, layout: &Layout, label: &str| {
        let s = area.start();
        assert!(area.walkable(s), "{label}: start {s:?} not walkable");
        assert!(
            area.walkable(Cell::new(s.x, s.y - 1)),
            "{label}: north of start {s:?} not open"
        );
        for (dx, dy) in [
            (-1, 0),
            (1, 0),
            (-1, 1),
            (0, 1),
            (1, 1),
            (1, -1),
            (2, -1),
            (2, 0),
        ] {
            assert!(
                !area.walkable(Cell::new(s.x + dx, s.y + dy)),
                "{label}: alcove/east-cliff rock ({dx},{dy}) from {s:?} is open"
            );
        }
        assert_eq!(area.facing, (0, -1), "{label}: facing {:?}", area.facing);
        let open = walkable_cells(area);
        assert_eq!(reach(area, s, &BTreeSet::new()), open, "{label}");
        assert!(open.contains(&layout.post), "{label}");
        assert!(open.contains(&layout.relic), "{label}");
        assert!(
            !layout.rooms[layout.landing].contains(layout.relic),
            "{label}: relic in landing room"
        );
    };

    // 1. 500 seeds of the shipped rock_cave style: 100% walled + full high east cliff, rare redraws.
    let mut redraws = 0usize;
    let mut most = 0usize;
    for seed in 0..500u64 {
        let key = mix(mix(mix(seed ^ SALT) ^ (GENERATOR_VERSION << 32 | 1)) ^ 1);
        let first = (0..ATTEMPTS)
            .position(|a| {
                let mut draw = layout::Draw::new(mix(key ^ a));
                layout::generate(&mut draw, style, laws.guard.as_ref(), true).is_some()
            })
            .unwrap_or_else(|| panic!("rock_cave seed {seed}: every draw rejected"));
        redraws += first;
        most = most.max(first);
        let (area, layout) = room_floor(
            seed,
            EntityId(1),
            series,
            laws.guard.as_ref(),
            ATTEMPTS,
            true,
        );
        check_alcove(&area, &layout, &format!("rock_cave seed {seed}"));
    }
    // About one floor in five is drawn again: 80 to 120 of each 500, over 24 other such series.
    assert!(
        redraws <= 150 && most < 8,
        "rock_cave redraws too high: {redraws}/500, max {most}"
    );

    // 2. ring() fallback across smallest, largest, and tight/wide accepted styles (both corridors).
    let extreme_styles = [
        (
            "smallest_3x3_c1",
            "style\trock_cave\t16\t16\t2\t2\t3\t3\t1000\t1\t1\t1\t1\t0\tdirt\tstone\t120\tentry",
        ),
        (
            "smallest_3x3_c2",
            "style\trock_cave\t16\t16\t2\t2\t3\t3\t1000\t1\t2\t1\t1\t0\tdirt\tstone\t120\tentry",
        ),
        (
            "smallest_5x5_c2",
            "style\trock_cave\t16\t16\t2\t2\t5\t5\t1000\t1\t2\t1\t1\t0\tdirt\tstone\t120\tentry",
        ),
        (
            "largest_2x2_c2",
            "style\trock_cave\t96\t96\t2\t2\t12\t12\t1000\t1\t2\t1\t1\t0\tdirt\tstone\t120\tentry",
        ),
        (
            "largest_8x8_c1",
            "style\trock_cave\t96\t96\t8\t8\t3\t3\t1000\t4\t1\t1\t2\t0\tdirt\tstone\t120\tentry",
        ),
        (
            "largest_8x8_c2",
            "style\trock_cave\t96\t96\t8\t8\t8\t8\t1000\t4\t2\t1\t2\t0\tdirt\tstone\t120\tentry",
        ),
    ];
    let base_rows = rows();
    for (name, line) in extreme_styles {
        let mut text = base_rows.clone();
        text[5] = line;
        let parsed = Styles::parse(&text.join("\n")).unwrap_or_else(|e| panic!("{name}: {e:?}"));
        let st = parsed.style(EntranceKind::RockCave);
        // Check ring() directly with and without guard.
        for guard in [None, laws.guard] {
            let (area, layout) = layout::ring(st, guard.as_ref(), true)
                .unwrap_or_else(|| panic!("{name} ring(guard={guard:?}) returned None"));
            check_alcove(&area, &layout, &format!("{name} ring guard={guard:?}"));
        }
        // Check generated seeds on smallest and largest styles.
        let series_ext = (parsed.revision(), st);
        for seed in 0..40u64 {
            let (area, layout) = room_floor(
                seed,
                EntityId(1),
                series_ext,
                laws.guard.as_ref(),
                ATTEMPTS,
                true,
            );
            check_alcove(&area, &layout, &format!("{name} seed {seed}"));
        }
    }
    println!(
        "cavern south rock alcoves: 500/500 seeds + 6 extreme styles (ring + 40 seeds each) walled (W/E/SW/S/SE) with full east cliff; redraws={redraws}/500 (max {most})"
    );
}
