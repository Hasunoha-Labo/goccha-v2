//! What must hold of any sound, whatever strikes whatever and wherever it is: over substances,
//! loads, speeds and ground drawn at random, and never for one material by its name.
use super::*;
use crate::explore::items::shipped::CONTENT;
use crate::explore::tests::support::build;
use crate::explore::world::CROUCHED_PERMILLE;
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
            mm_per_second: 1 + draw.below(10_000),
        };
        let (one, other) = (strike(), strike());
        let far = carries([one, other]);
        assert!(far >= carries([one]), "less than a part of it");
        let more = [
            Strike {
                grams: one.grams + 1 + draw.below(1000) as u32,
                ..one
            },
            Strike {
                rings: (one.rings.0 + 1 + draw.below(1000), one.rings.1),
                ..one
            },
            Strike {
                mm_per_second: one.mm_per_second + 1 + draw.below(1000),
                ..one
            },
        ];
        for more in more {
            assert!(carries([more, other]) >= far);
        }
        let faster = carries([one, other].map(|own| Strike {
            mm_per_second: own.mm_per_second * 2,
            ..own
        }));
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
        laws.step(load, [(*grams, material.as_str())], ground, speed)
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

const OLD_SHAKEN_PERMILLE: u32 = 500;

fn paces() -> [u64; 4] {
    let walk = WALK_MILLIMETRES_PER_SECOND as u64;
    [400, walk * CROUCHED_PERMILLE as u64 / 1000, 1560, walk]
}

/// How far a step carries where so much of what is worn is shaken, and as fast as `shakes` has it.
fn step_by(
    laws: &Acoustics,
    load: u32,
    worn: Option<(u32, &str)>,
    ground: Ground,
    speed: u64,
    (permille, shakes): (u32, u64),
) -> u32 {
    let foot = Strike {
        grams: (BODY_GRAMS + load) * FOOT_PERMILLE / 1000,
        rings: (laws.of_material(SOLE), laws.grounds[ground as usize]),
        mm_per_second: speed,
    };
    let shaken = worn.map(|(grams, material)| {
        let own = laws.of_material(material);
        Strike {
            grams: grams * permille / 1000,
            rings: (own, own),
            mm_per_second: shakes,
        }
    });
    carries([foot].into_iter().chain(shaken))
}

/// At a full walk everything worn is heard as when it still shook at the speed of the walk: all
/// armor there is, of every material and on every ground, and any other weight of it.
#[test]
fn a_full_walk_is_heard_as_when_all_went_by_its_speed() {
    let laws = Acoustics::new(&CONTENT);
    let catalog = crate::explore::content::catalog(&CONTENT);
    let walk = WALK_MILLIMETRES_PER_SECOND as u64;
    let mut draw = Draw(12001);
    let (mut armors, mut steps) = (0, 0);
    for item in CONTENT.items() {
        if !matches!(item.kind, goccha_definitions::item::Kind::Armor(_)) {
            continue;
        }
        armors += 1;
        for material in CONTENT.materials() {
            let id = material.id.as_str();
            let shipped = catalog.equipment(item.id.as_str(), id).unwrap().weight_g();
            for ground in Terrain::GROUNDS {
                for grams in [shipped, 1 + draw.below(30_000) as u32] {
                    let load = grams + draw.below(20_000) as u32;
                    let now = laws.step(load, [(grams, id)], ground, walk);
                    let law = (SHAKEN_PERMILLE, walk);
                    let was = step_by(&laws, load, Some((grams, id)), ground, walk, law);
                    assert_eq!(now, was, "{grams} g of {id} on {ground:?}");
                    steps += 1;
                }
            }
        }
    }
    assert!(armors > 1 && steps > 500, "{armors} {steps}");
}

/// The slower a body goes the slower it bends, but by less than it slows down.
#[test]
fn a_body_bends_by_its_steps_and_not_by_its_way() {
    let walk = WALK_MILLIMETRES_PER_SECOND as u64;
    assert_eq!([0, walk].map(bends), [0, walk]);
    for speed in 1..20_000 {
        let (slower, own) = (bends(speed - 1), bends(speed));
        assert!(own >= slower);
        // In whole ones, which leave out less than one.
        assert!((own + 1) * (speed + 1) > bends(speed + 1) * speed);
        assert!(if speed < walk {
            own >= speed
        } else {
            own <= speed
        });
    }
    // Creeping, the joints of the drawn body turn at 608 per mille of how fast they do at a walk.
    let creeps = walk * CROUCHED_PERMILLE as u64 / 1000;
    let part = bends(creeps) * 1000 / walk;
    assert!(part.abs_diff(608) <= 2, "{part}");
}

/// What the owner chose for whoever creeps along in heavy armor.
#[test]
#[ignore = "balance: whoever creeps over stone in scale armor of iron is heard 4.18 m off (the owner, #120)"]
fn a_creep_in_scale_armor_is_heard_as_far_as_chosen() {
    let laws = Acoustics::new(&CONTENT);
    let catalog = crate::explore::content::catalog(&CONTENT);
    let creeps = (WALK_MILLIMETRES_PER_SECOND * CROUCHED_PERMILLE / 1000) as u64;
    let far = |armor: Option<&str>| {
        let worn = armor.map(|id| (catalog.equipment(id, "iron").unwrap().weight_g(), "iron"));
        laws.step(worn.map_or(0, |w| w.0), worn, Ground::Stone, creeps)
    };
    let [bare, vest, scale] = [None, Some("vest"), Some("scale_armor")].map(far);
    println!("{bare} mm with nothing on, {vest} in a vest, {scale} in scale armor");
    assert_eq!((scale + 5) / 10, 418);
}

/// Over any weights, substances, grounds and speeds: a foot alone goes by the speed of the walk, what
/// is worn adds to it, more or harder of it or a faster pace is never quieter, whoever stands makes
/// no sound, and what rings no more than a sole is hardly heard where somebody creeps along, when a
/// heavy piece of something hard is heard from far more than the foot in it.
#[test]
fn a_step_goes_by_what_is_worn_and_how_fast() {
    let mut laws = Acoustics::new(&CONTENT);
    let sole = laws.of_material(SOLE);
    let creeps = (WALK_MILLIMETRES_PER_SECOND * CROUCHED_PERMILLE / 1000) as u64;
    let mut draw = Draw(12002);
    let (mut soft, mut hard) = (0, 0);
    for _ in 0..20_000 {
        // Any substance there may be, and one that rings at least as much.
        let ring = draw.below(10_001);
        let harder = ring + draw.below(10_001 - ring);
        laws.materials.insert("one".into(), ring);
        laws.materials.insert("harder".into(), harder);
        let ground = Terrain::GROUNDS[draw.below(8) as usize];
        let (grams, speed) = (draw.below(30_000) as u32, draw.below(5000));
        let load = grams + draw.below(20_000) as u32;
        let step = |grams, id, speed| laws.step(load, [(grams, id)], ground, speed);

        let far = step(grams, "one", speed);
        let bare = laws.step(load, None, ground, speed);
        assert_eq!(bare, step_by(&laws, load, None, ground, speed, (0, 0)));
        assert_eq!(step(0, "one", speed), bare);
        assert!(far >= bare);
        assert!(step(grams + draw.below(5000) as u32, "one", speed) >= far);
        assert!(step(grams, "harder", speed) >= far);
        assert!(step(grams, "one", speed + draw.below(1000)) >= far);
        assert!(laws.step(load, [(grams, "one"), (grams, "harder")], ground, speed) >= far);
        assert_eq!(step(grams, "one", 0), 0);

        let (far, bare) = (
            u64::from(step(grams, "one", creeps)),
            u64::from(laws.step(load, None, ground, creeps)),
        );
        if ring <= sole && grams <= 15_000 {
            // By itself it would be heard little more than a metre off: 1.09 m for 15 kg of soles.
            assert!(
                far.pow(2) <= (bare + 1).pow(2) + 1100_u64.pow(2),
                "{grams} g that ring {ring}: {bare} {far}"
            );
            soft += 1;
        }
        if ring >= laws.of_material("bronze") && grams >= 8000 {
            assert!(far > 2 * bare, "{grams} g that ring {ring}: {bare} {far}");
            hard += 1;
        }
    }
    assert!(soft > 500 && hard > 1000, "{soft} {hard}");
}

/// How far a step carried before #428, when armor weighed less and more of it was shaken.
fn old_step(
    laws: &Acoustics,
    load: u32,
    worn: Option<(u32, &str)>,
    ground: Ground,
    speed: u64,
) -> u32 {
    let law = (OLD_SHAKEN_PERMILLE, bends(speed));
    step_by(laws, load, worn, ground, speed, law)
}

/// Steps without armor carry as far as before #428, and in armor of its real weight, whatever it is
/// of, within one in a hundred.
#[test]
fn armor_of_a_real_weight_is_heard_as_before() {
    let laws = Acoustics::new(&CONTENT);
    for ground in Terrain::GROUNDS {
        for speed in paces() {
            for load in [0u32, 5_000, 29_000] {
                assert_eq!(
                    laws.step(load, None, ground, speed),
                    old_step(&laws, load, None, ground, speed),
                    "bare {ground:?} load={load} speed={speed}"
                );
            }
        }
    }

    // Real armor weighs about 1.62 times what it did.
    let mut draw = Draw(42802);
    for _ in 0..500 {
        let old_g = 1_000 + draw.below(12_000) as u32;
        let now_g = (u64::from(old_g) * 1618 / 1000) as u32;
        let ground = Terrain::GROUNDS[draw.below(Terrain::GROUNDS.len() as u64) as usize];
        let material = CONTENT.materials()[draw.below(CONTENT.materials().len() as u64) as usize]
            .id
            .as_str();
        let speed = 400 + draw.below(2_200);
        let load = now_g + draw.below(15_000) as u32;
        let old_d = old_step(&laws, load, Some((old_g, material)), ground, speed);
        let now_d = laws.step(load, Some((now_g, material)), ground, speed);
        assert!(
            u64::from(now_d.abs_diff(old_d)) * 100 <= u64::from(old_d.max(1)),
            "gen {old_g}->{now_g}g {material} on {ground:?}: {old_d} vs {now_d}"
        );
    }
}

/// What the game ships of it.
#[test]
#[ignore = "balance: a step in a vest or a scale armor of any material carries within 3.0 % of what it would with the weights before #428, and within 1.0 % with as much carried in all, whatever the pace"]
fn shipped_armor_is_heard_as_before() {
    const OLD_ARMOR_GRAMS: [(&str, u32); 2] = [("vest", 2_400), ("scale_armor", 6_200)];
    let paces = paces();
    let laws = Acoustics::new(&CONTENT);
    let catalog = crate::explore::content::catalog(&CONTENT);
    let (mut most, mut same) = (0.0_f64, 0.0_f64);
    let mut checked = 0usize;
    for (armor, old_base_g) in OLD_ARMOR_GRAMS {
        for material in CONTENT.materials() {
            let mat = material.id.as_str();
            let now_g = catalog.equipment(armor, mat).unwrap().weight_g();
            let old_g = (u64::from(old_base_g)
                * u64::from(material.multipliers_permille.weight.get())
                / 1000)
                .max(1) as u32;
            for ground in Terrain::GROUNDS {
                for speed in paces {
                    // How far it carried and carries, in thousandths of a millimetre: how far goes with
                    // how fast, and in whole ones a slow step in something soft, of some 160, comes
                    // out up to one in a hundred off.
                    let both = |old_load, now_load| {
                        let by = |load, grams, permille, finer: u64| {
                            let law = (permille, bends(speed) * finer);
                            step_by(&laws, load, Some((grams, mat)), ground, speed * finer, law)
                        };
                        assert_eq!(
                            by(now_load, now_g, SHAKEN_PERMILLE, 1),
                            laws.step(now_load, Some((now_g, mat)), ground, speed)
                        );
                        let old = by(old_load, old_g, OLD_SHAKEN_PERMILLE, 1000);
                        let now = by(now_load, now_g, SHAKEN_PERMILLE, 1000);
                        (old, now, f64::from(now.abs_diff(old)) / f64::from(old))
                    };
                    // Carrying only what it wears, which weighs more now and so does the foot in it.
                    let (old, now, apart) = both(old_g, now_g);
                    most = most.max(apart);
                    assert!(
                        apart <= 0.03,
                        "{armor} {mat} on {ground:?} speed={speed}: {old} vs {now}"
                    );
                    // With as much carried in all only what is shaken differs.
                    for load in [now_g, now_g + 10_000] {
                        let (old, now, apart) = both(load, load);
                        same = same.max(apart);
                        assert!(
                            apart <= 0.01,
                            "{armor} {mat} on {ground:?} speed={speed} load={load}: {old} vs {now}"
                        );
                    }
                    checked += 1;
                }
            }
        }
    }
    assert_eq!(
        checked,
        OLD_ARMOR_GRAMS.len() * CONTENT.materials().len() * Terrain::GROUNDS.len() * paces.len()
    );
    println!(
        "{checked} steps, {:.2} % apart at most, and {:.2} % with as much carried",
        most * 100.0,
        same * 100.0
    );
}
