//! What must hold of any sound, whatever strikes whatever and wherever it is: over substances,
//! loads, speeds and ground drawn at random, and never for one material by its name.
use super::*;
use crate::explore::items::shipped::CONTENT;
use crate::explore::tests::support::build;
use crate::explore::{Command, TICK_MICROS};

struct Draw(u64);

impl Draw {
    fn below(&mut self, n: u64) -> u64 {
        self.0 = self
            .0
            .wrapping_mul(6_364_136_223_846_793_005)
            .wrapping_add(1_442_695_040_888_963_407);
        (self.0 >> 33) % n
    }
}

/// More weight, more speed or a substance that rings more never carries less far, and more of any
/// carries further in the end.
#[test]
fn heavier_faster_and_harder_is_louder() {
    let mut draw = Draw(1);
    let mut louder = 0;
    for _ in 0..20_000 {
        let mut strike = || Strike {
            grams: draw.below(100_000) as u32,
            rings: (draw.below(10_001), draw.below(10_001)),
        };
        let (one, other) = (strike(), strike());
        let speed = 1 + draw.below(10_000);
        let far = carries([one, other], speed);
        assert!(far >= carries([one], speed), "less than a part of it");
        let more = [
            Strike {
                grams: one.grams + 1 + draw.below(1000) as u32,
                ..one
            },
            Strike {
                rings: (one.rings.0 + 1 + draw.below(1000), one.rings.1),
                ..one
            },
        ];
        for more in more {
            assert!(carries([more, other], speed) >= far);
        }
        let faster = carries([one, other], speed * 2);
        assert!((2 * far..=2 * far + 2).contains(&faster), "{far} {faster}");
        louder += u32::from(faster > far);
    }
    assert!(louder > 19_000);
    let own = CONTENT.materials()[0].properties_percent;
    for _ in 0..1000 {
        let (hard, soaks) = (1 + draw.below(99) as u32, draw.below(100) as u32);
        let rings = |hard: u32, soaks: u32| {
            ring(&Properties {
                hardness: hard.try_into().unwrap(),
                absorbent: soaks.try_into().unwrap(),
                ..own
            })
        };
        assert!(rings(hard + 1, soaks) > rings(hard, soaks));
        assert!(rings(hard, soaks + 1) <= rings(hard, soaks));
    }
}

/// A step by the definitions there are: harder ground, a heavier load and a harder armor of the
/// same weight are louder, whichever they are.
#[test]
fn a_step_is_as_loud_as_what_it_is_made_of() {
    let laws = Acoustics::new(&CONTENT);
    let catalog = crate::explore::content::catalog(&CONTENT);
    let mut pieces = Vec::new();
    for material in CONTENT.materials() {
        for armor in ["vest", "scale_armor"] {
            pieces.push(catalog.equipment(armor, material.id.as_str()).unwrap());
        }
    }
    let as_worn = |item: &goccha_items::Item| {
        let material = item.source().unwrap().material.clone();
        (item.weight_g(), material)
    };
    let pieces: Vec<_> = pieces.iter().map(as_worn).collect();
    let step = |load, (grams, material): &(u32, String), ground, speed| {
        laws.step(load, Some((*grams, material)), ground, speed)
    };
    for ground in Terrain::GROUNDS {
        for speed in [400, 1560, 2400] {
            for load in [0, 5000, 30_000] {
                let bare = laws.step(load, None, ground, speed);
                assert!(laws.step(load + 1000, None, ground, speed) >= bare);
                for harder in Terrain::GROUNDS {
                    if laws.grounds[harder as usize] >= laws.grounds[ground as usize] {
                        assert!(laws.step(load, None, harder, speed) >= bare);
                    }
                }
                for one in &pieces {
                    let far = step(load, one, ground, speed);
                    assert!(far >= bare);
                    for other in &pieces {
                        let rings = laws.of_material(&other.1) >= laws.of_material(&one.1);
                        if rings && other.0 >= one.0 {
                            assert!(step(load, other, ground, speed) >= far);
                        }
                    }
                }
            }
        }
    }
}

const SIDE: i32 = 24;

/// Ground with rock on some of it, and how many cells of a row the edge takes.
fn ground(draw: &mut Draw, rock: u64) -> Area {
    let mut rows = vec![vec!['.'; SIDE as usize]; SIDE as usize];
    for cell in rows.iter_mut().flatten() {
        if draw.below(100) < rock {
            *cell = '#';
        }
    }
    rows[0][0] = 'S';
    let rows: Vec<String> = rows.into_iter().map(String::from_iter).collect();
    build(&rows.iter().map(String::as_str).collect::<Vec<_>>())
}

fn all() -> impl Iterator<Item = Cell> + Clone {
    (0..SIDE).flat_map(|y| (0..SIDE).map(move |x| Cell::new(x, y)))
}

/// It is as far one way as the other, never nearer than straight across, never in the rock, and
/// more rock brings nothing nearer. With nothing in the way it is as far as eight ways allow.
#[test]
fn sound_goes_round_what_stands_in_its_way() {
    let mut draw = Draw(3);
    let (mut round, mut silent) = (0, 0);
    for _ in 0..60 {
        let mut area = ground(&mut draw, 30);
        let free: Vec<_> = all()
            .filter(|&c| area.tile(c).is_some_and(lets_through))
            .collect();
        let from = free[draw.below(free.len() as u64) as usize];
        let reach = 500 + draw.below(20_000) as u32;
        let away: Vec<_> = {
            let away = spread(|c| area.tile(c), from, reach);
            all().map(away).collect()
        };
        for (cell, far) in all().zip(&away) {
            let (x, y) = (cell.x.abs_diff(from.x), cell.y.abs_diff(from.y));
            let least = x.max(y) * 1000 + x.min(y) * 414;
            let Some(far) = *far else {
                silent += u32::from(area.tile(cell).is_some_and(lets_through) && least <= reach);
                continue;
            };
            assert!(area.tile(cell).is_some_and(lets_through), "in the rock");
            assert!((least..=reach).contains(&far));
            round += u32::from(far > least);
            assert_eq!(
                spread(|c| area.tile(c), cell, reach)(from),
                Some(far),
                "one way only"
            );
        }
        let wall = free[draw.below(free.len() as u64) as usize];
        if wall != from {
            let mut tile = area.tile(wall).unwrap();
            tile.ground = Ground::Rock;
            area.set_tile(wall, tile);
            let walled = spread(|c| area.tile(c), from, reach);
            for (cell, before) in all().zip(&away) {
                let now = walled(cell).unwrap_or(u32::MAX);
                assert!(now >= before.unwrap_or(u32::MAX), "nearer for a wall");
            }
        }
    }
    assert!(round > 500 && silent > 100, "{round} {silent}");
    let open = ground(&mut draw, 0);
    let from = Cell::new(12, 12);
    let away = spread(|c| open.tile(c), from, 9000);
    for cell in all() {
        let (x, y) = (cell.x.abs_diff(from.x), cell.y.abs_diff(from.y));
        let least = x.max(y) * 1000 + x.min(y) * 414;
        assert_eq!(away(cell), Some(least).filter(|&far| far <= 9000));
    }
}

/// As many steps to a length of way however often it is broken off, and none for pushing at a wall.
#[test]
fn a_step_comes_with_the_way_and_not_with_time() {
    let mut draw = Draw(4);
    for _ in 0..20 {
        let area = ground(&mut draw, 8);
        let mut w = World::new(area, 1);
        let me = w.control.0;
        w.individuals
            .make_tread(me, Tread::new(Arc::new(Acoustics::new(&CONTENT))));
        let mut went = 0;
        for i in 0..600 {
            if i % 15 == 0 {
                let mut way = || draw.below(2001) as i64 - 1000;
                let way = MoveIntent::new(way(), way());
                let way = if way.x() % 3 == 0 {
                    MoveIntent::STOP
                } else {
                    way
                };
                w.apply(Command::SetMove(way)).unwrap();
            }
            w.advance(TICK_MICROS);
            went += w
                .individuals
                .read_character(me, |_, m, _| vitals::walked(m.velocity));
            assert_eq!(w.individuals.tread(me).unwrap().since, went % STEP);
        }
        assert!(went > STEP);
    }
}
