use super::*;
use crate::body::{Body, SIDES};
use std::collections::BTreeMap;

const SIZE: i32 = 5;

/// Floors of all three kinds of cells, in many places of the land.
fn floors() -> impl Iterator<Item = ((i32, i32), Vec<Cell>)> {
    let mut state = 0x2545_f491_4f6c_dd1d_u64;
    let mut next = move |most: u64| {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        (state >> 20) % most
    };
    (0..60).map(move |_| {
        let origin = (next(400) as i32 - 200, next(400) as i32 - 200);
        let rock = 2 + next(4);
        let kinds = (0..SIZE * SIZE).map(|_| match next(rock + 2) {
            0 => Cell::Open,
            1 => Cell::Unseen,
            _ => Cell::Rock,
        });
        (origin, kinds.collect())
    })
}

fn forms() -> [Form; 2] {
    [Form::cut(), Form::laid()]
}

fn known(origin: (i32, i32), cells: &[Cell]) -> Known<'_> {
    Known {
        origin,
        width: SIZE,
        cells,
    }
}

/// The rock of a floor that has a cell on each side.
fn inner(known: Known) -> Vec<(i32, i32)> {
    let (x, z) = known.origin;
    let all = (1..SIZE - 1).flat_map(|j| (1..SIZE - 1).map(move |i| (x + i, z + j)));
    all.filter(|&(x, z)| known.at(x, z) == Cell::Rock).collect()
}

fn body(form: &Form, known: Known, (x, z): (i32, i32)) -> Body {
    Body::new(form, (x, z), known.around(x, z))
}

fn wall(cell: (i32, i32)) -> Wall {
    Wall {
        cell,
        at: [cell.0 as f32, 0.0, cell.1 as f32],
        laid: [0.0; 4],
    }
}

/// The faces of single blocks a mesh is made of, as [x, slab, z] of the block, the way it looks and
/// its kind, each with how often it is there.
fn faces(mesh: &Mesh, cell: (i32, i32), rise: f32) -> BTreeMap<([usize; 3], [i32; 3], i32), u32> {
    let mut found = BTreeMap::new();
    let block = |at: [f32; 3]| {
        let along = |v: f32, base: i32| ((v - base as f32 + 0.5) * FINE as f32).round() as i32;
        [
            along(at[0], cell.0),
            (at[1] / rise).round().max(0.0) as i32,
            along(at[2], cell.1),
        ]
    };
    for t in mesh.triangles.chunks(6) {
        assert_eq!(
            [t[0], t[2], t[4]],
            [t[3], t[1] + 1, t[1] + 1],
            "two halves of an oblong"
        );
        let corners: [[i32; 3]; 4] = std::array::from_fn(|i| block(mesh.places[t[0] as usize + i]));
        let out = mesh.normals[t[0] as usize].map(|v| v as i32);
        // Clockwise as seen from outside.
        let way =
            |a: usize, b: usize| std::array::from_fn::<_, 3, _>(|i| corners[b][i] - corners[a][i]);
        let (a, b) = (way(0, 1), way(1, 2));
        let turn = [
            a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0],
        ];
        assert_eq!(turn.map(|v| -v.signum()), out, "{corners:?}");
        let low: [i32; 3] = std::array::from_fn(|i| corners.iter().map(|c| c[i]).min().unwrap());
        let high: [i32; 3] = std::array::from_fn(|i| corners.iter().map(|c| c[i]).max().unwrap());
        // From the plane of the face to the blocks behind it.
        let from: [i32; 3] = std::array::from_fn(|i| low[i] - i32::from(out[i] > 0));
        let to: [i32; 3] = std::array::from_fn(|i| if out[i] == 0 { high[i] } else { from[i] + 1 });
        for x in from[0]..to[0] {
            for l in from[1]..to[1] {
                for z in from[2]..to[2] {
                    let kind = mesh.kinds[t[0] as usize][0] as i32;
                    let at = [x, l, z].map(|v| usize::try_from(v).unwrap());
                    *found.entry((at, out, kind)).or_insert(0) += 1;
                }
            }
        }
    }
    found
}

#[test]
fn the_faces_are_those_of_the_blocks_each_once() {
    let mut walls = 0;
    for form in forms() {
        let rock = Rock::new(form, 1.08);
        for (origin, cells) in floors() {
            let known = known(origin, &cells);
            for cell in inner(known) {
                walls += 1;
                let body = body(&rock.form, known, cell);
                let next = SIDES.map(|side| {
                    let (x, z) = (cell.0 + side.out.0, cell.1 + side.out.1);
                    (known.at(x, z) == Cell::Rock).then(|| self::body(&rock.form, known, (x, z)))
                });
                let is = |body: &Body, x: i32, l: i32, z: i32| {
                    let slab = usize::try_from(l).ok().and_then(|l| body.rows.get(l));
                    slab.is_some_and(|slab| slab[z as usize] >> x & 1 == 1)
                };
                let mut wanted = BTreeMap::new();
                let fine = FINE as i32;
                for (l, z, x) in (0..SLABS as i32)
                    .flat_map(|l| (0..fine).flat_map(move |z| (0..fine).map(move |x| (l, z, x))))
                    .filter(|&(l, z, x)| is(&body, x, l, z))
                {
                    let at = [x, l, z].map(|v| v as usize);
                    for (side, next) in SIDES.into_iter().zip(&next) {
                        let (i, j) = (x + side.out.0, z + side.out.1);
                        let kind = if (0..fine).contains(&i) && (0..fine).contains(&j) {
                            if is(&body, i, l, j) {
                                continue;
                            }
                            Kind::Bare
                        } else {
                            let there =
                                |next: &Body| is(next, i.rem_euclid(fine), l, j.rem_euclid(fine));
                            if next.as_ref().is_some_and(there) {
                                Kind::Covered
                            } else {
                                Kind::Bare
                            }
                        };
                        // Behind the next one's foot, which always stands, nobody looks.
                        if kind == Kind::Bare || l as usize >= FOOT {
                            wanted.insert((at, [side.out.0, 0, side.out.1], kind as i32), 1);
                        }
                    }
                    if !is(&body, x, l + 1, z) {
                        wanted.insert((at, [0, 1, 0], Kind::Bare as i32), 1);
                    }
                    if l as usize + 1 == FOOT {
                        wanted.insert((at, [0, 1, 0], Kind::Lid as i32), 1);
                    }
                }
                let mesh = rock.mesh(known, &[wall(cell)]);
                assert!(
                    faces(&mesh, cell, rock.rise) == wanted,
                    "{cell:?} of {origin:?}"
                );
            }
        }
    }
    assert!(walls > 400, "{walls} walls");
}

#[test]
fn a_wall_is_told_by_the_cells_around_it_and_an_unseen_one_shows_nothing_of_itself() {
    for form in forms() {
        let rock = Rock::new(form, 1.08);
        for (origin, mut cells) in floors() {
            let before = cells.clone();
            let middle = SIZE / 2 * (SIZE + 1);
            let dug = (origin.0 + SIZE / 2, origin.1 + SIZE / 2);
            let mesh = |cells: &[Cell], cell| rock.mesh(known(origin, cells), &[wall(cell)]);
            let own = |cells: &[Cell], (x, z)| {
                let around: Vec<Cell> = (-1..2)
                    .flat_map(|j| (-1..2).map(move |i| (x + i, z + j)))
                    .map(|(x, z)| known(origin, cells).at(x, z))
                    .collect();
                let known = Known {
                    origin: (x - 1, z - 1),
                    width: 3,
                    cells: &around,
                };
                rock.mesh(known, &[wall((x, z))])
            };
            let whole = |cells: &[Cell], known: Known| {
                let mut all = Mesh::default();
                for cell in inner(known) {
                    let mesh = own(cells, cell);
                    let first = all.places.len() as u32;
                    all.places.extend(mesh.places);
                    all.triangles
                        .extend(mesh.triangles.iter().map(|i| i + first));
                }
                (all.places, all.triangles)
            };
            let walls: Vec<Wall> = inner(known(origin, &cells)).into_iter().map(wall).collect();
            let piece = rock.mesh(known(origin, &cells), &walls);
            assert!(whole(&cells, known(origin, &cells)) == (piece.places, piece.triangles));

            cells[middle as usize] = Cell::Open;
            for z in origin.1..origin.1 + SIZE {
                for x in origin.0..origin.0 + SIZE {
                    let near = (x - dug.0).abs().max((z - dug.1).abs()) <= 1;
                    assert!(near || mesh(&before, (x, z)) == mesh(&cells, (x, z)));
                }
            }

            let hidden: Vec<Cell> = before
                .iter()
                .map(|cell| {
                    if *cell == Cell::Unseen {
                        Cell::Rock
                    } else {
                        *cell
                    }
                })
                .collect();
            for cell in inner(known(origin, &before)) {
                let seen = body(&rock.form, known(origin, &before), cell).rows;
                assert_eq!(seen, body(&rock.form, known(origin, &hidden), cell).rows);

                // Floor that comes into view beside it shapes only the part of it that is near.
                for side in SIDES {
                    let around = known(origin, &before).around(cell.0, cell.1);
                    let mut opened = around;
                    opened.0[side.next] = Cell::Open;
                    let mut closed = around;
                    closed.0[side.next] = Cell::Rock;
                    let far = |around| {
                        let body = Body::new(&rock.form, cell, around);
                        let lines = if side.along_x() {
                            body.rows
                        } else {
                            body.columns
                        };
                        lines.map(|slab| {
                            let mut slab = slab;
                            if side.outer() == 0 {
                                slab.reverse();
                            }
                            <[u32; 6]>::try_from(&slab[..6]).unwrap()
                        })
                    };
                    assert!(far(opened) == far(closed), "{cell:?}");
                }
            }
        }
    }
}

#[test]
fn no_wall_is_worn_through() {
    for form in forms() {
        for (origin, cells) in floors() {
            let known = known(origin, &cells);
            for cell in inner(known) {
                let body = body(&form, known, cell);
                for slab in &body.rows[..SLABS - 4] {
                    assert!(slab[7..9].iter().all(|row| row >> 7 & 3 == 3), "{cell:?}");
                }
            }
        }
    }
}

/// The owner chose beds that dip, so that no long wall looks like laid stone (#118).
#[test]
fn beds_run_along_no_long_wall_at_one_height() {
    let laid = Form::laid();
    let (mut most, mut all, mut walls) = (0, 0, 0);
    let every = || (-200..200).step_by(8);
    for (x, z) in every().flat_map(|x| every().map(move |z| (f64::from(x), f64::from(z)))) {
        for along_x in [true, false] {
            let along = |u: usize| {
                let on = u as f64 / FINE as f64;
                laid.tones(if along_x { (x + on, z) } else { (x, z + on) })
            };
            let tones: Vec<_> = (0..8 * FINE).map(along).collect();
            let level = (0..SLABS)
                .filter(|&l| tones.iter().all(|column| column[l] == tones[0][l]))
                .count();
            most = most.max(level);
            all += level;
            walls += 1;
        }
    }
    let slabs = walls * SLABS;
    println!(
        "of {walls} walls of 8 m, {all} of {slabs} slabs lie in one bed all along, at most {most} of a wall"
    );
    assert!(most * 2 < SLABS, "{most} of {SLABS} slabs of a wall");
    // Beds that only rise and fall, without a dip, leave 17 of 1000 level.
    assert!(all * 250 < slabs, "{all} of {slabs} slabs");
}
