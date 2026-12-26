use super::*;
use crate::explore::area::Tile;
use crate::explore::dungeon::FloorLaws;
use crate::explore::surface::{LANDS, RegionInput, SurfaceTuning, complete_land};
use crate::explore::{Command, EntityId, MoveIntent, TICK_MICROS, World};

/// Wide enough for the crypt, and small enough to look at many.
const RADIUS: i32 = 128;

/// Lands as journeys begin on them.
fn lands(count: u64) -> impl Iterator<Item = (u64, Area)> {
    let (tuning, laws) = (SurfaceTuning::for_radius(RADIUS), FloorLaws::built_in());
    (0..count).map(move |n| complete_land(n * 31, tuning, LANDS, &laws).unwrap())
}

fn traced(mut area: Area) -> Area {
    area.trace();
    area
}

fn at(minute: u32) -> CalendarTime {
    CalendarTime {
        year: 1,
        month: 1,
        day: 1,
        hour: (minute / 60) as u8,
        minute: (minute % 60) as u8,
    }
}

fn site(area: &Area, role: SiteRole) -> Pos {
    let mut places = area.places().iter();
    let found = places.find(|p| area.role(p.id) == Some(role));
    found.unwrap_or_else(|| panic!("no {role:?}")).position
}

/// Every land a journey can begin on, the wide one of the game among them.
#[test]
fn the_old_roads_join_the_village_the_town_and_the_graves_without_a_gap() {
    let game = complete_land(7, SurfaceTuning::STANDARD, LANDS, &FloorLaws::built_in());
    let game = game.unwrap();
    for (seed, area) in lands(12).chain([game]) {
        let old = OldGround::of(&area);
        let [graves, fork] = old.ways.as_slice() else {
            panic!("{seed}: {} roads", old.ways.len());
        };
        assert_eq!(graves[0], site(&area, SiteRole::FormerSettlement));
        let crypt = site(&area, SiteRole::Entrance(EntranceKind::Crypt));
        assert_eq!(graves.last(), Some(&crypt), "{seed}");
        assert_eq!(fork[0], site(&area, SiteRole::PlazaWell));
        assert!(graves.contains(fork.last().unwrap()), "{seed}");
        for way in &old.ways {
            let steps = way.windows(2).map(|w| apart(w[0], w[1]));
            assert!(steps.max() <= Some(PIECE * 9 / 8), "{seed}");
        }
    }
}

/// What lies on `area`, checked cell by cell against the land itself.
pub(in crate::explore) fn on_bare_grass(area: &Area) -> usize {
    for bank in &area.old().banks {
        // The outer edge of a bend is the longer one.
        assert!(apart(bank.from, bank.to) <= 2 * PIECE, "{bank:?}");
        for cell in [bank.from.cell(), bank.middle(), bank.to.cell()] {
            let bare = Tile {
                ground: Ground::Grass,
                feature: None,
            };
            assert_eq!(area.tile(cell), Some(bare), "{bank:?}");
        }
        assert!(!worn(area, bank.middle()), "{bank:?}");
    }
    area.old().banks.len()
}

#[test]
fn banks_lie_only_in_bare_grass_and_every_land_keeps_a_road_and_a_house() {
    for (seed, area) in lands(12) {
        let area = traced(area);
        assert!(on_bare_grass(&area) > 0, "{seed}");
        // Where the roads meet as well, their middle is free.
        let roads = || area.old().ways.iter().flatten();
        for bank in area.old().banks.iter().filter(|b| b.kind == OldKind::Road) {
            let off = roads().map(|&p| apart(p, bank.from)).min();
            assert!(
                off >= Some(HALF_ROAD[0] * 9 / 10),
                "{seed} {bank:?} {off:?}"
            );
        }
        for kind in [OldKind::Road, OldKind::Wall] {
            assert!(area.old().banks.iter().any(|b| b.kind == kind), "{seed}");
        }
    }
}

/// Otherwise its shadow would stop square, or jump from one piece to the next. The piece that runs
/// out is never cut short, or it would stop as good as square.
#[test]
fn a_bank_runs_out_to_nothing_where_it_stops_and_never_steps() {
    let mut shortest = i64::MAX;
    for (seed, area) in lands(12) {
        let old = traced(area).old().banks.clone();
        let (mut ends, mut whole) = (0, 0);
        let long = old.iter().map(|bank| apart(bank.from, bank.to));
        shortest = shortest.min(long.min().unwrap());
        assert!(shortest >= PIECE / 2, "{seed}: {shortest}");
        for (i, bank) in old.iter().enumerate() {
            let [from, to] = bank.left;
            assert!(from.max(to) > 0 && from.max(to) <= 100, "{seed} {bank:?}");
            whole += i32::from(from.min(to) > 0);
            for (at, left) in [(bank.from, from), (bank.to, to)] {
                let mut next = old.iter().enumerate().filter(|&(j, other)| {
                    let meets = [(other.from, other.left[0]), (other.to, other.left[1])];
                    j != i && other.kind == bank.kind && meets.contains(&(at, left))
                });
                assert!(left == 0 || next.next().is_some(), "{seed} {bank:?}");
                ends += i32::from(left == 0);
            }
        }
        assert!(
            ends > 10 && whole > ends,
            "{seed}: {ends} ends, {whole} whole"
        );
    }
    println!("shortest piece {shortest} units");
}

#[test]
fn a_road_keeps_swinging() {
    let mut straightest = i64::MAX;
    for (seed, area) in lands(24) {
        for way in &OldGround::of(&area).ways {
            for stretch in way.windows(50) {
                let (x, y) = between(stretch[0], stretch[49]);
                let off = stretch.iter().map(|&p| {
                    let (u, v) = between(stretch[0], p);
                    (x * v - y * u).abs() / length(x, y).max(1)
                });
                let off = off.max().unwrap();
                straightest = straightest.min(off);
                assert!(off >= TILE / 8, "{seed}: {off}");
            }
        }
    }
    println!("straightest 25 m bends {straightest} units");
}

#[test]
fn a_bank_is_seen_only_in_the_morning_from_near_with_nothing_in_the_way() {
    let mut hidden = [0; 2];
    for (seed, area) in lands(4) {
        let area = traced(area);
        let old = area.old();
        for n in 0..40 {
            let draw = |salt: u64, of: i32| (mix(seed << 8 ^ n << 2 ^ salt) % of as u64) as i32;
            let eye = Cell::new(draw(1, area.width()), draw(2, area.height()));
            let minute = OLD_MINUTES.start + draw(3, 240) as u32;
            let seen = old.seen(&area, eye, at(minute));
            for bank in &old.banks {
                let to = bank.middle();
                let (dx, dy) = (to.x - eye.x, to.y - eye.y);
                let near = dx * dx + dy * dy <= OLD_SIGHT_M * OLD_SIGHT_M;
                // Looked along in steps far finer than a tile, off the corners it may graze.
                let blocked = (0..=4096).any(|i| {
                    let on = |a: i32, d: i32| a * 1024 + 512 + d * i / 4;
                    let p = Pos {
                        x: on(eye.x, dx),
                        y: on(eye.y, dy),
                    };
                    let inside = |v: i32| (8..1016).contains(&(v & 1023));
                    inside(p.x) && inside(p.y) && area.opaque(p.cell())
                });
                if seen.contains(bank) {
                    assert!(near && !blocked, "{seed} {eye:?} {bank:?}");
                } else if near {
                    hidden[0] += 1;
                } else {
                    hidden[1] += 1;
                }
            }
        }
        // The same place at every minute of the day.
        let eye = old.banks[old.banks.len() / 2].middle();
        for minute in 0..24 * 60 {
            let shown = !old.seen(&area, eye, at(minute)).is_empty();
            assert_eq!(shown, (300..540).contains(&minute), "{seed} {minute}");
        }
    }
    assert!(hidden.iter().all(|&n| n > 100), "{hidden:?}");
}

#[test]
fn open_ground_near_by_hides_nothing() {
    for (seed, area) in lands(4) {
        let area = traced(area);
        for bank in &area.old().banks {
            let eye = bank.middle();
            assert!(
                area.old().seen(&area, eye, at(400)).contains(bank),
                "{seed}"
            );
        }
    }
}

/// A journey on `area` that begins at half past five.
fn journey(area: Area) -> World {
    World::from_surface(area, 7, SurfaceTuning::for_radius(RADIUS)).opening_at(5, 30)
}

/// Walks `worlds` about alike and says when they have come a little further.
fn wander(worlds: &mut [&mut World], mut each: impl FnMut(&[&mut World])) {
    for n in 0..60_u64 {
        let way = |salt| (mix((n / 4) << 1 ^ salt) % 2001) as i64 - 1000;
        for world in &mut *worlds {
            let command = Command::SetMove(MoveIntent::new(way(0), way(1)));
            world.apply(command).unwrap();
            world.advance(16 * TICK_MICROS);
        }
        each(worlds);
    }
}

#[test]
fn a_journey_goes_the_same_way_with_and_without_what_is_in_the_ground() {
    for (seed, area) in lands(3) {
        let mut world = journey(area);
        let mut plain = world.clone();
        // Both look again, as after any edit.
        world.area_mut();
        plain.area_mut().set_old(OldGround::default());
        let mut seen = 0;
        wander(&mut [&mut world, &mut plain], |worlds| {
            let [world, plain] = worlds else {
                unreachable!()
            };
            assert_eq!(world.observe(), plain.observe());
            assert_eq!(world.objects(), plain.objects());
            assert_eq!(world.land_since(0), plain.land_since(0));
            assert_eq!(plain.old_ground(), []);
            seen += world.old_ground().len();
        });
        assert!(seen > 0, "{seed}");
    }
}

#[test]
fn what_lies_out_of_sight_tells_nothing() {
    let mut hidden = 0;
    for (seed, area) in lands(3) {
        let all = traced(area.clone()).old().banks.len();
        wander(&mut [&mut journey(area)], |worlds| {
            let seen = worlds[0].old_ground();
            hidden += all - seen.len();
            // A land with no more in its ground than what is seen from here.
            let mut bare = worlds[0].clone();
            bare.area_mut().set_old(OldGround {
                ways: Vec::new(),
                banks: seen.clone(),
            });
            assert_eq!(bare.old_ground(), seen, "{seed}");
        });
    }
    assert!(hidden > 0);
}

#[test]
fn a_resumed_journey_sees_the_same() {
    for (seed, area) in lands(6) {
        let mut world = journey(area);
        let mut resumed = world.save_state().rebuild().unwrap();
        assert_eq!(resumed.old_ground(), world.old_ground(), "{seed}");
        assert!(!world.area_mut().old().banks.is_empty(), "{seed}");
        assert_eq!(resumed.area_mut().old(), world.area_mut().old(), "{seed}");
    }
}

/// Only a land with a river ever had the village. No journey of the game begins on another.
#[test]
fn without_a_village_nothing_is_in_the_ground() {
    let region = RegionInput {
        tuning: SurfaceTuning::for_radius(64),
        ..Default::default()
    };
    let area = traced(region.surface(7).unwrap());
    assert_eq!(area.old(), &OldGround::default());
    let ids = area.places().iter().map(|p| p.id);
    assert!(
        ids.filter_map(|id: EntityId| area.role(id))
            .all(|r| r != SiteRole::FormerSettlement)
    );
}

/// A bank in each of `banks` and the middle of a road through each of `ways`, wherever they are.
pub(in crate::explore) fn lying(banks: &[Cell], ways: &[Cell]) -> OldGround {
    let bank = |c: &Cell| OldBank {
        kind: OldKind::Road,
        from: c.center(),
        to: c.center(),
        left: [100; 2],
    };
    OldGround {
        ways: vec![ways.iter().map(|c| c.center()).collect()],
        banks: banks.iter().map(bank).collect(),
    }
}
