//! A new journey on a map file from the World Studio.
use super::{four, given};
use goccha_sim::explore::map::{Land, MAX_MAP_BYTES, Map, Picture, Report};
use goccha_sim::explore::{Given, MapRefusal, Start, UnderWay, map_land};
use godot::prelude::*;
use std::sync::OnceLock;

/// The land maps are judged on, made once a player looks at maps and kept from then on.
static LAND: OnceLock<Land> = OnceLock::new();

#[derive(GodotClass)]
#[class(no_init, base=RefCounted)]
struct GocchaEditedMap;

#[godot_api]
impl GocchaEditedMap {
    /// Larger files need not be read.
    #[constant]
    const MAX_BYTES: i64 = MAX_MAP_BYTES as i64;

    /// Makes the land ready in the background. Until `ready`, `judge` waits for it.
    #[func]
    fn prepare() {
        if LAND.get().is_none() {
            std::thread::spawn(|| LAND.get_or_init(map_land));
        }
    }

    #[func]
    fn ready() -> bool {
        LAND.get().is_some()
    }

    /// The cell every journey begins on.
    #[func]
    fn start() -> Vector2i {
        let start = LAND.get_or_init(map_land).start;
        Vector2i::new(start.x, start.y)
    }

    /// What the file, or its first bytes, calls itself: {"title", "author"}, each "" when it does
    /// not say. {} for a file that is no map, of which nothing may be said.
    #[func]
    fn look(map: PackedByteArray) -> VarDictionary {
        if !Map::claims(map.as_slice()) {
            return VarDictionary::new();
        }
        named(map.as_slice())
    }

    /// Whether a journey would begin on this map, without beginning one: `set_out`'s answer
    /// without the "under_way", and its error with the "title" and "author" as far as they can be
    /// told. "picture", unless there is nothing to show, is a piece of the land with the map on
    /// it: {"corner", "size", "bytes"}, the bytes as the studio is given the land (map-land).
    #[func]
    fn judge(map: PackedByteArray) -> VarDictionary {
        let land = LAND.get_or_init(map_land);
        let read = Map::read(map.as_slice());
        let judged = read
            .as_ref()
            .map_err(|refusal| *refusal)
            .and_then(|map| land.draw(map));
        let at = judged.as_ref().err().and_then(|refusal| refusal.at);
        let mut result = match &judged {
            Ok((_, report)) => told(read.as_ref().expect("it was judged"), report),
            Err(refusal) => {
                let mut result = refused(MapRefusal::Map(*refusal));
                result.extend_dictionary(&named(map.as_slice()), true);
                result
            }
        };
        if judged.is_ok() || at.is_some() {
            result.set("picture", &shown(&land.picture(read.as_ref().ok(), at)));
        }
        result
    }

    /// `GocchaExplore.set_out` on the land of `map`, the bytes of a file the studio saved.
    /// {"under_way", "title", "author", "changed_cells", "changed_corners", "cut_off": names of
    /// places}, or {"error"}, a code, with the "cell" at fault or the "detail" of a broken
    /// definition. An error never repeats the text of the file.
    #[func]
    fn set_out(
        map: PackedByteArray,
        root: GString,
        tables: PackedStringArray,
        start: GString,
    ) -> VarDictionary {
        let begun = Map::read(map.as_slice())
            .map_err(MapRefusal::from)
            .and_then(|map| {
                let start = Start::read(&start.to_string())?;
                let begin = |given: &Given| UnderWay::on_map(&map, given);
                let (begun, report) = given(&root, four(&tables)?, start, begin)?;
                Ok((begun, map, report))
            });
        match begun {
            Ok((begun, map, report)) => {
                let mut result = told(&map, &report);
                result.set("under_way", &Gd::from_object(begun).to_variant());
                result
            }
            Err(refusal) => refused(refusal),
        }
    }
}

fn named(map: &[u8]) -> VarDictionary {
    let (title, author) = Map::called(map);
    vdict! { "title" => title.as_str(), "author" => author.as_str() }
}

fn shown(picture: &Picture) -> VarDictionary {
    vdict! {
        "corner" => Vector2i::new(picture.corner.x, picture.corner.y),
        "size" => Vector2i::new(picture.width, picture.height),
        "bytes" => &PackedByteArray::from(picture.bytes.as_slice()),
    }
}

fn told(map: &Map, report: &Report) -> VarDictionary {
    let cut_off: PackedStringArray = report.cut_off.iter().map(GString::from).collect();
    vdict! {
        "title" => map.title(),
        "author" => map.author(),
        "changed_cells" => report.changed_cells as i64,
        "changed_corners" => report.changed_corners as i64,
        "cut_off" => &cut_off,
    }
}

fn refused(refusal: MapRefusal) -> VarDictionary {
    let refusal = match refusal {
        MapRefusal::Map(refusal) => refusal,
        MapRefusal::Definitions(refusal) => {
            return vdict! { "error" => "definitions", "detail" => refusal.to_string().as_str() };
        }
    };
    let mut result = vdict! { "error" => refusal.reason.code() };
    if let Some(cell) = refusal.at {
        result.set("cell", Vector2i::new(cell.x, cell.y));
    }
    result
}
