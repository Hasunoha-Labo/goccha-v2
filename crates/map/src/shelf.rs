//! What is told of a map while one is chosen, before any journey begins on it.
use crate::{Cell, FORMAT, Land, Map, Reason};
use serde_json::Value;

/// How far into a file its format is looked for.
const HEAD: usize = 4_096;
/// Land shown around what a map changes, and the least and the most of it, in cells.
const MARGIN: i32 = 6;
const LEAST: i32 = 40;
const MOST: i32 = 160;

impl Map {
    /// Whether these bytes are somebody's map, be it damaged or drawn for another version. The
    /// game goes through files that are none of its business and speaks of no others.
    pub fn claims(file: &[u8]) -> bool {
        let head = &file[..file.len().min(HEAD)];
        let named = |name: &str| {
            head.windows(name.len())
                .any(|bytes| bytes == name.as_bytes())
        };
        named("\"format\"") && named(FORMAT)
            || !matches!(Self::read(file), Err(refusal)
                if matches!(refusal.reason, Reason::Unreadable | Reason::TooLarge))
    }

    /// The title and the author's name in the file, "" for what it does not say or what may not
    /// be shown. A map that is refused for something else is still called by its name.
    pub fn called(file: &[u8]) -> (String, String) {
        let any: Value = match file.len() {
            0..=crate::MAX_MAP_BYTES => serde_json::from_slice(file).unwrap_or_default(),
            _ => Value::Null,
        };
        let name = |field: &str| {
            let text = any.get(field).and_then(Value::as_str).unwrap_or_default();
            let fit = crate::file::name(text);
            if fit { text.into() } else { String::new() }
        };
        (name("title"), name("author"))
    }
}

/// A piece of the land as it would be with a map on it, for a picture.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Picture {
    /// Its north-west cell on the land.
    pub corner: Cell,
    pub width: i32,
    pub height: i32,
    /// As in [`Land::bytes`], of this piece alone.
    pub bytes: Vec<u8>,
}

impl Land {
    /// The part of this land that `map` changes, changed, or what lies around `at`. A map that
    /// is refused is shown as well, as far as it can be drawn. What the game itself has built
    /// is left out: a traveller finds that on the way.
    pub fn picture(&self, map: Option<&Map>, at: Option<Cell>) -> Picture {
        let drawn = map.and_then(|map| self.with(map).ok());
        let drawn = drawn.as_ref().unwrap_or(self);
        let changed: Vec<Cell> = match map {
            Some(map) => {
                let cells = map.cells().into_iter();
                let cells = cells.filter(|&cell| self.tile(cell) != drawn.tile(cell));
                let raised = map.heights.iter().map(|(corner, _)| *corner);
                let step = |land: &Land, corner| land.corner(corner).map(|i| land.heights[i]);
                let raised = raised.filter(|&corner| step(self, corner) != step(drawn, corner));
                cells.chain(raised).collect()
            }
            None => Vec::new(),
        };
        let shown = match at {
            Some(at) => vec![at],
            None if changed.is_empty() => vec![self.start],
            None => changed,
        };
        let (x, width) = span(shown.iter().map(|cell| cell.x), self.width);
        let (y, height) = span(shown.iter().map(|cell| cell.y), self.height);
        let corner = Cell::new(x, y);
        let mut piece = Land {
            seed: self.seed,
            width,
            height,
            tiles: Vec::with_capacity((width * height) as usize),
            heights: Vec::with_capacity(((width + 1) * (height + 1)) as usize),
            start: self.start,
            facing: self.facing,
            sites: Vec::new(),
            goods: Vec::new(),
        };
        for down in 0..=height {
            for across in 0..=width {
                let cell = Cell::new(x + across, y + down);
                let i = drawn.corner(cell).expect("the piece is on the land");
                piece.heights.push(drawn.heights[i]);
                if across < width && down < height {
                    let mut tile = drawn.tile(cell).expect("the piece is on the land");
                    if self.own(cell) && self.tile(cell) == Some(tile) {
                        tile.feature = None;
                    }
                    piece.tiles.push(tile);
                }
            }
        }
        Picture {
            corner,
            width,
            height,
            bytes: piece.bytes(),
        }
    }
}

/// Where a picture begins and how far it goes, along one side of a land `size` cells long.
fn span(shown: impl Iterator<Item = i32> + Clone, size: i32) -> (i32, i32) {
    let on_land = |n: i32| n.clamp(0, size - 1);
    let from = on_land(shown.clone().min().expect("something is shown"));
    let to = on_land(shown.max().expect("something is shown"));
    let length = (to - from + 1 + 2 * MARGIN).clamp(LEAST, MOST).min(size);
    let begin = (from + (to - from + 1) / 2 - length / 2).clamp(0, size - length);
    (begin, length)
}
