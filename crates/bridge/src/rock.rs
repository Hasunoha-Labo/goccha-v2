//! The rock around the floors below ground for whoever draws it, from what the client knows of
//! them. Nothing here asks the world anything.
use goccha_rock::{Cell, Form, Known, Rock, Wall};
use godot::prelude::*;

#[derive(GodotClass)]
#[class(no_init, base=RefCounted)]
struct GocchaRock {
    rock: Rock,
}

fn bytes(values: &[f32]) -> PackedByteArray {
    PackedByteArray::from(goccha_rock::bytes(values))
}

#[godot_api]
impl GocchaRock {
    /// Slabs of a wall from the ground up, and how many of them stay when it is seen through.
    #[constant]
    const SLABS: i32 = goccha_rock::SLABS as i32;
    #[constant]
    const FOOT: i32 = goccha_rock::FOOT as i32;
    /// What `mesh` is told of a cell.
    #[constant]
    const UNSEEN: i32 = 0;
    #[constant]
    const OPEN: i32 = 1;
    #[constant]
    const ROCK: i32 = 2;

    /// Rock that people cut.
    #[func]
    fn cut(tall: f32) -> Gd<Self> {
        Gd::from_object(Self {
            rock: Rock::new(Form::cut(), tall),
        })
    }

    /// Rock as it was laid down.
    #[func]
    fn laid(tall: f32) -> Gd<Self> {
        Gd::from_object(Self {
            rock: Rock::new(Form::laid(), tall),
        })
    }

    /// The walls in `cells`, about the corner `area` begins at. `known` holds every cell of `area`
    /// grown by one, row by row; `grounds` the height of the ground under each wall and `over` four
    /// numbers told on with it. Answers with bytes that the client turns into its own lists faster
    /// than they are made one by one; empty where the lists do not fit.
    #[func]
    fn mesh(
        &self,
        area: Rect2i,
        known: PackedByteArray,
        cells: PackedVector2Array,
        grounds: PackedFloat32Array,
        over: PackedFloat32Array,
    ) -> VarDictionary {
        let around = area.grow(1);
        let whole = i64::from(around.size.x) * i64::from(around.size.y);
        let (over, rest) = over.as_slice().as_chunks::<4>();
        let fits = area.size.x > 0
            && area.size.y > 0
            && known.len() as i64 == whole
            && grounds.len() == cells.len()
            && over.len() == cells.len()
            && rest.is_empty();
        if !fits {
            godot_error!("no rock is drawn at {area}: what is told of it does not fit");
            return VarDictionary::new();
        }
        let known: Vec<Cell> = known
            .as_slice()
            .iter()
            .map(|kind| match i32::from(*kind) {
                Self::OPEN => Cell::Open,
                Self::ROCK => Cell::Rock,
                _ => Cell::Unseen,
            })
            .collect();
        let walls: Vec<Wall> = (cells.as_slice().iter().zip(grounds.as_slice()).zip(over))
            .map(|((cell, ground), over)| {
                let at = *cell - area.position.to_vector2() + Vector2::new(0.5, 0.5);
                Wall {
                    cell: (cell.x as i32, cell.y as i32),
                    at: [at.x, *ground, at.y],
                    laid: *over,
                }
            })
            .collect();
        let known = Known {
            origin: (around.position.x, around.position.y),
            width: around.size.x,
            cells: &known,
        };
        let mesh = self.rock.mesh(known, &walls);
        vdict! {
            "places" => &bytes(mesh.places.as_flattened()),
            "normals" => &bytes(mesh.normals.as_flattened()),
            "cells" => &bytes(mesh.cells.as_flattened()),
            "kinds" => &bytes(mesh.kinds.as_flattened()),
            "over" => &bytes(mesh.laid.as_flattened()),
            "tones" => &bytes(mesh.tones.as_flattened()),
            "triangles" => &PackedByteArray::from(goccha_rock::indices(&mesh.triangles)),
        }
    }
}
