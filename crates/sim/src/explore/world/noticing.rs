//! From how far off the traveller notices a body, held against the rule in the owner's words (#265):
//! 73 times its longest side, never less than 8 m nor more than 160 m, and a clear line.
use super::*;
use crate::explore::ecs::Components;
use crate::explore::fixture::resident;
use crate::explore::identity::PersistentId;
use crate::explore::items::shipped::CONTENT;
use crate::explore::spatial::{Plane, clear_segment, within};
use crate::explore::tests::support::build_owned;
use crate::explore::world::combat::{Attention, Drive, Fighter, Laws, Seat, Want};
use crate::explore::{
    EntranceKind, Feature, ItemView, ResidentView, SiteRole, TICK_MICROS, noticing,
};
use goccha_definitions::resident::Placement;

const COMBAT_RULES: &str = include_str!("../../../../../client/combat.tsv");

const M: i32 = UNITS_PER_TILE;
/// Every body has had a look by then.
const LOOKED: u32 = 17;

/// Knuth's.
struct Draw(u64);

impl Draw {
    /// From `low` to `high`, both included.
    fn from(&mut self, low: i32, high: i32) -> i32 {
        self.0 = self
            .0
            .wrapping_mul(6_364_136_223_846_793_005)
            .wrapping_add(1_442_695_040_888_963_407);
        low + ((self.0 >> 33) % (high - low + 1) as u64) as i32
    }
}

/// Grass of 200 by 61 m with the traveller at its western edge, one body, and rock on `rock`.
struct Meadow {
    w: World,
    me: PersistentId,
    body: PersistentId,
}

impl Meadow {
    fn new(items: &str, rock: impl Fn(i32, i32) -> bool) -> Self {
        let next = Cell::new(5, 30).center();
        Self::with(items, rock, &[resident(1, (next.x, next.y), "人")])
    }

    fn with(items: &str, rock: impl Fn(i32, i32) -> bool, there: &[Placement]) -> Self {
        let rows: Vec<String> = (0..61)
            .map(|y| {
                let symbol = |x| match (x, y) {
                    (4, 30) => 'S',
                    _ if rock(x, y) => '#',
                    _ => '.',
                };
                (0..200).map(symbol).collect()
            })
            .collect();
        let area = build_owned(&rows);
        let w = World::from_definitions(area, 7, items, there).unwrap();
        let body = w.individuals.residents()[0];
        Self {
            me: w.control.0,
            body,
            w,
        }
    }

    fn put(&mut self, id: PersistentId, at: Pos) {
        self.w.individuals.move_character(id, |p, _, _| *p = at);
    }

    fn at(&self, id: PersistentId) -> Pos {
        self.w.individuals.read_character(id, |p, _, _| p)
    }

    fn run(&mut self, ticks: u32) {
        for _ in 0..ticks {
            self.w.advance(TICK_MICROS);
        }
    }

    fn seen(&self) -> Option<ResidentView> {
        let mut rows = self.w.objects().residents;
        assert!(rows.len() <= 1);
        rows.pop()
    }

    /// Whether the body, never seen before, is noticed there.
    fn finds(&mut self, at: Pos) -> Option<ResidentView> {
        self.put(self.body, at);
        self.w.individuals.remember(self.me, Default::default());
        self.run(LOOKED);
        self.seen()
    }
}

fn apart(a: Pos, b: Pos) -> f64 {
    f64::from(a.x - b.x).hypot(f64::from(a.y - b.y))
}

/// Of any size, from anywhere: half of the places lie within a stride of the limit.
#[test]
fn a_body_is_noticed_by_its_size_along_a_clear_line_and_named_only_near() {
    let mut open = Meadow::new("", |_, _| false);
    let mut walled = Meadow::new("", |x, _| x == 7);
    let from = open.at(open.me);
    let mut draw = Draw(1);
    let (mut noticed, mut missed, mut named) = (0, 0, 0);
    for i in 0..240 {
        let longest = draw.from(113, 2600);
        let reach = (73.0 * f64::from(longest)).clamp(8.0 * 1024.0, 160.0 * 1024.0);
        // Some within the edge of where everything is noticed.
        let reach_here = if i % 8 == 0 { 8.0 * 1024.0 } else { reach };
        let mut at = Pos {
            x: draw.from(8 * M, 199 * M),
            y: draw.from(M, 60 * M),
        };
        if i % 2 == 0 {
            let scale = (reach_here + f64::from(draw.from(-M, M))) / apart(at, from);
            let on = |from: i32, at: i32| from + (f64::from(at - from) * scale) as i32;
            at = Pos {
                x: on(from.x, at.x).clamp(8 * M, 199 * M),
                y: on(from.y, at.y).clamp(M, 60 * M),
            };
        }
        for meadow in [&mut open, &mut walled] {
            meadow.w.individuals.lengthen(meadow.body, longest);
        }
        let away = apart(at, from);
        let seen = open.finds(at);
        assert_eq!(
            seen.is_some(),
            away <= reach,
            "{longest} units, {away} away"
        );
        if let Some(seen) = &seen {
            assert_eq!((seen.visible, seen.position), (true, at));
            assert_eq!(seen.name.is_empty(), away > 8.0 * 1024.0);
        }
        assert_eq!(walled.finds(at), None, "through rock, {away} away");
        noticed += u32::from(seen.is_some());
        missed += u32::from(seen.is_none());
        named += u32::from(seen.is_some_and(|s| !s.name.is_empty()));
    }
    assert!(
        noticed > 60 && missed > 60 && named > 3,
        "{noticed} {missed} {named}"
    );
    // Surface cave mouths follow the same size rule, hide their entrance kind until near, and
    // stay marked afar for the map until seen close by, across saves too.
    let longest = noticing::feature(Feature::CaveMouth).unwrap();
    let reach = f64::from(longest * 73).clamp(8.0 * 1024.0, 160.0 * 1024.0);
    let (mut mouths_seen, mut mouths_missed, mut mouths_near) = (0, 0, 0);
    for i in 0..80 {
        let mut at = Cell::new(draw.from(8, 198), draw.from(2, 58));
        if i % 2 == 0 {
            let target = if i % 8 == 0 { 8.0 } else { reach / 1024.0 };
            let want = target + f64::from(draw.from(-4, 4));
            let lim = ((target as i32) / 2).clamp(2, 20);
            let dy = draw.from(-lim, lim);
            let dx = (want * want - f64::from(dy * dy)).max(16.0).sqrt() as i32;
            at = Cell::new((4 + dx).clamp(8, 198), (30 + dy).clamp(2, 58));
        }
        let dist = apart(at.center(), from);
        for (blocked, meadow) in [(false, &mut open), (true, &mut walled)] {
            let mut area = meadow.w.area.clone();
            area.open_entrances(vec![at], SiteRole::Entrance(EntranceKind::RockCave), &[]);
            let w = World::new(area, 7);
            let tile = w.land_at(at);
            let place = w.observe().entities.into_iter().find(|e| e.cell == at);
            if blocked {
                assert_eq!(tile, None, "cave mouth through rock at {at:?}");
                assert_eq!(place, None, "cave mouth place through rock at {at:?}");
                continue;
            }
            let expected = dist <= reach;
            assert_eq!(tile.is_some(), expected, "cave mouth at {at:?} ({dist})");
            assert_eq!(place.is_some(), expected, "cave mouth place at {at:?}");
            if let Some(place) = place {
                let near = dist <= 8.0 * 1024.0;
                assert_eq!(
                    place.detail,
                    near.then_some(SiteRole::Entrance(EntranceKind::RockCave)),
                    "cave mouth role leaked at {at:?} ({dist})"
                );
                assert_eq!(
                    w.observed_walk_steps(place.id).is_some(),
                    near,
                    "cave mouth walk_steps leaked at {at:?} ({dist})"
                );
                assert_eq!(w.land_is_near(at), near, "afar flag at {at:?}");
                assert_eq!(w.land_afar().contains(&at), !near, "land_afar at {at:?}");
                let resumed = w.save_state().rebuild().unwrap();
                assert!(resumed == w, "cave mouth save at {at:?}");
                assert_eq!(resumed.land_is_near(at), near);
                assert_eq!(resumed.land_afar(), w.land_afar());
                mouths_seen += 1;
                mouths_near += u32::from(near);
            } else {
                mouths_missed += 1;
            }
        }
    }
    assert!(
        mouths_seen > 15 && mouths_missed > 15 && mouths_near > 2,
        "{mouths_seen} {mouths_missed} {mouths_near}"
    );
    // Real 3x3 rock outcrop cave mouths: the 8 surrounding Ground::Rock cells are terrain (never
    // noticed from afar and block sight from behind/sides), while from the open south side the
    // mouth follows the size rule without leaking RockCave or walk_steps beyond 8 m.
    let outcrop = crate::explore::surface::mouths::OUTCROP;
    let mouth_at = Cell::new(30, 30);
    let mut area = open.w.area.clone();
    area.open_entrances(
        vec![mouth_at],
        SiteRole::Entrance(EntranceKind::RockCave),
        &outcrop,
    );
    let mut base = World::new(area, 7);
    let mut south_afar = 0;
    let mut south_near = 0;
    let mut hidden_behind = 0;
    for (dx, dy) in [
        (0, 4),
        (0, 7),
        (0, 12),
        (0, 24),
        (-3, 18),
        (4, 20),
        (0, -4),
        (0, -6),
        (-4, -1),
        (4, -1),
        (-3, 0),
        (3, 0),
    ] {
        let eye = Cell::new(mouth_at.x + dx, mouth_at.y + dy);
        let mut w = base.clone();
        w.individuals.move_character(w.control.0, |p, _, _| {
            *p = eye.center();
        });
        w.individuals.remember(w.control.0, Default::default());
        w.advance(TICK_MICROS);
        let tile = w.land_at(mouth_at);
        let place = w
            .observe()
            .entities
            .into_iter()
            .find(|e| e.cell == mouth_at);
        if dy <= 0 {
            assert_eq!(tile, None, "mouth leaked behind rock from ({dx},{dy})");
            assert_eq!(
                place, None,
                "mouth entity leaked behind rock from ({dx},{dy})"
            );
            hidden_behind += 1;
        } else {
            let dist = apart(mouth_at.center(), eye.center());
            let near = dist <= 8.0 * 1024.0;
            assert!(tile.is_some(), "mouth unseen from south ({dx},{dy})");
            let place = place.expect("mouth entity from south");
            assert_eq!(
                place.detail,
                near.then_some(SiteRole::Entrance(EntranceKind::RockCave)),
                "detail leaked from south ({dx},{dy})"
            );
            assert_eq!(
                w.observed_walk_steps(place.id).is_some(),
                near,
                "walk_steps leaked from south ({dx},{dy})"
            );
            if !near {
                for &(ox, oy) in &outcrop {
                    let rc = Cell::new(mouth_at.x + ox, mouth_at.y + oy);
                    assert_eq!(
                        w.land_at(rc),
                        None,
                        "outcrop rock {rc:?} reported from afar at ({dx},{dy})"
                    );
                }
                south_afar += 1;
            } else {
                south_near += 1;
            }
        }
    }
    let _ = &mut base;
    assert!(
        south_afar >= 4 && south_near >= 2 && hidden_behind >= 6,
        "{south_afar} {south_near} {hidden_behind}"
    );
}

/// Whoever stands anywhere about the limit, or about the corners of rocks, is there or is not.
#[test]
fn nobody_who_stands_still_comes_and_goes() {
    let mut meadow = Meadow::new("", |x, y| (x + 5 * y) % 61 == 0 && x > 8);
    let from = meadow.at(meadow.me);
    let mut draw = Draw(2);
    let (mut there, mut hidden) = (0, 0);
    for _ in 0..120 {
        let longest = draw.from(120, 600);
        meadow.w.individuals.lengthen(meadow.body, longest);
        let far = f64::from((longest * 73).max(8 * M) + draw.from(-3, 3));
        let turn = f64::from(draw.from(-400, 400)) / 1000.0;
        let at = Pos {
            x: from.x + (far * turn.cos()) as i32,
            y: from.y + (far * turn.sin()) as i32,
        };
        if !meadow.w.area.walkable(at.cell()) {
            continue;
        }
        let first = meadow.finds(at).is_some();
        for _ in 0..32 {
            meadow.run(1);
            assert_eq!(meadow.seen().is_some(), first, "{longest} units at {at:?}");
        }
        there += u32::from(first);
        hidden += u32::from(!first);
    }
    assert!(there > 20 && hidden > 20, "{there} {hidden}");
}

/// Along the edge, swaying by less than a metre to either side of it.
#[test]
fn whoever_walks_along_the_edge_does_not_come_and_go() {
    let mut meadow = Meadow::new("", |_, _| false);
    let from = meadow.at(meadow.me);
    for (longest, sway) in [(300, 400), (864, 400), (1200, 250)] {
        meadow.w.individuals.lengthen(meadow.body, longest);
        let mut changes = 0;
        let mut last = false;
        for i in 0..1200 {
            let turn = f64::from(i) / 1200.0 * 0.5 - 0.25;
            let far = f64::from(longest * 73) + (f64::from(i) / 17.0).sin() * f64::from(sway);
            meadow.put(
                meadow.body,
                Pos {
                    x: from.x + (far * turn.cos()) as i32,
                    y: from.y + (far * turn.sin()) as i32,
                },
            );
            meadow.run(1);
            let now = meadow.seen().is_some();
            changes += u32::from(now != last);
            last = now;
        }
        assert_eq!((changes, last), (1, true), "{longest} units");
    }
}

/// Up to the traveller by any way over open ground, across the edge of where all is noticed.
#[test]
fn whoever_comes_closer_stays_in_sight() {
    let mut meadow = Meadow::new("", |_, _| false);
    let from = meadow.at(meadow.me);
    for turn in -6..=6 {
        let turn = f64::from(turn) / 5.0;
        let mut found = false;
        for step in 0..260 {
            let far = f64::from(11 * M - step * 24);
            let at = Pos {
                x: from.x + (far * turn.cos()) as i32,
                y: from.y + (far * turn.sin()) as i32,
            };
            meadow.put(meadow.body, at);
            meadow.run(1);
            let seen = meadow.seen();
            assert!(!found || seen.is_some(), "gone {far} away towards {turn}");
            if let Some(seen) = &seen {
                assert_eq!(seen.name.is_empty(), far > 8.0 * 1024.0 + 1.0, "{far}");
            }
            found |= seen.is_some();
        }
        assert!(found);
    }
}

/// Up to the traveller between rocks, across the edge of where all is noticed. Whoever is in sight
/// stays so for as long as nothing comes in between, and so near is gone at once when something does.
/// So it is after a file too, taken up in any tick.
#[test]
fn whoever_comes_closer_is_lost_only_behind_something() {
    let mut meadow = Meadow::new("", |x, y| x > 5 && (7 * x + 13 * y) % 17 == 0);
    let from = meadow.at(meadow.me);
    let (mut unseen_land, mut hidden, mut files) = (0, 0, 0);
    for turn in -36..=36 {
        let turn = f64::from(turn) / 30.0;
        let on = |far: i32| Pos {
            x: from.x + (f64::from(far) * turn.cos()) as i32,
            y: from.y + (f64::from(far) * turn.sin()) as i32,
        };
        let mut seen = meadow.finds(on(12 * M)).map(|s| s.observed_id);
        for step in 0..110 {
            let far = 12 * M - step * 97;
            let at = on(far);
            meadow.put(meadow.body, at);
            meadow.run(1);
            let area = &meadow.w.area;
            let clear = clear_segment(from, at, |c| area.opaque(c));
            let now = meadow.seen().map(|s| s.observed_id);
            let context = format!("{far} away towards {turn}");
            if clear && seen.is_some() {
                assert_eq!(now, seen, "{context}");
                let known = |knowledge: &Knowledge| {
                    clear_segment(from, at, |c| !knowledge.clear_for_objects(area, c))
                };
                let near = within(from, at, 8 * M);
                let individuals = &meadow.w.individuals;
                let land = individuals.read_character(meadow.me, |_, _, k| known(k));
                unseen_land += u32::from(near && !land);
            }
            if !clear && far < 8 * M {
                assert_eq!(now, None, "{context}");
                hidden += 1;
            }
            seen = now;
            if step % 5 == 0 && area.walkable(at.cell()) {
                let mut resumed = meadow.w.save_state().rebuild().unwrap();
                assert_eq!(resumed.objects(), meadow.w.objects(), "{context}");
                resumed.advance(TICK_MICROS);
                files += 1;
            }
        }
    }
    println!("{unseen_land} over unseen land, {hidden} hidden, {files} files");
    assert!(unseen_land > 20 && hidden > 100 && files > 500);
}

/// While in sight a body is told where it is in every tick, however far off. Once out of sight it
/// leaves nothing, and is somebody new when seen again. What lies on the ground stays as it was seen.
#[test]
fn what_moves_leaves_no_trace_and_what_lies_does() {
    let start = Cell::new(4, 30).center();
    let stone = format!("1\t{}\t{}\t石\t1", start.x + 3 * M, start.y);
    let mut meadow = Meadow::new(&stone, |x, y| x == 20 && y > 32);
    meadow.put(
        meadow.body,
        Pos {
            x: 40 * M,
            y: 30 * M,
        },
    );
    meadow.run(LOOKED);
    let first = meadow.seen().unwrap().observed_id;
    let mut lost = 0;
    let mut told = 0;
    for step in 0..400 {
        // Down behind the rock and back.
        let down = if step < 200 { step } else { 400 - step };
        let at = Pos {
            x: 40 * M,
            y: 30 * M + down * 90,
        };
        meadow.put(meadow.body, at);
        meadow.run(1);
        match meadow.seen() {
            Some(seen) => {
                told += 1;
                assert_eq!((seen.visible, seen.position), (true, at));
                assert_eq!(seen.observed_id == first, lost == 0);
            }
            None => lost += 1,
        }
    }
    assert!(told > 100 && lost > 100, "{told} {lost}");
    let item = |w: &World| -> ItemView {
        let [item] = w.objects().items.try_into().unwrap();
        item
    };
    let before = item(&meadow.w);
    assert!(before.visible);
    meadow.put(
        meadow.me,
        Pos {
            x: 4 * M,
            y: 55 * M,
        },
    );
    meadow.run(LOOKED);
    let after = item(&meadow.w);
    assert!(!after.visible);
    assert_eq!(
        (after.observed_id, after.position, after.name),
        (before.observed_id, before.position, before.name)
    );
}

/// Several far in view — residents and foes that are turning — each with a turn of their own to
/// be looked for, some coming and going behind rocks: taken up again after any tick the world is
/// the very same, down to the order it keeps.
#[test]
fn a_world_with_many_far_in_view_is_the_same_after_a_file() {
    let mut draw = Draw(4);
    let laws = Laws::new(COMBAT_RULES, &CONTENT).unwrap();
    let start = Cell::new(4, 30).center();
    let there: Vec<_> = (1..=9)
        .map(|n| resident(n, (start.x + n as i32 * 3 * M, start.y), "人"))
        .collect();
    let mut meadow = Meadow::with("", |x, y| x > 5 && (x + 5 * y) % 61 == 0, &there);
    meadow
        .w
        .individuals
        .make_fighter(meadow.me, Fighter::new(laws.player(), Plane::default()));
    let people = meadow.w.individuals.residents();
    let mut ways: Vec<_> = people
        .iter()
        .map(|_| {
            (
                draw.from(6, 60) * M,
                draw.from(20, 40) * M,
                draw.from(-90, 90),
            )
        })
        .collect();
    // Turning foes far in view: beetles (67 m) and bats (37 m), stirred by sounds behind and around rocks.
    let mut foes = Vec::new();
    for i in 0..6 {
        let kind = if i % 2 == 0 {
            "iron_beetle"
        } else {
            "cave_bat"
        };
        let (law, hunt) = (laws.creature(kind).unwrap(), laws.hunt(kind).unwrap());
        let fighter = Fighter::new(law, Plane::default());
        assert!(fighter.turning().is_some());
        let max_x = if i % 2 == 0 { 52 } else { 30 };
        let mut seat = Cell::new(draw.from(14, max_x), draw.from(20, 40));
        while !meadow.w.area.walkable(seat) {
            seat.y += 1;
        }
        let mut knowledge = Knowledge::new(&meadow.w.area, meadow.w.tuning);
        knowledge.perceive(&meadow.w.area, seat, 0);
        let id = meadow.w.individuals.spawn_one(Components {
            position: Some(seat.center()),
            plane: Some(Plane::default()),
            knowledge: Some(knowledge),
            motion: Some(Motion::new(MoveIntent::new(-1000, 0))),
            sightings: Some(Default::default()),
            fighter: Some(fighter),
            drive: Some(Drive {
                hunt,
                want: Want::Intruders(seat.center()),
            }),
            seat: Some(Seat(seat.center())),
            attention: Some(Attention::none(seat.center())),
            ..Default::default()
        });
        foes.push((id, seat, MoveIntent::new(-1000, 0)));
    }
    meadow.w.refresh_objects();
    let (mut most, mut most_foes, mut turned_far) = (0, 0, 0);
    for tick in 0..200 {
        for (&body, (x, y, step)) in people.iter().zip(&mut ways) {
            *y += *step;
            if !(10 * M..50 * M).contains(y) {
                *step = -*step;
            }
            let at = Pos { x: *x, y: *y };
            let (area, tick) = (&meadow.w.area, meadow.w.tick);
            if area.walkable(at.cell()) {
                let people = &mut meadow.w.individuals;
                people.move_character(body, |p, _, knowledge| {
                    *p = at;
                    knowledge.perceive(area, at.cell(), tick);
                });
            }
        }
        if tick % 20 == 0 {
            for &(_, seat, _) in &foes {
                let noise = Cell::new(
                    (seat.x + draw.from(-4, 4)).clamp(8, 190),
                    (seat.y + draw.from(-4, 4)).clamp(4, 56),
                );
                meadow.w.ring_out(None, Plane::default(), noise, 16_000);
            }
        }
        meadow.run(1);
        let objects = meadow.w.objects();
        most = most.max(objects.residents.len());
        most_foes = most_foes.max(objects.combatants.len());
        for (id, _, last) in &mut foes {
            let now = meadow
                .w
                .individuals
                .read_character(*id, |_, m, _| m.facing());
            if now != *last
                && objects
                    .combatants
                    .iter()
                    .any(|c| c.position == meadow.at(*id))
            {
                turned_far += 1;
            }
            *last = now;
        }
        let mut saved = meadow.w.save_state();
        saved
            .population
            .resolve(None, None, None, None, Some(&laws))
            .unwrap();
        let mut resumed = saved.rebuild().unwrap();
        // Route-planning count is a test counter, not part of a saved world.
        resumed.plans = meadow.w.plans;
        assert!(
            resumed == meadow.w,
            "tick {tick}, {} residents, {} foes in view",
            objects.residents.len(),
            objects.combatants.len()
        );
        assert_eq!(resumed.objects(), objects, "tick {tick}");
    }
    assert!(
        most > 4 && most_foes > 2 && turned_far > 20,
        "residents={most}, foes={most_foes}, turned_far={turned_far}"
    );
}

/// Taken up again in any tick, a journey goes on as it would have.
#[test]
fn a_journey_goes_on_the_same_with_bodies_far_in_view() {
    let mut a = Meadow::new("", |x, y| x == 30 && y % 7 < 3);
    let mut row = 20 * M;
    for cut in 0..32 {
        let state = a.w.save_state();
        let mut b = Meadow {
            w: state.rebuild().unwrap(),
            ..a
        };
        assert_eq!(a.w.objects(), b.w.objects());
        for _ in 0..(LOOKED + cut % 3) {
            row += 70;
            for meadow in [&mut a, &mut b] {
                meadow.put(meadow.body, Pos { x: 60 * M, y: row });
                meadow.run(1);
            }
            assert_eq!(a.w.objects(), b.w.objects());
            assert_eq!(a.w.observe(), b.w.observe());
        }
    }
}
