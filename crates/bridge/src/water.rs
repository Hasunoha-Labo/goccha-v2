//! The water of the land for whoever draws it, from the terrain the client already holds. Nothing
//! here asks the world anything.
use goccha_sim::explore::Terrain;
use goccha_water::{Land, Mesh, RIM, Rect, TOPS_RIM, Water, beside};
use godot::prelude::*;

#[derive(GodotClass)]
#[class(no_init, base=RefCounted)]
struct GocchaWater {
    water: Water,
}

fn rect(area: Rect2i) -> Rect {
    Rect {
        x: area.position.x,
        z: area.position.y,
        width: area.size.x,
        depth: area.size.y,
    }
}

fn bytes(values: &[f32]) -> PackedByteArray {
    PackedByteArray::from(goccha_water::bytes(values))
}

/// The bytes of `vertices`, `normals`, `levels` (height of the water over each, and nought), `kinds`
/// and `indices`: the client turns them into its own lists faster than they are made one by one.
fn mesh(mesh: &Mesh) -> VarDictionary {
    let indices: Vec<u8> = goccha_water::indices(&mesh.triangles);
    vdict! {
        "vertices" => &bytes(mesh.places.as_flattened()),
        "normals" => &bytes(mesh.normals.as_flattened()),
        "levels" => &bytes(mesh.levels.as_flattened()),
        "kinds" => &bytes(mesh.kinds.as_flattened()),
        "indices" => &PackedByteArray::from(indices),
    }
}

/// Writes a piece of terrain into its place in the land; None for one that does not fit.
fn take(land: &mut Land, piece: &VarDictionary) -> Option<()> {
    let list = |key| piece.get(key)?.try_to::<PackedByteArray>().ok();
    let named = |key, name: &str| {
        let names = piece.get(key)?.try_to::<PackedStringArray>().ok()?;
        let at = names.as_slice().iter().position(|n| *n == name);
        Some(at.and_then(|at| u8::try_from(at).ok()))
    };
    let origin = piece.get("origin")?.try_to::<Vector2i>().ok()?;
    let size = piece.get("size")?.try_to::<Vector2i>().ok()?;
    land.put(
        rect(Rect2i::new(origin, size)),
        list("heights")?.as_slice(),
        (list("ground")?.as_slice(), named("ground_names", "water")?),
        (list("natural")?.as_slice(), named("natural_names", "tree")?),
    )
}

#[godot_api]
impl GocchaWater {
    /// Tiles around a patch that its pictures cover, and that `tops` covers.
    #[constant]
    const RIM: i32 = RIM;
    #[constant]
    const TOPS_RIM: i32 = TOPS_RIM;
    /// Texels a metre of `shore`.
    #[constant]
    const FINE: i32 = goccha_water::FINE;

    /// The water of a whole land of `size`, whose shape `read` tells piece by piece: it takes a
    /// Rect2i and answers as GocchaExplore.terrain(). Null where the land holds no water,
    /// and, with an error, where it cannot be read.
    #[func]
    fn of(size: Vector2i, step_metres: f32, read: Callable) -> Option<Gd<Self>> {
        if size.x <= 0 || size.y <= 0 {
            return None;
        }
        let mut land = Land::flat(size.x, size.y, step_metres);
        let side = Terrain::MAX_SIDE;
        for z in (0..size.y).step_by(side as usize) {
            for x in (0..size.x).step_by(side as usize) {
                let area = Rect2i::new(Vector2i::new(x, z), Vector2i::new(side, side));
                let piece = read.call(&[area.to_variant()]).try_to().ok();
                if piece.and_then(|piece| take(&mut land, &piece)).is_none() {
                    godot_error!("no water is drawn: the land at {area} cannot be read");
                    return None;
                }
            }
        }
        Some(Gd::from_object(Self {
            water: Water::new(land)?,
        }))
    }

    /// The water of some tiles, or an empty dictionary where none reaches into them. `shore` and
    /// `run` are the bytes of float pictures of one and four channels, `tops` of two; `highest` is
    /// the most `tops` holds.
    #[func]
    fn patch(&self, area: Rect2i) -> VarDictionary {
        let Some(patch) = self.water.patch(rect(area)) else {
            return VarDictionary::new();
        };
        vdict! {
            "shore" => &bytes(&patch.shore),
            "run" => &bytes(patch.run.as_flattened()),
            "run_fine" => patch.run_fine,
            "tops" => &bytes(patch.tops.as_flattened()),
            "highest" => patch.tops.iter().map(|t| t[0]).fold(f32::MIN, f32::max),
            "near" => &patch.near.into_iter().map(u8::from).collect::<PackedByteArray>(),
            "bed" => &mesh(&patch.bed),
            "face" => &mesh(&patch.face),
        }
    }

    /// Height of the water's face in the middle of a tile.
    #[func]
    fn level(&self, cell: Vector2i) -> f32 {
        self.water.level(cell.x as f32 + 0.5, cell.y as f32 + 0.5)
    }

    /// As `shore`, the distance to the nearest of `blocks` standing in the water.
    #[func]
    fn beside(area: Rect2i, blocks: Array<Rect2>) -> PackedByteArray {
        let blocks: Vec<_> = blocks
            .iter_shared()
            .map(|b| [b.position.x, b.position.y, b.size.x, b.size.y])
            .collect();
        bytes(&beside(rect(area), &blocks))
    }
}
