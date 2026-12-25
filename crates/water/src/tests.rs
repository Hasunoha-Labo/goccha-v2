use super::*;
use std::collections::HashSet;

/// `~` is water, `t` a tree, anything else dry.
fn land(rows: &[&str], height: impl Fn(i32, i32) -> u8) -> Land {
    let (width, depth) = (rows[0].len() as i32, rows.len() as i32);
    let tiles = |what: u8| {
        rows.iter()
            .flat_map(|r| r.bytes())
            .map(|b| b == what)
            .collect()
    };
    Land {
        width,
        depth,
        heights: (0..=depth)
            .flat_map(|z| (0..=width).map(move |x| (x, z)))
            .map(|(x, z)| height(x, z))
            .collect(),
        wet: tiles(b'~'),
        trees: tiles(b't'),
        step: 0.3,
    }
}

fn whole(land: &Land) -> Rect {
    Rect {
        x: 0,
        z: 0,
        width: land.width,
        depth: land.depth,
    }
}

struct Chance(u64);

impl Chance {
    fn below(&mut self, most: u64) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0 % most
    }
}

/// A river of changing width that wanders from edge to edge, with pools beside it, on land of
/// any shape. `rough` is how far neighbouring heights may differ away from the river.
fn wild(seed: u64, side: i32, rough: u64, falls_south: bool) -> Land {
    let mut chance = Chance(seed * 7919 + 1);
    let mut wet = vec![false; (side * side) as usize];
    let mut middle = side / 2;
    for z in 0..side {
        let wide = chance.below(3) as i32;
        let next = (middle + chance.below(3) as i32 - 1).clamp(4, side - 5);
        for x in middle.min(next) - wide..=middle.max(next) + wide {
            wet[(z * side + x) as usize] = true;
        }
        middle = next;
    }
    for _ in 0..3 {
        let (x, z) = (chance.below(side as u64 - 3), chance.below(side as u64 - 3));
        for k in 0..6 {
            wet[(z + k / 3) as usize * side as usize + (x + k % 3) as usize] = true;
        }
    }
    let river = |z: i32| (if falls_south { side - z } else { z }) / 8 + 4;
    let near = |x: i32, z: i32| {
        [(0, 0), (-1, 0), (0, -1), (-1, -1)].iter().any(|d| {
            let (x, z) = (x + d.0, z + d.1);
            (0..side).contains(&x) && (0..side).contains(&z) && wet[(z * side + x) as usize]
        })
    };
    let mut heights = Vec::new();
    for z in 0..=side {
        for x in 0..=side {
            let level = river(z) as u8;
            let off = chance.below(2 * rough + 1) as i32 - rough as i32;
            heights.push(if near(x, z) {
                level
            } else {
                (i32::from(level) + off).max(0) as u8
            });
        }
    }
    let trees = vec![false; wet.len()];
    Land {
        width: side,
        depth: side,
        heights,
        wet,
        trees,
        step: 0.3,
    }
}

fn every_land() -> impl Iterator<Item = Land> {
    (0..12).map(|seed| wild(seed, 40, [0, 1, 4, 14][seed as usize % 4], seed % 2 == 0))
}

#[test]
fn the_shore_stays_by_the_edge_of_the_tiles() {
    // Everything drawn at the shore, a footstep or a click, is decided by the tile.
    const STRAY: f32 = 0.42;
    let mut most = [0.0f32; 2];
    for land in every_land() {
        let shore = shore::Shore::new(&land, whole(&land));
        let (width, depth) = shore.texels();
        for j in 0..depth {
            for i in 0..width {
                let (x, z) = ((i as f32 + 0.5) / 8.0, (j as f32 + 0.5) / 8.0);
                let wet = shore.near[(j * width + i) as usize] > 0.0;
                if land.is_wet(x as i32, z as i32) == wet {
                    continue;
                }
                let away = (Rect {
                    x: x as i32,
                    z: z as i32,
                    width: 1,
                    depth: 1,
                })
                .grow(1)
                .tiles()
                .filter(|&(i, j)| land.is_wet(i, j) == wet)
                .map(|(i, j)| {
                    let (i, j) = (i as f32, j as f32);
                    (x - x.clamp(i, i + 1.0)).hypot(z - z.clamp(j, j + 1.0))
                })
                .fold(f32::MAX, f32::min);
                most[usize::from(wet)] = most[usize::from(wet)].max(away);
            }
        }
    }
    println!(
        "the water strays {:.3} m into dry tiles, dry land {:.3} m into water",
        most[1], most[0]
    );
    assert!(most[0].max(most[1]) < STRAY, "{most:?}");
}

#[test]
fn whoever_stands_by_the_water_stands_on_ground() {
    // A body's middle keeps this far from water (goccha-sim BODY_RADIUS_UNITS). It is over the
    // ground everywhere; the outer half of a sole can still reach over the edge of a corner.
    const BODY: f32 = 0.32;
    let mut least = f32::MAX;
    for land in every_land() {
        let shore = shore::Shore::new(&land, whole(&land).grow(1));
        for (x, z) in whole(&land).tiles().filter(|t| !land.is_wet(t.0, t.1)) {
            for k in 0..100 {
                let (x, z) = (
                    x as f32 + (k % 10) as f32 / 9.0,
                    z as f32 + (k / 10) as f32 / 9.0,
                );
                let around = Rect {
                    x: x as i32 - 1,
                    z: z as i32 - 1,
                    width: 3,
                    depth: 3,
                };
                let clear = around
                    .tiles()
                    .filter(|&(i, j)| land.is_wet(i, j))
                    .all(|(i, j)| {
                        let (i, j) = (i as f32, j as f32);
                        (x - x.clamp(i, i + 1.0)).hypot(z - z.clamp(j, j + 1.0)) >= BODY
                    });
                if clear {
                    least = least.min(-shore.at(x, z));
                }
            }
        }
    }
    println!("a body's middle keeps {least:.3} m from the shore at least");
    assert!(least > 0.05, "{least}");
}

#[test]
fn pieces_fit_together() {
    let spot = |v: [f32; 3]| v.map(|c| (c * 4096.0).round() as i64);
    for land in every_land() {
        let all = whole(&land);
        let water = Water::new(land).unwrap();
        let one = water.patch(all).unwrap();
        let faces = |mesh: &Mesh| -> Vec<Vec<[i64; 3]>> {
            mesh.triangles
                .chunks_exact(3)
                .map(|t| t.iter().map(|&i| spot(mesh.places[i as usize])).collect())
                .collect()
        };
        let mut wanted = [faces(&one.bed), faces(&one.face)];
        let mut got = [Vec::new(), Vec::new()];
        for z in (0..40).step_by(10) {
            for x in (0..40).step_by(8) {
                let area = Rect {
                    x,
                    z,
                    width: 8,
                    depth: 10,
                };
                let Some(part) = water.patch(area) else {
                    continue;
                };
                got[0].extend(faces(&part.bed));
                got[1].extend(faces(&part.face));
                for (fine, same) in [(FINE, true), (part.run_fine, false)] {
                    let rim = area.grow(RIM);
                    for j in 0..rim.depth * fine {
                        for i in 0..rim.width * fine {
                            let at = (j * rim.width * fine + i) as usize;
                            let far = (rim.z - all.z + RIM) * fine + j;
                            let over = far * (all.width + 2 * RIM) * fine
                                + (rim.x - all.x + RIM) * fine
                                + i;
                            if same {
                                assert_eq!(part.shore[at], one.shore[over as usize]);
                            } else {
                                assert_eq!(part.run[at], one.run[over as usize]);
                            }
                        }
                    }
                }
            }
        }
        for k in 0..2 {
            wanted[k].sort();
            got[k].sort();
            assert!(
                !got[k].is_empty() && got[k] == wanted[k],
                "mesh {k} differs in pieces"
            );
        }
    }
}

/// The run at every texel in water, with where it lies.
fn running(land: &Land, water: &Water) -> Vec<((i32, i32), [f32; 4])> {
    let area = whole(land);
    let fine = water.run.fine;
    let picture = water.run.picture(area);
    (0..picture.len() as i32)
        .map(|i| (i % (area.width * fine), i / (area.width * fine)))
        .filter(|&(i, j)| {
            let at = |k: i32| (k as f32 + 0.5) / fine as f32;
            shore::Tile::new(land, i / fine, j / fine).is_water(at(i % fine), at(j % fine))
        })
        .map(|(i, j)| ((i, j), picture[(j * area.width * fine + i) as usize]))
        .collect()
}

fn copy(land: &Land) -> Land {
    Land {
        heights: land.heights.clone(),
        wet: land.wet.clone(),
        trees: land.trees.clone(),
        ..*land
    }
}

#[test]
fn a_river_runs_down_and_carries_the_same_water_everywhere() {
    for seed in 0..12 {
        let south = seed % 2 == 0;
        let land = wild(seed, 40, 1, south);
        let water = Water::new(copy(&land)).unwrap();
        let run = running(&land, &water);
        let fine = water.run.fine as f32;
        let flux: Vec<f32> = (8..32)
            .map(|z| {
                let row = z * water.run.fine + 1;
                run.iter()
                    .filter(|r| r.0.1 == row)
                    .map(|r| r.1[3])
                    .sum::<f32>()
                    / fine
            })
            .collect();
        let mean = flux.iter().sum::<f32>() / flux.len() as f32;
        assert!(
            if south { mean > 0.1 } else { mean < -0.1 },
            "seed {seed}: {mean}"
        );
        for f in flux {
            assert!(
                (f - mean).abs() < 0.12 * mean.abs(),
                "seed {seed}: {f} of {mean}"
            );
        }
    }
}

#[test]
fn the_two_measures_have_no_seam() {
    for seed in 0..12 {
        let land = wild(seed, 40, 1, seed % 2 == 0);
        let water = Water::new(copy(&land)).unwrap();
        let run = running(&land, &water);
        let fine = water.run.fine;
        let held: std::collections::HashMap<_, _> = run.iter().copied().collect();
        let fastest = run.iter().map(|r| r.1[2].hypot(r.1[3])).fold(0.0, f32::max);
        for &((i, j), a) in &run {
            for to in [(i + 1, j), (i, j + 1)] {
                let edge = |k: i32| k < 2 || k > 40 * fine - 3;
                let Some(b) = held.get(&to).filter(|_| !edge(i) && !edge(j)) else {
                    continue;
                };
                let step = (a[0] - b[0]).abs().max((a[1] - b[1]).abs());
                assert!(
                    step <= 1.6 * fastest / fine as f32,
                    "seed {seed} at {i}, {j}: {step}"
                );
            }
        }
    }
}

#[test]
fn level_water_without_a_way_through_is_still() {
    let rows = [
        "............",
        "..~~~~......",
        "..~~~~~.....",
        "...~~~......",
        "............",
        "......~.....",
        "......~~....",
        "......~~....",
        "......~~....",
    ];
    let level = land(&rows, |_, _| 3);
    let water = Water::new(copy(&level)).unwrap();
    assert!(running(&level, &water).iter().all(|r| r.1 == [0.0; 4]));
    // The same pool on a slope is a brook with a spring and a drain.
    let slope = land(&rows, |_, z| 9 - z as u8);
    let water = Water::new(copy(&slope)).unwrap();
    let run = running(&slope, &water);
    assert!(run.iter().map(|r| r.1[3]).sum::<f32>() > 1.0);
}

#[test]
fn the_face_lies_below_every_bank() {
    // Cliffs up and down beside the river: nowhere does the water stand out of its bed.
    for land in every_land() {
        let area = whole(&land);
        let bed = Water::new(land).unwrap().patch(area).unwrap().bed;
        let mut banks = 0;
        let mut least = f32::MAX;
        for (i, kind) in bed.kinds.iter().enumerate() {
            if kind[0] == 1.0 && bed.places[i][1] > bed.levels[i][0] - 0.2 {
                banks += 1;
                least = least.min(bed.places[i][1] - bed.levels[i][0]);
            }
        }
        assert!(banks > 100 && least > 0.0, "{banks} posts, {least}");
    }
}

#[test]
fn a_bank_reaches_from_the_ground_into_the_bed() {
    for land in every_land() {
        let area = whole(&land);
        let bed = Water::new(land).unwrap().patch(area).unwrap().bed;
        for (i, kind) in bed.kinds.iter().enumerate() {
            let under = bed.levels[i][0] - bed.places[i][1];
            if kind[0] == 0.0 {
                assert!(under > 0.0, "the bed stands {under} over the water");
            }
        }
    }
}

#[test]
fn triangles_look_the_way_they_say() {
    for land in every_land() {
        let area = whole(&land);
        let patch = Water::new(land).unwrap().patch(area).unwrap();
        for mesh in [&patch.bed, &patch.face] {
            for t in mesh.triangles.chunks_exact(3) {
                let [a, b, c] = [t[0], t[1], t[2]].map(|i| mesh.places[i as usize]);
                let (p, q) = (
                    [0, 1, 2].map(|k| c[k] - a[k]),
                    [0, 1, 2].map(|k| b[k] - a[k]),
                );
                let cross = [
                    p[1] * q[2] - p[2] * q[1],
                    p[2] * q[0] - p[0] * q[2],
                    p[0] * q[1] - p[1] * q[0],
                ];
                let normal = mesh.normals[t[0] as usize];
                let along: f32 = (0..3).map(|k| cross[k] * normal[k]).sum();
                assert!(along >= -1e-6, "{along} at {a:?}");
            }
        }
    }
}

#[test]
fn a_wide_lake_does_not_hold_up_the_game() {
    let side = 90;
    let mut rows = vec![vec![b'~'; side]; side];
    rows[0].fill(b'.');
    rows[side - 1].fill(b'.');
    rows[0][40] = b'~';
    rows[side - 1][70] = b'~';
    let rows: Vec<&str> = rows
        .iter()
        .map(|r| std::str::from_utf8(r).unwrap())
        .collect();
    let lake = land(&rows, |_, z| 8 - z as u8 / 12);
    let began = std::time::Instant::now();
    let water = Water::new(copy(&lake)).unwrap();
    println!("fineness {}, {:?}", water.run.fine, began.elapsed());
    assert!(water.run.fine < 4);
    assert!(running(&lake, &water).iter().map(|r| r.1[3]).sum::<f32>() > 0.0);
}

#[test]
fn dry_land_has_no_water() {
    assert!(Water::new(land(&["....", "...."], |_, _| 2)).is_none());
    let mut rows = vec![".".repeat(12); 12];
    rows[2] = "..~.........".into();
    let rows: Vec<&str> = rows.iter().map(String::as_str).collect();
    let water = Water::new(land(&rows, |_, _| 2)).unwrap();
    let area = |x, z| Rect {
        x,
        z,
        width: 4,
        depth: 4,
    };
    assert!(water.patch(area(0, 0)).is_some() && water.patch(area(3, 0)).is_some());
    assert!(water.patch(area(4, 0)).is_none() && water.patch(area(0, 4)).is_none());
}

#[test]
fn stones_are_measured_from_their_sides() {
    let area = Rect {
        x: 4,
        z: 8,
        width: 4,
        depth: 4,
    };
    let picture = beside(area, &[[5.0, 9.0, 0.5, 0.5]]);
    let at = |x: f32, z: f32| {
        let texel = |at: f32, from: i32| ((at - (from - RIM) as f32) * 8.0) as i32;
        picture[(texel(z, 8) * 6 * FINE + texel(x, 4)) as usize]
    };
    assert_eq!(at(5.2, 9.2), 0.0);
    assert!((at(6.0, 9.2) - 0.5625).abs() < 1e-4);
    assert_eq!(at(7.9, 11.9), 2.0);
    let kinds: HashSet<u32> = picture.iter().map(|d| d.to_bits()).collect();
    assert!(kinds.len() > 20);
}

#[test]
fn a_land_is_put_together_from_pieces() {
    let mut whole_land = wild(3, 40, 4, true);
    for (i, tree) in whole_land.trees.iter_mut().enumerate() {
        *tree = i % 7 == 3;
    }
    let growing: Vec<u8> = whole_land.trees.iter().map(|&t| 2 * u8::from(t)).collect();
    let mut made = Land::flat(40, 40, 0.3);
    let grounds: Vec<u8> = whole_land
        .wet
        .iter()
        .map(|&w| if w { 3 } else { 1 })
        .collect();
    for (x, z, width, depth) in [(0, 0, 25, 40), (25, 0, 15, 18), (25, 18, 15, 22)] {
        let take = |list: &[u8], over: usize| -> Vec<u8> {
            (z..z + depth + over)
                .flat_map(|z| (x..x + width + over).map(move |x| (x, z)))
                .map(|(x, z)| list[z * (40 + over) + x])
                .collect()
        };
        let at = Rect {
            x: x as i32,
            z: z as i32,
            width: width as i32,
            depth: depth as i32,
        };
        let ground = take(&grounds, 0);
        let grown = take(&growing, 0);
        let heights = take(&whole_land.heights, 1);
        assert!(
            made.put(at, &heights, (&ground, Some(3)), (&grown, Some(2)))
                .is_some()
        );
        let beyond = Rect {
            x: at.x + 1,
            z: at.z + 1,
            ..at
        };
        if x > 0 && z > 0 {
            assert!(
                made.put(beyond, &heights, (&ground, Some(3)), (&grown, Some(2)))
                    .is_none()
            );
        }
        assert!(
            made.put(at, &heights[1..], (&ground, Some(3)), (&grown, Some(2)))
                .is_none()
        );
    }
    assert!(made.heights == whole_land.heights && made.wet == whole_land.wet);
    assert!(made.trees == whole_land.trees);
}

/// Three tiles wide, straight from the northern edge to the southern, down a slope.
fn straight() -> Land {
    let row = ".....~~~.....";
    land(&[row; 40], |_, z| 12 - (z / 4) as u8)
}

#[test]
fn an_ordinary_river_runs_at_its_speed_and_on_beyond_the_shore() {
    let river = straight();
    let water = Water::new(copy(&river)).unwrap();
    let (fine, wide) = (water.run.fine, river.width * water.run.fine);
    let picture = water.run.picture(whole(&river));
    for z in 10 * fine..30 * fine {
        let at = |x: f32| picture[(z * wide + (x * fine as f32) as i32) as usize];
        let [_, _, east, south] = at(6.5);
        assert!(
            (south - 0.75).abs() < 0.1 && east.abs() < 0.1,
            "{east} {south}"
        );
        // The waves that lap over the edge ask here too; it is slower behind an uneven shore.
        for x in [4.7, 8.3] {
            assert!(at(x)[3] > 0.1, "{} at {x}", at(x)[3]);
        }
    }
}

#[test]
fn the_two_measures_follow_the_stream() {
    for seed in 0..12 {
        let land = wild(seed, 40, 1, seed % 2 == 0);
        let water = Water::new(copy(&land)).unwrap();
        let fine = water.run.fine;
        let run = running(&land, &water);
        let held: std::collections::HashMap<_, _> = run.iter().copied().collect();
        let (mut off, mut speed) = ([0.0f32; 4], 0.0);
        for &((i, j), here) in &run {
            if j < 2 * fine || j > 38 * fine {
                continue;
            }
            let sides = [(i - 1, j), (i + 1, j), (i, j - 1), (i, j + 1)];
            let [Some(w), Some(e), Some(n), Some(s)] = sides.map(|at| held.get(&at)) else {
                continue;
            };
            let grows = |a: &[f32; 4], b: &[f32; 4], k: usize| (b[k] - a[k]) * fine as f32 / 2.0;
            let [_, _, east, south] = here;
            for (k, wrong) in [
                grows(w, e, 0) - east,
                grows(n, s, 0) - south,
                grows(w, e, 1) - south,
                grows(n, s, 1) + east,
            ]
            .into_iter()
            .enumerate()
            {
                off[k] += wrong.abs();
            }
            speed += east.hypot(south);
        }
        assert!(
            speed > 0.0 && off.iter().all(|o| *o < 0.1 * speed),
            "seed {seed}: {off:?} of {speed}"
        );
    }
}

#[test]
fn no_spring_rises_in_midstream() {
    let mut rows = [".........."; 10];
    rows[2..8].fill("..~~~~~~..");
    let hill = land(&rows, |x, z| 3 + 2 * u8::from((x, z) == (5, 5)));
    let water = Water::new(copy(&hill)).unwrap();
    assert!(running(&hill, &water).iter().all(|r| r.1 == [0.0; 4]));
}

#[test]
fn a_river_goes_on_beyond_the_edge_of_the_land() {
    let river = straight();
    let shore = shore::Shore::new(&river, whole(&river).grow(1));
    for z in [-0.9, 0.0, 0.5, 39.5, 40.0, 40.9] {
        assert!(shore.at(6.5, z) > 1.0, "{} at {z}", shore.at(6.5, z));
    }
}

/// The corners of every face of a mesh that is `kind`, `count` to a face.
fn faces_of(mesh: &Mesh, kind: f32, count: usize) -> Vec<Vec<usize>> {
    let all: Vec<usize> = (0..mesh.places.len())
        .filter(|&i| mesh.kinds[i][0] == kind)
        .collect();
    all.chunks_exact(count).map(<[usize]>::to_vec).collect()
}

#[test]
fn bed_and_banks_close_the_hole_in_the_ground() {
    for land in every_land() {
        let area = whole(&land);
        let shore = shore::Shore::new(&land, area.grow(RIM));
        let bed = Water::new(land).unwrap().patch(area).unwrap().bed;
        let square = |x: f32, z: f32| ((x * 4.0).floor() as i32, (z * 4.0).floor() as i32);
        let mut squares = HashSet::new();
        let (mut shallow, mut deep) = (0.0f32, f32::MAX);
        for c in faces_of(&bed, 0.0, 4) {
            squares.insert(square(bed.places[c[0]][0], bed.places[c[0]][2]));
            for i in c {
                let ([x, y, z], under) = (bed.places[i], bed.levels[i][0]);
                match shore.at(x, z) {
                    d if d < 0.05 => shallow = shallow.max(under - y),
                    d if d > 1.0 => deep = deep.min(under - y),
                    _ => {}
                }
            }
        }
        // The bank's foot reaches under the bed beside it, which falls away from the shore.
        assert!(shallow < 0.22, "{shallow}");
        assert!(deep > 0.6, "{deep}");
        for (x, z) in area.tiles() {
            for k in 0..64 {
                let (x, z) = (
                    x as f32 + (k % 8) as f32 / 8.0 + 0.06,
                    z as f32 + (k / 8) as f32 / 8.0 + 0.06,
                );
                assert!(
                    shore.at(x, z) < -0.05 || squares.contains(&square(x, z)),
                    "no bed at {x}, {z}"
                );
            }
        }
        let banks = faces_of(&bed, 1.0, 4);
        assert!(banks.len() > 100);
        for c in banks {
            let (a, b, normal) = (bed.places[c[0]], bed.places[c[1]], bed.normals[c[0]]);
            let long = normal[0].hypot(normal[2]);
            let (x, z) = ((a[0] + b[0]) / 2.0, (a[2] + b[2]) / 2.0);
            let (dx, dz) = (normal[0] / long * 0.06, normal[2] / long * 0.06);
            assert!(
                shore.at(x + dx, z + dz) > shore.at(x - dx, z - dz),
                "a bank at {x}, {z} looks away from the water"
            );
        }
    }
}

#[test]
fn stones_lie_in_the_water_and_under_its_face() {
    let mut count = 0;
    for land in every_land() {
        let area = whole(&land);
        let shore = shore::Shore::new(&land, area.grow(RIM));
        let bed = Water::new(land).unwrap().patch(area).unwrap().bed;
        // Of five sides the first is its top.
        for stone in faces_of(&bed, 2.0, 20) {
            count += 1;
            let [a, b] = [stone[0], stone[2]].map(|i| bed.places[i]);
            assert!(bed.levels[stone[0]][0] - a[1] > 0.05);
            assert!(shore.at((a[0] + b[0]) / 2.0, (a[2] + b[2]) / 2.0) > 0.0);
        }
    }
    assert!(count > 1000, "{count} stones");
}

#[test]
fn the_face_covers_the_water_in_the_planes_of_the_ground() {
    for land in every_land() {
        let area = whole(&land);
        let shore = shore::Shore::new(&land, area.grow(RIM));
        let ground = copy(&land);
        let water = Water::new(land).unwrap();
        let face = water.patch(area).unwrap().face;
        let mut covered = HashSet::new();
        for t in face.triangles.chunks_exact(3) {
            let corners = [t[0], t[1], t[2]].map(|i| face.places[i as usize]);
            let [x, y, z] = [0, 1, 2].map(|k| corners.iter().map(|c| c[k]).sum::<f32>() / 3.0);
            let (i, j) = (x.floor() as i32, z.floor() as i32);
            covered.insert((i, j, x - x.floor() > z - z.floor()));
            assert!((water.level(x, z) - y).abs() < 1e-3, "at {x}, {z}");
            if ground.is_wet(i, j) {
                // The ground is cut from north-west to south-east, as the kit draws it.
                let bend = if x - x.floor() > z - z.floor() {
                    (i + 1, j)
                } else {
                    (i, j + 1)
                };
                let sum = [(i, j), (i + 1, j + 1), bend]
                    .iter()
                    .map(|c| ground.corner(c.0, c.1))
                    .sum::<f32>();
                assert!((sum / 3.0 - SUNK - y).abs() < 1e-3, "at {x}, {z}");
            }
        }
        for (x, z) in area.tiles() {
            let wet = (0..64).any(|k| {
                shore.at(
                    x as f32 + ((k % 8) as f32 + 0.5) / 8.0,
                    z as f32 + ((k / 8) as f32 + 0.5) / 8.0,
                ) > 0.0
            });
            assert!(
                !wet || (covered.contains(&(x, z, true)) && covered.contains(&(x, z, false))),
                "no face over {x}, {z}"
            );
        }
    }
}

#[test]
fn a_patch_knows_what_stands_around_it() {
    let mut land = wild(5, 40, 4, true);
    for (i, tree) in land.trees.iter_mut().enumerate() {
        *tree = i % 11 == 3;
    }
    let known = copy(&land);
    let area = Rect {
        x: 8,
        z: 16,
        width: 16,
        depth: 8,
    };
    let patch = Water::new(land).unwrap().patch(area).unwrap();
    let around = |x: i32, z: i32, list: &[bool], from: i32, to: i32| {
        (from..=to).any(|j| (from..=to).any(|i| list[known.tile(x + i, z + j)]))
    };
    let over = area.grow(RIM);
    assert_eq!(patch.near.len(), over.tiles().count());
    for ((x, z), near) in over.tiles().zip(&patch.near) {
        assert_eq!(*near, around(x, z, &known.wet, -1, 1), "near {x}, {z}");
    }
    let over = area.grow(TOPS_RIM);
    let corners = Rect {
        width: over.width + 1,
        depth: over.depth + 1,
        ..over
    };
    assert_eq!(patch.tops.len(), corners.tiles().count());
    for ((x, z), &[high, tree]) in corners.tiles().zip(&patch.tops) {
        let stands = around(x, z, &known.trees, -1, 0);
        assert_eq!(tree == 1.0, stands, "tree at {x}, {z}");
        let over_ground = high - known.corner(x, z);
        assert!(
            if stands {
                over_ground > 1.0
            } else {
                over_ground == 0.0
            },
            "{over_ground} at {x}, {z}"
        );
    }
}

#[test]
fn no_water_runs_faster_than_the_eye_follows() {
    // Whatever one draws in the World Studio: a river with many side arms, where most of the water
    // stands, and round pools on a slope, which all the water enters and leaves at one spot.
    let side = 60;
    let mut lands = Vec::new();
    for arms in 0..8 {
        let mut rows = vec![vec![b'.'; side]; side];
        for (z, row) in rows.iter_mut().enumerate() {
            row[30..32].fill(b'~');
            if z % 7 > 4 && z / 7 < arms {
                row[32..57].fill(b'~');
            }
        }
        lands.push((true, rows));
    }
    for wide in [3, 6, 12, 27] {
        let mut rows = vec![vec![b'.'; side]; side];
        for (z, row) in rows.iter_mut().enumerate() {
            for (x, tile) in row.iter_mut().enumerate() {
                if (x as i32 - 30).pow(2) + (z as i32 - 30).pow(2) <= wide * wide {
                    *tile = b'~';
                }
            }
        }
        lands.push((false, rows));
    }
    for (case, (river, rows)) in lands.iter().enumerate() {
        let rows: Vec<&str> = rows
            .iter()
            .map(|r| std::str::from_utf8(r).unwrap())
            .collect();
        let land = land(&rows, |_, z| 20 - z as u8 / 4);
        let water = Water::new(copy(&land)).unwrap();
        let fine = water.run.fine;
        let run = running(&land, &water);
        let speeds = |main: bool| {
            run.iter()
                .filter(move |r| !main || (30..32).contains(&(r.0.0 / fine)))
                .map(|r| r.1[2].hypot(r.1[3]))
        };
        let fastest = speeds(false).fold(0.0, f32::max);
        println!("case {case}: fastest {fastest}");
        assert!(fastest > 0.3 && fastest < 5.3, "case {case}: {fastest}");
        if *river {
            let mean = speeds(true).sum::<f32>() / speeds(true).count() as f32;
            assert!(mean > 0.4 && mean < 1.6, "case {case}: {mean}");
        }
    }
}
